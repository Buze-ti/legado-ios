import SwiftUI

/// 发现：照安卓 Legado，先列出带发现页的书源，点进去是该源的分类与书单。
struct ExploreView: View {
    @EnvironmentObject var sourceStore: SourceStore
    @State private var showSearch = false

    private var exploreSources: [LegadoSource] {
        // yck2027 很多源 enabledExplore=false 但带 exploreUrl，
        // 只按 enabledExplore 过滤会让发现页空无一物。
        sourceStore.sources.filter {
            $0.enabled && ($0.enabledExplore
                || !$0.exploreUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if sourceStore.sources.isEmpty {
                    ScrollView {
                        EmptyStateView(
                            icon: "tray.and.arrow.down",
                            title: "还没有书源",
                            message: "到「我的 → 书源管理」导入书源后，\n这里会列出带发现页的书源。"
                        )
                    }
                } else if exploreSources.isEmpty {
                    ScrollView {
                        EmptyStateView(
                            icon: "safari",
                            title: "没有带发现页的书源",
                            message: "已导入的书源都没开发现页，\n可以用右上角搜索找书。"
                        )
                    }
                } else {
                    List(exploreSources) { source in
                        NavigationLink(destination: ExploreSourceView(source: source)) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(source.bookSourceName)
                                    .foregroundColor(.primary)
                                if !source.bookSourceGroup.isEmpty {
                                    Text(source.bookSourceGroup)
                                        .font(.caption)
                                        .foregroundColor(Theme.secondaryText)
                                }
                                Text(source.bookSourceUrl)
                                    .font(.caption2)
                                    .foregroundColor(Theme.secondaryText)
                                    .lineLimit(1)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .background(Theme.pageBackground)
            .navigationTitle("发现")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showSearch = true
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                }
            }
            .sheet(isPresented: $showSearch) {
                SearchView()
                    .environmentObject(sourceStore)
            }
        }
    }
}

/// 单个书源的发现页：分类 chips + 书单，滚动到底自动翻页。
struct ExploreSourceView: View {
    @EnvironmentObject var sourceStore: SourceStore
    let source: LegadoSource
    @State private var categories: [ExploreCategory] = []
    @State private var selected: ExploreCategory?
    @State private var books: [Book] = []
    @State private var page = 1
    @State private var isLoading = false
    @State private var errorMessage = ""
    @State private var loaded = false

    var body: some View {
        VStack(spacing: 0) {
            if !categories.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(categories.filter { !$0.isGroup }) { category in
                            Button {
                                selected = category
                                Task { await loadBooks(reset: true) }
                            } label: {
                                Text(category.title)
                                    .font(.subheadline)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(
                                        selected?.id == category.id
                                            ? Theme.accent
                                            : Color.gray.opacity(0.12)
                                    )
                                    .foregroundColor(
                                        selected?.id == category.id ? .white : .primary
                                    )
                                    .cornerRadius(16)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                }
                Divider()
            }

            if isLoading && books.isEmpty {
                Spacer()
                ProgressView("加载中…")
                Spacer()
            } else if !errorMessage.isEmpty && books.isEmpty {
                EmptyStateView(
                    icon: "exclamationmark.triangle",
                    title: "加载失败",
                    message: errorMessage
                )
                Button("重试") {
                    Task {
                        if categories.isEmpty {
                            await loadCategories()
                        } else {
                            await loadBooks(reset: true)
                        }
                    }
                }
                .buttonStyle(.bordered)
                Spacer()
            } else if loaded && books.isEmpty {
                EmptyStateView(
                    icon: "safari",
                    title: "这个分类没有书",
                    message: "换个分类试试。"
                )
                Spacer()
            } else {
                List {
                    ForEach(books) { book in
                        NavigationLink(destination: BookDetailView(book: book)) {
                            BookRowView(book: book)
                        }
                    }
                    if !books.isEmpty {
                        HStack {
                            Spacer()
                            if isLoading {
                                ProgressView()
                            } else {
                                Button("加载更多") {
                                    Task { await loadBooks(reset: false) }
                                }
                                .foregroundColor(Theme.accent)
                            }
                            Spacer()
                        }
                        .onAppear {
                            if !isLoading {
                                Task { await loadBooks(reset: false) }
                            }
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
        .background(Theme.pageBackground)
        .navigationTitle(source.bookSourceName)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if !loaded { await loadCategories() }
        }
    }

    private func loadCategories() async {
        isLoading = true
        errorMessage = ""
        do {
            categories = try await sourceStore.engine(for: source).exploreCategories()
            selected = categories.first { !$0.isGroup }
            loaded = true
            isLoading = false
            if selected != nil {
                await loadBooks(reset: true)
            }
        } catch {
            errorMessage = error.localizedDescription
            loaded = true
            isLoading = false
        }
    }

    private func loadBooks(reset: Bool) async {
        guard let category = selected, !isLoading else { return }
        isLoading = true
        if reset {
            page = 1
            books = []
        }
        do {
            let result = try await sourceStore.engine(for: source)
                .exploreBooks(category: category, page: page)
            if reset {
                books = result
            } else {
                let known = Set(books.map { $0.id })
                books.append(contentsOf: result.filter { !known.contains($0.id) })
            }
            if !result.isEmpty { page += 1 }
            errorMessage = ""
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}
