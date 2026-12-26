import SwiftUI

/// 单个书源在一次搜索中的状态。
struct SearchSourceStatus: Identifiable {
    enum State {
        case searching
        case done(count: Int)
        case failed(message: String)
    }

    let id: String
    let sourceName: String
    var state: State
}

/// 跨书源并行搜索：每个已启用书源一个任务，结果陆续合并进来，
/// 失败的书源单独记下原因，不影响其他书源的结果。
@MainActor
final class SearchSessionModel: ObservableObject {
    @Published private(set) var results: [Book] = []
    @Published private(set) var statuses: [SearchSourceStatus] = []
    @Published private(set) var isSearching = false
    @Published private(set) var page = 1
    @Published private(set) var hasSearched = false

    private var tasks: [Task<Void, Never>] = []
    private var remaining = 0
    private var currentKeyword = ""

    var failedStatuses: [SearchSourceStatus] {
        statuses.filter {
            if case .failed = $0.state { return true }
            return false
        }
    }

    var finishedCount: Int {
        statuses.filter {
            if case .searching = $0.state { return false }
            return true
        }.count
    }

    func search(keyword: String, sources: [BookSourceModel]) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        cancelTasks()
        currentKeyword = trimmed
        page = 1
        results = []
        hasSearched = true
        run(sources: sources)
    }

    func loadMore(sources: [BookSourceModel]) {
        guard hasSearched, !isSearching else { return }
        page += 1
        run(sources: sources)
    }

    func cancel() {
        cancelTasks()
        isSearching = false
    }

    private func cancelTasks() {
        tasks.forEach { $0.cancel() }
        tasks = []
        remaining = 0
    }

    private func run(sources: [BookSourceModel]) {
        let keyword = currentKeyword
        let requestPage = page
        statuses = sources.map {
            SearchSourceStatus(id: $0.bookSourceUrl, sourceName: $0.bookSourceName, state: .searching)
        }
        remaining = sources.count
        isSearching = !sources.isEmpty

        for source in sources {
            let task = Task { [weak self] in
                do {
                    let books = try await SourceEngine.shared.search(
                        source: source, keyword: keyword, page: requestPage)
                    guard let self, !Task.isCancelled else { return }
                    self.merge(books)
                    self.setStatus(id: source.bookSourceUrl, state: .done(count: books.count))
                } catch {
                    guard let self, !Task.isCancelled else { return }
                    self.setStatus(id: source.bookSourceUrl,
                                   state: .failed(message: error.localizedDescription))
                }
                self?.taskFinished()
            }
            tasks.append(task)
        }
    }

    private func merge(_ books: [Book]) {
        let known = Set(results.map { $0.id })
        results.append(contentsOf: books.filter { !known.contains($0.id) })
        results.sort {
            if $0.originOrder != $1.originOrder { return $0.originOrder < $1.originOrder }
            return $0.name.localizedCompare($1.name) == .orderedAscending
        }
    }

    private func setStatus(id: String, state: SearchSourceStatus.State) {
        if let index = statuses.firstIndex(where: { $0.id == id }) {
            statuses[index].state = state
        }
    }

    private func taskFinished() {
        remaining -= 1
        if remaining <= 0 {
            remaining = 0
            isSearching = false
            tasks = []
        }
    }
}

struct SearchView: View {
    @EnvironmentObject private var sourceStore: SourceStore
    @Environment(\.dismiss) private var dismiss

    @StateObject private var session = SearchSessionModel()
    @State private var keyword = ""
    @FocusState private var fieldFocused: Bool
    @AppStorage("searchHistory") private var searchHistoryRaw = ""

    private var enabledSources: [BookSourceModel] {
        sourceStore.sources.filter { $0.enabled }
    }

    private var history: [String] {
        searchHistoryRaw.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 12) {
                    searchField

                    if enabledSources.isEmpty {
                        MD3EmptyState(
                            systemImage: "magnifyingglass",
                            title: "没有启用的书源",
                            message: "先在「我的 → 书源管理」导入并启用书源，再回来搜索。"
                        )
                    } else if !session.hasSearched {
                        historySection
                    } else {
                        statusSection
                        resultSection
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(MD3Color.surface)
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear { fieldFocused = true }
            .onDisappear { session.cancel() }
        }
    }

    // MARK: - 搜索框

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(MD3Color.onSurfaceVariant)
            TextField("书名或作者", text: $keyword)
                .focused($fieldFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .onSubmit { startSearch() }
            if !keyword.isEmpty {
                Button {
                    keyword = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(MD3Color.onSurfaceVariant)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空")
            }
            Button("搜索") { startSearch() }
                .font(.subheadline.weight(.semibold))
                .disabled(keyword.trimmingCharacters(in: .whitespaces).isEmpty || enabledSources.isEmpty)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
        .background(MD3Color.surfaceContainer, in: Capsule())
    }

    private func startSearch() {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        fieldFocused = false
        saveHistory(trimmed)
        session.search(keyword: trimmed, sources: enabledSources)
    }

    // MARK: - 历史记录（真实搜索词，本机保存）

    @ViewBuilder
    private var historySection: some View {
        if history.isEmpty {
            MD3EmptyState(
                systemImage: "magnifyingglass",
                title: "搜一本书试试",
                message: "会同时在 \(enabledSources.count) 个已启用书源里搜索。"
            )
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("搜索历史")
                        .font(.headline)
                    Spacer()
                    Button("清空") { searchHistoryRaw = "" }
                        .font(.footnote)
                }
                MD3FlowLayout(spacing: 8) {
                    ForEach(history, id: \.self) { word in
                        MD3Chip(title: word) {
                            keyword = word
                            startSearch()
                        }
                    }
                }
            }
            .md3Card()
        }
    }

    private func saveHistory(_ word: String) {
        var words = history.filter { $0 != word }
        words.insert(word, at: 0)
        searchHistoryRaw = words.prefix(20).joined(separator: "\n")
    }

    // MARK: - 各书源状态

    @ViewBuilder
    private var statusSection: some View {
        if session.isSearching {
            HStack(spacing: 10) {
                ProgressView()
                Text("正在搜索 \(session.finishedCount) / \(session.statuses.count) 个书源…")
                    .font(.footnote)
                    .foregroundStyle(MD3Color.onSurfaceVariant)
                Spacer()
                Button("停止") { session.cancel() }
                    .font(.footnote.weight(.semibold))
            }
            .md3Card(padding: 14)
        }

        if !session.failedStatuses.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Label("\(session.failedStatuses.count) 个书源搜索失败", systemImage: "exclamationmark.triangle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(MD3Color.error)
                ForEach(session.failedStatuses) { status in
                    if case .failed(let message) = status.state {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(status.sourceName)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(MD3Color.onSurface)
                            Text(message)
                                .font(.caption)
                                .foregroundStyle(MD3Color.onSurfaceVariant)
                        }
                    }
                }
            }
            .md3Card(fill: MD3Color.errorContainer)
        }
    }

    // MARK: - 结果

    @ViewBuilder
    private var resultSection: some View {
        if session.results.isEmpty {
            if !session.isSearching {
                MD3EmptyState(
                    systemImage: "tray",
                    title: "没有搜到结果",
                    message: session.failedStatuses.isEmpty
                        ? "换个关键词，或检查书源是否可用。"
                        : "有书源搜索失败，原因见上方；也可以换个关键词再试。"
                )
            }
        } else {
            ForEach(session.results) { book in
                NavigationLink {
                    BookDetailView(book: book)
                } label: {
                    MD3BookRow(book: book, lines: rowLines(for: book))
                        .md3Card()
                }
                .buttonStyle(.plain)
            }

            if !session.isSearching {
                Button("加载更多（第 \(session.page + 1) 页）") {
                    session.loadMore(sources: enabledSources)
                }
                .buttonStyle(MD3ButtonStyle(kind: .tonal))
                .padding(.vertical, 8)
            }
        }
    }

    private func rowLines(for book: Book) -> [String] {
        var lines: [String] = []
        var meta: [String] = []
        if !book.kind.isEmpty { meta.append(book.kind) }
        if !book.wordCount.isEmpty { meta.append(book.wordCount) }
        if !book.sourceName.isEmpty { meta.append(book.sourceName) }
        if !meta.isEmpty { lines.append(meta.joined(separator: " · ")) }
        if !book.lastChapter.isEmpty { lines.append("最新：\(book.lastChapter)") }
        if !book.intro.isEmpty { lines.append(book.intro) }
        return lines
    }
}
