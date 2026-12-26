import SwiftUI

struct ExploreView: View {
    @Binding var selectedTab: AppTab

    @EnvironmentObject private var sourceStore: SourceStore
    @State private var showSearch = false

    private var enabledSources: [BookSourceModel] {
        sourceStore.sources.filter { $0.enabled }
    }

    var body: some View {
        NavigationStack {
            Group {
                if sourceStore.sources.isEmpty {
                    ScrollView {
                        MD3EmptyState(
                            systemImage: "safari",
                            title: "还没有书源",
                            message: "先导入书源，发现页才能按书源的分类逛书。",
                            primaryTitle: "去导入书源",
                            primaryAction: { selectedTab = .profile }
                        )
                    }
                } else if enabledSources.isEmpty {
                    ScrollView {
                        MD3EmptyState(
                            systemImage: "safari",
                            title: "没有启用的书源",
                            message: "在「我的 → 书源管理」里启用至少一个书源。",
                            primaryTitle: "去书源管理",
                            primaryAction: { selectedTab = .profile }
                        )
                    }
                } else {
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            ForEach(enabledSources) { source in
                                sourceCard(source)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                }
            }
            .background(MD3Color.surface)
            .navigationTitle("发现")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showSearch = true
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .accessibilityLabel("搜索")
                }
            }
            .sheet(isPresented: $showSearch) {
                SearchView()
            }
        }
    }

    @ViewBuilder
    private func sourceCard(_ source: BookSourceModel) -> some View {
        let hasExplore = !(source.exploreUrl ?? "").isEmpty
        if hasExplore {
            NavigationLink {
                ExploreCategoryView(source: source)
            } label: {
                sourceRow(source, hasExplore: true)
                    .md3Card()
            }
            .buttonStyle(.plain)
        } else {
            sourceRow(source, hasExplore: false)
                .md3Card()
                .opacity(0.55)
        }
    }

    private func sourceRow(_ source: BookSourceModel, hasExplore: Bool) -> some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: MD3Radius.medium, style: .continuous)
                    .fill(MD3Color.primaryContainer)
                    .frame(width: 48, height: 48)
                Text(String(source.bookSourceName.prefix(1)))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(MD3Color.primary)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(source.bookSourceName)
                    .font(.headline)
                    .foregroundStyle(MD3Color.onSurface)
                    .lineLimit(1)
                Text(hasExplore
                     ? (source.bookSourceGroup?.isEmpty == false ? source.bookSourceGroup! : "点击浏览分类")
                     : "此书源没有发现页")
                    .font(.footnote)
                    .foregroundStyle(MD3Color.onSurfaceVariant)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if hasExplore {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(MD3Color.onSurfaceVariant)
            }
        }
        .contentShape(Rectangle())
    }
}

// MARK: - 单个书源的发现分类

struct ExploreCategoryView: View {
    let source: BookSourceModel

    @State private var categories: [(title: String, url: String)] = []
    @State private var selectedURL: String? = nil
    @State private var didLoadCategories = false

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                if !categories.isEmpty {
                    MD3FlowLayout(spacing: 8) {
                        ForEach(Array(categories.enumerated()), id: \.offset) { _, category in
                            MD3Chip(title: category.title,
                                    selected: selectedURL == category.url) {
                                selectedURL = category.url
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if let selectedURL {
                    ExploreBookListView(source: source, url: selectedURL)
                        .id(selectedURL)
                } else if didLoadCategories {
                    MD3EmptyState(
                        systemImage: "square.grid.2x2",
                        title: "这个书源没有发现分类",
                        message: "可以改用搜索找书。"
                    )
                } else {
                    MD3LoadingView(text: "正在读取发现分类…")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(MD3Color.surface)
        .navigationTitle(source.bookSourceName)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !didLoadCategories else { return }
            didLoadCategories = true
            categories = SourceEngine.shared.exploreCategories(source: source)
            if let first = categories.first {
                selectedURL = first.url
            } else if let exploreUrl = source.exploreUrl, !exploreUrl.isEmpty {
                // 没有分类但有发现地址：直接按发现地址拉书单。
                selectedURL = exploreUrl
            }
        }
    }
}

// MARK: - 分类书单（翻页）

struct ExploreBookListView: View {
    let source: BookSourceModel
    let url: String

    @State private var books: [Book] = []
    @State private var page = 1
    @State private var isLoading = false
    @State private var errorMessage: String? = nil
    @State private var reachedEnd = false
    @State private var didLoadFirstPage = false

    var body: some View {
        VStack(spacing: 12) {
            if books.isEmpty, isLoading {
                MD3LoadingView(text: "正在加载书单…")
            } else if books.isEmpty, let errorMessage {
                MD3ErrorView(message: errorMessage) {
                    Task { await load(reset: true) }
                }
            } else if books.isEmpty, didLoadFirstPage {
                MD3EmptyState(
                    systemImage: "tray",
                    title: "这个分类暂时没有书",
                    message: "换个分类看看。"
                )
            } else {
                ForEach(books) { book in
                    NavigationLink {
                        BookDetailView(book: book)
                    } label: {
                        MD3BookRow(book: book, lines: rowLines(for: book))
                            .md3Card()
                    }
                    .buttonStyle(.plain)
                }
                footer
            }
        }
        .task {
            if !didLoadFirstPage {
                await load(reset: true)
            }
        }
    }

    @ViewBuilder
    private var footer: some View {
        if isLoading {
            HStack(spacing: 8) {
                ProgressView()
                Text("加载中…")
                    .font(.footnote)
                    .foregroundStyle(MD3Color.onSurfaceVariant)
            }
            .padding(.vertical, 12)
        } else if let errorMessage {
            VStack(spacing: 8) {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(MD3Color.error)
                    .multilineTextAlignment(.center)
                Button("重试加载") {
                    Task { await load(reset: false) }
                }
                .buttonStyle(MD3ButtonStyle(kind: .tonal))
            }
            .padding(.vertical, 8)
        } else if reachedEnd {
            Text("已经到底了")
                .font(.footnote)
                .foregroundStyle(MD3Color.onSurfaceVariant)
                .padding(.vertical, 12)
        } else if !books.isEmpty {
            Button("加载更多") {
                Task { await load(reset: false) }
            }
            .buttonStyle(MD3ButtonStyle(kind: .tonal))
            .padding(.vertical, 8)
            .onAppear {
                // 滚到底部自动翻下一页，按钮保留作兜底。
                Task { await load(reset: false) }
            }
        }
    }

    private func rowLines(for book: Book) -> [String] {
        var lines: [String] = []
        if !book.kind.isEmpty { lines.append(book.kind) }
        if !book.lastChapter.isEmpty { lines.append("最新：\(book.lastChapter)") }
        if !book.intro.isEmpty { lines.append(book.intro) }
        return lines
    }

    @MainActor
    private func load(reset: Bool) async {
        guard !isLoading else { return }
        if reset {
            page = 1
            reachedEnd = false
        } else if reachedEnd {
            return
        }
        isLoading = true
        errorMessage = nil
        do {
            let result = try await SourceEngine.shared.explore(source: source, url: url, page: page)
            var appendedCount = result.count
            if reset {
                books = result
            } else {
                let known = Set(books.map { $0.id })
                let fresh = result.filter { !known.contains($0.id) }
                appendedCount = fresh.count
                books.append(contentsOf: fresh)
            }
            didLoadFirstPage = true
            // 返回空页、或整页都是已有的书（书源忽略页码）都算到底，
            // 避免自动翻页对着同一个书源无限请求。
            if result.isEmpty || appendedCount == 0 {
                reachedEnd = true
            } else {
                page += 1
            }
        } catch {
            errorMessage = error.localizedDescription
            didLoadFirstPage = true
        }
        isLoading = false
    }
}
