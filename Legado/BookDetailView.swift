import SwiftUI

struct BookDetailView: View {
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var sourceStore: SourceStore
    @State var book: Book
    @State private var isLoading = false
    @State private var errorMessage = ""
    @State private var loaded = false

    init(book: Book) {
        _book = State(initialValue: book)
    }

    private var inShelf: Bool { store.isInShelf(book) }
    private var shelfBook: Book? { store.shelfBook(id: book.id) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 14) {
                    BookCoverView(book: book, width: 96)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(book.title).font(.title3.bold())
                        if !book.author.isEmpty {
                            Text(book.author)
                                .font(.subheadline)
                                .foregroundColor(Theme.secondaryText)
                        }
                        Text([book.category, book.status, book.wordCountText]
                            .filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption)
                            .foregroundColor(Theme.secondaryText)
                        Text(book.sourceName)
                            .font(.caption)
                            .foregroundColor(Theme.accent)
                        if !book.lastChapterTitle.isEmpty {
                            Text("最新：\(book.lastChapterTitle)")
                                .font(.caption)
                                .foregroundColor(Theme.secondaryText)
                                .lineLimit(2)
                        }
                    }
                    Spacer()
                }

                HStack(spacing: 12) {
                    Button {
                        if inShelf {
                            store.removeFromShelf(id: book.id)
                        } else {
                            store.addToShelf(book)
                        }
                    } label: {
                        Label(inShelf ? "已在书架" : "加入书架",
                              systemImage: inShelf ? "checkmark" : "plus")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    if !book.chapters.isEmpty {
                        let startIndex = min(
                            shelfBook?.lastReadChapterIndex ?? 0,
                            max(book.chapters.count - 1, 0)
                        )
                        NavigationLink(
                            destination: ReaderView(book: book, chapterIndex: startIndex)
                        ) {
                            Text((shelfBook?.progress ?? 0) > 0 ? "继续阅读" : "开始阅读")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.accent)
                    }
                }

                if !book.intro.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionHeaderView(title: "简介")
                        Text(book.intro)
                            .font(.subheadline)
                            .foregroundColor(.primary)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    SectionHeaderView(title: "目录（\(book.chapters.count)）")
                    if isLoading {
                        HStack {
                            ProgressView()
                            Text("加载目录中…")
                                .font(.subheadline)
                                .foregroundColor(Theme.secondaryText)
                        }
                        .padding(.vertical, 12)
                    } else if !errorMessage.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(errorMessage)
                                .font(.subheadline)
                                .foregroundColor(.red)
                            Button("重试") { Task { await loadDetail() } }
                                .buttonStyle(.bordered)
                        }
                    } else if book.chapters.isEmpty {
                        Text("暂无目录")
                            .font(.subheadline)
                            .foregroundColor(Theme.secondaryText)
                    } else {
                        ForEach(Array(book.chapters.enumerated()), id: \.offset) { pair in
                            NavigationLink(
                                destination: ReaderView(book: book, chapterIndex: pair.offset)
                            ) {
                                HStack {
                                    Text(pair.element.title)
                                        .font(.subheadline)
                                        .foregroundColor(
                                            pair.offset == (shelfBook?.lastReadChapterIndex ?? -1)
                                                ? Theme.accent : .primary
                                        )
                                        .lineLimit(1)
                                    Spacer()
                                    if pair.element.isVolume {
                                        Text("卷")
                                            .font(.caption2)
                                            .foregroundColor(Theme.secondaryText)
                                    }
                                }
                                .padding(.vertical, 6)
                            }
                            .buttonStyle(.plain)
                            Divider()
                        }
                    }
                }
            }
            .padding()
        }
        .background(Theme.pageBackground)
        .navigationTitle(book.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if !loaded { await loadDetail() }
        }
    }

    private func loadDetail() async {
        guard let source = sourceStore.sources.first(where: {
            $0.bookSourceUrl == book.sourceUrl
        }) else {
            errorMessage = "书源「\(book.sourceName)」已不存在，请重新导入。"
            return
        }
        isLoading = true
        errorMessage = ""
        do {
            let detail = try await sourceStore.engine(for: source).fetchBookDetail(book)
            // 保留书架进度
            var merged = detail
            if let existing = shelfBook {
                merged.progress = existing.progress
                merged.lastReadChapterIndex = existing.lastReadChapterIndex
                merged.inShelf = true
            }
            book = merged
            if inShelf { store.update(merged) }
            loaded = true
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}
