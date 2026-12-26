import SwiftUI

/// 正文一段。commentCount 只在正文里带段评标记时才有值，
/// 没有标记就不显示气泡，不造假数据。
struct ReaderParagraphItem: Identifiable {
    let id: Int
    let text: String
    let commentCount: Int?
}

/// 阅读背景主题。
enum ReaderTheme: String, CaseIterable, Identifiable {
    case system
    case paper
    case sepia
    case green
    case dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "跟随系统"
        case .paper: return "纸白"
        case .sepia: return "米黄"
        case .green: return "护眼"
        case .dark: return "夜间"
        }
    }

    func background(systemDark: Bool) -> Color {
        switch self {
        case .system: return Color(uiColor: .systemBackground)
        case .paper: return Color(red: 0.99, green: 0.98, blue: 0.96)
        case .sepia: return Color(red: 0.96, green: 0.90, blue: 0.78)
        case .green: return Color(red: 0.85, green: 0.92, blue: 0.84)
        case .dark: return Color(red: 0.08, green: 0.08, blue: 0.09)
        }
    }

    func foreground(systemDark: Bool) -> Color {
        switch self {
        case .system: return Color.primary
        case .paper, .sepia, .green: return Color(red: 0.16, green: 0.14, blue: 0.12)
        case .dark: return Color(red: 0.82, green: 0.82, blue: 0.80)
        }
    }

    func secondaryForeground(systemDark: Bool) -> Color {
        foreground(systemDark: systemDark).opacity(0.55)
    }
}

struct ReaderView: View {
    let book: Book
    let chapters: [Chapter]

    @EnvironmentObject private var sourceStore: SourceStore
    @EnvironmentObject private var libraryStore: LibraryStore
    @EnvironmentObject private var statsStore: StatsStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase

    // 阅读设置（持久化）
    @AppStorage("readerFontSize") private var fontSize = 19.0
    @AppStorage("readerLineSpacing") private var lineSpacing = 8.0
    @AppStorage("readerTheme") private var themeRaw = ReaderTheme.system.rawValue
    @AppStorage("readerPageMode") private var pageMode = false
    @AppStorage("readerSerifFont") private var serifFont = false

    @State private var currentIndex: Int
    @State private var paragraphs: [ReaderParagraphItem] = []
    @State private var isLoading = false
    @State private var errorMessage: String? = nil
    @State private var reloadToken = 0
    @State private var contentCache: [Int: String] = [:]

    @State private var showControls = true
    @State private var showToc = false
    @State private var showSettings = false
    @State private var pageIndex = 0
    @State private var scrollFraction = 0.0
    @State private var lastSavedFraction = -1.0
    @State private var sessionStart: Date? = nil

    init(book: Book, chapters: [Chapter], initialIndex: Int) {
        self.book = book
        self.chapters = chapters
        let clamped = chapters.isEmpty
            ? 0
            : min(max(initialIndex, 0), chapters.count - 1)
        _currentIndex = State(initialValue: clamped)
    }

    private var theme: ReaderTheme {
        ReaderTheme(rawValue: themeRaw) ?? .system
    }

    private var systemDark: Bool { colorScheme == .dark }
    private var backgroundColor: Color { theme.background(systemDark: systemDark) }
    private var textColor: Color { theme.foreground(systemDark: systemDark) }
    private var secondaryTextColor: Color { theme.secondaryForeground(systemDark: systemDark) }

    private var currentChapter: Chapter? {
        chapters.indices.contains(currentIndex) ? chapters[currentIndex] : nil
    }

    private var source: BookSourceModel? {
        sourceStore.sources.first { $0.bookSourceUrl == book.sourceUrl }
    }

    var body: some View {
        ZStack {
            backgroundColor.ignoresSafeArea()

            if chapters.isEmpty {
                MD3EmptyState(
                    systemImage: "book.closed",
                    title: "没有可读的章节",
                    message: "目录为空，先回详情页刷新目录。",
                    primaryTitle: "返回",
                    primaryAction: { dismiss() }
                )
            } else if let chapter = currentChapter, chapter.isVolume {
                volumePage(chapter)
            } else if isLoading, paragraphs.isEmpty {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("正在加载正文…")
                        .font(.subheadline)
                        .foregroundStyle(secondaryTextColor)
                }
            } else if let errorMessage, paragraphs.isEmpty {
                MD3ErrorView(message: errorMessage) {
                    reloadToken += 1
                }
            } else if pageMode {
                pagedContent
            } else {
                scrollContent
            }

            if showControls {
                controlsOverlay
                    .transition(.opacity)
            }
        }
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .statusBarHidden(!showControls)
        .sheet(isPresented: $showToc) {
            ReaderTocSheet(
                chapters: chapters,
                currentIndex: currentIndex,
                bookName: book.name
            ) { index in
                goToChapter(index)
            }
        }
        .sheet(isPresented: $showSettings) {
            settingsSheet
        }
        .task(id: "\(currentIndex)-\(reloadToken)") {
            await loadCurrentChapter()
        }
        .onAppear {
            if sessionStart == nil { sessionStart = Date() }
        }
        .onDisappear {
            saveProgress(fraction: scrollFraction)
            flushSession()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                if sessionStart == nil { sessionStart = Date() }
            } else {
                saveProgress(fraction: scrollFraction)
                flushSession()
            }
        }
    }

    // MARK: - 卷页

    private func volumePage(_ chapter: Chapter) -> some View {
        VStack(spacing: 20) {
            Image(systemName: "folder")
                .font(.system(size: 40))
                .foregroundStyle(MD3Color.primary)
            Text(chapter.title)
                .font(.title2.weight(.bold))
                .foregroundStyle(textColor)
                .multilineTextAlignment(.center)
            if currentIndex + 1 < chapters.count {
                Button("下一章") { goToChapter(currentIndex + 1) }
                    .buttonStyle(MD3ButtonStyle(kind: .filled))
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { toggleControls() }
    }

    // MARK: - 滚动阅读

    private var scrollContent: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: 1).id("readerTop")
                    chapterHeader
                    ForEach(paragraphs) { paragraph in
                        paragraphView(paragraph)
                    }
                    chapterFooterButtons
                }
                .padding(.horizontal, 22)
                .padding(.top, 64)
                .padding(.bottom, 96)
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(
                            key: ReaderScrollOffsetKey.self,
                            value: ReaderScrollMetrics(
                                offset: -geo.frame(in: .named("readerScroll")).minY,
                                contentHeight: geo.size.height
                            )
                        )
                    }
                )
            }
            .coordinateSpace(name: "readerScroll")
            .onPreferenceChange(ReaderScrollOffsetKey.self) { metrics in
                updateScrollFraction(metrics)
            }
            .onChange(of: currentIndex) { _ in
                proxy.scrollTo("readerTop", anchor: .top)
            }
            .onTapGesture { toggleControls() }
        }
    }

    private var chapterHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(currentChapter?.title ?? "")
                .font(.system(size: fontSize + 5, weight: .bold,
                              design: serifFont ? .serif : .default))
                .foregroundStyle(textColor)
            Text("\(book.name) · 第 \(currentIndex + 1) / \(chapters.count) 章")
                .font(.caption)
                .foregroundStyle(secondaryTextColor)
        }
        .padding(.bottom, 20)
    }

    private func paragraphView(_ paragraph: ReaderParagraphItem) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text("　　" + paragraph.text)
                .font(.system(size: fontSize, design: serifFont ? .serif : .default))
                .lineSpacing(lineSpacing)
                .foregroundStyle(textColor)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            if let count = paragraph.commentCount {
                commentBubble(count: count)
            }
        }
        .padding(.bottom, lineSpacing + 6)
    }

    /// 段评气泡：只有正文带段评标记时才出现，只显示标记里的真实条数。
    private func commentBubble(count: Int) -> some View {
        HStack(spacing: 2) {
            Image(systemName: "bubble.left")
                .font(.caption2)
            Text("\(count)")
                .font(.caption2.weight(.semibold))
        }
        .foregroundStyle(MD3Color.primary)
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(MD3Color.primaryContainer, in: Capsule())
        .padding(.top, 4)
        .accessibilityLabel("本段有 \(count) 条段评")
    }

    private var chapterFooterButtons: some View {
        HStack(spacing: 12) {
            Button("上一章") { goToChapter(currentIndex - 1) }
                .buttonStyle(MD3ButtonStyle(kind: .tonal))
                .disabled(currentIndex <= 0)
                .frame(maxWidth: .infinity)
            Button(currentIndex + 1 < chapters.count ? "下一章" : "已经是最后一章") {
                goToChapter(currentIndex + 1)
            }
            .buttonStyle(MD3ButtonStyle(kind: .filled))
            .disabled(currentIndex + 1 >= chapters.count)
            .frame(maxWidth: .infinity)
        }
        .padding(.top, 28)
    }

    // MARK: - 左右翻页

    private var pagedContent: some View {
        GeometryReader { geo in
            let pages = makePages(in: geo.size)
            TabView(selection: $pageIndex) {
                ForEach(Array(pages.enumerated()), id: \.offset) { index, page in
                    VStack(alignment: .leading, spacing: 0) {
                        if index == 0 {
                            chapterHeader
                        }
                        ForEach(page) { paragraph in
                            paragraphView(paragraph)
                        }
                        Spacer(minLength: 0)
                        HStack {
                            Text(currentChapter?.title ?? "")
                                .lineLimit(1)
                            Spacer()
                            Text("\(index + 1) / \(pages.count)")
                        }
                        .font(.caption)
                        .foregroundStyle(secondaryTextColor)
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, 64)
                    .padding(.bottom, 88)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .onTapGesture { toggleControls() }
            .onChange(of: pageIndex) { newValue in
                let fraction = pages.count > 1
                    ? Double(newValue) / Double(pages.count - 1)
                    : 1
                scrollFraction = fraction
                saveProgress(fraction: fraction)
            }
            .onChange(of: currentIndex) { _ in
                pageIndex = 0
            }
            .onChange(of: fontSize) { _ in
                // 字号变化会重新分页，页码回到本章开头避免越界。
                pageIndex = 0
            }
            .onChange(of: lineSpacing) { _ in
                pageIndex = 0
            }
        }
    }

    /// 按当前字号/行距粗估每页能放的段落。段落过长时按字数切开，
    /// 切开的后半段不再重复段评气泡。
    private func makePages(in size: CGSize) -> [[ReaderParagraphItem]] {
        let usableWidth = max(size.width - 44, 200)
        let usableHeight = max(size.height - 190, 300)
        let charsPerLine = max(Int(usableWidth / (fontSize * 1.02)), 8)
        let linesPerPage = max(Int(usableHeight / (fontSize + lineSpacing + 2)), 5)
        let charsPerPage = max(charsPerLine * linesPerPage, 200)

        var pages: [[ReaderParagraphItem]] = []
        var current: [ReaderParagraphItem] = []
        var currentChars = 0
        var nextId = 0

        func flush() {
            if !current.isEmpty {
                pages.append(current)
                current = []
                currentChars = 0
            }
        }

        for paragraph in paragraphs {
            var remaining = paragraph.text
            var isFirstPiece = true
            while !remaining.isEmpty {
                let room = charsPerPage - currentChars
                if room <= 0 {
                    flush()
                    continue
                }
                if remaining.count <= room {
                    current.append(ReaderParagraphItem(
                        id: nextId, text: remaining,
                        commentCount: isFirstPiece ? paragraph.commentCount : nil))
                    nextId += 1
                    currentChars += remaining.count + charsPerLine
                    remaining = ""
                } else {
                    let cut = remaining.index(remaining.startIndex, offsetBy: room)
                    let piece = String(remaining[..<cut])
                    current.append(ReaderParagraphItem(
                        id: nextId, text: piece,
                        commentCount: isFirstPiece ? paragraph.commentCount : nil))
                    nextId += 1
                    remaining = String(remaining[cut...])
                    isFirstPiece = false
                    flush()
                }
            }
        }
        flush()
        return pages.isEmpty ? [[]] : pages
    }

    // MARK: - 控制层

    private var controlsOverlay: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(book.name)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(currentChapter?.title ?? "")
                        .font(.caption)
                        .foregroundStyle(MD3Color.onSurfaceVariant)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Button {
                    pageMode.toggle()
                    pageIndex = 0
                } label: {
                    Image(systemName: pageMode ? "scroll" : "book.pages")
                }
                .accessibilityLabel(pageMode ? "切换到滚动阅读" : "切换到翻页阅读")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(MD3Color.surfaceContainer.opacity(0.96))

            Spacer()

            VStack(spacing: 10) {
                HStack {
                    Button("上一章") { goToChapter(currentIndex - 1) }
                        .disabled(currentIndex <= 0)
                    Spacer()
                    Text(chapters.isEmpty ? "" : "\(currentIndex + 1) / \(chapters.count)")
                        .font(.caption)
                        .foregroundStyle(MD3Color.onSurfaceVariant)
                    Spacer()
                    Button("下一章") { goToChapter(currentIndex + 1) }
                        .disabled(currentIndex + 1 >= chapters.count)
                }
                .font(.subheadline.weight(.medium))

                HStack(spacing: 0) {
                    controlButton(title: "目录", systemImage: "list.bullet") {
                        showToc = true
                    }
                    controlButton(title: pageMode ? "滚动" : "翻页",
                                  systemImage: pageMode ? "scroll" : "book.pages") {
                        pageMode.toggle()
                        pageIndex = 0
                    }
                    controlButton(title: "设置", systemImage: "textformat.size") {
                        showSettings = true
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 10)
            .background(MD3Color.surfaceContainer.opacity(0.96))
        }
    }

    private func controlButton(title: String, systemImage: String,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 19))
                Text(title)
                    .font(.caption2)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(MD3Color.onSurface)
    }

    private func toggleControls() {
        withAnimation(.easeInOut(duration: 0.2)) {
            showControls.toggle()
        }
    }

    // MARK: - 设置

    private var settingsSheet: some View {
        NavigationStack {
            Form {
                Section("字号") {
                    HStack {
                        Text("A").font(.footnote)
                        Slider(value: $fontSize, in: 14...28, step: 1)
                        Text("A").font(.title3)
                        Text("\(Int(fontSize))")
                            .font(.footnote.monospacedDigit())
                            .frame(width: 28, alignment: .trailing)
                    }
                    Toggle("衬线字体", isOn: $serifFont)
                }
                Section("行距") {
                    HStack {
                        Image(systemName: "line.3.horizontal.decrease")
                        Slider(value: $lineSpacing, in: 2...16, step: 1)
                        Image(systemName: "line.3.horizontal")
                        Text("\(Int(lineSpacing))")
                            .font(.footnote.monospacedDigit())
                            .frame(width: 28, alignment: .trailing)
                    }
                }
                Section("背景") {
                    HStack(spacing: 12) {
                        ForEach(ReaderTheme.allCases) { item in
                            Button {
                                themeRaw = item.rawValue
                            } label: {
                                VStack(spacing: 6) {
                                    Circle()
                                        .fill(item.background(systemDark: systemDark))
                                        .frame(width: 40, height: 40)
                                        .overlay {
                                            Circle().strokeBorder(
                                                theme == item
                                                    ? MD3Color.primary
                                                    : MD3Color.outlineVariant,
                                                lineWidth: theme == item ? 2.5 : 1)
                                        }
                                        .overlay {
                                            Text("字")
                                                .font(.footnote)
                                                .foregroundStyle(item.foreground(systemDark: systemDark))
                                        }
                                    Text(item.label)
                                        .font(.caption2)
                                        .foregroundStyle(MD3Color.onSurface)
                                }
                            }
                            .buttonStyle(.plain)
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section("翻页方式") {
                    Picker("翻页方式", selection: $pageMode) {
                        Text("上下滚动").tag(false)
                        Text("左右翻页").tag(true)
                    }
                    .pickerStyle(.segmented)
                }
            }
            .navigationTitle("阅读设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { showSettings = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - 加载正文

    private func goToChapter(_ index: Int) {
        guard chapters.indices.contains(index), index != currentIndex else { return }
        saveProgress(fraction: scrollFraction)
        scrollFraction = 0
        lastSavedFraction = -1
        pageIndex = 0
        currentIndex = index
    }

    @MainActor
    private func loadCurrentChapter() async {
        guard let chapter = currentChapter else { return }
        if chapter.isVolume {
            paragraphs = []
            errorMessage = nil
            saveProgress(fraction: 0)
            return
        }
        if let cached = contentCache[currentIndex] {
            paragraphs = Self.parseParagraphs(cached)
            errorMessage = nil
            saveProgress(fraction: 0)
            prefetchNextChapter()
            return
        }
        guard let source else {
            paragraphs = []
            errorMessage = "找不到这本书的书源（\(book.sourceName.isEmpty ? book.sourceUrl : book.sourceName)），可能已被删除。"
            return
        }

        isLoading = true
        errorMessage = nil
        paragraphs = []
        let loadingIndex = currentIndex
        do {
            let content = try await SourceEngine.shared.content(
                source: source, book: book, chapter: chapter)
            guard !Task.isCancelled, loadingIndex == currentIndex else { return }
            if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                errorMessage = "这一章正文为空，书源没有返回内容。"
            } else {
                contentCache[loadingIndex] = content
                paragraphs = Self.parseParagraphs(content)
                saveProgress(fraction: 0)
                prefetchNextChapter()
            }
        } catch {
            guard !Task.isCancelled, loadingIndex == currentIndex else { return }
            errorMessage = "正文加载失败：\(error.localizedDescription)"
        }
        isLoading = false
    }

    /// 预加载下一章，翻章时不用等；失败不打扰当前阅读。
    private func prefetchNextChapter() {
        let next = currentIndex + 1
        guard chapters.indices.contains(next),
              !chapters[next].isVolume,
              contentCache[next] == nil,
              let source else { return }
        let chapter = chapters[next]
        Task { @MainActor in
            if let content = try? await SourceEngine.shared.content(
                source: source, book: book, chapter: chapter),
               !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                contentCache[next] = content
            }
        }
    }

    // MARK: - 进度与时长

    private func updateScrollFraction(_ metrics: ReaderScrollMetrics) {
        let viewport = UIScreen.main.bounds.height
        let scrollable = metrics.contentHeight - viewport
        guard scrollable > 0 else {
            scrollFraction = 1
            return
        }
        let fraction = min(max(metrics.offset / scrollable, 0), 1)
        scrollFraction = fraction
        if abs(fraction - lastSavedFraction) >= 0.05 {
            saveProgress(fraction: fraction)
        }
    }

    /// 进度只对书架里的书保存；不在书架也能读，只是不记进度。
    private func saveProgress(fraction: Double) {
        guard !chapters.isEmpty, libraryStore.contains(bookId: book.id) else { return }
        lastSavedFraction = fraction
        let overall = (Double(currentIndex) + min(max(fraction, 0), 1)) / Double(chapters.count)
        libraryStore.updateProgress(bookId: book.id,
                                    chapterIndex: currentIndex,
                                    progress: overall)
    }

    private func flushSession() {
        guard let start = sessionStart else { return }
        sessionStart = nil
        let seconds = Date().timeIntervalSince(start)
        if seconds >= 3 {
            statsStore.addSession(bookName: book.name, seconds: seconds)
        }
    }

    // MARK: - 正文解析

    /// 正文 → 段落。段评标记（如 【段评：12】、{{review:12}}、
    /// <review count="12">）会被摘出来变成气泡条数并从正文移除；
    /// 没有标记的段落 commentCount 为 nil，不显示气泡。
    static func parseParagraphs(_ content: String) -> [ReaderParagraphItem] {
        var text = content.replacingOccurrences(of: "\r\n", with: "\n")
        // 先把 HTML 形式的段评标记换成统一文本标记，避免被标签清理吃掉。
        text = text.replacingOccurrences(
            of: "(?i)<review[^>]*count\\s*=\\s*\"?(\\d+)\"?[^>]*>(</review>)?",
            with: "【段评：$1】",
            options: .regularExpression)
        text = MD3Format.plainText(fromHTML: text)

        var result: [ReaderParagraphItem] = []
        for rawLine in text.components(separatedBy: "\n") {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            let (cleaned, count) = extractCommentMarker(line)
            line = cleaned.trimmingCharacters(in: .whitespaces)
            if line.isEmpty, count == nil { continue }
            result.append(ReaderParagraphItem(
                id: result.count,
                text: line,
                commentCount: count))
        }
        return result
    }

    private static func extractCommentMarker(_ line: String) -> (String, Int?) {
        let patterns = [
            "【段评[:：]?\\s*(\\d+)】",
            "\\[段评[:：]?\\s*(\\d+)\\]",
            "（段评[:：]?\\s*(\\d+)）",
            "《段评[:：]?\\s*(\\d+)》",
            "\\{\\{\\s*review[:：]?\\s*(\\d+)\\s*\\}\\}",
            "💬\\s*(\\d+)\\s*$"
        ]
        var cleaned = line
        var count: Int? = nil
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(cleaned.startIndex..., in: cleaned)
            if count == nil,
               let match = regex.firstMatch(in: cleaned, range: range),
               match.numberOfRanges > 1,
               let numberRange = Range(match.range(at: 1), in: cleaned) {
                count = Int(cleaned[numberRange])
            }
            cleaned = regex.stringByReplacingMatches(
                in: cleaned, range: range, withTemplate: "")
        }
        return (cleaned, count)
    }
}

// MARK: - 滚动进度测量

struct ReaderScrollMetrics: Equatable {
    var offset: CGFloat = 0
    var contentHeight: CGFloat = 0
}

struct ReaderScrollOffsetKey: PreferenceKey {
    static let defaultValue = ReaderScrollMetrics()
    static func reduce(value: inout ReaderScrollMetrics, nextValue: () -> ReaderScrollMetrics) {
        value = nextValue()
    }
}

// MARK: - 目录抽屉

struct ReaderTocSheet: View {
    let chapters: [Chapter]
    let currentIndex: Int
    let bookName: String
    var onSelect: (Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var reversed = false
    @State private var filterText = ""

    private var displayed: [(index: Int, chapter: Chapter)] {
        var items = chapters.enumerated().map { (index: $0.offset, chapter: $0.element) }
        if reversed { items.reverse() }
        let keyword = filterText.trimmingCharacters(in: .whitespaces)
        if !keyword.isEmpty {
            items = items.filter { $0.chapter.title.contains(keyword) }
        }
        return items
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(displayed, id: \.chapter.id) { item in
                    Button {
                        onSelect(item.index)
                        dismiss()
                    } label: {
                        HStack(spacing: 8) {
                            if item.chapter.isVolume {
                                Image(systemName: "folder")
                                    .font(.footnote)
                                    .foregroundStyle(MD3Color.primary)
                            }
                            Text(item.chapter.title)
                                .font(item.chapter.isVolume
                                      ? .subheadline.weight(.semibold)
                                      : .subheadline)
                                .foregroundStyle(item.index == currentIndex
                                                 ? MD3Color.primary
                                                 : MD3Color.onSurface)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            if item.index == currentIndex {
                                Image(systemName: "checkmark")
                                    .font(.footnote.weight(.bold))
                                    .foregroundStyle(MD3Color.primary)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .listStyle(.plain)
            .searchable(text: $filterText, prompt: "筛选章节")
            .navigationTitle(bookName.isEmpty ? "目录" : bookName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(reversed ? "正序" : "倒序") {
                        reversed.toggle()
                    }
                }
            }
        }
        .presentationDetents([.large])
    }
}
