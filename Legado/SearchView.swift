import SwiftUI

/// 搜索：照安卓 Legado，跨所有已启用书源搜索，结果标注来源。
struct SearchView: View {
    @EnvironmentObject var sourceStore: SourceStore
    @Environment(\.dismiss) var dismiss
    @State private var keyword = ""
    @State private var results: [Book] = []
    @State private var isLoading = false
    @State private var searched = false
    @State private var failedSources: [String] = []
    @FocusState private var focused: Bool

    private var enabledSources: [LegadoSource] {
        sourceStore.sources.filter { $0.enabled }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundColor(Theme.secondaryText)
                        TextField("搜索书名/作者", text: $keyword)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .focused($focused)
                            .onSubmit { Task { await search() } }
                        if !keyword.isEmpty {
                            Button { keyword = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(Theme.secondaryText)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Color.gray.opacity(0.12))
                    .cornerRadius(10)

                    Button("搜索") { Task { await search() } }
                        .foregroundColor(Theme.accent)
                        .disabled(isLoading)
                }
                .padding()

                if sourceStore.sources.isEmpty {
                    EmptyStateView(
                        icon: "tray.and.arrow.down",
                        title: "还没有书源",
                        message: "先到「我的 → 书源管理」导入书源。"
                    )
                    Spacer()
                } else if isLoading {
                    Spacer()
                    ProgressView("在 \(enabledSources.count) 个书源里搜索中…")
                    Spacer()
                } else if searched && results.isEmpty {
                    EmptyStateView(
                        icon: "magnifyingglass",
                        title: "没搜到「\(keyword)」",
                        message: failedSources.isEmpty
                            ? "换个关键词试试。"
                            : "这些书源搜索失败：\(failedSources.joined(separator: "、"))"
                    )
                    Spacer()
                } else {
                    List(results) { book in
                        NavigationLink(destination: BookDetailView(book: book)) {
                            VStack(alignment: .leading, spacing: 2) {
                                BookRowView(book: book)
                                Text(book.sourceName)
                                    .font(.caption2)
                                    .foregroundColor(Theme.accent)
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .background(Theme.pageBackground)
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear { focused = true }
        }
    }

    private func search() async {
        let trimmed = keyword.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !enabledSources.isEmpty else { return }
        isLoading = true
        searched = true
        results = []
        failedSources = []
        // 串行逐个源搜，搜到一个就先展示，避免慢源拖住全部结果。
        for source in enabledSources {
            do {
                let found = try await sourceStore.engine(for: source)
                    .search(keyword: trimmed)
                let known = Set(results.map { $0.id })
                results.append(contentsOf: found.filter { !known.contains($0.id) })
            } catch {
                failedSources.append(source.bookSourceName)
            }
        }
        isLoading = false
    }
}
