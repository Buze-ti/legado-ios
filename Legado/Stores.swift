import Foundation
import Combine

// MARK: - 持久化工具

enum Persistence {
    static func fileURL(_ name: String) -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return docs.appendingPathComponent(name)
    }

    static func load<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        let url = fileURL(name)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func save<T: Encodable>(_ value: T, to name: String) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: fileURL(name), options: [.atomic])
    }
}

// MARK: - 书源存储

@MainActor
final class SourceStore: ObservableObject {
    @Published var sources: [BookSourceModel] = []

    init() {
        sources = Persistence.load([BookSourceModel].self, from: "sources.json") ?? []
        sortSources()
    }

    /// 导入书源 JSON（数组 / 单个对象 / {"bookSources":[...]} 等包裹格式）
    /// 返回实际导入（新增或更新）的数量
    @discardableResult
    func importJSON(_ data: Data) throws -> Int {
        let decoded = try Self.decodeSources(data)
        return merge(decoded)
    }

    /// 从链接导入：JSON 直链、legado://import?src= 、yck2027 等网页链接（提取页面里的 JSON 链接）
    @discardableResult
    func importFromURL(_ urlString: String) async throws -> Int {
        let text = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("legado://") {
            guard let inner = Self.extractLegadoSourceURL(text) else {
                throw EngineError.message("无法解析这个导入链接")
            }
            return try await importFromURL(inner)
        }
        guard text.hasPrefix("http://") || text.hasPrefix("https://") else {
            throw EngineError.message("链接无效，请输入 http/https 地址")
        }
        let body = try await Net.fetchText(urlString: text)
        if let data = body.data(using: .utf8),
           let count = try? importJSON(data), count > 0 {
            return count
        }
        // 网页：提取页面中的 JSON / legado 导入链接逐个尝试
        let candidates = Self.extractImportCandidates(fromHTML: body, baseUrl: text)
        var lastError: Error? = nil
        for candidate in candidates {
            do {
                if candidate.hasPrefix("legado://") {
                    let count = try await importFromURL(candidate)
                    if count > 0 { return count }
                } else {
                    let jsonText = try await Net.fetchText(urlString: candidate)
                    if let data = jsonText.data(using: .utf8) {
                        let count = try importJSON(data)
                        if count > 0 { return count }
                    }
                }
            } catch {
                lastError = error
            }
        }
        if let lastError = lastError {
            throw EngineError.message("导入失败：\(lastError.localizedDescription)")
        }
        throw EngineError.message("这个链接里没有找到可导入的书源")
    }

    func setEnabled(_ source: BookSourceModel, _ on: Bool) {
        guard let index = sources.firstIndex(where: { $0.bookSourceUrl == source.bookSourceUrl })
        else { return }
        sources[index].enabled = on
        save()
    }

    func delete(_ source: BookSourceModel) {
        sources.removeAll { $0.bookSourceUrl == source.bookSourceUrl }
        save()
    }

    func update(_ source: BookSourceModel) {
        if let index = sources.firstIndex(where: { $0.bookSourceUrl == source.bookSourceUrl }) {
            sources[index] = source
        } else {
            sources.append(source)
        }
        sortSources()
        save()
    }

    // MARK: 内部

    private func merge(_ incoming: [BookSourceModel]) -> Int {
        var count = 0
        for source in incoming where !source.bookSourceUrl.isEmpty {
            if let index = sources.firstIndex(where: { $0.bookSourceUrl == source.bookSourceUrl }) {
                // 更新时保留用户当前的启用状态
                var updated = source
                updated.enabled = sources[index].enabled
                sources[index] = updated
            } else {
                sources.append(source)
            }
            count += 1
        }
        sortSources()
        save()
        return count
    }

    private func sortSources() {
        sources.sort {
            let orderA = $0.customOrder ?? 0
            let orderB = $1.customOrder ?? 0
            if orderA != orderB { return orderA < orderB }
            return $0.bookSourceName < $1.bookSourceName
        }
    }

    private func save() {
        Persistence.save(sources, to: "sources.json")
    }

    static func decodeSources(_ data: Data) throws -> [BookSourceModel] {
        let decoder = JSONDecoder()
        if let array = try? decoder.decode([BookSourceModel].self, from: data) {
            let valid = array.filter { !$0.bookSourceUrl.isEmpty }
            if !valid.isEmpty { return valid }
        }
        if let single = try? decoder.decode(BookSourceModel.self, from: data),
           !single.bookSourceUrl.isEmpty {
            return [single]
        }
        // 包裹格式 {"bookSources":[...]} / {"data":[...]} / {"sources":[...]}
        if let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            for key in ["bookSources", "data", "sources", "list"] {
                if let array = obj[key] as? [[String: Any]],
                   let arrayData = try? JSONSerialization.data(withJSONObject: array),
                   let decoded = try? decoder.decode([BookSourceModel].self, from: arrayData) {
                    let valid = decoded.filter { !$0.bookSourceUrl.isEmpty }
                    if !valid.isEmpty { return valid }
                }
            }
        }
        throw EngineError.message("不是有效的书源 JSON")
    }

    static func extractLegadoSourceURL(_ text: String) -> String? {
        guard let components = URLComponents(string: text),
              let items = components.queryItems else { return nil }
        for item in items where item.name == "src" || item.name == "url" {
            if let value = item.value, !value.isEmpty {
                return value
            }
        }
        return nil
    }

    /// 从网页 HTML 里提取可能的书源 JSON 链接（yck2027 等站点）
    static func extractImportCandidates(fromHTML html: String, baseUrl: String) -> [String] {
        var candidates: [String] = []
        var seen = Set<String>()
        func add(_ raw: String) {
            let value = HTMLEntities.decode(raw).trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty else { return }
            let resolved = value.hasPrefix("legado://")
                ? value
                : Net.resolveURL(value, base: baseUrl)
            if !seen.contains(resolved) {
                seen.insert(resolved)
                candidates.append(resolved)
            }
        }
        // legado:// 导入链接优先
        if let regex = try? NSRegularExpression(pattern: "legado://[^\"'\\s<>]+") {
            for match in regex.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
                if let range = Range(match.range, in: html) {
                    add(String(html[range]))
                }
            }
        }
        // href / src 里的 .json 链接
        if let regex = try? NSRegularExpression(
            pattern: "(?:href|src)\\s*=\\s*[\"']([^\"']+\\.json[^\"']*)[\"']",
            options: [.caseInsensitive]) {
            for match in regex.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
                if let range = Range(match.range(at: 1), in: html) {
                    add(String(html[range]))
                }
            }
        }
        // 任意位置的 .json 链接（含接口形式 /json/xxx）
        if let regex = try? NSRegularExpression(pattern: "https?://[^\"'\\s<>]+\\.json[^\"'\\s<>]*") {
            for match in regex.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
                if let range = Range(match.range, in: html) {
                    add(String(html[range]))
                }
            }
        }
        // 带 src= 参数的链接（导入中转页）
        if let regex = try? NSRegularExpression(
            pattern: "(?:href|src)\\s*=\\s*[\"']([^\"']*[?&]src=[^\"']+)[\"']",
            options: [.caseInsensitive]) {
            for match in regex.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
                if let range = Range(match.range(at: 1), in: html) {
                    let link = String(html[range])
                    if let components = URLComponents(string: HTMLEntities.decode(link)),
                       let src = components.queryItems?.first(where: { $0.name == "src" })?.value {
                        add(src)
                    }
                }
            }
        }
        return candidates
    }
}

// MARK: - 书架存储

@MainActor
final class LibraryStore: ObservableObject {
    @Published var shelf: [ShelfBook] = []

    init() {
        shelf = Persistence.load([ShelfBook].self, from: "library.json") ?? []
    }

    func add(_ book: Book, chapters: [Chapter]) {
        if let index = shelf.firstIndex(where: { $0.book.id == book.id }) {
            shelf[index].book = book
            if !chapters.isEmpty {
                shelf[index].chapters = chapters
                shelf[index].lastChapterTitle = chapters.last?.title
                shelf[index].unreadCount = max(0, chapters.count - shelf[index].readChapterIndex - 1)
            }
        } else {
            let unread = max(0, chapters.count - 1)
            shelf.insert(ShelfBook(book: book, chapters: chapters, unreadCount: unread), at: 0)
        }
        save()
    }

    func remove(bookId: String) {
        shelf.removeAll { $0.book.id == bookId }
        save()
    }

    func contains(bookId: String) -> Bool {
        shelf.contains { $0.book.id == bookId }
    }

    func updateProgress(bookId: String, chapterIndex: Int, progress: Double) {
        guard let index = shelf.firstIndex(where: { $0.book.id == bookId }) else { return }
        shelf[index].readChapterIndex = chapterIndex
        shelf[index].readProgress = progress
        shelf[index].lastReadAt = Date()
        shelf[index].unreadCount = max(0, shelf[index].chapters.count - chapterIndex - 1)
        save()
    }

    func updateChapters(bookId: String, chapters: [Chapter]) {
        guard let index = shelf.firstIndex(where: { $0.book.id == bookId }) else { return }
        let oldCount = shelf[index].chapters.count
        shelf[index].chapters = chapters
        shelf[index].lastChapterTitle = chapters.last?.title ?? shelf[index].lastChapterTitle
        if chapters.count > oldCount {
            shelf[index].unreadCount += chapters.count - oldCount
        } else {
            shelf[index].unreadCount = max(0, chapters.count - shelf[index].readChapterIndex - 1)
        }
        save()
    }

    private func save() {
        Persistence.save(shelf, to: "library.json")
    }
}

// MARK: - 阅读统计

@MainActor
final class StatsStore: ObservableObject {
    @Published var totalSeconds: Double = 0
    @Published var records: [ReadRecord] = []

    init() {
        records = Persistence.load([ReadRecord].self, from: "stats.json") ?? []
        totalSeconds = records.reduce(0) { $0 + $1.seconds }
    }

    func addSession(bookName: String, seconds: Double) {
        guard seconds > 0 else { return }
        records.append(ReadRecord(bookName: bookName, seconds: seconds))
        totalSeconds += seconds
        Persistence.save(records, to: "stats.json")
    }
}
