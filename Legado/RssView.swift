import SwiftUI

// MARK: - RSS 数据（本机保存源列表，文章实时请求解析，不放假数据）

struct RssFeedSource: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var name: String
    var url: String
}

struct RssFeedArticle: Identifiable, Hashable {
    var id: String { link.isEmpty ? title : link }
    var title: String
    var link: String
    var summary: String
    var content: String
    var publishedAt: Date?
}

enum RssFeedError: LocalizedError {
    case invalidURL
    case httpStatus(Int)
    case noArticles

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "RSS 地址无效，请检查链接。"
        case .httpStatus(let code):
            return "请求失败，服务器返回 HTTP \(code)。"
        case .noArticles:
            return "没有解析到文章，这个地址可能不是 RSS/Atom 源。"
        }
    }
}

enum RssFeedService {
    static func fetchArticles(from urlString: String) async throws -> [RssFeedArticle] {
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw RssFeedError.invalidURL
        }
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
                         forHTTPHeaderField: "User-Agent")
        request.setValue("application/rss+xml, application/atom+xml, application/xml, text/xml, */*",
                         forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse,
           !(200..<300).contains(http.statusCode) {
            throw RssFeedError.httpStatus(http.statusCode)
        }
        let parser = RssXMLParser()
        let articles = parser.parse(data)
        if articles.isEmpty {
            throw RssFeedError.noArticles
        }
        return articles.sorted {
            ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast)
        }
    }

    static func parseDate(_ raw: String) -> Date? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: text) { return date }
        iso.formatOptions = [.withInternetDateTime]
        if let date = iso.date(from: text) { return date }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let formats = [
            "EEE, dd MMM yyyy HH:mm:ss Z",
            "EEE, dd MMM yyyy HH:mm:ss zzz",
            "EEE, dd MMM yyyy HH:mm Z",
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd"
        ]
        for format in formats {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }
}

/// RSS 2.0（item）与 Atom（entry）解析。
final class RssXMLParser: NSObject, XMLParserDelegate {
    private var articles: [RssFeedArticle] = []
    private var inItem = false
    private var currentElement = ""
    private var textBuffer = ""
    private var fields: [String: String] = [:]

    func parse(_ data: Data) -> [RssFeedArticle] {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.shouldProcessNamespaces = false
        parser.parse()
        return articles
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        let name = elementName.lowercased()
        if name == "item" || name == "entry" {
            inItem = true
            fields = [:]
        } else if inItem {
            currentElement = name
            textBuffer = ""
            // Atom 的链接在 <link href="..."/> 属性里。
            if name == "link", let href = attributeDict["href"], !href.isEmpty {
                let rel = attributeDict["rel"] ?? "alternate"
                if rel == "alternate" || fields["link"] == nil {
                    fields["link"] = href
                }
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inItem {
            textBuffer += string
        }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if inItem, let string = String(data: CDATABlock, encoding: .utf8) {
            textBuffer += string
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        let name = elementName.lowercased()
        if name == "item" || name == "entry" {
            if inItem {
                articles.append(makeArticle())
            }
            inItem = false
            fields = [:]
            return
        }
        guard inItem, name == currentElement else { return }
        let value = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty, fields[name] == nil {
            fields[name] = value
        }
        currentElement = ""
        textBuffer = ""
    }

    private func makeArticle() -> RssFeedArticle {
        let title = MD3Format.plainText(fromHTML: fields["title"] ?? "")
        let link = fields["link"] ?? fields["guid"] ?? ""
        let summaryRaw = fields["description"] ?? fields["summary"] ?? ""
        let contentRaw = fields["content:encoded"] ?? fields["content"] ?? summaryRaw
        let dateRaw = fields["pubdate"] ?? fields["published"] ?? fields["updated"] ?? fields["dc:date"] ?? ""
        return RssFeedArticle(
            title: title.isEmpty ? "无标题" : title,
            link: link.trimmingCharacters(in: .whitespacesAndNewlines),
            summary: MD3Format.plainText(fromHTML: summaryRaw),
            content: MD3Format.plainText(fromHTML: contentRaw),
            publishedAt: RssFeedService.parseDate(dateRaw)
        )
    }
}

// MARK: - 订阅页

struct RssView: View {
    @State private var sources: [RssFeedSource] = []
    @State private var showAddSheet = false
    @State private var pendingDelete: RssFeedSource? = nil

    private static let storageKey = "rssFeedSources.v1"

    var body: some View {
        NavigationStack {
            Group {
                if sources.isEmpty {
                    ScrollView {
                        MD3EmptyState(
                            systemImage: "dot.radiowaves.up.forward",
                            title: "还没有订阅源",
                            message: "添加一个 RSS/Atom 地址，就能在这里看文章列表。",
                            primaryTitle: "添加订阅源",
                            primaryAction: { showAddSheet = true }
                        )
                    }
                } else {
                    List {
                        ForEach(sources) { source in
                            NavigationLink {
                                RssArticleListView(source: source)
                            } label: {
                                HStack(spacing: 14) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: MD3Radius.medium,
                                                         style: .continuous)
                                            .fill(MD3Color.primaryContainer)
                                            .frame(width: 48, height: 48)
                                        Image(systemName: "dot.radiowaves.up.forward")
                                            .foregroundStyle(MD3Color.primary)
                                    }
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(source.name)
                                            .font(.headline)
                                            .foregroundStyle(MD3Color.onSurface)
                                            .lineLimit(1)
                                        Text(source.url)
                                            .font(.caption)
                                            .foregroundStyle(MD3Color.onSurfaceVariant)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(MD3Color.onSurfaceVariant)
                                }
                                .md3Card(padding: 14)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    pendingDelete = source
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                            .contextMenu {
                                Button(role: .destructive) {
                                    pendingDelete = source
                                } label: {
                                    Label("删除订阅源", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .background(MD3Color.surface)
            .navigationTitle("订阅")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showAddSheet = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("添加订阅源")
                }
            }
            .sheet(isPresented: $showAddSheet) {
                RssAddSourceSheet { name, url in
                    sources.append(RssFeedSource(name: name, url: url))
                    saveSources()
                }
            }
            .alert("删除订阅源", isPresented: deleteAlertBinding) {
                Button("取消", role: .cancel) { pendingDelete = nil }
                Button("删除", role: .destructive) {
                    if let pendingDelete {
                        sources.removeAll { $0.id == pendingDelete.id }
                        saveSources()
                    }
                    pendingDelete = nil
                }
            } message: {
                Text("确定删除「\(pendingDelete?.name ?? "")」吗？")
            }
            .onAppear {
                if sources.isEmpty {
                    loadSources()
                }
            }
        }
    }

    private var deleteAlertBinding: Binding<Bool> {
        Binding(get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } })
    }

    private func loadSources() {
        guard let data = UserDefaults.standard.data(forKey: Self.storageKey),
              let decoded = try? JSONDecoder().decode([RssFeedSource].self, from: data) else {
            return
        }
        sources = decoded
    }

    private func saveSources() {
        if let data = try? JSONEncoder().encode(sources) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}

struct RssAddSourceSheet: View {
    var onAdd: (String, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var url = ""

    private var trimmedURL: String {
        url.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isValid: Bool {
        guard let parsed = URL(string: trimmedURL),
              let scheme = parsed.scheme?.lowercased() else {
            return false
        }
        return (scheme == "http" || scheme == "https") && parsed.host != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("订阅源") {
                    TextField("名称（可留空，用域名）", text: $name)
                    TextField("https://example.com/feed.xml", text: $url)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                }
                Section {
                    Button("从剪贴板粘贴链接") {
                        if let paste = UIPasteboard.general.string {
                            url = paste.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    }
                }
            }
            .navigationTitle("添加订阅源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("添加") {
                        let displayName = name.trimmingCharacters(in: .whitespaces)
                        onAdd(displayName.isEmpty
                              ? (URL(string: trimmedURL)?.host ?? trimmedURL)
                              : displayName,
                              trimmedURL)
                        dismiss()
                    }
                    .disabled(!isValid)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - 文章列表 / 正文

struct RssArticleListView: View {
    let source: RssFeedSource

    @State private var articles: [RssFeedArticle] = []
    @State private var isLoading = false
    @State private var errorMessage: String? = nil
    @State private var didLoad = false

    var body: some View {
        Group {
            if isLoading, articles.isEmpty {
                MD3LoadingView(text: "正在拉取文章…")
                    .frame(maxHeight: .infinity, alignment: .top)
            } else if let errorMessage, articles.isEmpty {
                ScrollView {
                    MD3ErrorView(message: errorMessage) {
                        Task { await load() }
                    }
                }
            } else if articles.isEmpty, didLoad {
                ScrollView {
                    MD3EmptyState(
                        systemImage: "tray",
                        title: "没有文章",
                        message: "这个订阅源暂时没有返回文章。"
                    )
                }
            } else {
                List {
                    if let errorMessage {
                        Text("刷新失败：\(errorMessage)")
                            .font(.footnote)
                            .foregroundStyle(MD3Color.error)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                    ForEach(articles) { article in
                        NavigationLink {
                            RssArticleView(article: article, sourceName: source.name)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(article.title)
                                    .font(.headline)
                                    .foregroundStyle(MD3Color.onSurface)
                                    .lineLimit(2)
                                if !article.summary.isEmpty {
                                    Text(article.summary)
                                        .font(.subheadline)
                                        .foregroundStyle(MD3Color.onSurfaceVariant)
                                        .lineLimit(3)
                                }
                                if let publishedAt = article.publishedAt {
                                    Text(MD3Format.dateTime(publishedAt))
                                        .font(.caption)
                                        .foregroundStyle(MD3Color.onSurfaceVariant)
                                }
                            }
                            .md3Card(padding: 14)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }
                }
                .listStyle(.plain)
                .refreshable {
                    await load()
                }
            }
        }
        .background(MD3Color.surface)
        .navigationTitle(source.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    Task { await load() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(isLoading)
                .accessibilityLabel("刷新")
            }
        }
        .task {
            if !didLoad {
                await load()
            }
        }
    }

    @MainActor
    private func load() async {
        guard !isLoading else { return }
        isLoading = true
        do {
            articles = try await RssFeedService.fetchArticles(from: source.url)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
        didLoad = true
        isLoading = false
    }
}

struct RssArticleView: View {
    let article: RssFeedArticle
    let sourceName: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(article.title)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(MD3Color.onSurface)
                HStack(spacing: 8) {
                    Text(sourceName)
                    if let publishedAt = article.publishedAt {
                        Text("·")
                        Text(MD3Format.dateTime(publishedAt))
                    }
                }
                .font(.footnote)
                .foregroundStyle(MD3Color.onSurfaceVariant)

                Divider()

                if article.content.isEmpty {
                    Text("这个订阅源没有提供正文内容，可以打开原文查看。")
                        .font(.subheadline)
                        .foregroundStyle(MD3Color.onSurfaceVariant)
                } else {
                    Text(article.content)
                        .font(.body)
                        .lineSpacing(6)
                        .foregroundStyle(MD3Color.onSurface)
                        .textSelection(.enabled)
                }

                if let url = URL(string: article.link), !article.link.isEmpty {
                    Link(destination: url) {
                        Label("打开原文", systemImage: "safari")
                    }
                    .buttonStyle(MD3ButtonStyle(kind: .tonal))
                    .padding(.top, 8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .background(MD3Color.surface)
        .navigationTitle("文章")
        .navigationBarTitleDisplayMode(.inline)
    }
}
