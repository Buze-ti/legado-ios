import Foundation

// MARK: - 错误

enum EngineError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let text):
            return text
        }
    }
}

// MARK: - 容错解码工具
// 书源 JSON 来自各种站点，字段类型经常不规范：数字写成字符串、布尔写成 0/1、
// loginUi / header 有时是字符串有时直接是 JSON 数组/对象。这里统一做宽容转换。

enum FlexDecode {
    static func string(_ container: KeyedDecodingContainer<AnyCodingKey>, _ key: String) -> String? {
        let k = AnyCodingKey(key)
        if let s = try? container.decodeIfPresent(String.self, forKey: k), let s = s {
            return s
        }
        if let i = try? container.decodeIfPresent(Int.self, forKey: k), let i = i {
            return String(i)
        }
        if let d = try? container.decodeIfPresent(Double.self, forKey: k), let d = d {
            return d == d.rounded() ? String(Int(d)) : String(d)
        }
        if let b = try? container.decodeIfPresent(Bool.self, forKey: k), let b = b {
            return b ? "true" : "false"
        }
        // 数组 / 对象：重新序列化成 JSON 字符串保留（如 loginUi、header）
        if let any = try? container.decodeIfPresent(JSONValue.self, forKey: k), let any = any {
            if let data = try? JSONSerialization.data(withJSONObject: any.rawObject),
               let s = String(data: data, encoding: .utf8) {
                return s
            }
        }
        return nil
    }

    static func int(_ container: KeyedDecodingContainer<AnyCodingKey>, _ key: String) -> Int? {
        let k = AnyCodingKey(key)
        if let i = try? container.decodeIfPresent(Int.self, forKey: k), let i = i {
            return i
        }
        if let d = try? container.decodeIfPresent(Double.self, forKey: k), let d = d {
            return Int(d)
        }
        if let s = try? container.decodeIfPresent(String.self, forKey: k), let s = s {
            return Int(s.trimmingCharacters(in: .whitespaces))
        }
        if let b = try? container.decodeIfPresent(Bool.self, forKey: k), let b = b {
            return b ? 1 : 0
        }
        return nil
    }

    static func bool(_ container: KeyedDecodingContainer<AnyCodingKey>, _ key: String) -> Bool? {
        let k = AnyCodingKey(key)
        if let b = try? container.decodeIfPresent(Bool.self, forKey: k), let b = b {
            return b
        }
        if let i = try? container.decodeIfPresent(Int.self, forKey: k), let i = i {
            return i != 0
        }
        if let s = try? container.decodeIfPresent(String.self, forKey: k), let s = s {
            let v = s.trimmingCharacters(in: .whitespaces).lowercased()
            if v == "true" || v == "1" || v == "yes" { return true }
            if v == "false" || v == "0" || v == "no" || v.isEmpty { return false }
        }
        return nil
    }
}

struct AnyCodingKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(_ string: String) { stringValue = string }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}

/// 任意 JSON 值，用于把数组/对象字段重新序列化为字符串
enum JSONValue: Decodable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case array([JSONValue])
    case object([String: JSONValue])
    case null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let b = try? c.decode(Bool.self) {
            self = .bool(b)
        } else if let d = try? c.decode(Double.self) {
            self = .number(d)
        } else if let s = try? c.decode(String.self) {
            self = .string(s)
        } else if let a = try? c.decode([JSONValue].self) {
            self = .array(a)
        } else if let o = try? c.decode([String: JSONValue].self) {
            self = .object(o)
        } else {
            self = .null
        }
    }

    var rawObject: Any {
        switch self {
        case .string(let s): return s
        case .number(let d): return d
        case .bool(let b): return b
        case .array(let a): return a.map { $0.rawObject }
        case .object(let o): return o.mapValues { $0.rawObject }
        case .null: return NSNull()
        }
    }
}

// MARK: - 规则结构体

struct SearchRule: Codable, Hashable {
    var checkKeyWord: String?
    var bookList: String?
    var name: String?
    var author: String?
    var intro: String?
    var kind: String?
    var lastChapter: String?
    var updateTime: String?
    var bookUrl: String?
    var coverUrl: String?
    var wordCount: String?

    init(checkKeyWord: String? = nil, bookList: String? = nil, name: String? = nil,
         author: String? = nil, intro: String? = nil, kind: String? = nil,
         lastChapter: String? = nil, updateTime: String? = nil, bookUrl: String? = nil,
         coverUrl: String? = nil, wordCount: String? = nil) {
        self.checkKeyWord = checkKeyWord
        self.bookList = bookList
        self.name = name
        self.author = author
        self.intro = intro
        self.kind = kind
        self.lastChapter = lastChapter
        self.updateTime = updateTime
        self.bookUrl = bookUrl
        self.coverUrl = coverUrl
        self.wordCount = wordCount
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        checkKeyWord = FlexDecode.string(c, "checkKeyWord")
        bookList = FlexDecode.string(c, "bookList")
        name = FlexDecode.string(c, "name")
        author = FlexDecode.string(c, "author")
        intro = FlexDecode.string(c, "intro")
        kind = FlexDecode.string(c, "kind")
        lastChapter = FlexDecode.string(c, "lastChapter")
        updateTime = FlexDecode.string(c, "updateTime")
        bookUrl = FlexDecode.string(c, "bookUrl")
        coverUrl = FlexDecode.string(c, "coverUrl")
        wordCount = FlexDecode.string(c, "wordCount")
    }
}

struct ExploreRule: Codable, Hashable {
    var checkKeyWord: String?
    var bookList: String?
    var name: String?
    var author: String?
    var intro: String?
    var kind: String?
    var lastChapter: String?
    var updateTime: String?
    var bookUrl: String?
    var coverUrl: String?
    var wordCount: String?

    init(checkKeyWord: String? = nil, bookList: String? = nil, name: String? = nil,
         author: String? = nil, intro: String? = nil, kind: String? = nil,
         lastChapter: String? = nil, updateTime: String? = nil, bookUrl: String? = nil,
         coverUrl: String? = nil, wordCount: String? = nil) {
        self.checkKeyWord = checkKeyWord
        self.bookList = bookList
        self.name = name
        self.author = author
        self.intro = intro
        self.kind = kind
        self.lastChapter = lastChapter
        self.updateTime = updateTime
        self.bookUrl = bookUrl
        self.coverUrl = coverUrl
        self.wordCount = wordCount
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        checkKeyWord = FlexDecode.string(c, "checkKeyWord")
        bookList = FlexDecode.string(c, "bookList")
        name = FlexDecode.string(c, "name")
        author = FlexDecode.string(c, "author")
        intro = FlexDecode.string(c, "intro")
        kind = FlexDecode.string(c, "kind")
        lastChapter = FlexDecode.string(c, "lastChapter")
        updateTime = FlexDecode.string(c, "updateTime")
        bookUrl = FlexDecode.string(c, "bookUrl")
        coverUrl = FlexDecode.string(c, "coverUrl")
        wordCount = FlexDecode.string(c, "wordCount")
    }

    /// 转成 SearchRule 统一处理
    var asSearchRule: SearchRule {
        SearchRule(checkKeyWord: checkKeyWord, bookList: bookList, name: name, author: author,
                   intro: intro, kind: kind, lastChapter: lastChapter, updateTime: updateTime,
                   bookUrl: bookUrl, coverUrl: coverUrl, wordCount: wordCount)
    }
}

struct BookInfoRule: Codable, Hashable {
    var `init`: String?
    var name: String?
    var author: String?
    var intro: String?
    var kind: String?
    var lastChapter: String?
    var updateTime: String?
    var bookUrl: String?
    var coverUrl: String?
    var wordCount: String?
    var tocUrl: String?
    var canReName: String?
    var downloadUrls: String?
    var relatedBooks: String?

    init(`init`: String? = nil, name: String? = nil, author: String? = nil, intro: String? = nil,
         kind: String? = nil, lastChapter: String? = nil, updateTime: String? = nil,
         bookUrl: String? = nil, coverUrl: String? = nil, wordCount: String? = nil,
         tocUrl: String? = nil, canReName: String? = nil, downloadUrls: String? = nil,
         relatedBooks: String? = nil) {
        self.`init` = `init`
        self.name = name
        self.author = author
        self.intro = intro
        self.kind = kind
        self.lastChapter = lastChapter
        self.updateTime = updateTime
        self.bookUrl = bookUrl
        self.coverUrl = coverUrl
        self.wordCount = wordCount
        self.tocUrl = tocUrl
        self.canReName = canReName
        self.downloadUrls = downloadUrls
        self.relatedBooks = relatedBooks
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        `init` = FlexDecode.string(c, "init")
        name = FlexDecode.string(c, "name")
        author = FlexDecode.string(c, "author")
        intro = FlexDecode.string(c, "intro")
        kind = FlexDecode.string(c, "kind")
        lastChapter = FlexDecode.string(c, "lastChapter")
        updateTime = FlexDecode.string(c, "updateTime")
        bookUrl = FlexDecode.string(c, "bookUrl")
        coverUrl = FlexDecode.string(c, "coverUrl")
        wordCount = FlexDecode.string(c, "wordCount")
        tocUrl = FlexDecode.string(c, "tocUrl")
        canReName = FlexDecode.string(c, "canReName")
        downloadUrls = FlexDecode.string(c, "downloadUrls")
        relatedBooks = FlexDecode.string(c, "relatedBooks")
    }
}

struct TocRule: Codable, Hashable {
    var preUpdateJs: String?
    var chapterList: String?
    var chapterName: String?
    var chapterUrl: String?
    var formatJs: String?
    var isVolume: String?
    var isVip: String?
    var isPay: String?
    var updateTime: String?
    var nextTocUrl: String?

    init(preUpdateJs: String? = nil, chapterList: String? = nil, chapterName: String? = nil,
         chapterUrl: String? = nil, formatJs: String? = nil, isVolume: String? = nil,
         isVip: String? = nil, isPay: String? = nil, updateTime: String? = nil,
         nextTocUrl: String? = nil) {
        self.preUpdateJs = preUpdateJs
        self.chapterList = chapterList
        self.chapterName = chapterName
        self.chapterUrl = chapterUrl
        self.formatJs = formatJs
        self.isVolume = isVolume
        self.isVip = isVip
        self.isPay = isPay
        self.updateTime = updateTime
        self.nextTocUrl = nextTocUrl
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        preUpdateJs = FlexDecode.string(c, "preUpdateJs")
        chapterList = FlexDecode.string(c, "chapterList")
        chapterName = FlexDecode.string(c, "chapterName")
        chapterUrl = FlexDecode.string(c, "chapterUrl")
        formatJs = FlexDecode.string(c, "formatJs")
        isVolume = FlexDecode.string(c, "isVolume")
        isVip = FlexDecode.string(c, "isVip")
        isPay = FlexDecode.string(c, "isPay")
        updateTime = FlexDecode.string(c, "updateTime")
        nextTocUrl = FlexDecode.string(c, "nextTocUrl")
    }
}

struct ContentRule: Codable, Hashable {
    var content: String?
    var nextContentUrl: String?
    var webJs: String?
    var sourceRegex: String?
    var replaceRegex: String?
    var imageStyle: String?
    var imageDecode: String?
    var payAction: String?
    var title: String?

    init(content: String? = nil, nextContentUrl: String? = nil, webJs: String? = nil,
         sourceRegex: String? = nil, replaceRegex: String? = nil, imageStyle: String? = nil,
         imageDecode: String? = nil, payAction: String? = nil, title: String? = nil) {
        self.content = content
        self.nextContentUrl = nextContentUrl
        self.webJs = webJs
        self.sourceRegex = sourceRegex
        self.replaceRegex = replaceRegex
        self.imageStyle = imageStyle
        self.imageDecode = imageDecode
        self.payAction = payAction
        self.title = title
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        content = FlexDecode.string(c, "content")
        nextContentUrl = FlexDecode.string(c, "nextContentUrl")
        webJs = FlexDecode.string(c, "webJs")
        sourceRegex = FlexDecode.string(c, "sourceRegex")
        replaceRegex = FlexDecode.string(c, "replaceRegex")
        imageStyle = FlexDecode.string(c, "imageStyle")
        imageDecode = FlexDecode.string(c, "imageDecode")
        payAction = FlexDecode.string(c, "payAction")
        title = FlexDecode.string(c, "title")
    }
}

// MARK: - 书源

struct BookSourceModel: Codable, Identifiable, Hashable {
    var bookSourceName: String
    var bookSourceUrl: String
    var bookSourceGroup: String?
    var bookSourceType: Int?
    var bookSourceComment: String?
    var searchUrl: String?
    var exploreUrl: String?
    var header: String?
    var loginUrl: String?
    var loginUi: String?
    var jsLib: String?
    var bookUrlPattern: String?
    var variableComment: String?
    var concurrentRate: String?
    var enabled: Bool
    var enabledExplore: Bool?
    var enabledCookieJar: Bool?
    var customOrder: Int?
    var weight: Int?
    var respondTime: Int?
    var ruleSearch: SearchRule?
    var ruleExplore: ExploreRule?
    var ruleBookInfo: BookInfoRule?
    var ruleToc: TocRule?
    var ruleContent: ContentRule?

    var id: String { bookSourceUrl }

    init(bookSourceName: String = "", bookSourceUrl: String = "", bookSourceGroup: String? = nil,
         bookSourceType: Int? = nil, bookSourceComment: String? = nil, searchUrl: String? = nil,
         exploreUrl: String? = nil, header: String? = nil, loginUrl: String? = nil,
         loginUi: String? = nil, jsLib: String? = nil, bookUrlPattern: String? = nil,
         variableComment: String? = nil, concurrentRate: String? = nil, enabled: Bool = true,
         enabledExplore: Bool? = nil, enabledCookieJar: Bool? = nil, customOrder: Int? = nil,
         weight: Int? = nil, respondTime: Int? = nil, ruleSearch: SearchRule? = nil,
         ruleExplore: ExploreRule? = nil, ruleBookInfo: BookInfoRule? = nil,
         ruleToc: TocRule? = nil, ruleContent: ContentRule? = nil) {
        self.bookSourceName = bookSourceName
        self.bookSourceUrl = bookSourceUrl
        self.bookSourceGroup = bookSourceGroup
        self.bookSourceType = bookSourceType
        self.bookSourceComment = bookSourceComment
        self.searchUrl = searchUrl
        self.exploreUrl = exploreUrl
        self.header = header
        self.loginUrl = loginUrl
        self.loginUi = loginUi
        self.jsLib = jsLib
        self.bookUrlPattern = bookUrlPattern
        self.variableComment = variableComment
        self.concurrentRate = concurrentRate
        self.enabled = enabled
        self.enabledExplore = enabledExplore
        self.enabledCookieJar = enabledCookieJar
        self.customOrder = customOrder
        self.weight = weight
        self.respondTime = respondTime
        self.ruleSearch = ruleSearch
        self.ruleExplore = ruleExplore
        self.ruleBookInfo = ruleBookInfo
        self.ruleToc = ruleToc
        self.ruleContent = ruleContent
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        bookSourceName = FlexDecode.string(c, "bookSourceName") ?? ""
        bookSourceUrl = FlexDecode.string(c, "bookSourceUrl") ?? ""
        bookSourceGroup = FlexDecode.string(c, "bookSourceGroup")
        bookSourceType = FlexDecode.int(c, "bookSourceType")
        bookSourceComment = FlexDecode.string(c, "bookSourceComment")
        searchUrl = FlexDecode.string(c, "searchUrl")
        exploreUrl = FlexDecode.string(c, "exploreUrl")
        header = FlexDecode.string(c, "header")
        loginUrl = FlexDecode.string(c, "loginUrl")
        loginUi = FlexDecode.string(c, "loginUi")
        jsLib = FlexDecode.string(c, "jsLib")
        bookUrlPattern = FlexDecode.string(c, "bookUrlPattern")
        variableComment = FlexDecode.string(c, "variableComment")
        concurrentRate = FlexDecode.string(c, "concurrentRate")
        enabled = FlexDecode.bool(c, "enabled") ?? true
        enabledExplore = FlexDecode.bool(c, "enabledExplore")
        enabledCookieJar = FlexDecode.bool(c, "enabledCookieJar")
        customOrder = FlexDecode.int(c, "customOrder")
        weight = FlexDecode.int(c, "weight")
        respondTime = FlexDecode.int(c, "respondTime")
        ruleSearch = (try? c.decodeIfPresent(SearchRule.self, forKey: AnyCodingKey("ruleSearch"))) ?? nil
        ruleExplore = (try? c.decodeIfPresent(ExploreRule.self, forKey: AnyCodingKey("ruleExplore"))) ?? nil
        ruleBookInfo = (try? c.decodeIfPresent(BookInfoRule.self, forKey: AnyCodingKey("ruleBookInfo"))) ?? nil
        ruleToc = (try? c.decodeIfPresent(TocRule.self, forKey: AnyCodingKey("ruleToc"))) ?? nil
        ruleContent = (try? c.decodeIfPresent(ContentRule.self, forKey: AnyCodingKey("ruleContent"))) ?? nil
    }
}

// MARK: - 书 / 章节 / 书架

struct Book: Codable, Identifiable, Hashable {
    var name: String
    var author: String
    var coverUrl: String
    var intro: String
    var kind: String
    var lastChapter: String
    var wordCount: String
    var bookUrl: String
    var tocUrl: String?
    var sourceUrl: String
    var sourceName: String
    var originOrder: Int

    var id: String { bookUrl + sourceUrl }

    init(name: String = "", author: String = "", coverUrl: String = "", intro: String = "",
         kind: String = "", lastChapter: String = "", wordCount: String = "",
         bookUrl: String = "", tocUrl: String? = nil, sourceUrl: String = "",
         sourceName: String = "", originOrder: Int = 0) {
        self.name = name
        self.author = author
        self.coverUrl = coverUrl
        self.intro = intro
        self.kind = kind
        self.lastChapter = lastChapter
        self.wordCount = wordCount
        self.bookUrl = bookUrl
        self.tocUrl = tocUrl
        self.sourceUrl = sourceUrl
        self.sourceName = sourceName
        self.originOrder = originOrder
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        name = FlexDecode.string(c, "name") ?? ""
        author = FlexDecode.string(c, "author") ?? ""
        coverUrl = FlexDecode.string(c, "coverUrl") ?? ""
        intro = FlexDecode.string(c, "intro") ?? ""
        kind = FlexDecode.string(c, "kind") ?? ""
        lastChapter = FlexDecode.string(c, "lastChapter") ?? ""
        wordCount = FlexDecode.string(c, "wordCount") ?? ""
        bookUrl = FlexDecode.string(c, "bookUrl") ?? ""
        tocUrl = FlexDecode.string(c, "tocUrl")
        sourceUrl = FlexDecode.string(c, "sourceUrl") ?? ""
        sourceName = FlexDecode.string(c, "sourceName") ?? ""
        originOrder = FlexDecode.int(c, "originOrder") ?? 0
    }
}

struct Chapter: Codable, Identifiable, Hashable {
    var title: String
    var url: String
    var index: Int
    var isVolume: Bool
    var isVip: Bool

    var id: String { url }

    init(title: String = "", url: String = "", index: Int = 0,
         isVolume: Bool = false, isVip: Bool = false) {
        self.title = title
        self.url = url
        self.index = index
        self.isVolume = isVolume
        self.isVip = isVip
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        title = FlexDecode.string(c, "title") ?? ""
        url = FlexDecode.string(c, "url") ?? ""
        index = FlexDecode.int(c, "index") ?? 0
        isVolume = FlexDecode.bool(c, "isVolume") ?? false
        isVip = FlexDecode.bool(c, "isVip") ?? false
    }
}

struct ShelfBook: Codable, Identifiable, Hashable {
    var book: Book
    var chapters: [Chapter]
    var readChapterIndex: Int
    var readProgress: Double
    var lastReadAt: Date?
    var addedAt: Date
    var group: String?
    var unreadCount: Int
    var lastChapterTitle: String?

    var id: String { book.id }

    init(book: Book, chapters: [Chapter] = [], readChapterIndex: Int = 0,
         readProgress: Double = 0, lastReadAt: Date? = nil, addedAt: Date = Date(),
         group: String? = nil, unreadCount: Int = 0, lastChapterTitle: String? = nil) {
        self.book = book
        self.chapters = chapters
        self.readChapterIndex = readChapterIndex
        self.readProgress = readProgress
        self.lastReadAt = lastReadAt
        self.addedAt = addedAt
        self.group = group
        self.unreadCount = unreadCount
        self.lastChapterTitle = lastChapterTitle ?? chapters.last?.title ?? (book.lastChapter.isEmpty ? nil : book.lastChapter)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        book = try c.decode(Book.self, forKey: AnyCodingKey("book"))
        chapters = (try? c.decodeIfPresent([Chapter].self, forKey: AnyCodingKey("chapters"))) ?? nil ?? []
        readChapterIndex = FlexDecode.int(c, "readChapterIndex") ?? 0
        readProgress = (try? c.decodeIfPresent(Double.self, forKey: AnyCodingKey("readProgress"))) ?? nil ?? 0
        lastReadAt = (try? c.decodeIfPresent(Date.self, forKey: AnyCodingKey("lastReadAt"))) ?? nil
        addedAt = (try? c.decodeIfPresent(Date.self, forKey: AnyCodingKey("addedAt"))) ?? nil ?? Date()
        group = FlexDecode.string(c, "group")
        unreadCount = FlexDecode.int(c, "unreadCount") ?? 0
        lastChapterTitle = FlexDecode.string(c, "lastChapterTitle")
    }
}

struct ReadRecord: Codable, Identifiable, Hashable {
    var id: UUID
    var bookName: String
    var date: Date
    var seconds: Double

    init(id: UUID = UUID(), bookName: String, date: Date = Date(), seconds: Double) {
        self.id = id
        self.bookName = bookName
        self.date = date
        self.seconds = seconds
    }
}
