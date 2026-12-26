import SwiftUI

/// 书籍详情：进入先 bookInfo 补全信息、再 toc 拉目录；
/// 可加入书架，也可不入书架直接阅读。
struct BookDetailView: View {
    @EnvironmentObject private var sourceStore: SourceStore
    @EnvironmentObject private var libraryStore: LibraryStore

    @State private var book: Book
    @State private var chapters: [Chapter] = []
    @State private var isLoadingInfo = false
    @State private var isLoadingToc = false
    @State private var errorMessage: String? = nil
    @State private var didLoad = false
    @State private var introExpanded = false
    @State private var tocReversed = false
    @State private var showReader = false
    @State private var readerIndex = 0
    @State private var showChangeSourceAlert = false

    init(book: Book) {
        _book = State(initialValue: book)
    }

    private var source: BookSourceModel? {
        sourceStore.sources.first { $0.bookSourceUrl == book.sourceUrl }
    }

    private var shelfBook: ShelfBook? {
        libraryStore.shelf.first { $0.book.id == book.id }
    }

    private var inShelf: Bool {
        libraryStore.contains(bookId: book.id)
    }

    private var displayedChapters: [Chapter] {
        tocReversed ? Array(chapters.reversed()) : chapters
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                headerCard
                actionButtons
                if let errorMessage {
                    errorBanner(errorMessage)
                }
                if !book.intro.isEmpty {
                    introCard
                }
                tocSection
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(MD3Color.surface)
        .navigationTitle("书籍详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    Task { await load(force: true) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(isLoadingInfo || isLoadingToc)
                .accessibilityLabel("刷新详情和目录")
            }
        }
        .navigationDestination(isPresented: $showReader) {
            ReaderView(book: book, chapters: chapters, initialIndex: readerIndex)
        }
        .alert("换源", isPresented: $showChangeSourceAlert) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text("换源功能还没有实现。当前书源：\(book.sourceName.isEmpty ? "未知" : book.sourceName)。")
        }
        .task {
            await load(force: false)
        }
    }

    // MARK: - 头部

    private var headerCard: some View {
        HStack(alignment: .top, spacing: 16) {
            CoverImage(urlString: book.coverUrl, title: book.name,
                       width: 96, height: 134)
            VStack(alignment: .leading, spacing: 6) {
                Text(book.name.isEmpty ? "未命名" : book.name)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(MD3Color.onSurface)
                if !book.author.isEmpty {
                    Text(book.author)
                        .font(.subheadline)
                        .foregroundStyle(MD3Color.onSurfaceVariant)
                }
                MD3FlowLayout(spacing: 6) {
                    ForEach(metaChips, id: \.self) { chip in
                        MD3InfoChip(title: chip)
                    }
                }
                if !book.lastChapter.isEmpty {
                    Text("最新章节：\(book.lastChapter)")
                        .font(.footnote)
                        .foregroundStyle(MD3Color.onSurfaceVariant)
                        .lineLimit(2)
                }
                if isLoadingInfo {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("正在补全书籍信息…")
                            .font(.caption)
                            .foregroundStyle(MD3Color.onSurfaceVariant)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .md3Card(padding: 18, cornerRadius: MD3Radius.extraLarge)
    }

    private var metaChips: [String] {
        var chips: [String] = []
        let kinds = book.kind
            .split(whereSeparator: { ",，/、| ".contains($0) })
            .map(String.init)
            .filter { !$0.isEmpty }
        chips.append(contentsOf: kinds.prefix(3))
        if !book.wordCount.isEmpty { chips.append(book.wordCount) }
        if !book.sourceName.isEmpty { chips.append(book.sourceName) }
        return chips
    }

    // MARK: - 操作按钮

    private var actionButtons: some View {
        HStack(spacing: 10) {
            Button {
                readerIndex = shelfBook?.readChapterIndex ?? 0
                showReader = true
            } label: {
                Label(shelfBook != nil && (shelfBook?.readChapterIndex ?? 0) > 0 ? "继续阅读" : "开始阅读",
                      systemImage: "book")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(MD3ButtonStyle(kind: .filled))
            .disabled(chapters.isEmpty)

            if inShelf {
                Button {
                    libraryStore.remove(bookId: book.id)
                } label: {
                    Label("已在书架", systemImage: "checkmark")
                }
                .buttonStyle(MD3ButtonStyle(kind: .tonal))
            } else {
                Button {
                    libraryStore.add(book, chapters: chapters)
                } label: {
                    Label("加入书架", systemImage: "plus")
                }
                .buttonStyle(MD3ButtonStyle(kind: .tonal))
            }

            Button {
                showChangeSourceAlert = true
            } label: {
                Label("换源", systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(MD3ButtonStyle(kind: .outlined))
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(MD3Color.error)
            VStack(alignment: .leading, spacing: 6) {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(MD3Color.onSurface)
                Button("重试") {
                    Task { await load(force: true) }
                }
                .font(.footnote.weight(.semibold))
            }
            Spacer(minLength: 0)
        }
        .md3Card(padding: 14, fill: MD3Color.errorContainer)
    }

    private var introCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("简介")
                .font(.headline)
            Text(book.intro)
                .font(.subheadline)
                .foregroundStyle(MD3Color.onSurfaceVariant)
                .lineLimit(introExpanded ? nil : 4)
            if book.intro.count > 120 {
                Button(introExpanded ? "收起" : "展开") {
                    introExpanded.toggle()
                }
                .font(.footnote.weight(.semibold))
            }
        }
        .md3Card()
    }

    // MARK: - 目录

    @ViewBuilder
    private var tocSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("目录")
                    .font(.headline)
                if !chapters.isEmpty {
                    Text("共 \(chapters.count) 章")
                        .font(.footnote)
                        .foregroundStyle(MD3Color.onSurfaceVariant)
                }
                Spacer()
                if isLoadingToc {
                    ProgressView().controlSize(.small)
                } else if chapters.count > 1 {
                    Button {
                        tocReversed.toggle()
                    } label: {
                        Label(tocReversed ? "正序" : "倒序",
                              systemImage: "arrow.up.arrow.down")
                            .font(.footnote.weight(.semibold))
                    }
                }
            }

            if chapters.isEmpty {
                if isLoadingToc {
                    Text("正在加载目录…")
                        .font(.subheadline)
                        .foregroundStyle(MD3Color.onSurfaceVariant)
                        .padding(.vertical, 12)
                } else {
                    Text("还没有目录。点右上角刷新，或检查书源是否可用。")
                        .font(.subheadline)
                        .foregroundStyle(MD3Color.onSurfaceVariant)
                        .padding(.vertical, 12)
                }
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(displayedChapters) { chapter in
                        chapterRow(chapter)
                        if chapter.id != displayedChapters.last?.id {
                            Divider().padding(.leading, 4)
                        }
                    }
                }
            }
        }
        .md3Card()
    }

    @ViewBuilder
    private func chapterRow(_ chapter: Chapter) -> some View {
        if chapter.isVolume {
            HStack(spacing: 8) {
                Image(systemName: "folder")
                    .font(.footnote)
                    .foregroundStyle(MD3Color.primary)
                Text(chapter.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(MD3Color.onSurface)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 4)
        } else {
            Button {
                if let index = chapters.firstIndex(where: { $0.id == chapter.id }) {
                    readerIndex = index
                    showReader = true
                }
            } label: {
                HStack(spacing: 8) {
                    Text(chapter.title)
                        .font(.subheadline)
                        .foregroundStyle(isCurrentChapter(chapter)
                                         ? MD3Color.primary
                                         : MD3Color.onSurface)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if isCurrentChapter(chapter) {
                        Text("读到这里")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(MD3Color.primary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(MD3Color.primaryContainer, in: Capsule())
                    }
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func isCurrentChapter(_ chapter: Chapter) -> Bool {
        guard let shelfBook,
              chapters.indices.contains(shelfBook.readChapterIndex) else {
            return false
        }
        return chapters[shelfBook.readChapterIndex].id == chapter.id
    }

    // MARK: - 加载

    @MainActor
    private func load(force: Bool) async {
        if didLoad, !force { return }
        didLoad = true

        // 书架里已有目录时先展示，拉到新的再替换。
        if chapters.isEmpty, let shelfBook, !shelfBook.chapters.isEmpty {
            chapters = shelfBook.chapters
        }

        guard let source else {
            errorMessage = "找不到这本书的书源（\(book.sourceName.isEmpty ? book.sourceUrl : book.sourceName)），可能已被删除。"
            return
        }

        errorMessage = nil
        isLoadingInfo = true
        do {
            let info = try await SourceEngine.shared.bookInfo(source: source, book: book)
            book = merged(original: book, info: info)
        } catch {
            errorMessage = "书籍信息加载失败：\(error.localizedDescription)"
        }
        isLoadingInfo = false

        isLoadingToc = true
        do {
            let toc = try await SourceEngine.shared.toc(source: source, book: book)
            if !toc.isEmpty {
                chapters = toc
                if inShelf {
                    libraryStore.updateChapters(bookId: book.id, chapters: toc)
                }
            } else if chapters.isEmpty {
                errorMessage = (errorMessage.map { $0 + "\n" } ?? "") + "目录为空，书源没有返回章节。"
            }
        } catch {
            let tocError = "目录加载失败：\(error.localizedDescription)"
            errorMessage = errorMessage.map { $0 + "\n" + tocError } ?? tocError
        }
        isLoadingToc = false
    }

    /// bookInfo 返回的空字段不覆盖已有信息。
    private func merged(original: Book, info: Book) -> Book {
        var result = info
        if result.name.isEmpty { result.name = original.name }
        if result.author.isEmpty { result.author = original.author }
        if result.coverUrl.isEmpty { result.coverUrl = original.coverUrl }
        if result.intro.isEmpty { result.intro = original.intro }
        if result.kind.isEmpty { result.kind = original.kind }
        if result.lastChapter.isEmpty { result.lastChapter = original.lastChapter }
        if result.wordCount.isEmpty { result.wordCount = original.wordCount }
        if result.bookUrl.isEmpty { result.bookUrl = original.bookUrl }
        if result.tocUrl == nil || result.tocUrl?.isEmpty == true {
            result.tocUrl = original.tocUrl
        }
        if result.sourceUrl.isEmpty { result.sourceUrl = original.sourceUrl }
        if result.sourceName.isEmpty { result.sourceName = original.sourceName }
        return result
    }
}
