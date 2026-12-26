import SwiftUI

/// 书架：照安卓 Legado 的列表样式——封面 + 书名 + 作者 + 最新章节 + 未读数。
/// 点书直接进阅读器（目录已缓存时），长按看详情/删除。
struct BookshelfView: View {
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var sourceStore: SourceStore
    @State private var showSearch = false
    @State private var sortMode: SortMode = .lastRead
    @State private var isRefreshing = false
    @State private var notice = ""

    enum SortMode: String, CaseIterable {
        case lastRead = "最近阅读"
        case added = "加入时间"
        case title = "书名"
    }

    private var sortedBooks: [Book] {
        switch sortMode {
        case .lastRead:
            return store.shelfBooks.sorted {
                ($0.lastReadAt ?? $0.addedAt) > ($1.lastReadAt ?? $1.addedAt)
            }
        case .added:
            return store.shelfBooks.sorted { $0.addedAt > $1.addedAt }
        case .title:
            return store.shelfBooks.sorted { $0.title < $1.title }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if store.shelfBooks.isEmpty {
                    ScrollView {
                        EmptyStateView(
                            icon: "books.vertical",
                            title: "书架是空的",
                            message: "先到「我的 → 书源管理」导入书源，\n再从发现或搜索里找书加入书架。"
                        )
                    }
                } else {
                    List {
                        ForEach(sortedBooks) { book in
                            NavigationLink(destination: destination(for: book)) {
                                shelfRow(book)
                            }
                            .contextMenu {
                                NavigationLink(destination: BookDetailView(book: book)) {
                                    Label("书籍详情", systemImage: "info.circle")
                                }
                                Button(role: .destructive) {
                                    store.removeFromShelf(id: book.id)
                                } label: {
                                    Label("移出书架", systemImage: "trash")
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    store.removeFromShelf(id: book.id)
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .background(Theme.pageBackground)
            .navigationTitle("书架")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showSearch = true
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Picker("排序", selection: $sortMode) {
                            ForEach(SortMode.allCases, id: \.self) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        Divider()
                        Button {
                            Task { await refreshAll() }
                        } label: {
                            Label("刷新全部目录", systemImage: "arrow.clockwise")
                        }
                        .disabled(store.shelfBooks.isEmpty || isRefreshing)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .sheet(isPresented: $showSearch) {
                SearchView()
                    .environmentObject(sourceStore)
                    .environmentObject(store)
            }
            .alert("提示", isPresented: Binding(
                get: { !notice.isEmpty },
                set: { if !$0 { notice = "" } }
            )) {
                Button("好", role: .cancel) { notice = "" }
            } message: {
                Text(notice)
            }
            .overlay {
                if isRefreshing {
                    ProgressView("刷新目录中…")
                        .padding()
                        .background(Theme.cardBackground)
                        .cornerRadius(12)
                        .shadow(radius: 8)
                }
            }
        }
    }

    @ViewBuilder
    private func destination(for book: Book) -> some View {
        if book.chapters.isEmpty {
            BookDetailView(book: book)
        } else {
            ReaderView(
                book: book,
                chapterIndex: min(book.lastReadChapterIndex,
                                   max(book.chapters.count - 1, 0))
            )
        }
    }

    private func unreadCount(_ book: Book) -> Int {
        guard !book.chapters.isEmpty else { return 0 }
        return max(book.chapters.count - 1 - book.lastReadChapterIndex, 0)
    }

    private func shelfRow(_ book: Book) -> some View {
        HStack(spacing: 12) {
            BookCoverView(book: book, width: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text(book.title)
                    .font(.headline)
                    .lineLimit(1)
                if !book.author.isEmpty {
                    Text(book.author)
                        .font(.caption)
                        .foregroundColor(Theme.secondaryText)
                        .lineLimit(1)
                }
                if !book.lastChapterTitle.isEmpty {
                    Text("最新：\(book.lastChapterTitle)")
                        .font(.caption)
                        .foregroundColor(Theme.secondaryText)
                        .lineLimit(1)
                } else if !book.chapters.isEmpty {
                    Text("共 \(book.chapters.count) 章")
                        .font(.caption)
                        .foregroundColor(Theme.secondaryText)
                }
                if book.progress > 0 {
                    ProgressView(value: min(book.progress, 1))
                        .tint(Theme.accent)
                }
            }
            Spacer()
            let unread = unreadCount(book)
            if unread > 0 {
                Text("\(unread)")
                    .font(.caption2.bold())
                    .foregroundColor(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Theme.accent)
                    .cornerRadius(9)
            }
        }
        .padding(.vertical, 4)
    }

    /// 逐本刷新目录（Legado 书架下拉刷新的等价操作，第一版串行跑）。
    private func refreshAll() async {
        isRefreshing = true
        var updated = 0
        var failed = 0
        for book in store.shelfBooks {
            guard let source = sourceStore.sources.first(where: {
                $0.bookSourceUrl == book.sourceUrl
            }) else {
                failed += 1
                continue
            }
            do {
                let detail = try await sourceStore.engine(for: source)
                    .fetchBookDetail(book)
                var merged = detail
                merged.progress = book.progress
                merged.lastReadChapterIndex = book.lastReadChapterIndex
                merged.lastReadAt = book.lastReadAt
                merged.addedAt = book.addedAt
                merged.inShelf = true
                store.update(merged)
                updated += 1
            } catch {
                failed += 1
            }
        }
        isRefreshing = false
        notice = failed == 0
            ? "已刷新 \(updated) 本书的目录"
            : "刷新完成：成功 \(updated) 本，失败 \(failed) 本"
    }
}
