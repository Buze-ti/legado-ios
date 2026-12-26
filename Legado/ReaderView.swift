import SwiftUI
import AVFoundation
import UIKit

enum ReaderTheme: String, CaseIterable {
    case white = "纯白"
    case night = "夜间黑"
    case black = "省电纯黑"
    case green = "护眼绿"
    case paper = "纸黄"
    case parchment = "羊皮纸"
    case gray = "青灰"

    /// 设置面板色圆一排（仿起点：白/夜间黑/省电纯黑/护眼绿/纸黄/羊皮纸）。
    static let pickerThemes: [ReaderTheme] = [.white, .night, .black, .green, .paper, .parchment]

    var displayName: String { self == .white ? "白" : rawValue }

    /// 色圆上的小标签（夜间/省电/护眼），其余主题无标签。
    var tagText: String? {
        switch self {
        case .night: return "夜间"
        case .black: return "省电"
        case .green: return "护眼"
        default: return nil
        }
    }

    var isDark: Bool { self == .night || self == .black }

    var background: Color {
        switch self {
        case .paper: return Color(red: 0.96, green: 0.93, blue: 0.85)
        case .white: return .white
        case .green: return Color(red: 0.85, green: 0.92, blue: 0.85)
        case .parchment: return Color(red: 0.92, green: 0.85, blue: 0.72)
        case .gray: return Color(red: 0.88, green: 0.90, blue: 0.91)
        case .night: return Color(red: 0.12, green: 0.12, blue: 0.14)
        case .black: return .black
        }
    }

    var foreground: Color {
        isDark ? Color(white: 0.85) : Color(red: 0.15, green: 0.13, blue: 0.11)
    }
}

enum ReaderFont: String, CaseIterable {
    case system = "系统"
    case songti = "宋体"
    case kaiti = "楷体"
    case heiti = "黑体"

    func font(size: Double) -> Font {
        switch self {
        case .system: return .system(size: size)
        case .songti: return .custom("Songti SC", size: size)
        case .kaiti: return .custom("Kaiti SC", size: size)
        case .heiti: return .custom("PingFang SC", size: size)
        }
    }

    func uiFont(size: Double) -> UIFont {
        switch self {
        case .system: return .systemFont(ofSize: size)
        case .songti: return UIFont(name: "Songti SC", size: size) ?? .systemFont(ofSize: size)
        case .kaiti: return UIFont(name: "Kaiti SC", size: size) ?? .systemFont(ofSize: size)
        case .heiti: return UIFont(name: "PingFang SC", size: size) ?? .systemFont(ofSize: size)
        }
    }
}

/// 系统 TTS 听书（简单版：整章朗读，可暂停/继续/停止，语速可调）
final class SpeechManager: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published var isSpeaking = false
    @Published var isPaused = false
    private let synthesizer = AVSpeechSynthesizer()

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(text: String, rate: Float) {
        stop()
        let cleaned = text
            .replacingOccurrences(of: "💬", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        // 分段入队，避免超长 utterance
        let chunks = cleaned.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        for chunk in chunks {
            let utterance = AVSpeechUtterance(string: chunk)
            utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
            utterance.rate = rate
            synthesizer.speak(utterance)
        }
        isSpeaking = true
        isPaused = false
    }

    func pause() {
        if synthesizer.pauseSpeaking(at: .word) { isPaused = true }
    }

    func resume() {
        if synthesizer.continueSpeaking() { isPaused = false }
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        isSpeaking = false
        isPaused = false
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        if !synthesizer.isSpeaking {
            DispatchQueue.main.async {
                self.isSpeaking = false
                self.isPaused = false
            }
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            self.isSpeaking = false
            self.isPaused = false
        }
    }
}

/// 连续阅读中已加载的一章。段落预先拆好，渲染时不再反复切字符串。
struct LoadedChapter {
    var index: Int
    var text: String
    var comments: [ParagraphComment]
    var authorSay: String
    var paragraphs: [String]
    /// 每段起始字符数（本章内累计），估算本章页数用，只跟本章有关、稳定不变。
    var paragraphCharOffsets: [Int]
    var totalChars: Int
    var commentsByParagraph: [Int: [ParagraphComment]]

    init(index: Int, text: String, comments: [ParagraphComment], authorSay: String) {
        self.index = index
        self.text = text
        self.comments = comments
        self.authorSay = authorSay
        let paras = SourceEngine.splitParagraphs(text)
        self.paragraphs = paras
        var offsets: [Int] = []
        var acc = 0
        for para in paras {
            offsets.append(acc)
            acc += para.count
        }
        self.paragraphCharOffsets = offsets
        self.totalChars = acc
        self.commentsByParagraph = Dictionary(grouping: comments, by: { $0.paragraphIndex })
    }
}

/// 段落标识（章节下标 + 段落下标）。
struct ParagraphKey: Hashable, Comparable {
    var chapter: Int
    var paragraph: Int
    static func < (lhs: ParagraphKey, rhs: ParagraphKey) -> Bool {
        lhs.chapter != rhs.chapter
            ? lhs.chapter < rhs.chapter
            : lhs.paragraph < rhs.paragraph
    }
}

/// 滚动位置追踪（引用类型，增删可见段落不触发 SwiftUI 重渲染；
/// 只有章节/页码真正变化时才回写 @State）。
final class VisibleTracker {
    var visible: Set<ParagraphKey> = []
    var hasScrolledDown = false
    var appending = false
    var prepending = false
    var lastPrependAt = Date.distantPast
    /// 最近一次认定的顶部段落，设置变更后据此恢复位置。
    var topKey: ParagraphKey?
}

/// 自动阅读滚动用的底层 UIScrollView 弱引用（SwiftUI ScrollView 的 backing view）。
final class WeakScrollViewRef {
    weak var scrollView: UIScrollView?
}

/// 在窗口层级里定位阅读页 ScrollView 的 backing UIScrollView，
/// 供自动阅读小步推进 contentOffset。只定位一次（失效才重找），
/// 排除 UITextView（翻页模式）和小尺寸的内嵌滚动视图。
struct ScrollViewFinder: UIViewRepresentable {
    let ref: WeakScrollViewRef

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        DispatchQueue.main.async { locate(from: view) }
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        if ref.scrollView == nil || ref.scrollView?.window == nil {
            DispatchQueue.main.async { locate(from: view) }
        }
    }

    private func locate(from view: UIView) {
        guard ref.scrollView == nil || ref.scrollView?.window == nil,
              let window = view.window else { return }
        var candidates: [UIScrollView] = []
        collect(window, into: &candidates)
        ref.scrollView = candidates
            .filter { !($0 is UITextView) && $0.bounds.height > 200 }
            .max { $0.bounds.width * $0.bounds.height
                < $1.bounds.width * $1.bounds.height }
    }

    private func collect(_ view: UIView, into result: inout [UIScrollView]) {
        if let scrollView = view as? UIScrollView {
            result.append(scrollView)
        }
        for subview in view.subviews {
            collect(subview, into: &result)
        }
    }
}

/// 翻页模式单页富文本缓存。
final class ReaderRenderCache {
    var pageCache: [String: NSAttributedString] = [:]
}

struct ReaderView: View {
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var sourceStore: SourceStore
    @EnvironmentObject var stats: ReadingStatsStore
    @Environment(\.scenePhase) var scenePhase
    @Environment(\.dismiss) var dismiss

    let book: Book
    @State var chapterIndex: Int
    @State private var content = ""
    @State private var isLoading = false
    @State private var errorMessage = ""
    @State private var showControls = false
    @State private var showToc = false
    @State private var showSettings = false
    @State private var showListen = false
    @State private var showReview = false
    @State private var reviewAlert = ""
    @State private var paragraphComments: [ParagraphComment] = []
    @State private var authorSay = ""
    @State private var commentUrl: String?
    @State private var showReviewList = false
    @State private var scrollPage = 1
    @State private var scrollTotalPages = 1
    @State private var sliderValue: Double = 0
    @State private var pageIndex = 0
    // 连续阅读：已拼进滚动正文的章节窗口 + 预加载缓存
    @State private var loadedChapters: [LoadedChapter] = []
    @State private var chapterCache: [Int: LoadedChapter] = [:]
    @State private var inFlightChapters: Set<Int> = []
    @State private var countedChapters: Set<Int> = []
    @State private var nextChapterError = ""
    @State private var scrollTargetID = ""
    @State private var scrollTargetToken = 0
    /// 最近一次点段评气泡的时刻：ScrollView 层点按手势据此忽略气泡点击，
    /// 避免点气泡同时呼出/收起控制栏。
    @State private var lastBubbleTapAt = Date.distantPast
    @State private var viewportSize: CGSize = .zero
    @State private var tracker = VisibleTracker()
    @State private var renderCache = ReaderRenderCache()
    @State private var now = Date()
    @StateObject private var speech = SpeechManager()
    // 自动阅读：开启后滚动模式匀速滚动、翻页/覆盖模式定时翻页；点按正文暂停/继续
    @State private var autoReading = false
    @State private var autoPaused = false
    @State private var coverDirection = 1
    @State private var prevPageMode = "scroll"
    @State private var scrollViewRef = WeakScrollViewRef()

    // 阅读设置（持久化）
    @AppStorage("readerFontSize") private var fontSize: Double = 18
    @AppStorage("readerTheme") private var themeName: String = ReaderTheme.paper.rawValue
    @AppStorage("appAppearance") private var appAppearance: String = "system"
    @AppStorage("readerLastDayTheme") private var lastDayTheme: String = ReaderTheme.paper.rawValue
    @AppStorage("readerLineSpacing") private var lineSpacingRatio: Double = 0.55
    @AppStorage("readerParagraphSpacing") private var paragraphSpacing: Double = 20
    @AppStorage("readerShowBubbles") private var showBubbles: Bool = true
    @AppStorage("readerShowChapterEndReview") private var showChapterEndReview: Bool = true
    @AppStorage("readerScript") private var scriptName: String = "简体" // 简体 / 繁体
    @AppStorage("readerOneHand") private var oneHand: Bool = false
    @AppStorage("readerMargin") private var margin: Double = 20
    @AppStorage("readerFont") private var fontName: String = ReaderFont.system.rawValue
    @AppStorage("readerPageMode") private var pageMode: String = "scroll" // scroll / paged / cover
    @AppStorage("readerIndent") private var indent: Bool = true
    @AppStorage("readerJustified") private var justified: Bool = true
    @AppStorage("readerBrightness") private var brightness: Double = -1
    @AppStorage("readerSpeechRate") private var speechRate: Double = Double(AVSpeechUtteranceDefaultSpeechRate)
    @AppStorage("readerBrightnessFollowSystem") private var brightnessFollowSystem: Bool = true
    @AppStorage("readerEyeCare") private var eyeCare: Bool = false
    @AppStorage("readerAutoScrollSpeed") private var autoScrollSpeed: Double = 40
    @AppStorage("readerHighlightBubbles") private var highlightBubbles: Bool = true
    // 段落配音默认关闭；换新 key，老版本存的 true 不再生效（曾每段一行喇叭污染正文）
    @AppStorage("readerShowParaAudioV2") private var showParaAudio: Bool = false
    @AppStorage("readerShowParaReview") private var showParaReview: Bool = true
    @AppStorage("readerFollowRotation") private var followRotation: Bool = false
    @AppStorage("readerKeepAwake") private var keepAwake: Bool = false
    @AppStorage("readerAutoAddShelf") private var autoAddShelf: Bool = true
    @AppStorage("readerAutoAddMinutes") private var autoAddMinutes: Int = 30
    @AppStorage("readerSkipDetail") private var skipDetail: Bool = false

    init(book: Book, chapterIndex: Int) {
        self.book = book
        _chapterIndex = State(initialValue: chapterIndex)
    }

    @State private var sessionStart: Date?
    private let timer = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

    private var theme: ReaderTheme {
        // 兼容旧版主题名（护眼/夜间）
        if themeName == "护眼" { return .green }
        if themeName == "夜间" { return .night }
        return ReaderTheme(rawValue: themeName) ?? .paper
    }
    private var readerFont: ReaderFont { ReaderFont(rawValue: fontName) ?? .system }
    private var chapter: Chapter? {
        book.chapters.indices.contains(chapterIndex) ? book.chapters[chapterIndex] : nil
    }
    private var progressPercent: Double {
        book.chapters.isEmpty ? 0 : Double(chapterIndex + 1) / Double(book.chapters.count) * 100
    }
    private var paragraphs: [String] {
        SourceEngine.splitParagraphs(content)
    }
    private var pages: [[String]] {
        let charsPerPage = max(300, Int(15000 / max(fontSize, 10)))
        var result: [[String]] = []
        var current: [String] = []
        var count = 0
        for paragraph in paragraphs {
            if count + paragraph.count > charsPerPage, !current.isEmpty {
                result.append(current)
                current = []
                count = 0
            }
            current.append(paragraph)
            count += paragraph.count
        }
        if !current.isEmpty { result.append(current) }
        return result.isEmpty ? [[]] : result
    }
    private var batteryText: String {
        let level = UIDevice.current.batteryLevel
        return level < 0 ? "" : "\(Int(level * 100))%"
    }
    private var timeText: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: now)
    }
    private var currentSource: LegadoSource? {
        sourceStore.sources.first { $0.bookSourceUrl == book.sourceUrl }
    }
    private var settingsKey: String {
        "\(fontSize)|\(themeName)|\(lineSpacingRatio)|\(paragraphSpacing)|\(margin)|\(fontName)|\(indent)|\(justified)|\(scriptName)|\(showBubbles)|\(showParaReview)|\(highlightBubbles)|\(showParaAudio)"
    }
    /// 简繁转换（系统 CFStringTransform，繁体时把简体正文转繁体显示）。
    private func convertScript(_ text: String) -> String {
        guard scriptName == "繁体", !text.isEmpty else { return text }
        let mutable = NSMutableString(string: text)
        CFStringTransform(mutable, nil, "Hans-Hant" as CFString, false)
        return mutable as String
    }
    private var bubblesVisible: Bool { showBubbles && showParaReview }

    private func formatCount(_ count: Int) -> String {
        if count >= 10000 {
            let value = Double(count) / 10000
            return (value == floor(value) ? String(format: "%.0f", value)
                    : String(format: "%.1f", value)) + "万"
        }
        return "\(count)"
    }

    private var hasReview: Bool {
        guard let source = currentSource else { return false }
        return sourceStore.engine(for: source).hasReviewRule
    }

    var body: some View {
        ZStack {
            theme.background.ignoresSafeArea()

            VStack(spacing: 0) {
                if !showControls { headerBar }
                contentArea
                if !showControls { footerBar }
            }

            if showControls {
                VStack(spacing: 0) {
                    topBar
                    Spacer()
                    bottomPanel
                }
                .transition(.opacity)
            } else if autoReading {
                VStack {
                    Spacer()
                    HStack(spacing: 6) {
                        Image(systemName: autoPaused ? "pause.fill" : "play.fill")
                            .font(.caption2)
                        Text(autoPaused ? "自动阅读已暂停 · 点按正文继续"
                                        : "自动阅读中 · 点按正文暂停")
                            .font(.caption)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(.ultraThinMaterial))
                    .padding(.bottom, 34)
                }
                .allowsHitTesting(false)
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .toolbar(.hidden, for: .navigationBar)
        // 隐藏导航栏会连带禁用系统左边缘右划返回，这里恢复它
        .background(EnableSwipeBack())
        .sheet(isPresented: $showToc) { tocSheet }
        .sheet(isPresented: $showSettings) { settingsSheet }
        .sheet(isPresented: $showListen) { listenSheet }
        .sheet(isPresented: $showReview) {
            if let chapter = chapter {
                SourceBrowserView(urlString: chapter.url, title: "本章说")
            }
        }
        .sheet(isPresented: $showReviewList) {
            if let chapter = chapter, let source = currentSource {
                ReviewListView(
                    book: book,
                    chapter: chapter,
                    engine: sourceStore.engine(for: source),
                    onOpenWeb: {
                        showReviewList = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            showReview = true
                        }
                    }
                )
            }
        }
        .sheet(isPresented: Binding(
            get: { commentUrl != nil },
            set: { if !$0 { commentUrl = nil } }
        )) {
            if let url = commentUrl {
                SourceBrowserView(urlString: url, title: "段评")
            }
        }
        .alert("本章说", isPresented: Binding(
            get: { !reviewAlert.isEmpty },
            set: { if !$0 { reviewAlert = "" } }
        )) {
            Button("好", role: .cancel) { reviewAlert = "" }
        } message: {
            Text(reviewAlert)
        }
        .task { await loadContent() }
        .task(id: "\(autoReading)|\(autoPaused)|\(pageMode)") { await autoReadLoop() }
        .onAppear {
            sessionStart = Date()
            sliderValue = Double(chapterIndex)
            prevPageMode = pageMode
            eyeCare = theme == .green
            UIDevice.current.isBatteryMonitoringEnabled = true
            applyBrightness()
            UIApplication.shared.isIdleTimerDisabled = keepAwake
            if followRotation { requestRotation(landscape: true) }
        }
        .onDisappear {
            flushReadingTime()
            speech.stop()
            autoReading = false
            autoPaused = false
            UIApplication.shared.isIdleTimerDisabled = false
            if followRotation { requestRotation(landscape: false) }
        }
        .onChange(of: keepAwake) { on in
            UIApplication.shared.isIdleTimerDisabled = on
        }
        .onChange(of: followRotation) { on in
            requestRotation(landscape: on)
        }
        .onReceive(timer) { date in
            now = date
            flushReadingTime(restart: true)
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active { flushReadingTime() }
            else { sessionStart = Date() }
        }
        .onChange(of: chapterIndex) { newValue in
            sliderValue = Double(newValue)
        }
        .onChange(of: pageMode) { mode in
            if mode == "scroll" {
                // 切回滚动模式时定位到当前章标题
                scrollTargetID = "t-\(chapterIndex)"
                scrollTargetToken += 1
            } else if prevPageMode == "scroll" {
                // 滚动 -> 翻页/覆盖：按滚动估算页码接续，不从头翻
                pageIndex = min(max(scrollPage - 1, 0), max(pages.count - 1, 0))
            }
            prevPageMode = mode
        }
        .onChange(of: showSettings) { showing in
            // 改完字号等设置后锚回原来读到的段落，避免位置漂移
            if !showing, pageMode == "scroll", let top = tracker.topKey {
                scrollTargetID = "p-\(top.chapter)-\(top.paragraph)"
                scrollTargetToken += 1
            }
        }
    }

    // MARK: 页眉页脚（常驻小字）

    private var headerBar: some View {
        HStack {
            Text("\(chapter?.title ?? "") · \(String(format: "%.1f%%", progressPercent))")
                .lineLimit(1)
            Spacer()
            Text(timeText)
            if !batteryText.isEmpty {
                Image(systemName: "battery.75")
                Text(batteryText)
            }
        }
        .font(.caption2)
        .foregroundColor(theme.foreground.opacity(0.55))
        .padding(.horizontal, margin)
        .padding(.top, 6)
        .padding(.bottom, 2)
    }

    private var footerBar: some View {
        HStack {
            if pageMode != "scroll" {
                Text("本章 \(pageIndex + 1)/\(pages.count) 页")
            } else {
                Text("本章 \(scrollPage)/\(scrollTotalPages) 页")
            }
            Spacer()
            Text(String(format: "%.1f%%", progressPercent))
        }
        .font(.caption2)
        .foregroundColor(theme.foreground.opacity(0.55))
        .padding(.horizontal, margin)
        .padding(.top, 2)
        .padding(.bottom, 6)
    }

    // MARK: 正文区

    @ViewBuilder
    private var contentArea: some View {
        if isLoading {
            VStack(spacing: 12) {
                ProgressView()
                Text("加载正文中…")
                    .foregroundColor(theme.foreground.opacity(0.7))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation { showControls.toggle() } }
        } else if !errorMessage.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(chapter?.title ?? "")
                    .font(.title3.bold())
                    .foregroundColor(theme.foreground)
                Text(errorMessage)
                    .foregroundColor(.red)
                Button("重试") { Task { await loadContent() } }
                    .buttonStyle(.bordered)
                Spacer()
            }
            .padding(margin)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation { showControls.toggle() } }
        } else if pageMode == "paged" {
            // 点击分区在文本层处理：左/右翻页，中央呼出上下栏，气泡可点
            TabView(selection: $pageIndex) {
                ForEach(Array(pages.enumerated()), id: \.offset) { pair in
                    pageView(pageIndex: pair.offset)
                        .tag(pair.offset)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
        } else if pageMode == "cover" {
            // 覆盖翻页：新页从翻页方向滑入盖住旧页（点按分区同左右翻页）
            ZStack {
                pageView(pageIndex: pageIndex)
                    .id("\(chapterIndex)-\(pageIndex)")
                    .transition(.asymmetric(
                        insertion: .move(edge: coverDirection >= 0 ? .trailing : .leading),
                        removal: .move(edge: coverDirection >= 0 ? .leading : .trailing)))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .simultaneousGesture(
                DragGesture(minimumDistance: 24)
                    .onEnded { value in
                        if value.translation.width < -50 {
                            turnPage(1)
                        } else if value.translation.width > 50 {
                            turnPage(-1)
                        }
                    }
            )
        } else {
            scrollReader
        }
    }


    // MARK: 滚动阅读（段落级懒渲染）
    //
    // 旧方案把多章拼成一份 attributed string 塞进单个 UITextView 并开
    // allowsNonContiguousLayout：两端对齐的大文本非连续布局会绘制错位
    // （文字重影/叠字），布局与锚点重算阻塞滚动（卡住、没惯性），
    // 总页数按整份文本高度算、追加章节就变。
    // 新方案：ScrollView + LazyVStack，每段一个独立 UILabel 视图，
    // 只渲染视口附近的段落，每段自带不透明背景单独绘制，不存在
    // 跨段布局错位；滚动是系统原生 ScrollView，惯性与回收都由系统管；
    // 本章页数只按当前章字数估算，追加/前插章节不影响。

    private var scrollReader: some View {
        // 正文宽度由 GeometryReader 实测容器宽减页边距后显式下传，
        // 不依赖 LazyVStack 给段落的 proposal（proposal 可能为空或未扣
        // padding，段落 UILabel 会按整屏宽换行、右边字被切掉）。
        GeometryReader { geo in
            let textWidth = max(geo.size.width - margin * 2, 50)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: paragraphSpacing) {
                        ForEach(loadedChapters, id: \.index) { loaded in
                            chapterSection(loaded, textWidth: textWidth)
                        }
                        continuousFooterView(textWidth: textWidth)
                    }
                    // 不给 LazyVStack 定宽再叠 padding：子视图各自 frame(textWidth)，
                    // 任何子视图 maxWidth/Spacer 撑宽都会把内容顶出右边缘切字。
                    .padding(.horizontal, margin)
                    .padding(.top, 12)
                    .padding(.bottom, 40)
                }
                // 点按手势挂在 ScrollView 层：段落 UILabel 不接收触摸
                // （isUserInteractionEnabled=false），挂在段落上的
                // onTapGesture 不会触发。simultaneousGesture 与滚动
                // 手势共存，拖动滚动不会误触发点按。
                .background(ScrollViewFinder(ref: scrollViewRef))
                .simultaneousGesture(
                    TapGesture().onEnded {
                        // 点段评气泡/喇叭时不切换控制栏（按钮会先记时刻）
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                            if Date().timeIntervalSince(lastBubbleTapAt) > 0.3 {
                                handleBodyTap()
                            }
                        }
                    }
                )
                .onAppear { viewportSize = geo.size }
                .onChange(of: geo.size) { viewportSize = $0 }
                .onChange(of: scrollTargetToken) { _ in
                    guard !scrollTargetID.isEmpty else { return }
                    let target = scrollTargetID
                    DispatchQueue.main.async {
                        proxy.scrollTo(target, anchor: .top)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func chapterSection(_ loaded: LoadedChapter, textWidth: CGFloat) -> some View {
        if loaded.index != loadedChapters.first?.index {
            Text("· · ·")
                .font(.system(size: 14))
                .foregroundColor(theme.foreground.opacity(0.4))
                .frame(width: textWidth)
                .padding(.vertical, 10)
        }
        HStack(alignment: .top, spacing: 10) {
            Text(convertScript(book.chapters.indices.contains(loaded.index)
                ? book.chapters[loaded.index].title : ""))
                .font(readerFont.font(size: fontSize + 7).weight(.bold))
                .foregroundColor(theme.foreground)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            let totalComments = loaded.comments.reduce(0) { $0 + ($1.count ?? 1) }
            if showParaReview, totalComments > 0 {
                Button {
                    lastBubbleTapAt = Date()
                    openReview()
                } label: {
                    bubbleCapsule(count: totalComments, fontSize: 12)
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
        }
        .frame(width: textWidth, alignment: .leading)
        .id("t-\(loaded.index)")
        .onAppear { handleTitleAppear(loaded.index) }

        ForEach(Array(loaded.paragraphs.enumerated()), id: \.offset) { pair in
            paragraphView(
                loaded: loaded, paragraphIndex: pair.offset,
                text: pair.element, textWidth: textWidth)
                .id("p-\(loaded.index)-\(pair.offset)")
        }

        if !loaded.authorSay.isEmpty {
            authorSayCard(loaded.authorSay, textWidth: textWidth)
        }

        if showChapterEndReview, loaded.index == chapterIndex {
            Button {
                openReview()
            } label: {
                HStack {
                    Text("本章说").font(.subheadline.weight(.medium))
                    Spacer()
                    Text("看评论").font(.caption).foregroundColor(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.caption).foregroundColor(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(width: textWidth, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(theme.foreground.opacity(theme.isDark ? 0.12 : 0.06))
                )
            }
            .buttonStyle(.plain)
            .foregroundColor(theme.foreground)
        }
    }

    @ViewBuilder
    private func paragraphView(
        loaded: LoadedChapter, paragraphIndex: Int, text: String, textWidth: CGFloat
    ) -> some View {
        let trailing = trailingItems(loaded: loaded, paragraphIndex: paragraphIndex)
        ParagraphLabelView(
            text: convertScript(text),
            font: readerFont.uiFont(size: fontSize),
            textColor: UIColor(theme.foreground),
            backgroundColor: UIColor(theme.background),
            lineSpacing: fontSize * lineSpacingRatio,
            justified: justified,
            indent: indent,
            width: textWidth,
            trailing: trailing,
            onTrailingTap: { id in
                lastBubbleTapAt = Date()
                if id == "speak" {
                    speakParagraph(text)
                } else if id.hasPrefix("comment-"),
                          let commentID = Int(id.dropFirst("comment-".count)) {
                    openParagraphComment(id: commentID)
                }
            }
        )
        .frame(width: textWidth, alignment: .leading)
        .onAppear {
            tracker.visible.insert(
                ParagraphKey(chapter: loaded.index, paragraph: paragraphIndex))
            reportVisibleTop()
            // 滚到已加载最后一章的尾部附近，提前接下一章
            if loaded.index == loadedChapters.last?.index,
               paragraphIndex >= loaded.paragraphs.count - 12 {
                Task { await appendNextChapter() }
            }
        }
        .onDisappear {
            tracker.visible.remove(
                ParagraphKey(chapter: loaded.index, paragraph: paragraphIndex))
            reportVisibleTop()
        }
    }


    /// 段尾内联件清单：喇叭（配音开时）+ 段评气泡，跟在段尾同一行。
    private func trailingItems(
        loaded: LoadedChapter, paragraphIndex: Int
    ) -> [ParagraphTrailing] {
        var items: [ParagraphTrailing] = []
        if showParaAudio {
            items.append(ParagraphTrailing(
                id: "speak",
                symbol: speech.isSpeaking ? "speaker.slash" : "speaker.wave.2",
                text: "",
                color: theme.foreground.opacity(0.55),
                background: nil,
                bold: false))
        }
        let bubbles = bubblesVisible
            ? (loaded.commentsByParagraph[paragraphIndex] ?? []) : []
        for bubble in bubbles {
            let highlighted = highlightBubbles && (bubble.count ?? 0) >= 20
            items.append(ParagraphTrailing(
                id: "comment-\(loaded.index * 100000 + bubble.id)",
                symbol: "bubble.left",
                text: bubble.count.map { formatCount($0) } ?? "",
                color: highlighted ? Theme.accent : theme.foreground.opacity(0.65),
                background: highlighted
                    ? Theme.accent.opacity(0.10)
                    : theme.foreground.opacity(0.07),
                bold: highlighted))
        }
        return items
    }

    private func authorSayCard(_ say: String, textWidth: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("—— 作者的话 ——")
                .font(.system(size: max(fontSize - 3, 12), weight: .semibold))
                .foregroundColor(theme.foreground.opacity(0.65))
                .frame(maxWidth: .infinity)
            ForEach(
                Array(say.components(separatedBy: "\n")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }.enumerated()),
                id: \.offset
            ) { pair in
                ParagraphLabelView(
                    text: convertScript(pair.element),
                    font: readerFont.uiFont(size: max(fontSize - 1.5, 12)),
                    textColor: UIColor(theme.foreground).withAlphaComponent(0.88),
                    backgroundColor: UIColor(theme.background),
                    lineSpacing: fontSize * lineSpacingRatio,
                    justified: justified,
                    // 卡片内边距左右各 12，段落宽度相应扣掉
                    width: max(textWidth - 24, 50)
                )
                .frame(width: max(textWidth - 24, 50), alignment: .leading)
            }
        }
        .padding(12)
        .frame(width: textWidth, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(theme.foreground.opacity(theme.isDark ? 0.12 : 0.06))
        )
    }

    private func continuousFooterView(textWidth: CGFloat) -> some View {
        let lastIndex = loadedChapters.last?.index ?? chapterIndex
        let text: String
        if lastIndex >= book.chapters.count - 1 {
            text = "— 已经是最后一章 —"
        } else if !nextChapterError.isEmpty {
            text = "下一章加载失败，点下一章按钮重试"
        } else {
            text = "— 继续下滑读下一章 —"
        }
        return Text(text)
            .font(.system(size: 13))
            .foregroundColor(theme.foreground.opacity(0.5))
            .frame(width: textWidth)
            .padding(.vertical, 24)
            .onAppear { Task { await appendNextChapter() } }
    }

    /// 仿起点段评小气泡：气泡图标 + 数字胶囊；高质量（>=20）且开高亮时红色描边/红字。
    private func bubbleCapsule(count: Int?, fontSize: Double) -> some View {
        let highlighted = highlightBubbles && (count ?? 0) >= 20
        return HStack(spacing: 3) {
            Image(systemName: "bubble.left")
                .font(.system(size: fontSize - 1))
            if let count = count {
                Text(formatCount(count))
                    .font(.system(size: fontSize, weight: highlighted ? .semibold : .regular))
            }
        }
        .foregroundColor(highlighted ? Theme.accent : theme.foreground.opacity(0.65))
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(
            Capsule().fill(highlighted
                ? Theme.accent.opacity(0.08)
                : theme.foreground.opacity(0.07))
        )
        .overlay(
            Capsule().stroke(
                highlighted ? Theme.accent : theme.foreground.opacity(0.14),
                lineWidth: highlighted ? 1 : 0.5)
        )
    }

    /// 段落配音：点喇叭朗读该段，再点停止。
    private func speakParagraph(_ text: String) {
        if speech.isSpeaking {
            speech.stop()
        } else {
            speech.speak(text: convertScript(text), rate: Float(speechRate))
        }
    }

    /// 点按正文：自动阅读中 = 暂停/继续（暂停时顺带呼出控制栏），否则呼出/收起控制栏。
    private func handleBodyTap() {
        if autoReading {
            autoPaused.toggle()
            withAnimation { showControls = autoPaused }
        } else {
            toggleControls()
        }
    }

    private func toggleControls() {
        withAnimation { showControls.toggle() }
    }

    private func handleTitleAppear(_ index: Int) {
        // 往回滚到已加载窗口第一章标题，前插上一章；
        // 刚进入阅读页（没往下滚过）不触发，冷却期内不连环触发。
        guard index == loadedChapters.first?.index,
              index > 0,
              tracker.hasScrolledDown,
              !tracker.prepending,
              Date().timeIntervalSince(tracker.lastPrependAt) > 1 else { return }
        Task { await prependPreviousChapter() }
    }

    /// 每屏约能装多少字（按当前字号/行距/边距/视口估算）。
    private var charsPerPage: Int {
        let width = viewportSize.width > 0
            ? viewportSize.width : UIScreen.main.bounds.width
        let height = viewportSize.height > 0
            ? viewportSize.height : UIScreen.main.bounds.height
        let charsPerLine = max(5, (width - margin * 2) / max(fontSize, 10))
        let lineHeight = fontSize * 1.25 + fontSize * lineSpacingRatio
        let lines = max(1, (height - 24) / max(lineHeight, 1))
        return max(100, Int(charsPerLine * lines))
    }

    /// 本章总页数：只按当前章字数估算，追加/前插其他章节不影响。
    private func estimatedTotalPages(for index: Int) -> Int {
        guard let loaded = loadedChapters.first(where: { $0.index == index }) else {
            return 1
        }
        return max(1, Int(ceil(Double(max(loaded.totalChars, 1)) / Double(charsPerPage))))
    }

    /// 可见段落变化时认定当前顶部段落；只有章节/页码变化才写 @State，
    /// 滚动过程本身零状态更新，不打断惯性。
    private func reportVisibleTop() {
        guard pageMode == "scroll", !tracker.visible.isEmpty else { return }
        let sorted = tracker.visible.sorted()
        // LazyVStack 会保留视口上下各约一屏的段落，取靠前四分之一处
        // 近似视口顶部，避免章节/页码认定滞后一整屏。
        let top = sorted[min(sorted.count / 4, sorted.count - 1)]
        tracker.topKey = top
        if let first = loadedChapters.first,
           top.chapter > first.index || top.paragraph > 30 {
            tracker.hasScrolledDown = true
        }
        let total = estimatedTotalPages(for: top.chapter)
        var page = 1
        if let loaded = loadedChapters.first(where: { $0.index == top.chapter }),
           loaded.paragraphCharOffsets.indices.contains(top.paragraph) {
            page = loaded.paragraphCharOffsets[top.paragraph] / charsPerPage + 1
        }
        page = min(max(page, 1), total)
        if page != scrollPage { scrollPage = page }
        if total != scrollTotalPages { scrollTotalPages = total }
        guard top.chapter != chapterIndex,
              book.chapters.indices.contains(top.chapter) else { return }
        chapterIndex = top.chapter
        if let loaded = loadedChapters.first(where: { $0.index == top.chapter }) {
            syncCurrentChapter(loaded)
        }
        saveProgress(for: top.chapter)
        preloadAdjacent(around: top.chapter)
    }

    private func pageView(pageIndex: Int) -> some View {
        let pageParagraphs = pages.indices.contains(pageIndex) ? pages[pageIndex] : []
        let offset = pages.prefix(pageIndex).reduce(0) { $0 + $1.count }
        let isLast = pageIndex == pages.count - 1
        let cacheKey = "page|\(chapterIndex)|\(pageIndex)|\(settingsKey)|\(content.hashValue)|\(paragraphComments.count)"
        let pageText: NSAttributedString
        if let cached = renderCache.pageCache[cacheKey] {
            pageText = cached
        } else {
            pageText = attributedText(
                paragraphs: pageParagraphs,
                paragraphOffset: offset,
                showTitle: pageIndex == 0,
                showAuthorSay: isLast,
                title: chapter?.title,
                comments: paragraphComments,
                authorSayText: authorSay,
                commentIDBase: chapterIndex * 100000
            )
            if renderCache.pageCache.count > 40 { renderCache.pageCache.removeAll() }
            renderCache.pageCache[cacheKey] = pageText
        }
        return JustifiedTextView(
            attributedText: pageText,
            backgroundColor: UIColor(theme.background),
            margin: margin,
            scrollable: false,
            // 覆盖翻页靠左右滑动，关掉文本选择免得拖动时选字抢手势
            isSelectableText: pageMode != "cover",
            onTap: { fraction in
                if fraction >= 0.33, fraction <= 0.67 {
                    handleBodyTap()
                } else if fraction < 0.33, !oneHand {
                    turnPage(-1)
                } else {
                    // 单手模式：点左侧也翻下一页
                    turnPage(1)
                }
            },
            onCommentTap: { id in openParagraphComment(id: id) },
            onSpeakTap: { paragraphIndex in
                if paragraphs.indices.contains(paragraphIndex) {
                    speakParagraph(paragraphs[paragraphIndex])
                }
            },
            onReviewTap: { openReview() }
        )
    }

    /// 正文富文本：两端对齐段落 + 段尾可点段评气泡 + 章末作者说卡片。
    private func attributedText(
        paragraphs: [String],
        paragraphOffset: Int,
        showTitle: Bool,
        showAuthorSay: Bool,
        title: String?,
        comments: [ParagraphComment],
        authorSayText: String,
        commentIDBase: Int
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let fg = UIColor(theme.foreground)
        let bodyStyle = NSMutableParagraphStyle()
        bodyStyle.alignment = justified ? .justified : .left
        bodyStyle.lineSpacing = fontSize * lineSpacingRatio
        bodyStyle.paragraphSpacing = paragraphSpacing
        // 缩进不用段落样式：UILabel/TextKit 绘制时会把
        // firstLineHeadIndent 作用到每一行且不补偿宽度，
        // 整段右移、右边切字（真机反馈每行空两格）。
        // 改为段首拼两个全角空格，只影响首行、换行宽度自动算。
        bodyStyle.firstLineHeadIndent = 0
        bodyStyle.headIndent = 0
        bodyStyle.tailIndent = 0

        if showTitle, let title = title, !title.isEmpty {
            let titleStyle = NSMutableParagraphStyle()
            titleStyle.alignment = .left
            titleStyle.paragraphSpacing = paragraphSpacing + 8
            result.append(NSAttributedString(
                string: convertScript(title),
                attributes: [
                    .font: readerFont.uiFont(size: fontSize + 7).withWeight(.bold),
                    .foregroundColor: fg,
                    .paragraphStyle: titleStyle
                ]))
            let totalComments = comments.reduce(0) { $0 + ($1.count ?? 1) }
            if showParaReview, totalComments > 0 {
                var attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 12, weight: .semibold),
                    .foregroundColor: UIColor(Theme.accent),
                    .backgroundColor: UIColor(Theme.accent).withAlphaComponent(0.10),
                    .paragraphStyle: titleStyle
                ]
                if let url = URL(string: "shuge-review://0") { attrs[.link] = url }
                result.append(NSAttributedString(
                    string: "  💬\(formatCount(totalComments))  ", attributes: attrs))
            }
            result.append(NSAttributedString(
                string: "\n",
                attributes: [
                    .font: readerFont.uiFont(size: fontSize + 7),
                    .paragraphStyle: titleStyle
                ]))
        }

        for (index, paragraph) in paragraphs.enumerated() {
            result.append(NSAttributedString(
                string: (indent ? "\u{3000}\u{3000}" : "") + convertScript(paragraph),
                attributes: [
                    .font: readerFont.uiFont(size: fontSize),
                    .foregroundColor: fg,
                    .paragraphStyle: bodyStyle
                ]))
            // 段落配音：段尾小喇叭，可点击朗读该段
            if showParaAudio {
                var attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: max(fontSize - 4, 11)),
                    .foregroundColor: fg.withAlphaComponent(0.55),
                    .paragraphStyle: bodyStyle
                ]
                if let url = URL(string: "shuge-speak://\(paragraphOffset + index)") {
                    attrs[.link] = url
                }
                result.append(NSAttributedString(string: "  ", attributes: attrs))
                if let image = UIImage(
                    systemName: "speaker.wave.2",
                    withConfiguration: UIImage.SymbolConfiguration(
                        pointSize: max(fontSize - 5, 11), weight: .regular))?
                    .withTintColor(fg.withAlphaComponent(0.55),
                                   renderingMode: .alwaysOriginal) {
                    let attachment = NSTextAttachment()
                    attachment.image = image
                    attachment.bounds = CGRect(
                        x: 0,
                        y: (readerFont.uiFont(size: fontSize).capHeight
                            - image.size.height) / 2,
                        width: image.size.width,
                        height: image.size.height)
                    result.append(NSAttributedString(attachment: attachment))
                    result.addAttributes(
                        attrs,
                        range: NSRange(location: result.length - 1, length: 1))
                }
            }
            // 段评气泡：跟在段尾，可点击；高质量（>=20）开高亮时红字红底
            let bubbles = bubblesVisible ? comments.filter {
                $0.paragraphIndex == paragraphOffset + index
            } : []
            for bubble in bubbles {
                let highlighted = highlightBubbles && (bubble.count ?? 0) >= 20
                let label = bubble.count.map { " 💬\(formatCount($0)) " } ?? " 💬 "
                var attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(
                        ofSize: max(fontSize - 4, 11),
                        weight: highlighted ? .semibold : .regular),
                    .foregroundColor: highlighted
                        ? UIColor(Theme.accent) : fg.withAlphaComponent(0.65),
                    .backgroundColor: highlighted
                        ? UIColor(Theme.accent).withAlphaComponent(0.10)
                        : fg.withAlphaComponent(0.07),
                    .paragraphStyle: bodyStyle
                ]
                if let url = URL(string: "shuge-comment://\(commentIDBase + bubble.id)") {
                    attrs[.link] = url
                }
                result.append(NSAttributedString(string: label, attributes: attrs))
            }
            result.append(NSAttributedString(
                string: "\n",
                attributes: [
                    .font: readerFont.uiFont(size: fontSize),
                    .paragraphStyle: bodyStyle
                ]))
        }

        if showAuthorSay, !authorSayText.isEmpty {
            let headStyle = NSMutableParagraphStyle()
            headStyle.alignment = .center
            headStyle.paragraphSpacingBefore = paragraphSpacing + 12
            headStyle.paragraphSpacing = 8
            result.append(NSAttributedString(
                string: "—— 作者的话 ——\n",
                attributes: [
                    .font: UIFont.systemFont(ofSize: max(fontSize - 3, 12), weight: .semibold),
                    .foregroundColor: fg.withAlphaComponent(0.65),
                    .paragraphStyle: headStyle
                ]))
            let sayStyle = NSMutableParagraphStyle()
            sayStyle.alignment = justified ? .justified : .left
            sayStyle.lineSpacing = fontSize * lineSpacingRatio
            sayStyle.paragraphSpacing = paragraphSpacing * 0.7
            sayStyle.firstLineHeadIndent = 0
            sayStyle.headIndent = 0
            sayStyle.tailIndent = 0
            let sayBg = fg.withAlphaComponent(theme.isDark ? 0.12 : 0.06)
            for line in authorSayText.components(separatedBy: "\n")
            where !line.trimmingCharacters(in: .whitespaces).isEmpty {
                result.append(NSAttributedString(
                    string: line.trimmingCharacters(in: .whitespaces) + "\n",
                    attributes: [
                        .font: readerFont.uiFont(size: max(fontSize - 1.5, 12)),
                        .foregroundColor: fg.withAlphaComponent(0.88),
                        .paragraphStyle: sayStyle,
                        .backgroundColor: sayBg
                    ]))
            }
        }
        return result
    }

    private func openParagraphComment(id: Int) {
        // 气泡链接 id 编码了章节：chapterIndex * 100000 + bubble.id
        let ownerIndex = id / 100000
        let bubbleId = id % 100000
        let owner = loadedChapters.first { $0.index == ownerIndex }
        let comments = owner?.comments ?? paragraphComments
        guard let comment = comments.first(where: { $0.id == bubbleId }) else { return }
        if !comment.url.isEmpty {
            commentUrl = comment.url
        } else if !comment.action.isEmpty,
                  book.chapters.indices.contains(ownerIndex),
                  let source = currentSource {
            // 气泡动作是源 JS（如 showQdCmt），在源上下文执行，内部打开评论页
            let ownerChapter = book.chapters[ownerIndex]
            Task {
                await sourceStore.engine(for: source)
                    .runSourceAction(comment.action, book: book, chapter: ownerChapter)
            }
        }
    }

    private func syncCurrentChapter(_ loaded: LoadedChapter) {
        content = loaded.text
        paragraphComments = loaded.comments
        authorSay = loaded.authorSay
    }

    private func saveProgress(for index: Int) {
        if store.isInShelf(book) {
            store.updateProgress(
                bookID: book.id,
                chapterIndex: index,
                totalChapters: book.chapters.count
            )
        }
        if !countedChapters.contains(index) {
            countedChapters.insert(index)
            stats.markChapterRead()
        }
    }

    private func turnPage(_ delta: Int) {
        if showControls {
            withAnimation { showControls = false }
            return
        }
        coverDirection = delta
        let next = pageIndex + delta
        if next >= 0, next < pages.count {
            withAnimation(.easeInOut(duration: pageMode == "cover" ? 0.35 : 0.25)) {
                pageIndex = next
            }
        } else if delta > 0 {
            goChapter(chapterIndex + 1)
        } else {
            goChapter(chapterIndex - 1)
        }
    }

    private func goChapter(_ index: Int) {
        guard book.chapters.indices.contains(index), index != chapterIndex else { return }
        speech.stop()
        pageIndex = 0
        // 目标章已在连续阅读窗口里：直接滚过去，不重新加载
        if pageMode == "scroll",
           let loaded = loadedChapters.first(where: { $0.index == index }) {
            chapterIndex = index
            syncCurrentChapter(loaded)
            saveProgress(for: index)
            scrollPage = 1
            scrollTotalPages = estimatedTotalPages(for: index)
            scrollTargetID = "t-\(index)"
            scrollTargetToken += 1
            return
        }
        chapterIndex = index
        Task { await loadContent() }
    }

    // MARK: 上下栏

    private var topBar: some View {
        HStack(spacing: 12) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.title3.weight(.semibold))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(book.title)
                    .font(.headline)
                    .lineLimit(1)
                Text(chapter?.title ?? "")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Text("\(chapterIndex + 1)/\(book.chapters.count)  \(String(format: "%.1f%%", progressPercent))")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private var bottomPanel: some View {
        VStack(spacing: 14) {
            HStack(spacing: 16) {
                Button {
                    goChapter(chapterIndex - 1)
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.title3.weight(.semibold))
                        .frame(width: 36, height: 36)
                }
                .disabled(chapterIndex <= 0)

                Slider(
                    value: $sliderValue,
                    in: 0...Double(max(book.chapters.count - 1, 0)),
                    step: 1
                ) { editing in
                    if !editing {
                        goChapter(Int(sliderValue.rounded()))
                    }
                }
                .tint(Theme.accent)

                Button {
                    goChapter(chapterIndex + 1)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.title3.weight(.semibold))
                        .frame(width: 36, height: 36)
                }
                .disabled(chapterIndex >= book.chapters.count - 1)
            }

            HStack {
                panelButton(title: "目录", icon: "list.bullet") { showToc = true }
                Spacer()
                panelButton(title: "本章说", icon: "bubble.left.and.bubble.right") { openReview() }
                Spacer()
                panelButton(title: speech.isSpeaking ? "听书中" : "听书", icon: "headphones") { showListen = true }
                Spacer()
                panelButton(
                    title: theme.isDark ? "日间" : "夜间",
                    icon: theme.isDark ? "sun.max" : "moon"
                ) { toggleNight() }
                Spacer()
                panelButton(title: "设置", icon: "textformat.size") { showSettings = true }
            }
            .padding(.horizontal, 8)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(.ultraThinMaterial)
        .cornerRadius(20)
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }

    private func panelButton(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.title3)
                Text(title)
                    .font(.caption)
            }
            .frame(minWidth: 52)
        }
        .foregroundColor(.primary)
    }

    private func toggleNight() {
        if theme.isDark {
            selectTheme(ReaderTheme(rawValue: lastDayTheme).flatMap {
                $0.isDark ? nil : $0
            } ?? .paper)
            appAppearance = "light"
        } else {
            lastDayTheme = theme.rawValue
            themeName = ReaderTheme.night.rawValue
            eyeCare = false
            appAppearance = "dark"
        }
    }

    private func selectTheme(_ item: ReaderTheme) {
        themeName = item.rawValue
        if !item.isDark { lastDayTheme = item.rawValue }
        eyeCare = item == .green
    }

    /// 护眼开关：开 = 切护眼绿主题，关 = 回到上次日间主题。
    private var eyeCareBinding: Binding<Bool> {
        Binding(
            get: { eyeCare },
            set: { on in
                eyeCare = on
                if on {
                    if !theme.isDark, theme != .green {
                        lastDayTheme = theme.rawValue
                    }
                    themeName = ReaderTheme.green.rawValue
                } else if theme == .green {
                    let back = ReaderTheme(rawValue: lastDayTheme)
                    themeName = (back != nil && !back!.isDark && back != .green)
                        ? lastDayTheme : ReaderTheme.paper.rawValue
                }
            }
        )
    }

    /// 亮度：随系统时不接管（iOS 无恢复系统亮度 API，关掉随系统后滑杆接管）；
    /// 不随系统时按 readerBrightness 设置屏幕亮度。
    private func applyBrightness() {
        guard !brightnessFollowSystem else { return }
        if brightness < 0 { brightness = Double(UIScreen.main.brightness) }
        UIScreen.main.brightness = CGFloat(brightness)
    }

    /// 阅读页内请求旋转：开跟随横竖屏时请求横屏、关时请求竖屏。
    /// 工程 Info.plist 目前只声明竖屏（iPhone），请求会被系统拒绝；
    /// 真正放开需在工程设置里加横屏方向（不在本文件范围内）。
    private func requestRotation(landscape: Bool) {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first else { return }
        scene.requestGeometryUpdate(
            .iOS(interfaceOrientations: landscape ? .landscape : .portrait)
        ) { _ in }
    }

    // MARK: 自动阅读

    /// 自动阅读循环：滚动模式小步推进底层 UIScrollView 的 contentOffset
    /// （找不到时退回段落锚点步进）；翻页/覆盖模式按速度定时翻页。
    /// 控制栏/设置面板打开、加载中时不推进；点按正文暂停/继续见 handleBodyTap。
    private func autoReadLoop() async {
        guard autoReading, !autoPaused else { return }
        var pageAccum = 0.0
        var anchorAccum = 0.0
        let tick = 0.033
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 33_000_000)
            if Task.isCancelled { break }
            if showControls || showSettings || showToc || showListen
                || showReviewList || isLoading || !errorMessage.isEmpty {
                continue
            }
            if pageMode == "scroll" {
                if let scrollView = scrollViewRef.scrollView {
                    // 用户手指拖动时让路，不和手势抢 offset
                    if scrollView.isDragging || scrollView.isTracking { continue }
                    let maxOffset = scrollView.contentSize.height
                        - scrollView.bounds.height
                        + scrollView.adjustedContentInset.bottom
                    let nextY = scrollView.contentOffset.y
                        + CGFloat(autoScrollSpeed * tick)
                    if nextY >= maxOffset - 2 {
                        // 到已加载内容底部：等连续阅读接下一章；最后一章则停
                        if (loadedChapters.last?.index ?? chapterIndex)
                            >= book.chapters.count - 1 {
                            autoReading = false
                            break
                        }
                        Task { await appendNextChapter() }
                        continue
                    }
                    scrollView.setContentOffset(
                        CGPoint(x: 0, y: nextY), animated: false)
                } else {
                    // 兜底：段落锚点步进（速度越快步频越高）
                    anchorAccum += tick
                    if anchorAccum >= max(0.8, 120 / max(autoScrollSpeed, 1)) {
                        anchorAccum = 0
                        advanceAutoAnchor()
                    }
                }
            } else {
                pageAccum += tick
                let interval = min(max(200 / max(autoScrollSpeed, 1), 3), 20)
                if pageAccum >= interval {
                    pageAccum = 0
                    turnPage(1)
                }
            }
        }
    }

    private func advanceAutoAnchor() {
        guard let top = tracker.topKey,
              let loaded = loadedChapters.first(where: { $0.index == top.chapter })
        else { return }
        if top.paragraph + 1 < loaded.paragraphs.count {
            scrollTargetID = "p-\(top.chapter)-\(top.paragraph + 1)"
        } else if let next = loadedChapters.first(where: { $0.index > top.chapter }) {
            scrollTargetID = "t-\(next.index)"
        } else {
            return
        }
        withAnimation(.linear(duration: 0.6)) { scrollTargetToken += 1 }
    }

    private func openReview() {
        if hasReview {
            showReviewList = true
        } else if !paragraphComments.isEmpty {
            reviewAlert = "当前书源「\(book.sourceName)」没有章评规则，段评点正文段落后面的 💬 气泡看。"
        } else {
            reviewAlert = "当前书源「\(book.sourceName)」没有提供本章说（ruleReview），不支持章节评论。"
        }
    }

    // MARK: 目录

    private var tocSheet: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List(Array(book.chapters.enumerated()), id: \.offset) { pair in
                    Button {
                        showToc = false
                        goChapter(pair.offset)
                    } label: {
                        HStack {
                            Text(pair.element.title)
                                .foregroundColor(pair.offset == chapterIndex ? Theme.accent : .primary)
                                .fontWeight(pair.offset == chapterIndex ? .bold : .regular)
                                .lineLimit(1)
                            Spacer()
                            if pair.offset == chapterIndex {
                                Image(systemName: "book.fill")
                                    .foregroundColor(Theme.accent)
                                    .font(.caption)
                            }
                        }
                    }
                    .id(pair.offset)
                }
                .onAppear {
                    proxy.scrollTo(chapterIndex, anchor: .center)
                }
            }
            .navigationTitle("目录")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: 听书

    private var listenSheet: some View {
        VStack(spacing: 20) {
            Text("听书")
                .font(.headline)
            Text(chapter?.title ?? "")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .lineLimit(1)

            HStack(spacing: 32) {
                Button {
                    speech.speak(text: (chapter?.title ?? "") + "\n" + content, rate: Float(speechRate))
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "play.circle.fill").font(.largeTitle)
                        Text("朗读本章").font(.caption)
                    }
                }
                Button {
                    if speech.isPaused { speech.resume() } else { speech.pause() }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: speech.isPaused ? "play.fill" : "pause.fill").font(.largeTitle)
                        Text(speech.isPaused ? "继续" : "暂停").font(.caption)
                    }
                }
                .disabled(!speech.isSpeaking)
                Button {
                    speech.stop()
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "stop.circle.fill").font(.largeTitle)
                        Text("停止").font(.caption)
                    }
                }
                .disabled(!speech.isSpeaking)
            }

            HStack(spacing: 12) {
                Text("语速").font(.subheadline)
                Slider(value: $speechRate, in: 0.3...0.65, step: 0.01)
                Text(String(format: "%.2f", speechRate))
                    .font(.caption)
                    .frame(width: 36)
            }
            Text("改语速后点「朗读本章」重新开始生效")
                .font(.caption2)
                .foregroundColor(.secondary)
            Spacer(minLength: 0)
        }
        .padding(24)
        .presentationDetents([.height(280)])
    }

    // MARK: 阅读设置

    /// 仿起点设置面板：亮度+随系统/护眼、字号+字体与间距、主题色圆、
    /// 自动阅读/翻页方式/显示设置/更多设置一排入口。
    private var settingsSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    // 亮度
                    VStack(spacing: 10) {
                        HStack(spacing: 12) {
                            Image(systemName: "sun.min").foregroundColor(.secondary)
                            Slider(
                                value: Binding(
                                    get: {
                                        brightness >= 0 ? brightness
                                            : Double(UIScreen.main.brightness)
                                    },
                                    set: { newValue in
                                        brightness = newValue
                                        if !brightnessFollowSystem {
                                            UIScreen.main.brightness = CGFloat(newValue)
                                        }
                                    }
                                ),
                                in: 0.05...1.0
                            )
                            .disabled(brightnessFollowSystem)
                            .opacity(brightnessFollowSystem ? 0.4 : 1)
                            Image(systemName: "sun.max").foregroundColor(.secondary)
                        }
                        HStack(spacing: 24) {
                            Toggle("随系统", isOn: Binding(
                                get: { brightnessFollowSystem },
                                set: { on in
                                    brightnessFollowSystem = on
                                    if !on { applyBrightness() }
                                }
                            ))
                            Toggle("护眼", isOn: eyeCareBinding)
                        }
                        .font(.subheadline)
                    }

                    Divider()

                    // 字号 + 字体与间距
                    HStack(spacing: 14) {
                        Button {
                            fontSize = max(fontSize - 1, 14)
                        } label: {
                            Image(systemName: "minus")
                                .frame(width: 36, height: 36)
                                .background(Circle().fill(Color.secondary.opacity(0.12)))
                        }
                        Text("\(Int(fontSize))")
                            .font(.title3.weight(.medium))
                            .frame(minWidth: 34)
                        Button {
                            fontSize = min(fontSize + 1, 30)
                        } label: {
                            Image(systemName: "plus")
                                .frame(width: 36, height: 36)
                                .background(Circle().fill(Color.secondary.opacity(0.12)))
                        }
                        Spacer()
                        NavigationLink {
                            fontSpacingPage
                        } label: {
                            HStack(spacing: 2) {
                                Text("字体与间距")
                                Image(systemName: "chevron.right").font(.caption)
                            }
                            .font(.subheadline)
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundColor(.primary)

                    // 主题色圆
                    HStack(spacing: 0) {
                        ForEach(ReaderTheme.pickerThemes, id: \.rawValue) { item in
                            Button {
                                selectTheme(item)
                            } label: {
                                VStack(spacing: 5) {
                                    ZStack {
                                        Circle()
                                            .fill(item.background)
                                            .frame(width: 42, height: 42)
                                            .overlay(
                                                Circle().stroke(
                                                    theme == item
                                                        ? Theme.accent
                                                        : Color.gray.opacity(0.35),
                                                    lineWidth: theme == item ? 2.5 : 1
                                                )
                                            )
                                        if theme == item {
                                            Image(systemName: "checkmark")
                                                .font(.subheadline.weight(.bold))
                                                .foregroundColor(Theme.accent)
                                        }
                                        if let tag = item.tagText {
                                            Text(tag)
                                                .font(.system(size: 9))
                                                .padding(.horizontal, 4)
                                                .padding(.vertical, 1)
                                                .background(
                                                    Capsule().fill(
                                                        Color.secondary.opacity(0.85))
                                                )
                                                .foregroundColor(.white)
                                                .offset(y: -21)
                                        }
                                    }
                                    Text(item.displayName)
                                        .font(.caption2)
                                        .foregroundColor(theme == item
                                            ? Theme.accent : .secondary)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.top, 6)

                    Divider()

                    // 一排入口
                    HStack(spacing: 0) {
                        Button {
                            autoReading.toggle()
                            if autoReading { autoPaused = false }
                        } label: {
                            settingEntry(
                                title: "自动阅读",
                                icon: autoReading ? "pause.circle.fill" : "play.circle",
                                active: autoReading)
                        }
                        NavigationLink {
                            pageModePage
                        } label: {
                            settingEntry(title: "翻页方式", icon: "book.pages", active: false)
                        }
                        NavigationLink {
                            displaySettingsPage
                        } label: {
                            settingEntry(title: "显示设置", icon: "eye", active: false)
                        }
                        NavigationLink {
                            moreSettingsPage
                        } label: {
                            settingEntry(title: "更多设置", icon: "ellipsis.circle", active: false)
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundColor(.primary)

                    if autoReading {
                        VStack(spacing: 10) {
                            HStack(spacing: 12) {
                                Text("速度").font(.subheadline)
                                Text("慢").font(.caption).foregroundColor(.secondary)
                                Slider(value: $autoScrollSpeed, in: 10...120, step: 5)
                                Text("快").font(.caption).foregroundColor(.secondary)
                                Text("\(Int(autoScrollSpeed))")
                                    .font(.caption)
                                    .frame(width: 30, alignment: .trailing)
                            }
                            Button {
                                autoPaused = false
                                showSettings = false
                                withAnimation { showControls = false }
                            } label: {
                                Text("开始自动阅读")
                                    .font(.subheadline.weight(.medium))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10)
                                            .fill(Theme.accent.opacity(0.12))
                                    )
                                    .foregroundColor(Theme.accent)
                            }
                            .buttonStyle(.plain)
                            Text("阅读中点按正文暂停，再点继续")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }

                    Spacer(minLength: 0)
                }
                .padding(20)
            }
            .navigationTitle("阅读设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showSettings = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func settingEntry(title: String, icon: String, active: Bool) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundColor(active ? Theme.accent : .primary)
            Text(title)
                .font(.caption)
                .foregroundColor(active ? Theme.accent : .primary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }

    // MARK: 字体与间距

    private var fontSpacingPage: some View {
        Form {
            Section("字体") {
                ForEach(ReaderFont.allCases, id: \.rawValue) { item in
                    Button {
                        fontName = item.rawValue
                    } label: {
                        HStack {
                            Text(item.rawValue)
                                .font(item.font(size: 17))
                                .foregroundColor(.primary)
                            Spacer()
                            Text("永和九年，岁在癸丑")
                                .font(item.font(size: 15))
                                .foregroundColor(.secondary)
                            if fontName == item.rawValue {
                                Image(systemName: "checkmark")
                                    .foregroundColor(Theme.accent)
                            }
                        }
                    }
                }
            }
            Section("间距") {
                settingSlider(title: "字号", value: $fontSize, range: 14...30, step: 1, format: "%.0f")
                settingSlider(title: "行距", value: $lineSpacingRatio, range: 0.2...1.2, step: 0.05, format: "%.2f")
                settingSlider(title: "段距", value: $paragraphSpacing, range: 0...36, step: 2, format: "%.0f")
                settingSlider(title: "页边距", value: $margin, range: 8...40, step: 2, format: "%.0f")
                Toggle("首行缩进", isOn: $indent)
                Toggle("两端对齐", isOn: $justified)
            }
        }
        .navigationTitle("字体与间距")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: 翻页方式

    private var pageModePage: some View {
        Form {
            Section {
                pageModeRow(
                    mode: "scroll", title: "上下滚动", icon: "arrow.up.arrow.down",
                    desc: "连续阅读，下滑自动接下一章")
                pageModeRow(
                    mode: "paged", title: "左右翻页", icon: "book.pages",
                    desc: "左右滑动或点按两侧翻页")
                pageModeRow(
                    mode: "cover", title: "覆盖翻页", icon: "rectangle.on.rectangle",
                    desc: "新页滑入覆盖旧页，左右滑动或点按两侧翻页")
            }
            Section {
                Toggle("单手模式（点左侧也翻下一页）", isOn: $oneHand)
            }
        }
        .navigationTitle("翻页方式")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func pageModeRow(mode: String, title: String, icon: String, desc: String) -> some View {
        Button {
            pageMode = mode
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundColor(pageMode == mode ? Theme.accent : .secondary)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundColor(.primary)
                    Text(desc).font(.caption).foregroundColor(.secondary)
                }
                Spacer()
                if pageMode == mode {
                    Image(systemName: "checkmark").foregroundColor(Theme.accent)
                }
            }
        }
    }

    // MARK: 显示设置（带预览卡）

    private var displaySettingsPage: some View {
        Form {
            Section {
                Toggle("段评气泡显示", isOn: $showBubbles)
                previewCard {
                    previewSentence(bubble: showBubbles && showParaReview, count: 99,
                                    speaker: false)
                }
                Text("段落末尾显示段评气泡和数量")
                    .font(.caption).foregroundColor(.secondary)
            }
            Section {
                Toggle("高质量段评气泡高亮", isOn: $highlightBubbles)
                previewCard {
                    previewSentence(bubble: true, count: 99, speaker: false)
                }
                Text("段评数达到 20 的气泡红色描边高亮")
                    .font(.caption).foregroundColor(.secondary)
            }
            Section {
                Toggle("段落配音显示", isOn: $showParaAudio)
                previewCard {
                    previewSentence(bubble: false, count: 0, speaker: showParaAudio)
                }
                Text("段尾内联小喇叭，点按朗读该段（默认关闭）")
                    .font(.caption).foregroundColor(.secondary)
            }
            Section {
                Toggle("阅读页段评显示", isOn: $showParaReview)
                previewCard {
                    previewSentence(bubble: showParaReview && showBubbles, count: 99,
                                    speaker: false)
                }
                Text("关闭后阅读页不显示段评气泡（章标题段评总数也隐藏），与上方气泡开关同时生效")
                    .font(.caption).foregroundColor(.secondary)
            }
            Section {
                Toggle("章末本章说显示", isOn: $showChapterEndReview)
                previewCard {
                    if showChapterEndReview {
                        HStack {
                            Text("本章说").font(.subheadline.weight(.medium))
                            Spacer()
                            Text("看评论").font(.caption).foregroundColor(.secondary)
                            Image(systemName: "chevron.right")
                                .font(.caption).foregroundColor(.secondary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(Color.secondary.opacity(0.10))
                        )
                    } else {
                        Text("章末不显示本章说入口")
                            .font(.caption).foregroundColor(.secondary)
                    }
                }
                Text("每章末尾显示本章说入口")
                    .font(.caption).foregroundColor(.secondary)
            }
        }
        .navigationTitle("显示设置")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func previewCard<Content: View>(
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(theme.background)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(Color.gray.opacity(0.25), lineWidth: 0.5)
                    )
            )
            .listRowBackground(Color.clear)
    }

    private func previewSentence(bubble: Bool, count: Int, speaker: Bool) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            Text("　　他抬起头，望向远处那座沉默的山门。")
                .font(readerFont.font(size: 15))
                .foregroundColor(theme.foreground)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if speaker {
                Image(systemName: "speaker.wave.2")
                    .font(.system(size: 13))
                    .foregroundColor(theme.foreground.opacity(0.55))
            }
            if bubble {
                bubbleCapsule(count: count, fontSize: 12)
            }
        }
    }

    // MARK: 更多设置 / 阅读设置

    private var moreSettingsPage: some View {
        Form {
            Section("文字") {
                Picker("简繁体", selection: $scriptName) {
                    Text("简体").tag("简体")
                    Text("繁体").tag("繁体")
                }
                .pickerStyle(.segmented)
            }
            Section("阅读") {
                Toggle("单手模式", isOn: $oneHand)
                Text("翻页时点按左侧也翻下一页")
                    .font(.caption).foregroundColor(.secondary)
                Toggle("跟随系统横竖屏", isOn: $followRotation)
                Text("开启后阅读页请求横屏，关闭请求竖屏（工程需放开横屏方向才生效）")
                    .font(.caption).foregroundColor(.secondary)
                Toggle("阅读时锁屏", isOn: $keepAwake)
                Text("阅读时不自动息屏")
                    .font(.caption).foregroundColor(.secondary)
            }
            Section("书架") {
                Toggle("自动加入书架", isOn: $autoAddShelf)
                if autoAddShelf {
                    Stepper("阅读满 \(autoAddMinutes) 分钟自动加入",
                            value: $autoAddMinutes, in: 1...180, step: 5)
                }
                Text("累计阅读时长达到设定分钟且不在书架时，自动加入书架")
                    .font(.caption).foregroundColor(.secondary)
            }
            Section("找书") {
                Toggle("找书跳过详情页", isOn: $skipDetail)
                Text("在发现页点书直接进入阅读，跳过书籍详情页")
                    .font(.caption).foregroundColor(.secondary)
            }
        }
        .navigationTitle("更多设置")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func settingSlider(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double,
        format: String
    ) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.subheadline)
                .frame(width: 52, alignment: .leading)
            Slider(value: value, in: range, step: step)
            Text(String(format: format, value.wrappedValue))
                .font(.caption)
                .frame(width: 36, alignment: .trailing)
        }
    }

    // MARK: 正文加载与计时

    /// 抓一章正文（带缓存与防重复请求，预加载和追加共用）。
    private func fetchChapter(_ index: Int) async throws -> LoadedChapter {
        if let cached = chapterCache[index] { return cached }
        guard book.chapters.indices.contains(index) else {
            throw NSError(domain: "Legado", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "章节不存在"])
        }
        guard let source = currentSource else {
            throw NSError(domain: "Legado", code: -2,
                          userInfo: [NSLocalizedDescriptionKey: "书源「\(book.sourceName)」已不存在，请重新导入。"])
        }
        if inFlightChapters.contains(index) {
            // 已有同章请求在飞（多半是预加载），等它落缓存
            for _ in 0..<300 {
                try await Task.sleep(nanoseconds: 100_000_000)
                if let cached = chapterCache[index] { return cached }
                if !inFlightChapters.contains(index) { break }
            }
            if let cached = chapterCache[index] { return cached }
        }
        inFlightChapters.insert(index)
        defer { inFlightChapters.remove(index) }
        let result = try await sourceStore.engine(for: source)
            .fetchContentResult(book: book, chapter: book.chapters[index])
        let loaded = LoadedChapter(
            index: index, text: result.text,
            comments: result.comments, authorSay: result.authorSay)
        chapterCache[index] = loaded
        return loaded
    }

    /// 预加载相邻章进缓存，滚到章末追加时不用等网络。
    private func preloadAdjacent(around index: Int) {
        for neighbor in [index + 1, index - 1]
        where book.chapters.indices.contains(neighbor)
            && chapterCache[neighbor] == nil
            && !inFlightChapters.contains(neighbor) {
            Task { _ = try? await fetchChapter(neighbor) }
        }
    }

    private func loadContent() async {
        guard chapter != nil else { return }
        isLoading = true
        errorMessage = ""
        nextChapterError = ""
        content = ""
        paragraphComments = []
        authorSay = ""
        loadedChapters = []
        tracker.visible = []
        tracker.hasScrolledDown = false
        tracker.topKey = nil
        scrollPage = 1
        scrollTotalPages = 1
        do {
            let loaded = try await fetchChapter(chapterIndex)
            loadedChapters = [loaded]
            syncCurrentChapter(loaded)
            if content.isEmpty {
                errorMessage = "这一章没有取到正文，可能是付费章节或书源规则失效。"
            }
            scrollTotalPages = estimatedTotalPages(for: chapterIndex)
            scrollTargetID = "t-\(chapterIndex)"
            scrollTargetToken += 1
            saveProgress(for: chapterIndex)
            preloadAdjacent(around: chapterIndex)
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    /// 滚近章末：把下一章接在正文后面（连续阅读）。
    private func appendNextChapter() async {
        guard pageMode == "scroll", !isLoading, !tracker.appending,
              let last = loadedChapters.last else { return }
        let next = last.index + 1
        guard book.chapters.indices.contains(next),
              !loadedChapters.contains(where: { $0.index == next }) else { return }
        tracker.appending = true
        defer { tracker.appending = false }
        do {
            let loaded = try await fetchChapter(next)
            guard loadedChapters.last?.index == last.index else { return }
            nextChapterError = ""
            // 段落级懒渲染：往后追加章节 section 不影响当前滚动位置，
            // 也不裁剪已加载章节（每章只是段落字符串，懒渲染不占绘制资源）。
            loadedChapters.append(loaded)
            preloadAdjacent(around: next)
        } catch {
            nextChapterError = error.localizedDescription
        }
    }

    /// 滚回顶部：把上一章接在正文前面，并保持当前阅读位置不跳。
    private func prependPreviousChapter() async {
        guard pageMode == "scroll", !isLoading, !tracker.prepending,
              let first = loadedChapters.first else { return }
        let previous = first.index - 1
        guard book.chapters.indices.contains(previous),
              !loadedChapters.contains(where: { $0.index == previous }) else { return }
        tracker.prepending = true
        defer { tracker.prepending = false }
        do {
            let loaded = try await fetchChapter(previous)
            guard loadedChapters.first?.index == first.index else { return }
            tracker.lastPrependAt = Date()
            loadedChapters.insert(loaded, at: 0)
            // 前插后锚回原来那章标题，用户再往上滚就进入上一章
            scrollTargetID = "t-\(first.index)"
            scrollTargetToken += 1
            preloadAdjacent(around: previous)
        } catch {
            // 上一章加载失败不打扰当前阅读
        }
    }

    private func flushReadingTime(restart: Bool = false) {
        guard let start = sessionStart else { return }
        let seconds = Int(Date().timeIntervalSince(start))
        if seconds > 0 {
            stats.addSeconds(seconds, book: book)
        }
        sessionStart = restart ? Date() : nil
        checkAutoAddShelf()
    }

    /// 自动加入书架：本书累计阅读达到设定分钟且不在书架时自动加入。
    private func checkAutoAddShelf() {
        guard autoAddShelf, !store.isInShelf(book) else { return }
        let totalSeconds = stats.data.secondsByBook[book.id] ?? 0
        guard totalSeconds >= autoAddMinutes * 60 else { return }
        var copy = book
        copy.lastReadChapterIndex = chapterIndex
        store.addToShelf(copy)
        saveProgress(for: chapterIndex)
    }
}

// MARK: - 两端对齐正文（UITextView 渲染，段评气泡可点，滚动页数回调）

extension UIFont {
    func withWeight(_ weight: UIFont.Weight) -> UIFont {
        let descriptor = fontDescriptor.addingAttributes([
            .traits: [UIFontDescriptor.TraitKey.weight: weight]
        ])
        return UIFont(descriptor: descriptor, size: pointSize)
    }
}

/// 恢复 iOS 系统左边缘右划返回：SwiftUI 隐藏导航栏时会禁用
/// interactivePopGestureRecognizer，这里重新启用并接管其 delegate。
struct EnableSwipeBack: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> SwipeBackViewController {
        SwipeBackViewController()
    }

    func updateUIViewController(_ viewController: SwipeBackViewController, context: Context) {
        viewController.enableSwipeBack()
    }

    final class SwipeBackViewController: UIViewController, UIGestureRecognizerDelegate {
        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            enableSwipeBack()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            enableSwipeBack()
        }

        func enableSwipeBack() {
            guard let nav = navigationController,
                  let gesture = nav.interactivePopGestureRecognizer else { return }
            gesture.isEnabled = true
            gesture.delegate = self
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            // 栈里有上一页才允许边缘右划退出；边缘手势天然优先于正文滚动/翻页
            (navigationController?.viewControllers.count ?? 0) > 1
        }
    }
}

/// 段尾内联件（段落配音喇叭 / 段评气泡）：跟在段落最后一行文字后面，
/// 像起点气泡一样内联，绝不独占一行。
struct ParagraphTrailing {
    let id: String
    let symbol: String?
    let text: String
    let color: Color
    let background: Color?
    let bold: Bool
}

/// 单段正文标签：独立 UILabel 绘制一段，两端对齐、行距与旧版一致。
/// 每段自带不透明主题背景单独绘制，不存在跨段布局错位/重影；
/// LazyVStack 只创建视口附近的段落，滚动回收由系统管理。
struct ParagraphLabelView: UIViewRepresentable {
    let text: String
    let font: UIFont
    let textColor: UIColor
    let backgroundColor: UIColor
    let lineSpacing: Double
    let justified: Bool
    var indent: Bool = false
    /// 段落可用宽度（容器宽减页边距），由外层实测下传。（重触发云编译）
    /// 不能靠 SwiftUI 的 proposal：LazyVStack 给段落的 proposal
    /// 宽度可能为空或未扣 padding，UILabel 会按整屏宽换行，
    /// 把 LazyVStack 撑宽、右边字被切掉。
    let width: CGFloat
    var trailing: [ParagraphTrailing] = []
    var onTrailingTap: ((String) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> InlineTapLabel {
        let label = InlineTapLabel()
        label.numberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.isOpaque = true
        // 接收触摸只为段尾内联件点按；点在正文其他位置不拦截，
        // ScrollView 层手势照常呼出控制栏（气泡点按靠时刻守卫区分）。
        label.isUserInteractionEnabled = true
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        label.setContentHuggingPriority(.required, for: .vertical)
        // 横向不抗压缩、不抱紧固有宽度，严格服从外层给定的 width
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return label
    }

    /// 富文本构建（updateUIView 与 sizeThatFits 共用同一份，保证算高口径一致）。
    /// 根因教训：SwiftUI 可能在 updateUIView 给 label 赋文本之前就调用
    /// sizeThatFits，此时 label.attributedText 为空，label.sizeThatFits
    /// 只算出一行高，整段正文被压成一行、其余行截断（真机截图每段只剩
    /// 首行、每行都带缩进、行尾切字）。所以算高绝不能依赖 label 当前状态，
    /// 必须拿将要显示的富文本独立 boundingRect。
    private func makeAttributedText() -> (NSAttributedString, [(NSRange, String)]) {
        let style = NSMutableParagraphStyle()
        style.alignment = justified ? .justified : .left
        style.lineSpacing = lineSpacing
        style.lineBreakMode = .byWordWrapping
        // 缩进不用段落样式：UILabel 绘制时会把 firstLineHeadIndent
        // 作用到每一行且不补偿宽度，整段右移、右边切字
        // （真机反馈每行空两格）。段首拼两个全角空格，只影响首行。
        style.firstLineHeadIndent = 0
        style.headIndent = 0
        style.tailIndent = 0
        let result = NSMutableAttributedString(
            string: (indent ? "\u{3000}\u{3000}" : "") + text,
            attributes: [
                .font: font,
                .foregroundColor: textColor,
                .paragraphStyle: style
            ])
        var ranges: [(NSRange, String)] = []
        let smallSize = max(font.pointSize - 5, 11)
        for item in trailing {
            let start = result.length
            let color = UIColor(item.color)
            var attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(
                    ofSize: smallSize, weight: item.bold ? .semibold : .regular),
                .foregroundColor: color,
                .paragraphStyle: style
            ]
            if let background = item.background {
                attrs[.backgroundColor] = UIColor(background)
            }
            result.append(NSAttributedString(string: "  ", attributes: attrs))
            if let symbol = item.symbol,
               let image = UIImage(
                   systemName: symbol,
                   withConfiguration: UIImage.SymbolConfiguration(
                       pointSize: smallSize, weight: .regular))?
                   .withTintColor(color, renderingMode: .alwaysOriginal) {
                let attachment = NSTextAttachment()
                attachment.image = image
                attachment.bounds = CGRect(
                    x: 0,
                    y: (font.capHeight - image.size.height) / 2,
                    width: image.size.width,
                    height: image.size.height)
                result.append(NSAttributedString(attachment: attachment))
                // attachment 字符不带段落样式会让最后一行行高/对齐漂移，补上
                result.addAttributes(
                    attrs, range: NSRange(location: result.length - 1, length: 1))
            }
            if !item.text.isEmpty {
                result.append(NSAttributedString(
                    string: " \(item.text) ", attributes: attrs))
            }
            ranges.append((NSRange(location: start, length: result.length - start), item.id))
        }
        return (result, ranges)
    }

    private var cacheKey: String {
        let trailingKey = trailing.map {
            "\($0.id)|\($0.symbol ?? "")|\($0.text)|\($0.bold)"
        }.joined(separator: ",")
        return "\(text.hashValue)|\(font.fontName)|\(font.pointSize)|\(lineSpacing)|\(justified)|\(indent)|\(textColor.hashValue)|\(backgroundColor.hashValue)|\(width)|\(trailingKey)"
    }

    func updateUIView(_ label: InlineTapLabel, context: Context) {
        label.onTapLink = onTrailingTap
        let key = cacheKey
        guard context.coordinator.lastKey != key else { return }
        context.coordinator.lastKey = key
        let (attributed, ranges) = makeAttributedText()
        label.attributedText = attributed
        label.backgroundColor = backgroundColor
        label.linkRanges = ranges
        label.invalidateIntrinsicContentSize()
        label.setNeedsLayout()
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        uiView label: InlineTapLabel,
        context: Context
    ) -> CGSize {
        // 宽度以实测下传的 width 为准；proposal 更窄时服从 proposal，
        // proposal 为空/无限时绝不回退到整屏宽。
        var fitWidth = width
        if let proposed = proposal.width, proposed.isFinite, proposed > 0 {
            fitWidth = min(fitWidth, proposed)
        }
        fitWidth = max(fitWidth, 50)
        // 独立算高：不读 label.attributedText（可能还没赋上），
        // 直接对将要显示的富文本 boundingRect，结果按 key+宽度缓存，
        // 滚动中重复测量不重算。
        let key = cacheKey + "|w\(fitWidth)"
        if context.coordinator.sizeKey == key {
            return CGSize(width: fitWidth, height: context.coordinator.sizeHeight)
        }
        let (attributed, _) = makeAttributedText()
        let rect = attributed.boundingRect(
            with: CGSize(width: fitWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil)
        // boundingRect 对 lineSpacing 的末行处理与 UILabel 略有差异，
        // 向上取整再补 2pt 余量，宁可多留一点也不截断最后一行。
        let height = ceil(rect.height) + 2
        context.coordinator.sizeKey = key
        context.coordinator.sizeHeight = height
        return CGSize(width: fitWidth, height: height)
    }

    final class Coordinator {
        var lastKey = ""
        var sizeKey = ""
        var sizeHeight: CGFloat = 0
    }
}

/// 带段尾内联件点按的 UILabel：用 NSLayoutManager 把点按位置换算成
/// 字符下标，落在内联件范围内才回调；其余位置不处理。
final class InlineTapLabel: UILabel {
    var linkRanges: [(NSRange, String)] = []
    var onTapLink: ((String) -> Void)?

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        guard !linkRanges.isEmpty,
              let touch = touches.first,
              let attributed = attributedText, attributed.length > 0 else { return }
        let storage = NSTextStorage(attributedString: attributed)
        let layoutManager = NSLayoutManager()
        let container = NSTextContainer(size: bounds.size)
        container.lineFragmentPadding = 0
        container.maximumNumberOfLines = 0
        container.lineBreakMode = .byWordWrapping
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        layoutManager.ensureLayout(for: container)
        let used = layoutManager.usedRect(for: container)
        // UILabel 垂直居中绘制，点按 y 要扣掉居中偏移
        let yOffset = max(0, (bounds.height - used.height) / 2)
        var point = touch.location(in: self)
        point.y -= yOffset
        guard point.y >= 0 else { return }
        let index = layoutManager.characterIndex(
            for: point, in: container,
            fractionOfDistanceBetweenInsertionPoints: nil)
        for (range, id) in linkRanges where NSLocationInRange(index, range) {
            onTapLink?(id)
            return
        }
    }
}

struct JustifiedTextView: UIViewRepresentable {
    let attributedText: NSAttributedString
    let backgroundColor: UIColor
    let margin: Double
    let scrollable: Bool
    var chapterStarts: [Int] = []
    var chapterIndices: [Int] = []
    var scrollTargetChapter: Int = -1
    var scrollTargetToken: Int = 0
    var anchorCharDelta: Int = 0
    var anchorDeltaToken: Int = 0
    var isSelectableText: Bool = true
    let onTap: (CGFloat) -> Void
    let onCommentTap: (Int) -> Void
    var onSpeakTap: ((Int) -> Void)? = nil
    var onReviewTap: (() -> Void)? = nil
    var onScrollPosition: ((Int, Int, Int) -> Void)? = nil
    var onNearTop: (() -> Void)? = nil
    var onNearBottom: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let textView = UITextView()
        textView.isEditable = false
        textView.isSelectable = isSelectableText
        textView.isScrollEnabled = scrollable
        textView.showsVerticalScrollIndicator = false
        textView.textContainer.lineFragmentPadding = 0
        textView.delegate = context.coordinator
        textView.linkTextAttributes = [:]
        // 原生滚动手感：正常减速（惯性）、不分页、触摸不延迟
        textView.decelerationRate = .normal
        textView.isPagingEnabled = false
        textView.delaysContentTouches = false
        textView.canCancelContentTouches = true
        textView.alwaysBounceVertical = true
        // 只用于翻页模式单页渲染；明确关掉非连续布局，
        // 它和两端对齐大文本组合会绘制错位（重影/叠字）。
        textView.layoutManager.allowsNonContiguousLayout = false
        let tap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delaysTouchesBegan = false
        tap.delegate = context.coordinator
        textView.addGestureRecognizer(tap)
        return textView
    }

    func updateUIView(_ textView: UITextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        textView.backgroundColor = backgroundColor
        textView.isScrollEnabled = scrollable
        textView.isSelectable = isSelectableText
        let inset = UIEdgeInsets(
            top: 12, left: CGFloat(margin), bottom: 40, right: CGFloat(margin))
        if textView.textContainerInset != inset {
            textView.textContainerInset = inset
            coordinator.invalidateChapterPositions()
        }
        // 缓存命中时是同一实例，直接跳过，避免滚动中反复赋值/深比较
        if textView.attributedText !== attributedText {
            let hadText = textView.attributedText.length > 0
            let anchorChar = (scrollable && hadText && textView.contentOffset.y > 0)
                ? coordinator.topCharacterIndex(in: textView) : nil
            let delta = anchorDeltaToken != coordinator.lastAnchorDeltaToken
                ? anchorCharDelta : 0
            coordinator.lastAnchorDeltaToken = anchorDeltaToken
            coordinator.isApplyingUpdate = true
            textView.attributedText = attributedText
            coordinator.invalidateChapterPositions()
            if let anchorChar = anchorChar {
                // 追加/前插/改设置后把视口锚回原来读到的字符，不跳位置
                coordinator.scrollToCharacter(max(0, anchorChar + delta), in: textView)
            }
            coordinator.isApplyingUpdate = false
        }
        if scrollable {
            if scrollTargetToken != coordinator.lastScrollTargetToken,
               let position = chapterIndices.firstIndex(of: scrollTargetChapter) {
                coordinator.lastScrollTargetToken = scrollTargetToken
                let targetChar = chapterStarts[position]
                DispatchQueue.main.async {
                    coordinator.isApplyingUpdate = true
                    coordinator.scrollToCharacter(targetChar, in: textView)
                    coordinator.isApplyingUpdate = false
                    coordinator.reportPosition(textView)
                }
            } else {
                // 异步汇报，避免在 view update 期间改父视图状态；
                // 章节很短时不滚动也要能触发追加下一章
                DispatchQueue.main.async {
                    coordinator.reportPosition(textView)
                    coordinator.checkEdges(textView)
                }
            }
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
        var parent: JustifiedTextView
        private var lastChapter = Int.min
        private var lastPage = -1
        private var lastTotal = -1
        private var chapterYs: [CGFloat] = []
        private var chapterYsWidth: CGFloat = 0
        private var nearBottomFiredHeight: CGFloat = -1
        private var nearTopFiredKey = ""
        private var hasScrolledDown = false
        var lastAnchorDeltaToken = 0
        var lastScrollTargetToken = 0
        var isApplyingUpdate = false

        init(_ parent: JustifiedTextView) { self.parent = parent }

        func invalidateChapterPositions() {
            chapterYs = []
            lastChapter = Int.min
            lastPage = -1
            lastTotal = -1
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let textView = gesture.view as? UITextView else { return }
            // 点在段评气泡链接上时不呼出上下栏，交给链接处理
            let point = gesture.location(in: textView)
            let inset = textView.textContainerInset
            let location = CGPoint(
                x: point.x - inset.left,
                y: point.y - inset.top)
            let layoutManager = textView.layoutManager
            let index = layoutManager.characterIndex(
                for: location,
                in: textView.textContainer,
                fractionOfDistanceBetweenInsertionPoints: nil)
            if index < textView.attributedText.length,
               textView.attributedText.attribute(.link, at: index, effectiveRange: nil) != nil {
                return
            }
            let fraction = textView.bounds.width > 0 ? point.x / textView.bounds.width : 0.5
            parent.onTap(fraction)
        }

        func textView(
            _ textView: UITextView,
            shouldInteractWith URL: URL,
            in characterRange: NSRange,
            interaction: UITextItemInteraction
        ) -> Bool {
            if URL.scheme == "shuge-comment",
               let host = URL.host, let id = Int(host) {
                parent.onCommentTap(id)
                return false
            }
            if URL.scheme == "shuge-speak",
               let host = URL.host, let id = Int(host) {
                parent.onSpeakTap?(id)
                return false
            }
            if URL.scheme == "shuge-review" {
                parent.onReviewTap?()
                return false
            }
            return true
        }

        func topCharacterIndex(in textView: UITextView) -> Int {
            let inset = textView.textContainerInset
            let point = CGPoint(
                x: 1,
                y: max(0, textView.contentOffset.y - inset.top + 1))
            return textView.layoutManager.characterIndex(
                for: point,
                in: textView.textContainer,
                fractionOfDistanceBetweenInsertionPoints: nil)
        }

        func scrollToCharacter(_ charIndex: Int, in textView: UITextView) {
            let length = textView.attributedText.length
            guard length > 0 else { return }
            let clamped = min(max(charIndex, 0), length - 1)
            let glyphRange = textView.layoutManager.glyphRange(
                forCharacterRange: NSRange(location: clamped, length: 1),
                actualCharacterRange: nil)
            let rect = textView.layoutManager.boundingRect(
                forGlyphRange: glyphRange, in: textView.textContainer)
            let y = rect.minY + textView.textContainerInset.top
            let maxOffset = max(0, textView.contentSize.height - textView.bounds.height)
            textView.setContentOffset(
                CGPoint(x: 0, y: min(max(y, 0), maxOffset)), animated: false)
        }

        private func ensureChapterYs(_ textView: UITextView) {
            guard chapterYs.count != parent.chapterStarts.count
                    || chapterYsWidth != textView.bounds.width else { return }
            chapterYsWidth = textView.bounds.width
            let insetTop = textView.textContainerInset.top
            chapterYs = parent.chapterStarts.map { start in
                let length = textView.attributedText.length
                guard length > 0 else { return insetTop }
                let clamped = min(max(start, 0), length - 1)
                let glyphRange = textView.layoutManager.glyphRange(
                    forCharacterRange: NSRange(location: clamped, length: 1),
                    actualCharacterRange: nil)
                let rect = textView.layoutManager.boundingRect(
                    forGlyphRange: glyphRange, in: textView.textContainer)
                return rect.minY + insetTop
            }
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard !isApplyingUpdate,
                  let textView = scrollView as? UITextView else { return }
            if textView.contentOffset.y > textView.bounds.height {
                hasScrolledDown = true
            }
            reportPosition(textView)
            checkEdges(textView)
        }

        /// 只在章节/页码真正变化时回调父视图，避免滚动中频繁触发 SwiftUI 重渲染。
        func reportPosition(_ textView: UITextView) {
            guard let onScrollPosition = parent.onScrollPosition,
                  !parent.chapterIndices.isEmpty else { return }
            let height = textView.bounds.height
            guard height > 0 else { return }
            ensureChapterYs(textView)
            guard chapterYs.count == parent.chapterIndices.count else { return }
            let offsetY = textView.contentOffset.y
            let probeY = offsetY + height * 0.35
            var position = 0
            for (i, startY) in chapterYs.enumerated() where startY <= probeY {
                position = i
            }
            let chapterStartY = chapterYs[position]
            let chapterEndY = position + 1 < chapterYs.count
                ? chapterYs[position + 1]
                : textView.contentSize.height
            let total = max(1, Int(ceil(max(chapterEndY - chapterStartY, 1) / height)))
            var page = Int((offsetY - chapterStartY) / height) + 1
            if offsetY + height >= chapterEndY - 1 { page = total }
            page = min(max(page, 1), total)
            let chapterIdx = parent.chapterIndices[position]
            if chapterIdx != lastChapter || page != lastPage || total != lastTotal {
                lastChapter = chapterIdx
                lastPage = page
                lastTotal = total
                onScrollPosition(chapterIdx, page, total)
            }
        }

        func checkEdges(_ textView: UIScrollView) {
            let height = textView.bounds.height
            guard height > 0 else { return }
            let offsetY = textView.contentOffset.y
            // 滚近底部（剩一屏半）预追加下一章，同一内容高度只触发一次
            if offsetY + height > textView.contentSize.height - height * 1.5,
               nearBottomFiredHeight != textView.contentSize.height {
                nearBottomFiredHeight = textView.contentSize.height
                parent.onNearBottom?()
            }
            // 往回滚到顶部附近前插上一章；刚进入阅读页不触发，避免一进来就加载上一章
            if hasScrolledDown, offsetY < height * 0.5,
               let first = parent.chapterIndices.first {
                let key = "\(first)|\(Int(textView.contentSize.height))"
                if nearTopFiredKey != key {
                    nearTopFiredKey = key
                    parent.onNearTop?()
                }
            }
        }
    }
}

// MARK: - 章评列表（原生解析 ruleReview）

struct ReviewListView: View {
    let book: Book
    let chapter: Chapter
    let engine: SourceEngine
    let onOpenWeb: () -> Void
    @Environment(\.dismiss) var dismiss
    @State private var reviews: [ReviewComment] = []
    @State private var isLoading = true
    @State private var errorText = ""

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("加载本章说…").foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if reviews.isEmpty {
                    VStack(spacing: 14) {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .font(.largeTitle)
                            .foregroundColor(.secondary)
                        Text(errorText.isEmpty
                            ? "没解析到章评，可能是这个源的评论规则对不上。"
                            : errorText)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                        Button("用网页打开看") { onOpenWeb() }
                            .buttonStyle(.bordered)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(reviews) { review in
                        HStack(alignment: .top, spacing: 10) {
                            if review.avatarUrl.isEmpty {
                                Image(systemName: "person.circle.fill")
                                    .font(.title2)
                                    .foregroundColor(.secondary)
                                    .frame(width: 36, height: 36)
                            } else {
                                CoverImageView(urlString: review.avatarUrl, referer: book.sourceUrl)
                                    .frame(width: 36, height: 36)
                                    .clipShape(Circle())
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 8) {
                                    Text(review.name)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1)
                                    if !review.time.isEmpty {
                                        Text(review.time)
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    if !review.likeCount.isEmpty {
                                        Label(review.likeCount, systemImage: "heart")
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                    }
                                }
                                Text(review.content)
                                    .font(.subheadline)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("本章说")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .task {
            do {
                reviews = try await engine.fetchReviews(book: book, chapter: chapter)
            } catch {
                errorText = error.localizedDescription
            }
            isLoading = false
        }
    }
}
