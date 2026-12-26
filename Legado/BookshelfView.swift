import SwiftUI

struct BookshelfView: View {
    @Binding var selectedTab: AppTab

    @EnvironmentObject private var libraryStore: LibraryStore

    @AppStorage("shelfGridLayout") private var gridLayout = false
    @AppStorage("shelfSortOrder") private var sortOrderRaw = ShelfSortOrder.lastRead.rawValue

    /// nil = 全部；"" = 未分组；其余为分组名。
    @State private var groupFilter: String? = nil
    @State private var showSearch = false
    @State private var detailBook: Book? = nil
    @State private var pendingDelete: ShelfBook? = nil

    enum ShelfSortOrder: String, CaseIterable, Identifiable {
        case lastRead
        case addedAt
        case name
        case unread

        var id: String { rawValue }

        var label: String {
            switch self {
            case .lastRead: return "最近阅读"
            case .addedAt: return "加入时间"
            case .name: return "书名"
            case .unread: return "未读优先"
            }
        }
    }

    private var sortOrder: ShelfSortOrder {
        ShelfSortOrder(rawValue: sortOrderRaw) ?? .lastRead
    }

    private var groupNames: [String] {
        let names = libraryStore.shelf.compactMap { $0.group }
            .filter { !$0.isEmpty }
        return Array(Set(names)).sorted()
    }

    private var hasUngrouped: Bool {
        libraryStore.shelf.contains { ($0.group ?? "").isEmpty }
    }

    private var visibleBooks: [ShelfBook] {
        var books = libraryStore.shelf
        if let groupFilter {
            if groupFilter.isEmpty {
                books = books.filter { ($0.group ?? "").isEmpty }
            } else {
                books = books.filter { $0.group == groupFilter }
            }
        }
        switch sortOrder {
        case .lastRead:
            books.sort {
                ($0.lastReadAt ?? $0.addedAt) > ($1.lastReadAt ?? $1.addedAt)
            }
        case .addedAt:
            books.sort { $0.addedAt > $1.addedAt }
        case .name:
            books.sort { $0.book.name.localizedCompare($1.book.name) == .orderedAscending }
        case .unread:
            books.sort {
                if $0.unreadCount != $1.unreadCount { return $0.unreadCount > $1.unreadCount }
                return ($0.lastReadAt ?? $0.addedAt) > ($1.lastReadAt ?? $1.addedAt)
            }
        }
        return books
    }

    var body: some View {
        NavigationStack {
            Group {
                if libraryStore.shelf.isEmpty {
                    ScrollView {
                        MD3EmptyState(
                            systemImage: "books.vertical",
                            title: "书架还是空的",
                            message: "去发现页逛逛，或搜索想看的书加入书架。",
                            primaryTitle: "去发现",
                            primaryAction: { selectedTab = .explore },
                            secondaryTitle: "搜索书籍",
                            secondaryAction: { showSearch = true }
                        )
                    }
                } else {
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            if !groupNames.isEmpty {
                                groupFilterBar
                            }
                            if visibleBooks.isEmpty {
                                MD3EmptyState(
                                    systemImage: "folder",
                                    title: "这个分组里没有书",
                                    message: "换个分组看看，或把书移到这个分组。"
                                )
                            } else if gridLayout {
                                gridContent
                            } else {
                                listContent
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                }
            }
            .background(MD3Color.surface)
            .navigationTitle("书架")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showSearch = true
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .accessibilityLabel("搜索")
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Picker("排序", selection: $sortOrderRaw) {
                            ForEach(ShelfSortOrder.allCases) { order in
                                Text(order.label).tag(order.rawValue)
                            }
                        }
                        Divider()
                        Button {
                            gridLayout.toggle()
                        } label: {
                            Label(gridLayout ? "列表布局" : "网格布局",
                                  systemImage: gridLayout ? "list.bullet" : "square.grid.2x2")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("书架选项")
                }
            }
            .navigationDestination(isPresented: Binding(
                get: { detailBook != nil },
                set: { if !$0 { detailBook = nil } }
            )) {
                if let detailBook {
                    BookDetailView(book: detailBook)
                }
            }
            .sheet(isPresented: $showSearch) {
                SearchView()
            }
            .alert("移出书架", isPresented: deleteAlertBinding) {
                Button("取消", role: .cancel) { pendingDelete = nil }
                Button("移出", role: .destructive) {
                    if let pendingDelete {
                        libraryStore.remove(bookId: pendingDelete.book.id)
                    }
                    pendingDelete = nil
                }
            } message: {
                Text("确定把《\(pendingDelete?.book.name ?? "")》移出书架吗？阅读进度会一并删除。")
            }
        }
    }

    private var deleteAlertBinding: Binding<Bool> {
        Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        )
    }

    // MARK: - 分组筛选

    private var groupFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                MD3Chip(title: "全部", selected: groupFilter == nil) {
                    groupFilter = nil
                }
                ForEach(groupNames, id: \.self) { name in
                    MD3Chip(title: name, selected: groupFilter == name) {
                        groupFilter = name
                    }
                }
                if hasUngrouped {
                    MD3Chip(title: "未分组", selected: groupFilter == "") {
                        groupFilter = ""
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: - 列表 / 网格

    private var listContent: some View {
        ForEach(visibleBooks) { shelfBook in
            NavigationLink {
                destination(for: shelfBook)
            } label: {
                VStack(alignment: .leading, spacing: 10) {
                    MD3BookRow(book: shelfBook.book,
                               lines: rowLines(for: shelfBook),
                               badge: shelfBook.unreadCount)
                    if shelfBook.readProgress > 0 {
                        MD3ProgressBar(value: shelfBook.readProgress)
                    }
                }
                .md3Card()
            }
            .buttonStyle(.plain)
            .contextMenu { contextMenuItems(for: shelfBook) }
        }
    }

    private var gridContent: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 16)],
                  spacing: 20) {
            ForEach(visibleBooks) { shelfBook in
                NavigationLink {
                    destination(for: shelfBook)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        ZStack(alignment: .topTrailing) {
                            CoverImage(urlString: shelfBook.book.coverUrl,
                                       title: shelfBook.book.name,
                                       width: 96, height: 134)
                            UnreadBadge(count: shelfBook.unreadCount)
                                .offset(x: 6, y: -6)
                        }
                        Text(shelfBook.book.name)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(MD3Color.onSurface)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if shelfBook.unreadCount > 0 {
                            Text("\(shelfBook.unreadCount) 章未读")
                                .font(.caption)
                                .foregroundStyle(MD3Color.onSurfaceVariant)
                        }
                    }
                    .frame(width: 96, alignment: .leading)
                }
                .buttonStyle(.plain)
                .contextMenu { contextMenuItems(for: shelfBook) }
            }
        }
        .padding(.top, 4)
    }

    @ViewBuilder
    private func contextMenuItems(for shelfBook: ShelfBook) -> some View {
        Button {
            detailBook = shelfBook.book
        } label: {
            Label("查看详情", systemImage: "info.circle")
        }
        Button(role: .destructive) {
            pendingDelete = shelfBook
        } label: {
            Label("移出书架", systemImage: "trash")
        }
    }

    /// 有目录直接进阅读器续读；目录为空先去详情页拉目录。
    @ViewBuilder
    private func destination(for shelfBook: ShelfBook) -> some View {
        if shelfBook.chapters.isEmpty {
            BookDetailView(book: shelfBook.book)
        } else {
            ReaderView(book: shelfBook.book,
                       chapters: shelfBook.chapters,
                       initialIndex: shelfBook.readChapterIndex)
        }
    }

    private func rowLines(for shelfBook: ShelfBook) -> [String] {
        var lines: [String] = []
        let latest = shelfBook.lastChapterTitle ?? shelfBook.book.lastChapter
        if !latest.isEmpty {
            lines.append("最新：\(latest)")
        }
        if !shelfBook.chapters.isEmpty {
            let current = min(shelfBook.readChapterIndex + 1, shelfBook.chapters.count)
            var progress = "读到第 \(current) / \(shelfBook.chapters.count) 章"
            if shelfBook.unreadCount > 0 {
                progress += " · \(shelfBook.unreadCount) 章未读"
            }
            lines.append(progress)
        } else if shelfBook.unreadCount > 0 {
            lines.append("\(shelfBook.unreadCount) 章未读")
        }
        if let lastReadAt = shelfBook.lastReadAt {
            lines.append("上次阅读 \(MD3Format.dateTime(lastReadAt))")
        }
        return lines
    }
}
