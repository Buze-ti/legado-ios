import Foundation

struct Chapter: Identifiable, Hashable, Codable {
    var id: String { url }
    var title: String
    var url: String
    var variable: String = ""
    var isVolume: Bool = false
}

struct Book: Identifiable, Hashable, Codable {
    var id: String { sourceUrl + "|" + bookUrl }
    var sourceUrl: String
    var sourceName: String
    var bookUrl: String
    var tocUrl: String = ""
    var title: String
    var author: String = ""
    var category: String = ""
    var intro: String = ""
    var wordCountText: String = ""
    var coverUrl: String = ""
    var status: String = ""
    var lastChapterTitle: String = ""
    var variable: String = ""
    var inShelf: Bool = false
    var progress: Double = 0
    var lastReadChapterIndex: Int = 0
    var chapters: [Chapter] = []
    var addedAt: Date = Date()
    var lastReadAt: Date? = nil

    var coverHue: Double {
        var hash = 0
        for scalar in title.unicodeScalars { hash = (hash &* 31) &+ Int(scalar.value) }
        return Double(abs(hash) % 360) / 360.0
    }
}

enum FileStore {
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("Legado", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func save<T: Encodable>(_ value: T, to name: String) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(value) {
            try? data.write(to: directory.appendingPathComponent(name), options: [.atomic])
        }
    }

    static func load<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(name)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: data)
    }

    static func saveData(_ data: Data, to name: String) {
        try? data.write(to: directory.appendingPathComponent(name), options: [.atomic])
    }

    static func loadData(from name: String) -> Data? {
        try? Data(contentsOf: directory.appendingPathComponent(name))
    }
}

/// 书架：只存用户自己加入的书，持久化到 Application Support。
final class LibraryStore: ObservableObject {
    @Published var shelfBooks: [Book] = [] {
        didSet { FileStore.save(shelfBooks, to: "shelf.json") }
    }

    init() {
        shelfBooks = FileStore.load([Book].self, from: "shelf.json") ?? []
    }

    func shelfBook(id: String) -> Book? { shelfBooks.first { $0.id == id } }
    func isInShelf(_ book: Book) -> Bool { shelfBooks.contains { $0.id == book.id } }

    func addToShelf(_ book: Book) {
        var copy = book
        copy.inShelf = true
        if let index = shelfBooks.firstIndex(where: { $0.id == copy.id }) {
            copy.progress = shelfBooks[index].progress
            copy.lastReadChapterIndex = shelfBooks[index].lastReadChapterIndex
            copy.lastReadAt = shelfBooks[index].lastReadAt
            if copy.chapters.isEmpty { copy.chapters = shelfBooks[index].chapters }
            shelfBooks[index] = copy
        } else {
            shelfBooks.insert(copy, at: 0)
        }
    }

    func removeFromShelf(id: String) {
        shelfBooks.removeAll { $0.id == id }
    }

    func update(_ book: Book) {
        guard let index = shelfBooks.firstIndex(where: { $0.id == book.id }) else { return }
        shelfBooks[index] = book
    }

    func updateProgress(bookID: String, chapterIndex: Int, totalChapters: Int) {
        guard let index = shelfBooks.firstIndex(where: { $0.id == bookID }) else { return }
        shelfBooks[index].lastReadChapterIndex = chapterIndex
        shelfBooks[index].progress = totalChapters > 0
            ? Double(chapterIndex + 1) / Double(totalChapters) : 0
        shelfBooks[index].lastReadAt = Date()
    }
}

/// 阅读统计：真实计时，按天与按书累计秒数。
final class ReadingStatsStore: ObservableObject {
    struct DataModel: Codable {
        var secondsByDay: [String: Int] = [:]
        var secondsByBook: [String: Int] = [:]
        var bookTitles: [String: String] = [:]
        var chaptersRead: Int = 0
    }

    @Published var data: DataModel {
        didSet { FileStore.save(data, to: "stats.json") }
    }

    init() {
        data = FileStore.load(DataModel.self, from: "stats.json") ?? DataModel()
    }

    static func dayKey(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = .current
        return formatter.string(from: date)
    }

    func addSeconds(_ seconds: Int, book: Book) {
        guard seconds > 0 else { return }
        data.secondsByDay[Self.dayKey(Date()), default: 0] += seconds
        data.secondsByBook[book.id, default: 0] += seconds
        data.bookTitles[book.id] = book.title
    }

    func markChapterRead() { data.chaptersRead += 1 }

    var todaySeconds: Int { data.secondsByDay[Self.dayKey(Date())] ?? 0 }
    var totalSeconds: Int { data.secondsByDay.values.reduce(0, +) }

    func seconds(daysAgo: Int) -> Int {
        guard let date = Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date()) else { return 0 }
        return data.secondsByDay[Self.dayKey(date)] ?? 0
    }

    var weekSeconds: Int { (0..<7).reduce(0) { $0 + seconds(daysAgo: $1) } }

    var monthSeconds: Int {
        let prefix = String(Self.dayKey(Date()).prefix(7))
        return data.secondsByDay.filter { $0.key.hasPrefix(prefix) }.values.reduce(0, +)
    }

    var streakDays: Int {
        var streak = 0
        var offset = todaySeconds > 0 ? 0 : 1
        while seconds(daysAgo: offset) > 0 {
            streak += 1
            offset += 1
            if offset > 3650 { break }
        }
        return streak
    }
}
