import Foundation
import JavaScriptCore
import CommonCrypto

// MARK: - 书源模型（Legado 风格 JSON，未知字段容忍）

struct LegadoSource: Identifiable, Hashable {
    var raw: [String: Any]
    var id: String { bookSourceUrl }
    var bookSourceName: String { raw["bookSourceName"] as? String ?? "未命名书源" }
    var bookSourceUrl: String { raw["bookSourceUrl"] as? String ?? "" }
    var bookSourceGroup: String { raw["bookSourceGroup"] as? String ?? "" }
    var enabled: Bool { (raw["enabled"] as? Bool) ?? true }
    var enabledExplore: Bool { (raw["enabledExplore"] as? Bool) ?? false }
    var searchUrl: String { raw["searchUrl"] as? String ?? "" }
    var exploreUrl: String { raw["exploreUrl"] as? String ?? "" }
    var header: String { raw["header"] as? String ?? "" }
    var jsLib: String { raw["jsLib"] as? String ?? "" }
    var loginUrl: String { raw["loginUrl"] as? String ?? "" }
    var loginUi: String { raw["loginUi"] as? String ?? "" }

    func rule(_ key: String) -> [String: String] {
        guard let dict = raw[key] as? [String: Any] else { return [:] }
        var result: [String: String] = [:]
        for (k, v) in dict {
            if let s = v as? String { result[k] = s }
            else if let n = v as? NSNumber { result[k] = n.stringValue }
        }
        return result
    }

    static func == (lhs: LegadoSource, rhs: LegadoSource) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct LoginField: Identifiable {
    var id: String { name }
    var name: String
    var type: String      // text / password / button / select
    var action: String
    var chars: [String] = []        // select 类型的可选项
    var defaultValue: String = ""   // select 类型的默认值
}


// MARK: - 正文评论模型（段评气泡 / 作者说 / 章评）

/// 正文里的段评气泡：源在正文 HTML 里嵌的评论标记，保留点击目标。
struct ParagraphComment: Identifiable, Hashable {
    var id: Int
    var count: Int? = nil
    /// 点击打开的评论页地址（startBrowser/showBrowser 的 URL）；为空时看 action
    var url: String = ""
    /// 点击执行的源 JS 动作（如 showQdCmt(...)）；url 为空时用它
    var action: String = ""
    /// 气泡所在段落下标（清理后正文的段落序号）
    var paragraphIndex: Int = 0
}

struct ChapterContentResult {
    var text: String = ""
    var comments: [ParagraphComment] = []
    var authorSay: String = ""
}

/// 章评（本章说）一条。
struct ReviewComment: Identifiable, Hashable {
    var id: Int
    var avatarUrl: String = ""
    var name: String = ""
    var content: String = ""
    var time: String = ""
    var likeCount: String = ""
}

// MARK: - 书源存储与导入

final class SourceStore: ObservableObject {
    @Published var sources: [LegadoSource] = []
    @Published var currentSourceUrl: String = "" {
        didSet { UserDefaults.standard.set(currentSourceUrl, forKey: "currentSourceUrl") }
    }
    @Published var loginInfo: [String: [String: String]] = [:] {
        didSet { FileStore.save(loginInfo, to: "loginInfo.json") }
    }
    @Published var sourceVariables: [String: String] = [:] {
        didSet { FileStore.save(sourceVariables, to: "sourceVariables.json") }
    }

    private var engines: [String: SourceEngine] = [:]

    init() {
        if let data = FileStore.loadData(from: "sources.json"),
           let array = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] {
            sources = array.map { LegadoSource(raw: $0) }
        }
        currentSourceUrl = UserDefaults.standard.string(forKey: "currentSourceUrl") ?? ""
        loginInfo = FileStore.load([String: [String: String]].self, from: "loginInfo.json") ?? [:]
        sourceVariables = FileStore.load([String: String].self, from: "sourceVariables.json") ?? [:]
        if currentSource == nil { currentSourceUrl = sources.first?.bookSourceUrl ?? "" }
    }

    var currentSource: LegadoSource? {
        sources.first { $0.bookSourceUrl == currentSourceUrl } ?? sources.first
    }

    func engine(for source: LegadoSource) -> SourceEngine {
        if let existing = engines[source.bookSourceUrl] { return existing }
        let engine = SourceEngine(source: source, store: self)
        engines[source.bookSourceUrl] = engine
        return engine
    }

    private func persistSources() {
        let array = sources.map { $0.raw }
        if let data = try? JSONSerialization.data(withJSONObject: array) {
            FileStore.saveData(data, to: "sources.json")
        }
    }

    /// 导入书源 JSON（单个对象或数组），返回成功导入数量。
    @discardableResult
    func importSources(from data: Data) throws -> Int {
        let object = try JSONSerialization.jsonObject(with: data)
        var dicts: [[String: Any]] = []
        if let array = object as? [[String: Any]] { dicts = array }
        else if let single = object as? [String: Any] { dicts = [single] }
        var count = 0
        for dict in dicts {
            let source = LegadoSource(raw: dict)
            guard !source.bookSourceUrl.isEmpty else { continue }
            if let index = sources.firstIndex(where: { $0.bookSourceUrl == source.bookSourceUrl }) {
                sources[index] = source
                engines[source.bookSourceUrl] = nil
            } else {
                sources.append(source)
            }
            count += 1
        }
        if count > 0 {
            persistSources()
            if currentSource == nil || currentSourceUrl.isEmpty {
                currentSourceUrl = sources.first?.bookSourceUrl ?? ""
            }
        }
        return count
    }

    func removeSource(url: String) {
        sources.removeAll { $0.bookSourceUrl == url }
        engines[url] = nil
        if currentSourceUrl == url {
            currentSourceUrl = sources.first?.bookSourceUrl ?? ""
        }
        persistSources()
    }

    func setEnabled(_ enabled: Bool, url: String) {
        guard let index = sources.firstIndex(where: { $0.bookSourceUrl == url }) else { return }
        sources[index].raw["enabled"] = enabled
        persistSources()
        objectWillChange.send()
    }

    func loginFields(for source: LegadoSource) -> [LoginField] {
        guard !source.loginUi.isEmpty,
              let data = source.loginUi.data(using: .utf8),
              let array = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
        else { return [] }
        return array.compactMap { item in
            guard let name = item["name"] as? String else { return nil }
            return LoginField(
                name: name,
                type: item["type"] as? String ?? "text",
                action: item["action"] as? String ?? "",
                chars: (item["chars"] as? [Any])?.map { JSONPath.stringify($0) } ?? [],
                defaultValue: item["default"] as? String ?? ""
            )
        }
    }
}

// MARK: - 同步 HTTP

struct HTTPResult {
    var body: String
    var data: Data
    var statusCode: Int
    var headers: [String: String]
}

enum EngineError: Error, LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let text): return text }
    }
}

enum SyncHTTP {
    static func request(
        urlString: String,
        method: String = "GET",
        headers: [String: String] = [:],
        body: String? = nil,
        timeout: TimeInterval = 30,
        charset: String? = nil
    ) throws -> HTTPResult {
        guard let url = URL(string: urlString) else {
            throw EngineError.message("URL 无效：\(urlString.prefix(120))")
        }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        if let body = body {
            request.httpBody = body.data(using: encoding(for: charset)) ?? body.data(using: .utf8)
        }

        var resultData: Data?
        var resultResponse: URLResponse?
        var resultError: Error?
        let semaphore = DispatchSemaphore(value: 0)
        let task = URLSession.shared.dataTask(with: request) { data, response, error in
            resultData = data
            resultResponse = response
            resultError = error
            semaphore.signal()
        }
        task.resume()
        if semaphore.wait(timeout: .now() + timeout + 5) == .timedOut {
            task.cancel()
            throw EngineError.message("请求超时")
        }
        if let error = resultError { throw error }
        let data = resultData ?? Data()
        let http = resultResponse as? HTTPURLResponse
        var headerDict: [String: String] = [:]
        if let all = http?.allHeaderFields {
            for (key, value) in all { headerDict[String(describing: key)] = String(describing: value) }
        }
        return HTTPResult(
            body: decode(data, charset: charset, headers: headerDict),
            data: data,
            statusCode: http?.statusCode ?? 0,
            headers: headerDict
        )
    }

    static func encoding(for charset: String?) -> String.Encoding {
        guard let charset = charset?.lowercased(), !charset.isEmpty else { return .utf8 }
        switch charset {
        case "utf-8", "utf8": return .utf8
        case "gbk", "gb2312", "gb18030", "gb_2312", "x-gbk":
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        case "big5", "big5-hkscs":
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.big5.rawValue)))
        case "shift_jis", "shift-jis", "sjis":
            return .shiftJIS
        case "euc-jp": return .japaneseEUC
        case "iso-8859-1", "latin1": return .isoLatin1
        case "windows-1252": return .windowsCP1252
        case "utf-16", "utf16": return .utf16
        default:
            let cfEncoding = CFStringConvertIANACharSetNameToEncoding(charset as CFString)
            if cfEncoding != kCFStringEncodingInvalidId {
                return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEncoding))
            }
            return .utf8
        }
    }

    static func decode(_ data: Data, charset: String?, headers: [String: String]) -> String {
        var effective = charset
        if effective == nil || effective?.isEmpty == true {
            for (key, value) in headers where key.lowercased() == "content-type" {
                if let range = value.lowercased().range(of: "charset=") {
                    effective = String(value[range.upperBound...])
                        .split(separator: ";").first.map(String.init)?
                        .trimmingCharacters(in: CharacterSet(charactersIn: " \t\""))
                }
            }
        }
        if effective == nil {
            // HTML meta charset 嗅探
            let head = String(decoding: data.prefix(2048), as: UTF8.self).lowercased()
            if let regex = try? NSRegularExpression(pattern: "charset\\s*=\\s*[\"']?([a-z0-9_-]+)"),
               let match = regex.firstMatch(in: head, range: NSRange(head.startIndex..., in: head)),
               let range = Range(match.range(at: 1), in: head) {
                effective = String(head[range])
            }
        }
        let enc = encoding(for: effective)
        if let text = String(data: data, encoding: enc) { return text }
        if enc != .utf8, let text = String(data: data, encoding: .utf8) { return text }
        let gbk = encoding(for: "gb18030")
        if let text = String(data: data, encoding: gbk) { return text }
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - JS 桥接对象

@objc protocol JavaBridgeExport: JSExport {
    func ajax(_ url: String) -> String
    func ajaxAll() -> JSValue
    func connect() -> JSValue
    func get() -> JSValue
    func post() -> JSValue
    func head() -> JSValue
    func put(_ key: String, _ value: String)
    func getString() -> JSValue
    func getStringList() -> JSValue
    func getElements() -> JSValue
    func getElement() -> JSValue
    func timeFormat() -> String
    func log(_ value: JSValue)
    func logType(_ value: JSValue)
    func toast(_ value: String)
    func longToast(_ value: String)
    func deviceID() -> String
    func androidId() -> String
    func randomUUID() -> String
    func md5Encode(_ text: String) -> String
    func md5Encode16(_ text: String) -> String
    func sha1Encode(_ text: String) -> String
    func sha256Encode(_ text: String) -> String
    func HMacHex() -> String
    func HMacBase64() -> String
    func digestHex() -> String
    func base64Encode() -> String
    func base64Decode() -> String
    func base64DecodeToByteArray(_ text: String) -> [Int]
    func hexDecodeToString(_ hex: String) -> String
    func hexEncodeToString(_ text: String) -> String
    func strToBytes() -> [Int]
    func bytesToStr() -> String
    func encodeURI() -> String
    func decodeURI(_ text: String) -> String
    func getCookie(_ domain: String) -> String
    func setCookie(_ domain: String, _ cookie: String)
    func getWebViewUA() -> String
    func t2s(_ text: String) -> String
    func s2t(_ text: String) -> String
    func htmlFormat(_ text: String) -> String
    func toNumChapter(_ text: String) -> String
    func webView() -> JSValue
    func webViewGetSource() -> JSValue
    func getVerificationCode() -> JSValue
    func parseHtml(_ html: String) -> JSValue
    func importScript(_ url: String) -> JSValue
    func openUrl(_ url: String)
    func open(_ url: String)
    func copyText(_ text: String)
    func searchBook(_ keyword: String)
    func setContent(_ content: String)
    func getReadBookConfigMap() -> JSValue
    func getThemeConfigMap() -> JSValue
    func createSymmetricCrypto() -> JSValue
    func aesBase64DecodeToString() -> JSValue
    func hexDecodeToByteArray(_ hex: String) -> [Int]

    func showBrowser(_ url: String, _ a: JSValue, _ b: JSValue, _ opt: JSValue) -> JSValue
    func startBrowser(_ url: String, _ title: String)
    func startBrowserAwait(_ url: String, _ title: String) -> Bool
    func isNightTheme() -> Bool
    func getThemeConfig() -> JSValue
    var util: JSValue { get }
}

@objc protocol SourceBridgeExport: JSExport {
    var bookSourceUrl: String { get }
    var bookSourceName: String { get }
    func getLoginInfoMap() -> JSValue
    func getLoginInfo() -> String
    func getLoginHeaderMap() -> JSValue
    func getVariable() -> String
    func setVariable(_ value: String)
    func getKey() -> String
    func putLoginInfo(_ value: String)
    func removeLoginInfo()
    func putLoginHeader(_ value: String)
    func getLoginHeader() -> String
    func removeLoginHeader()
    func refreshExplore()
    func login()
    func get(_ key: String) -> String
    func put(_ key: String, _ value: String)
}

@objc protocol CacheBridgeExport: JSExport {
    func get(_ key: String) -> JSValue
    func put()
    func putMemory(_ key: String, _ value: String)
    func delete(_ key: String)
    func getFile(_ key: String) -> JSValue
    func putFile(_ key: String, _ value: String, _ ttl: Double)
}

@objc protocol CookieBridgeExport: JSExport {
    func getCookie(_ domain: String) -> String
    func setCookie(_ domain: String, _ cookie: String)
    func removeCookie(_ domain: String)
}

@objc protocol BookBridgeExport: JSExport {
    var name: String { get }
    var author: String { get }
    var intro: String { get }
    var bookUrl: String { get }
    var tocUrl: String { get }
    var origin: String { get }
    var originName: String { get }
    var coverUrl: String { get }
    var kind: String { get }
    var lastChapterTitle: String { get }
    func getVariable(_ key: String) -> String
    func putVariable(_ key: String, _ value: String)
}

@objc protocol ResponseBridgeExport: JSExport {
    func body() -> String
    func bodyBytes() -> [Int]
    func statusCode() -> Int
    func code() -> Int
    func header(_ name: String) -> String
}

@objc final class ResponseBridge: NSObject, ResponseBridgeExport {
    private let result: HTTPResult
    init(_ result: HTTPResult) { self.result = result }
    func body() -> String { result.body }
    func bodyBytes() -> [Int] { result.data.map { Int($0) } }
    func statusCode() -> Int { result.statusCode }
    func code() -> Int { result.statusCode }
    func header(_ name: String) -> String {
        for (key, value) in result.headers where key.lowercased() == name.lowercased() {
            return value
        }
        return ""
    }
}

/// cache.* 持久化（带 TTL），文件存 Application Support。
final class EngineCache {
    struct Entry: Codable {
        var value: String
        var expiresAt: Double
    }
    private var entries: [String: Entry] = [:]
    private var memory: [String: String] = [:]
    private let lock = NSLock()

    init() {
        entries = FileStore.load([String: Entry].self, from: "engineCache.json") ?? [:]
    }

    private func persist() { FileStore.save(entries, to: "engineCache.json") }

    func get(_ key: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        if let value = memory[key] { return value }
        guard let entry = entries[key] else { return nil }
        if entry.expiresAt > 0 && entry.expiresAt < Date().timeIntervalSince1970 {
            entries[key] = nil
            persist()
            return nil
        }
        return entry.value
    }

    func put(_ key: String, _ value: String, ttl: Double) {
        lock.lock(); defer { lock.unlock() }
        let expires = ttl > 0 ? Date().timeIntervalSince1970 + ttl : 0
        entries[key] = Entry(value: value, expiresAt: expires)
        persist()
    }

    func putMemory(_ key: String, _ value: String) {
        lock.lock(); defer { lock.unlock() }
        memory[key] = value
    }

    func delete(_ key: String) {
        lock.lock(); defer { lock.unlock() }
        entries[key] = nil
        memory[key] = nil
        persist()
    }
}

@objc final class CacheBridge: NSObject, CacheBridgeExport {
    private let cache: EngineCache
    private weak var context: JSContext?
    init(cache: EngineCache, context: JSContext) {
        self.cache = cache
        self.context = context
    }
    private func wrap(_ value: String?) -> JSValue {
        if let value = value { return JSValue(object: value, in: context!) }
        return JSValue(nullIn: context!)
    }
    func get(_ key: String) -> JSValue { wrap(cache.get(key)) }
    func put() {
        let args = JSContext.currentArguments() as? [JSValue] ?? []
        guard args.count >= 2 else { return }
        let ttl = args.count >= 3 ? args[2].toDouble() : 0
        cache.put(args[0].toString() ?? "", args[1].toString() ?? "", ttl: ttl)
    }
    func putMemory(_ key: String, _ value: String) { cache.putMemory(key, value) }
    func delete(_ key: String) { cache.delete(key) }
    func getFile(_ key: String) -> JSValue { wrap(cache.get("file:" + key)) }
    func putFile(_ key: String, _ value: String, _ ttl: Double) {
        cache.put("file:" + key, value, ttl: ttl)
    }
}

@objc final class CookieBridge: NSObject, CookieBridgeExport {
    func getCookie(_ domain: String) -> String {
        let cookies = HTTPCookieStorage.shared.cookies ?? []
        return cookies
            .filter { domain.contains($0.domain) || $0.domain.contains(domain) }
            .map { "\($0.name)=\($0.value)" }
            .joined(separator: "; ")
    }
    func setCookie(_ domain: String, _ cookie: String) {
        let host = URL(string: domain)?.host ?? domain
        for pair in cookie.split(separator: ";") {
            let kv = pair.split(separator: "=", maxSplits: 1)
            guard kv.count == 2 else { continue }
            let name = kv[0].trimmingCharacters(in: .whitespaces)
            let value = kv[1].trimmingCharacters(in: .whitespaces)
            if let httpCookie = HTTPCookie(properties: [
                .name: name, .value: value, .domain: host, .path: "/"
            ]) {
                HTTPCookieStorage.shared.setCookie(httpCookie)
            }
        }
    }
    func removeCookie(_ domain: String) {
        for cookie in HTTPCookieStorage.shared.cookies ?? []
        where domain.contains(cookie.domain) || cookie.domain.contains(domain) {
            HTTPCookieStorage.shared.deleteCookie(cookie)
        }
    }
}

@objc final class JavaBridge: NSObject, JavaBridgeExport {
    weak var engine: SourceEngine?
    private weak var context: JSContext?

    init(context: JSContext) { self.context = context }

    private func nullValue() -> JSValue { JSValue(nullIn: context!) }
    private func wrap(_ value: Any) -> JSValue { JSValue(object: value, in: context!) }

    func ajax(_ url: String) -> String {
        guard let engine = engine else { return "" }
        do {
            return try engine.fetch(urlString: url, includeSourceHeaders: true).body
        } catch {
            // Legado 语义：失败抛错，源代码多处 try/catch 读 e.message
            context?.exception = JSValue(object: ["message": error.localizedDescription], in: context!)
            return ""
        }
    }

    func connect() -> JSValue {
        let args = JSContext.currentArguments() as? [JSValue] ?? []
        guard let engine = engine, let first = args.first else { return nullValue() }
        let url = first.toString() ?? ""
        var headers: [String: String] = [:]
        if args.count >= 2, let dict = args[1].toDictionary() {
            for (key, value) in dict { headers[String(describing: key)] = String(describing: value) }
        }
        do {
            let result = try engine.fetch(urlString: url, extraHeaders: headers, includeSourceHeaders: true)
            return wrap(ResponseBridge(result))
        } catch {
            context?.exception = JSValue(object: ["message": error.localizedDescription], in: context!)
            return nullValue()
        }
    }

    /// get(key) 读变量；get(url, headers) 隔离 HTTP GET（不带源登录头）。
    func get() -> JSValue {
        let args = JSContext.currentArguments() as? [JSValue] ?? []
        guard let engine = engine, let first = args.first else { return nullValue() }
        if args.count >= 2 {
            var headers: [String: String] = [:]
            if let dict = args[1].toDictionary() {
                for (key, value) in dict { headers[String(describing: key)] = String(describing: value) }
            }
            do {
                let result = try engine.fetch(
                    urlString: first.toString() ?? "",
                    extraHeaders: headers,
                    includeSourceHeaders: false
                )
                return wrap(ResponseBridge(result))
            } catch {
                context?.exception = JSValue(object: ["message": error.localizedDescription], in: context!)
                return nullValue()
            }
        }
        let value = engine.variables[first.toString() ?? ""] ?? ""
        return wrap(value)
    }

    func put(_ key: String, _ value: String) {
        engine?.variables[key] = value
    }

    func getString() -> JSValue {
        let args = JSContext.currentArguments() as? [JSValue] ?? []
        guard let engine = engine, let rule = args.first?.toString() else { return wrap("") }
        if args.count >= 2 {
            return wrap(engine.evalRuleString(rule, content: args[1].toString() ?? ""))
        }
        return wrap(engine.evalRuleString(rule))
    }

    func getStringList() -> JSValue {
        let args = JSContext.currentArguments() as? [JSValue] ?? []
        guard let engine = engine, let rule = args.first?.toString() else { return wrap([String]()) }
        let content = args.count >= 2 ? (args[1].toString() ?? "") : nil
        return wrap(engine.evalRuleStringList(rule, content: content))
    }

    func getElements() -> JSValue {
        let args = JSContext.currentArguments() as? [JSValue] ?? []
        guard let engine = engine, let rule = args.first?.toString() else {
            return wrap(ElementsBridge(nodes: [], context: context!))
        }
        let content = args.count >= 2 ? (args[1].toString() ?? "") : nil
        return wrap(ElementsBridge(nodes: engine.evalRuleElements(rule, content: content), context: context!))
    }

    func getElement() -> JSValue {
        let args = JSContext.currentArguments() as? [JSValue] ?? []
        guard let engine = engine, let rule = args.first?.toString() else { return nullValue() }
        let content = args.count >= 2 ? (args[1].toString() ?? "") : nil
        let nodes = engine.evalRuleElements(rule, content: content)
        guard let first = nodes.first else { return nullValue() }
        return wrap(ElementBridge(node: first, context: context!))
    }

    func timeFormat() -> String {
        let args = JSContext.currentArguments() as? [JSValue] ?? []
        let timestamp = args.first?.toDouble() ?? 0
        // Legado: timeFormat(毫秒) 或 timeFormat(毫秒, 格式)；秒级时间戳自动识别
        let seconds = timestamp > 1e11 ? timestamp / 1000 : timestamp
        let date = Date(timeIntervalSince1970: seconds)
        let formatter = DateFormatter()
        formatter.dateFormat = (args.count >= 2 ? args[1].toString() : nil) ?? "yyyy/MM/dd"
        formatter.timeZone = .current
        formatter.locale = Locale(identifier: "zh_CN")
        return formatter.string(from: date)
    }

    func log(_ value: JSValue) {
        print("[书源] \(value.toString() ?? "")")
    }

    func toast(_ value: String) {
        print("[书源 toast] \(value)")
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .sourceToast, object: value)
        }
    }

    func deviceID() -> String {
        if let saved = UserDefaults.standard.string(forKey: "shugeDeviceID") { return saved }
        let value = UUID().uuidString
        UserDefaults.standard.set(value, forKey: "shugeDeviceID")
        return value
    }

    func md5Encode(_ text: String) -> String {
        let data = Data(text.utf8)
        var digest = [UInt8](repeating: 0, count: Int(CC_MD5_DIGEST_LENGTH))
        data.withUnsafeBytes { buffer in
            _ = CC_MD5(buffer.baseAddress, CC_LONG(data.count), &digest)
        }
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func base64Encode() -> String {
        let args = JSContext.currentArguments() as? [JSValue] ?? []
        guard let first = args.first else { return "" }
        let charset = args.count >= 2 ? args[1].toString() : nil
        if first.isArray, let array = first.toArray() {
            let bytes = array.map { UInt8(truncatingIfNeeded: ($0 as? NSNumber)?.intValue ?? 0) }
            return Data(bytes).base64EncodedString()
        }
        let text = first.toString() ?? ""
        let data = text.data(using: SyncHTTP.encoding(for: charset)) ?? Data(text.utf8)
        return data.base64EncodedString()
    }

    func base64Decode() -> String {
        let args = JSContext.currentArguments() as? [JSValue] ?? []
        guard let text = args.first?.toString() else { return "" }
        let charset = args.count >= 2 ? args[1].toString() : nil
        let cleaned = text.replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
        guard let data = Data(base64Encoded: cleaned) else { return "" }
        return String(data: data, encoding: SyncHTTP.encoding(for: charset))
            ?? String(data: data, encoding: .utf8) ?? ""
    }

    func base64DecodeToByteArray(_ text: String) -> [Int] {
        guard let data = Data(base64Encoded: text) else { return [] }
        return data.map { Int(Int8(bitPattern: $0)) }
    }

    func hexDecodeToString(_ hex: String) -> String {
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2, limitedBy: hex.endIndex) ?? hex.endIndex
            if let byte = UInt8(hex[index..<next], radix: 16) { bytes.append(byte) }
            index = next
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    func hexEncodeToString(_ text: String) -> String {
        Data(text.utf8).map { String(format: "%02x", $0) }.joined()
    }

func ajaxAll() -> JSValue {
        let args = JSContext.currentArguments() as? [JSValue] ?? []
        guard let engine = engine else { return wrap([Any]()) }
        var urls: [String] = []
        if let first = args.first, first.isArray, let array = first.toArray() {
            urls = array.map { String(describing: $0) }
        } else {
            urls = args.compactMap { $0.toString() }
        }
        var results: [Any] = []
        for url in urls {
            if let response = try? engine.fetch(urlString: url, includeSourceHeaders: true) {
                results.append(ResponseBridge(response))
            } else {
                results.append(ResponseBridge(HTTPResult(body: "", data: Data(), statusCode: 0, headers: [:])))
            }
        }
        return wrap(results)
    }

    private func requestWithMethod(_ method: String) -> JSValue {
        let args = JSContext.currentArguments() as? [JSValue] ?? []
        guard let engine = engine, let first = args.first else { return nullValue() }
        let url = first.toString() ?? ""
        var headers: [String: String] = [:]
        var body: String? = nil
        // java.post(url, body, headers) / java.head(url, headers)
        if method == "POST" {
            if args.count >= 2 { body = args[1].toString() }
            if args.count >= 3, let dict = args[2].toDictionary() {
                for (key, value) in dict { headers[String(describing: key)] = String(describing: value) }
            }
        } else if args.count >= 2, let dict = args[1].toDictionary() {
            for (key, value) in dict { headers[String(describing: key)] = String(describing: value) }
        }
        do {
            let result = try engine.fetchWithMethod(
                urlString: url, method: method, headers: headers, body: body)
            return wrap(ResponseBridge(result))
        } catch {
            context?.exception = JSValue(object: ["message": error.localizedDescription], in: context!)
            return nullValue()
        }
    }

    func post() -> JSValue { requestWithMethod("POST") }
    func head() -> JSValue { requestWithMethod("HEAD") }

    func logType(_ value: JSValue) { log(value) }
    func longToast(_ value: String) { toast(value) }
    func androidId() -> String { deviceID() }
    func randomUUID() -> String { UUID().uuidString.lowercased() }

    func md5Encode16(_ text: String) -> String {
        let full = md5Encode(text)
        return String(full.dropFirst(8).prefix(16))
    }

    private func digest(_ text: String, algorithm: String) -> [UInt8] {
        let data = Data(text.utf8)
        switch algorithm {
        case "sha1":
            var out = [UInt8](repeating: 0, count: Int(CC_SHA1_DIGEST_LENGTH))
            data.withUnsafeBytes { _ = CC_SHA1($0.baseAddress, CC_LONG(data.count), &out) }
            return out
        case "sha256":
            var out = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
            data.withUnsafeBytes { _ = CC_SHA256($0.baseAddress, CC_LONG(data.count), &out) }
            return out
        case "sha512":
            var out = [UInt8](repeating: 0, count: Int(CC_SHA512_DIGEST_LENGTH))
            data.withUnsafeBytes { _ = CC_SHA512($0.baseAddress, CC_LONG(data.count), &out) }
            return out
        default:
            var out = [UInt8](repeating: 0, count: Int(CC_MD5_DIGEST_LENGTH))
            data.withUnsafeBytes { _ = CC_MD5($0.baseAddress, CC_LONG(data.count), &out) }
            return out
        }
    }

    func sha1Encode(_ text: String) -> String {
        digest(text, algorithm: "sha1").map { String(format: "%02x", $0) }.joined()
    }

    func sha256Encode(_ text: String) -> String {
        digest(text, algorithm: "sha256").map { String(format: "%02x", $0) }.joined()
    }

    func digestHex() -> String {
        let args = JSContext.currentArguments() as? [JSValue] ?? []
        let text = args.first?.toString() ?? ""
        let algorithm = (args.count >= 2 ? args[1].toString() : nil)?.lowercased() ?? "md5"
        return digest(text, algorithm: algorithm).map { String(format: "%02x", $0) }.joined()
    }

    private func hmacData() -> Data {
        let args = JSContext.currentArguments() as? [JSValue] ?? []
        // java.HMacHex(data, algorithm, key) / HMacBase64(data, algorithm, key)
        let text = args.first?.toString() ?? ""
        let algorithm = (args.count >= 2 ? args[1].toString() : nil) ?? "HmacSHA256"
        let key = (args.count >= 3 ? args[2].toString() : nil) ?? ""
        let algo: CCHmacAlgorithm
        let length: Int
        switch algorithm.lowercased().replacingOccurrences(of: "-", with: "") {
        case "hmacsha1": algo = CCHmacAlgorithm(kCCHmacAlgSHA1); length = Int(CC_SHA1_DIGEST_LENGTH)
        case "hmacsha512": algo = CCHmacAlgorithm(kCCHmacAlgSHA512); length = Int(CC_SHA512_DIGEST_LENGTH)
        case "hmacmd5": algo = CCHmacAlgorithm(kCCHmacAlgMD5); length = Int(CC_MD5_DIGEST_LENGTH)
        default: algo = CCHmacAlgorithm(kCCHmacAlgSHA256); length = Int(CC_SHA256_DIGEST_LENGTH)
        }
        var out = [UInt8](repeating: 0, count: length)
        let keyData = Data(key.utf8)
        let textData = Data(text.utf8)
        keyData.withUnsafeBytes { keyBuffer in
            textData.withUnsafeBytes { textBuffer in
                CCHmac(algo, keyBuffer.baseAddress, keyData.count,
                       textBuffer.baseAddress, textData.count, &out)
            }
        }
        return Data(out)
    }

    func HMacHex() -> String {
        hmacData().map { String(format: "%02x", $0) }.joined()
    }

    func HMacBase64() -> String {
        hmacData().base64EncodedString()
    }

    func strToBytes() -> [Int] {
        let args = JSContext.currentArguments() as? [JSValue] ?? []
        let text = args.first?.toString() ?? ""
        let charset = args.count >= 2 ? args[1].toString() : nil
        let data = text.data(using: SyncHTTP.encoding(for: charset)) ?? Data(text.utf8)
        return data.map { Int(Int8(bitPattern: $0)) }
    }

    func bytesToStr() -> String {
        let args = JSContext.currentArguments() as? [JSValue] ?? []
        guard let first = args.first else { return "" }
        let charset = args.count >= 2 ? args[1].toString() : nil
        var bytes: [UInt8] = []
        if first.isArray, let array = first.toArray() {
            bytes = array.map { UInt8(truncatingIfNeeded: ($0 as? NSNumber)?.intValue ?? 0) }
        } else if let text = first.toString() {
            return text
        }
        return String(data: Data(bytes), encoding: SyncHTTP.encoding(for: charset))
            ?? String(decoding: bytes, as: UTF8.self)
    }

    func encodeURI() -> String {
        let args = JSContext.currentArguments() as? [JSValue] ?? []
        let text = args.first?.toString() ?? ""
        let charset = args.count >= 2 ? args[1].toString() : nil
        if let charset = charset, !charset.isEmpty, charset.lowercased() != "utf-8" {
            let data = text.data(using: SyncHTTP.encoding(for: charset)) ?? Data(text.utf8)
            return data.map { byte in
                let scalar = UnicodeScalar(byte)
                if CharacterSet.alphanumerics.contains(scalar)
                    || "-_.!~*'()".unicodeScalars.contains(scalar) {
                    return String(Character(scalar))
                }
                return String(format: "%%%02X", byte)
            }.joined()
        }
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }

    func parseHtml(_ html: String) -> JSValue {
        wrap(ElementBridge(node: HTMLNode.parse(html), context: context!))
    }

    func importScript(_ url: String) -> JSValue {
        guard let engine = engine else { return nullValue() }
        do {
            let response = try engine.fetch(urlString: url, includeSourceHeaders: true)
            return context?.evaluateScript(response.body) ?? nullValue()
        } catch {
            context?.exception = JSValue(object: ["message": error.localizedDescription], in: context!)
            return nullValue()
        }
    }

    func openUrl(_ url: String) { startBrowser(url, "") }
    func open(_ url: String) { startBrowser(url, "") }
    func copyText(_ text: String) { toast("已复制") }
    func searchBook(_ keyword: String) { toast("请在搜索页搜索：\(keyword)") }
    func setContent(_ content: String) {}
    func getReadBookConfigMap() -> JSValue { getThemeConfig() }
    func getThemeConfigMap() -> JSValue { getThemeConfig() }
    func createSymmetricCrypto() -> JSValue { unsupported("AES 对称加解密") }
    func aesBase64DecodeToString() -> JSValue { unsupported("AES 解密") }
    func hexDecodeToByteArray(_ hex: String) -> [Int] {
        var bytes: [Int] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2, limitedBy: hex.endIndex) ?? hex.endIndex
            if let byte = UInt8(hex[index..<next], radix: 16) {
                bytes.append(Int(Int8(bitPattern: byte)))
            }
            index = next
        }
        return bytes
    }

    func decodeURI(_ text: String) -> String {
        text.removingPercentEncoding ?? text
    }

    func getCookie(_ domain: String) -> String {
        CookieBridge().getCookie(domain)
    }

    func setCookie(_ domain: String, _ cookie: String) {
        CookieBridge().setCookie(domain, cookie)
    }

    func getWebViewUA() -> String {
        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
    }

    func t2s(_ text: String) -> String {
        text.applyingTransform(StringTransform(rawValue: "Traditional-Simplified"), reverse: false) ?? text
    }

    func s2t(_ text: String) -> String {
        text.applyingTransform(StringTransform(rawValue: "Traditional-Simplified"), reverse: true) ?? text
    }

    func htmlFormat(_ text: String) -> String {
        SourceEngine.htmlToText(text)
    }

    func toNumChapter(_ text: String) -> String { text }

    private func unsupported(_ feature: String) -> JSValue {
        let message = "该书源需要\(feature)，本应用暂不支持（依赖 Java/WebView 的源无法运行）"
        context?.exception = JSValue(object: ["message": message], in: context!)
        return nullValue()
    }

    func webView() -> JSValue { unsupported("WebView 渲染") }
    func webViewGetSource() -> JSValue { unsupported("WebView 渲染") }
    func getVerificationCode() -> JSValue { unsupported("验证码识别") }

    func showBrowser(_ url: String, _ a: JSValue, _ b: JSValue, _ opt: JSValue) -> JSValue {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .sourceOpenBrowser, object: url)
        }
        return wrap(true)
    }

    func startBrowser(_ url: String, _ title: String) {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .sourceOpenBrowser, object: url)
        }
    }

    func startBrowserAwait(_ url: String, _ title: String) -> Bool {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .sourceOpenBrowser, object: url)
        }
        return true
    }

    func isNightTheme() -> Bool { false }

    func getThemeConfig() -> JSValue {
        wrap([
            "isNightTheme": false,
            "readBgColor": "#F5EEDD",
            "fontColor": "#333333"
        ] as [String: Any])
    }

    var util: JSValue {
        // java.util.Base64.getEncoder().encodeToString(bytes) 兼容桩
        let script = """
        ({ Base64: { getEncoder: function() { return { encodeToString: function(bytes) {
            var binary = '';
            for (var i = 0; i < bytes.length; i++) { binary += String.fromCharCode(bytes[i] & 255); }
            return btoa(binary);
        } }; } } })
        """
        return context?.evaluateScript(script) ?? nullValue()
    }
}

extension Notification.Name {
    static let sourceToast = Notification.Name("shuge.sourceToast")
    static let sourceOpenBrowser = Notification.Name("shuge.sourceOpenBrowser")
}

@objc final class SourceBridge: NSObject, SourceBridgeExport {
    private let source: LegadoSource
    private weak var store: SourceStore?
    private weak var context: JSContext?

    init(source: LegadoSource, store: SourceStore, context: JSContext) {
        self.source = source
        self.store = store
        self.context = context
    }

    var bookSourceUrl: String { source.bookSourceUrl }
    var bookSourceName: String { source.bookSourceName }

    /// 同时支持属性访问（.Token）和 HashMap 风格 .get("Token")。
    func getLoginInfoMap() -> JSValue {
        let info = store?.loginInfo[source.bookSourceUrl] ?? [:]
        let object = JSValue(newObjectIn: context!)!
        for (key, value) in info {
            object.setValue(value, forProperty: key)
        }
        let getBlock: @convention(block) (String) -> JSValue = { [weak self] key in
            if let value = info[key] {
                return JSValue(object: value, in: self!.context!)
            }
            return JSValue(nullIn: self!.context!)
        }
        object.setValue(getBlock, forProperty: "get")
        return object
    }

    /// Legado 语义：返回登录信息 JSON 字符串，未填写时返回空串。
    func getLoginInfo() -> String {
        let info = store?.loginInfo[source.bookSourceUrl] ?? [:]
        if info.isEmpty { return "" }
        guard let data = try? JSONSerialization.data(withJSONObject: info),
              let text = String(data: data, encoding: .utf8) else { return "" }
        return text
    }

    func getLoginHeaderMap() -> JSValue {
        JSValue(newObjectIn: context!)!
    }

    func getVariable() -> String {
        store?.sourceVariables[source.bookSourceUrl] ?? ""
    }

    func setVariable(_ value: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.store?.sourceVariables[self.source.bookSourceUrl] = value
        }
    }

    func getKey() -> String { source.bookSourceUrl }

    func putLoginInfo(_ value: String) {
        guard let data = value.data(using: .utf8),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return }
        var info: [String: String] = [:]
        for (key, item) in dict { info[key] = JSONPath.stringify(item) }
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.store?.loginInfo[self.source.bookSourceUrl] = info
        }
    }

    func removeLoginInfo() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.store?.loginInfo[self.source.bookSourceUrl] = nil
        }
    }

    func putLoginHeader(_ value: String) {
        cacheLoginHeader(value)
    }

    func getLoginHeader() -> String {
        UserDefaults.standard.string(forKey: "loginHeader:" + source.bookSourceUrl) ?? ""
    }

    func removeLoginHeader() {
        UserDefaults.standard.removeObject(forKey: "loginHeader:" + source.bookSourceUrl)
    }

    private func cacheLoginHeader(_ value: String) {
        UserDefaults.standard.set(value, forKey: "loginHeader:" + source.bookSourceUrl)
    }

    func refreshExplore() {}
    func login() {}
    func get(_ key: String) -> String {
        if key == "variable" { return getVariable() }
        return store?.loginInfo[source.bookSourceUrl]?[key] ?? ""
    }
    func put(_ key: String, _ value: String) {
        if key == "variable" { setVariable(value); return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            var info = self.store?.loginInfo[self.source.bookSourceUrl] ?? [:]
            info[key] = value
            self.store?.loginInfo[self.source.bookSourceUrl] = info
        }
    }

}

@objc final class BookBridge: NSObject, BookBridgeExport {
    var book: Book?
    var name: String { book?.title ?? "" }
    var author: String { book?.author ?? "" }
    var intro: String { book?.intro ?? "" }
    var bookUrl: String { book?.bookUrl ?? "" }
    var tocUrl: String { book?.tocUrl ?? "" }
    var origin: String { book?.sourceUrl ?? "" }
    var originName: String { book?.sourceName ?? "" }
    var coverUrl: String { book?.coverUrl ?? "" }
    var kind: String { book?.category ?? "" }
    var lastChapterTitle: String { book?.lastChapterTitle ?? "" }

    private func variableDict() -> [String: String] {
        guard let raw = book?.variable, !raw.isEmpty,
              let data = raw.data(using: .utf8),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: String]
        else { return [:] }
        return dict
    }

    func getVariable(_ key: String) -> String {
        if key == "custom" { return book?.variable ?? "" }
        return variableDict()[key] ?? ""
    }

    func putVariable(_ key: String, _ value: String) {
        var dict = variableDict()
        dict[key] = value
        if let data = try? JSONSerialization.data(withJSONObject: dict) {
            book?.variable = String(data: data, encoding: .utf8) ?? ""
        }
    }
}

// MARK: - JSONPath 子集

enum JSONPath {
    /// 求值返回匹配值数组。支持 $.a.b、$.a[*]、$.a[0]、$.a.*、$..a、裸字段名。
    static func eval(_ path: String, on root: Any?) -> [Any] {
        var trimmed = path.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return [] }
        if !trimmed.hasPrefix("$") {
            trimmed = "$." + trimmed
        }
        var current: [Any] = root.map { [$0] } ?? []
        var rest = String(trimmed.dropFirst())  // 去掉 $
        while !rest.isEmpty {
            if rest.hasPrefix("..") {
                rest = String(rest.dropFirst(2))
                if rest.hasPrefix("*") {
                    rest = String(rest.dropFirst())
                    var found: [Any] = []
                    for value in current { collectAllRecursive(value, into: &found) }
                    current = found
                } else if rest.hasPrefix("[") {
                    // $..[?(...)] 等：先展开全部后代再走括号逻辑
                    var found: [Any] = []
                    for value in current { collectAllRecursive(value, into: &found) }
                    current = found
                } else {
                    let (name, remaining) = readName(rest)
                    rest = remaining
                    var found: [Any] = []
                    for value in current { collectRecursive(value, key: name, into: &found) }
                    current = found
                }
            } else if rest.hasPrefix(".") {
                rest = String(rest.dropFirst())
                if rest.hasPrefix("*") {
                    rest = String(rest.dropFirst())
                    current = current.flatMap { children(of: $0) }
                } else {
                    let (name, remaining) = readName(rest)
                    rest = remaining
                    current = current.compactMap { value in
                        (value as? [String: Any])?[name]
                    }
                }
            } else if rest.hasPrefix("[") {
                guard let close = matchingBracket(rest) else { break }
                let inside = String(rest[rest.index(after: rest.startIndex)..<close])
                rest = String(rest[rest.index(after: close)...])
                if inside == "*" {
                    current = current.flatMap { children(of: $0) }
                } else if inside.hasPrefix("?(") {
                    let expr = String(inside.dropFirst(2).dropLast(inside.hasSuffix(")") ? 1 : 0))
                    current = current.flatMap { value -> [Any] in
                        let items = (value as? [Any]) ?? [value]
                        return items.filter { matchFilter(expr, item: $0) }
                    }
                } else if inside.contains(":") && inside.split(separator: ":", omittingEmptySubsequences: false).allSatisfy({ $0.isEmpty || Int($0) != nil }) {
                    let pieces = inside.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
                    current = current.flatMap { value -> [Any] in
                        guard let array = value as? [Any] else { return [] }
                        var start = pieces.first.flatMap { Int($0) } ?? 0
                        var end = pieces.count > 1 ? (Int(pieces[1]) ?? array.count) : array.count
                        if start < 0 { start = max(array.count + start, 0) }
                        if end < 0 { end = max(array.count + end, 0) }
                        start = min(start, array.count); end = min(end, array.count)
                        guard start < end else { return [] }
                        return Array(array[start..<end])
                    }
                } else if inside.contains(",") {
                    let keys = inside.split(separator: ",").map {
                        $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t'\""))
                    }
                    current = current.flatMap { value -> [Any] in
                        if let array = value as? [Any] {
                            return keys.compactMap { key in
                                guard let index = Int(key) else { return nil }
                                let resolved = index < 0 ? array.count + index : index
                                return (resolved >= 0 && resolved < array.count) ? array[resolved] : nil
                            }
                        }
                        if let dict = value as? [String: Any] {
                            return keys.compactMap { dict[$0] }
                        }
                        return []
                    }
                } else if let index = Int(inside) {
                    current = current.compactMap { value in
                        guard let array = value as? [Any] else { return nil }
                        let resolved = index < 0 ? array.count + index : index
                        guard resolved >= 0, resolved < array.count else { return nil }
                        return array[resolved]
                    }
                } else {
                    let key = inside.trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
                    current = current.compactMap { ($0 as? [String: Any])?[key] }
                }
            } else {
                break
            }
            if current.isEmpty { break }
        }
        return current
    }


    private static func matchingBracket(_ text: String) -> String.Index? {
        var depth = 0
        var quote: Character? = nil
        var index = text.startIndex
        while index < text.endIndex {
            let char = text[index]
            if let q = quote {
                if char == q { quote = nil }
            } else if char == "'" || char == "\"" {
                quote = char
            } else if char == "[" {
                depth += 1
            } else if char == "]" {
                depth -= 1
                if depth == 0 { return index }
            }
            index = text.index(after: index)
        }
        return nil
    }

    private static func readName(_ text: String) -> (String, String) {
        var name = ""
        var index = text.startIndex
        while index < text.endIndex {
            let char = text[index]
            if char == "." || char == "[" { break }
            name.append(char)
            index = text.index(after: index)
        }
        return (name, String(text[index...]))
    }

    private static func children(of value: Any) -> [Any] {
        if let array = value as? [Any] { return array }
        if let dict = value as? [String: Any] {
            return dict.keys.sorted().compactMap { dict[$0] }
        }
        return []
    }

    private static func collectRecursive(_ value: Any, key: String, into found: inout [Any]) {
        if let dict = value as? [String: Any] {
            if let match = dict[key] { found.append(match) }
            for child in dict.values { collectRecursive(child, key: key, into: &found) }
        } else if let array = value as? [Any] {
            for child in array { collectRecursive(child, key: key, into: &found) }
        }
    }


    private static func collectAllRecursive(_ value: Any, into found: inout [Any]) {
        for child in children(of: value) {
            found.append(child)
            collectAllRecursive(child, into: &found)
        }
    }

    /// [?(@.field op value)] / [?(@.field)] / [?(@['field'] =~ /re/)] 常见过滤。
    private static func matchFilter(_ expr: String, item: Any) -> Bool {
        let text = expr.trimmingCharacters(in: .whitespaces)
        // && / || 组合（简单切分）
        if text.contains("&&") {
            return text.components(separatedBy: "&&").allSatisfy { matchFilter($0, item: item) }
        }
        if text.contains("||") {
            return text.components(separatedBy: "||").contains { matchFilter($0, item: item) }
        }
        let pattern = #"^@(?:\.([\w$]+)|\['([^']+)'\]|\["([^"]+)"\])?\s*(==|!=|>=|<=|>|<|=~|in)?\s*(.*)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
        else { return false }
        func group(_ index: Int) -> String? {
            guard match.range(at: index).location != NSNotFound,
                  let range = Range(match.range(at: index), in: text) else { return nil }
            return String(text[range])
        }
        let field = group(1) ?? group(2) ?? group(3)
        let actual: Any?
        if let field = field {
            actual = (item as? [String: Any])?[field]
        } else {
            actual = item
        }
        guard let op = group(4) else {
            // 存在性 / 真值
            if actual == nil || actual is NSNull { return false }
            if let bool = actual as? Bool { return bool }
            return !stringify(actual).isEmpty
        }
        let expectedRaw = (group(5) ?? "").trimmingCharacters(in: .whitespaces)
        let expected = expectedRaw.trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
        let actualText = stringify(actual)
        switch op {
        case "==": return actualText == expected
        case "!=": return actualText != expected
        case ">", "<", ">=", "<=":
            guard let a = Double(actualText), let b = Double(expected) else {
                switch op {
                case ">": return actualText > expected
                case "<": return actualText < expected
                case ">=": return actualText >= expected
                default: return actualText <= expected
                }
            }
            switch op {
            case ">": return a > b
            case "<": return a < b
            case ">=": return a >= b
            default: return a <= b
            }
        case "=~":
            let patternText = expected.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard let re = try? NSRegularExpression(pattern: patternText) else { return false }
            return re.firstMatch(in: actualText, range: NSRange(actualText.startIndex..., in: actualText)) != nil
        case "in":
            return expectedRaw.contains(actualText)
        default:
            return false
        }
    }

    static func stringify(_ value: Any?) -> String {
        guard let value = value else { return "" }
        if let string = value as? String { return string }
        if let node = value as? HTMLNode { return node.outerHTML }
        if String(describing: type(of: value)) == "Bool"
            || String(describing: type(of: value)).contains("Boolean"),
           let bool = value as? Bool { return bool ? "true" : "false" }
        if let number = value as? NSNumber {
            // 整数不带小数点，长 ID 不用科学计数
            if number.doubleValue == Double(number.int64Value) && abs(number.doubleValue) < 9.0e15 {
                return String(number.int64Value)
            }
            return number.stringValue
        }
        if let bool = value as? Bool { return bool ? "true" : "false" }
        if value is NSNull { return "" }
        if let data = try? JSONSerialization.data(withJSONObject: value),
           let text = String(data: data, encoding: .utf8) {
            return text
        }
        return String(describing: value)
    }
}

// MARK: - 引擎

struct ExploreCategory: Identifiable {
    var id: String { title + "|" + url }
    var title: String
    var url: String        // 空 = 分组标题
    var isGroup: Bool { url.isEmpty }
}

final class SourceEngine {
    let source: LegadoSource
    private weak var store: SourceStore?
    private let queue = DispatchQueue(label: "legado.engine", qos: .userInitiated)
    private var context: JSContext?
    private var javaBridge: JavaBridge?
    private var sourceBridge: SourceBridge?
    private var cacheBridge: CacheBridge?
    private var cookieBridge: CookieBridge?
    private var bookBridge: BookBridge?
    private var chapterBridge: ChapterBridge?
    private let cache = EngineCache()

    // 规则求值上下文（仅在 queue 上访问）
    var variables: [String: String] = [:]
    private var currentRoot: Any?
    private var putVariables: [String: String] = [:]
    private var cachedHeaders: [String: String]?
    var lastJSError: String = ""

    init(source: LegadoSource, store: SourceStore) {
        self.source = source
        self.store = store
    }

    // MARK: 上下文

    private func ensureContext() -> JSContext {
        if let context = context { return context }
        let ctx = JSContext()!
        ctx.exceptionHandler = { _, exception in
            print("[书源 JS 异常] \(exception?.toString() ?? "")")
        }
        let java = JavaBridge(context: ctx)
        java.engine = self
        let sourceBridge = SourceBridge(source: source, store: store ?? SourceStore(), context: ctx)
        let cacheBridge = CacheBridge(cache: cache, context: ctx)
        let cookieBridge = CookieBridge()
        let bookBridge = BookBridge()
        let chapterBridge = ChapterBridge()
        self.javaBridge = java
        self.sourceBridge = sourceBridge
        self.cacheBridge = cacheBridge
        self.cookieBridge = cookieBridge
        self.bookBridge = bookBridge
        self.chapterBridge = chapterBridge

        let global = ctx.globalObject!
        global.setValue(java, forProperty: "java")
        global.setValue(sourceBridge, forProperty: "source")
        global.setValue(cacheBridge, forProperty: "cache")
        global.setValue(cookieBridge, forProperty: "cookie")
        global.setValue(bookBridge, forProperty: "book")
        global.setValue(chapterBridge, forProperty: "chapter")
        global.setValue(["isNightTheme": false], forProperty: "activity")
        global.setValue("", forProperty: "result")
        global.setValue(source.bookSourceUrl, forProperty: "baseUrl")
        global.setValue(1, forProperty: "page")
        global.setValue("", forProperty: "key")

        // JSC 没有 btoa/atob，注入 polyfill
        ctx.evaluateScript("""
        var btoa = function(input) {
            var chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=';
            var output = ''; var i = 0;
            while (i < input.length) {
                var a = input.charCodeAt(i++); var b = input.charCodeAt(i++); var c = input.charCodeAt(i++);
                var hasB = !isNaN(b); var hasC = !isNaN(c);
                output += chars.charAt(a >> 2);
                output += chars.charAt(((a & 3) << 4) | (hasB ? b >> 4 : 0));
                output += hasB ? chars.charAt(((b & 15) << 2) | (hasC ? c >> 6 : 0)) : '=';
                output += hasC ? chars.charAt(c & 63) : '=';
            }
            return output;
        };
        var atob = function(input) {
            var chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=';
            var output = ''; var buffer = 0; var bits = 0;
            for (var i = 0; i < input.length; i++) {
                var value = chars.indexOf(input.charAt(i));
                if (value < 0 || value === 64) { continue; }
                buffer = (buffer << 6) | value; bits += 6;
                if (bits >= 8) { bits -= 8; output += String.fromCharCode((buffer >> bits) & 255); }
            }
            return output;
        };
        """)

        // Packages.* 是 Java 互操作（签名/AES 类源），明确报错而不是静默失败
        ctx.evaluateScript("""
        var Packages = new Proxy({}, { get: function(_, prop) {
            throw new Error('该书源依赖 Java Packages.' + String(prop) + '（签名/解密类），本应用暂不支持');
        }});
        var console = { log: function(x) { java.log(x); }, warn: function(x) { java.log(x); },
                        error: function(x) { java.log(x); } };
        var org = { jsoup: { Jsoup: {
            parse: function(html) { return java.parseHtml(String(html)); },
            parseBodyFragment: function(html) { return java.parseHtml(String(html)); }
        } } };
        """)
        if !source.jsLib.isEmpty {
            ctx.evaluateScript(source.jsLib)
        }
        if !source.loginUrl.isEmpty {
            ctx.evaluateScript(source.loginUrl)
        }
        context = ctx
        return ctx
    }

    /// 求值 JS：先试表达式/完成值形式（eval 包裹），语法不过再用函数包裹（支持顶层 return）。
    private func evalJS(_ code: String) -> JSValue? {
        let ctx = ensureContext()
        ctx.exception = nil
        // 用 JSON 编码把代码安全地嵌进 eval 字符串
        let encoded = (try? JSONSerialization.data(withJSONObject: [code]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
        let inner = String(encoded.dropFirst().dropLast())
        var value = ctx.evaluateScript("(function(){ return eval(\(inner)); }).call(source)")
        if ctx.exception != nil {
            ctx.exception = nil
            value = ctx.evaluateScript("(function(){\n\(code)\n}).call(source)")
            if ctx.exception != nil {
                lastJSError = ctx.exception?.toString() ?? ""
                print("[书源 JS 求值失败] \(lastJSError)")
                ctx.exception = nil
                return nil
            }
        }
        return value
    }

    private func setGlobal(_ name: String, _ value: Any) {
        ensureContext().globalObject.setValue(value, forProperty: name)
    }
}

extension SourceEngine {

    // MARK: 请求

    private func sourceHeaders() -> [String: String] {
        if let cached = cachedHeaders { return cached }
        var headers: [String: String] = [:]
        let raw = source.header.trimmingCharacters(in: .whitespacesAndNewlines)
        if !raw.isEmpty {
            var jsonText = raw
            if raw.hasPrefix("<js>") && raw.hasSuffix("</js>") {
                let code = String(raw.dropFirst(4).dropLast(5))
                jsonText = evalJS(code)?.toString() ?? "{}"
            } else if raw.hasPrefix("@js:") {
                jsonText = evalJS(String(raw.dropFirst(4)))?.toString() ?? "{}"
            }
            if let data = jsonText.data(using: .utf8),
               let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                for (key, value) in dict { headers[key] = JSONPath.stringify(value) }
            }
        }
        if let loginHeader = UserDefaults.standard.string(forKey: "loginHeader:" + source.bookSourceUrl),
           let data = loginHeader.data(using: .utf8),
           let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            for (key, value) in dict { headers[key] = JSONPath.stringify(value) }
        }
        cachedHeaders = headers
        return headers
    }

    /// 拆 URL 尾部的 ,{...} 选项（headers/method/body），处理 data URL 内的逗号。
    private func splitUrlOptions(_ urlString: String) -> (String, [String: Any]) {
        var searchFrom = urlString.endIndex
        while let comma = urlString[..<searchFrom].lastIndex(of: ",") {
            let tail = String(urlString[urlString.index(after: comma)...])
                .trimmingCharacters(in: .whitespaces)
            if tail.hasPrefix("{"), tail.hasSuffix("}"),
               let data = tail.data(using: .utf8),
               let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
               dict.keys.contains(where: { ["headers", "method", "body", "type", "charset", "bodyJs", "webJs", "useWebView", "webView", "retry", "dnsIp", "origin", "js"].contains($0) }) {
                return (String(urlString[..<comma]), dict)
            }
            searchFrom = comma
            if comma == urlString.startIndex { break }
        }
        return (urlString, [:])
    }

    func fetch(
        urlString rawUrl: String,
        extraHeaders: [String: String] = [:],
        includeSourceHeaders: Bool = true,
        base: String? = nil
    ) throws -> HTTPResult {
        let (urlPart, options) = splitUrlOptions(rawUrl.trimmingCharacters(in: .whitespacesAndNewlines))

        // data URL：application/json 返回文本；自定义 mediatype 返回 hex 串（供 hexDecodeToString 还原）
        if urlPart.hasPrefix("data:") {
            return decodeDataUrl(urlPart)
        }

        var headers: [String: String] = [:]
        if includeSourceHeaders {
            for (key, value) in sourceHeaders() { headers[key] = value }
        }
        if let optionHeaders = options["headers"] as? [String: Any] {
            for (key, value) in optionHeaders { headers[key] = JSONPath.stringify(value) }
        } else if let headerText = options["headers"] as? String,
                  let data = headerText.data(using: .utf8),
                  let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            for (key, value) in dict { headers[key] = JSONPath.stringify(value) }
        }
        for (key, value) in extraHeaders { headers[key] = value }
        if headers.keys.first(where: { $0.lowercased() == "user-agent" }) == nil {
            headers["User-Agent"] = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
        }

        let method = ((options["method"] as? String) ?? "GET").uppercased()
        var body = options["body"] as? String
        if body == nil, let bodyObject = options["body"],
           let data = try? JSONSerialization.data(withJSONObject: bodyObject) {
            body = String(data: data, encoding: .utf8)
        }
        if let bodyJs = options["bodyJs"] as? String, method != "GET" {
            // bodyJs 语义见下方响应后处理；请求体由 body 字段给出
            _ = bodyJs
        }
        let charset = options["charset"] as? String
        let resolved = resolveUrl(urlPart, base: base)
        let retryCount = max(0, min(3, (options["retry"] as? NSNumber)?.intValue ?? 0))
        var response: HTTPResult!
        var lastError: Error?
        for _ in 0...retryCount {
            do {
                response = try SyncHTTP.request(
                    urlString: resolved, method: method, headers: headers,
                    body: body, charset: charset)
                lastError = nil
                break
            } catch {
                lastError = error
            }
        }
        if let lastError = lastError { throw lastError }
        // URL 选项 bodyJs：响应体后处理（如番茄字体混淆解码 fqDecL(result)）
        if let bodyJs = options["bodyJs"] as? String, !bodyJs.isEmpty {
            setGlobal("result", response.body)
            setGlobal("baseUrl", resolved)
            if let value = evalJS(bodyJs), !value.isUndefined, !value.isNull {
                let processed = jsValueToString(value)
                if !processed.isEmpty {
                    response.body = processed
                    response.data = Data(processed.utf8)
                }
            }
        }
        return response
    }

    func fetchWithMethod(
        urlString: String, method: String, headers: [String: String], body: String?
    ) throws -> HTTPResult {
        let (urlPart, options) = splitUrlOptions(urlString.trimmingCharacters(in: .whitespacesAndNewlines))
        if urlPart.hasPrefix("data:") { return decodeDataUrl(urlPart) }
        var merged = sourceHeaders()
        if let optionHeaders = options["headers"] as? [String: Any] {
            for (key, value) in optionHeaders { merged[key] = JSONPath.stringify(value) }
        }
        for (key, value) in headers { merged[key] = value }
        if merged.keys.first(where: { $0.lowercased() == "user-agent" }) == nil {
            merged["User-Agent"] = JavaBridge(context: ensureContext()).getWebViewUA()
        }
        return try SyncHTTP.request(
            urlString: resolveUrl(urlPart), method: method, headers: merged,
            body: body ?? (options["body"] as? String),
            charset: options["charset"] as? String)
    }

    private func decodeDataUrl(_ urlString: String) -> HTTPResult {
        // data:[mediatype][;base64],<data>
        guard let comma = urlString.firstIndex(of: ",") else {
            return HTTPResult(body: "", data: Data(), statusCode: 200, headers: [:])
        }
        let meta = String(urlString[urlString.index(urlString.startIndex, offsetBy: 5)..<comma])
        let payload = String(urlString[urlString.index(after: comma)...])
        let isBase64 = meta.contains("base64")
        let mediaType = meta.split(separator: ";").first.map(String.init) ?? ""
        var data = Data()
        if isBase64 {
            data = Data(base64Encoded: payload) ?? Data()
        } else {
            data = Data(payload.removingPercentEncoding?.utf8 ?? payload.utf8)
        }
        let body: String
        if let text = String(data: data, encoding: .utf8),
           mediaType.isEmpty || mediaType.contains("json") || mediaType.contains("text")
            || !text.unicodeScalars.contains(where: { $0.value < 9 }) {
            body = text
        } else {
            body = data.map { String(format: "%02x", $0) }.joined()
        }
        return HTTPResult(body: body, data: data, statusCode: 200, headers: [:])
    }

    func resolveUrl(_ urlString: String, base: String? = nil) -> String {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return trimmed }
        // 未编码的中文/空格会让 URL(string:) 返回 nil，统一百分号编码非 ASCII
        func encodeNonASCII(_ text: String) -> String {
            var allowed = CharacterSet.urlQueryAllowed
            allowed.insert(charactersIn: "%")
            return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
        }
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") || trimmed.hasPrefix("data:") {
            return encodeNonASCII(trimmed)
        }
        if trimmed.hasPrefix("//") {
            let scheme = (base ?? source.bookSourceUrl).hasPrefix("http://") ? "http:" : "https:"
            return encodeNonASCII(scheme + trimmed)
        }
        let baseString = base ?? source.bookSourceUrl
        if let baseUrl = URL(string: baseString),
           let resolved = URL(string: encodeNonASCII(trimmed), relativeTo: baseUrl) {
            return resolved.absoluteString
        }
        return encodeNonASCII(trimmed)
    }

    // MARK: 模板 {{...}}

    /// 展开模板：{{key}} {{page}} {{$.path}} {{JS 表达式}}，另支持 @get:{k}。
    func expandTemplate(
        _ template: String,
        root: Any?,
        key: String = "",
        page: Int = 1
    ) -> String {
        var text = template
        // @get:{name}
        while let range = text.range(of: "@get:{") {
            guard let close = text[range.upperBound...].firstIndex(of: "}") else { break }
            let name = String(text[range.upperBound..<close])
            text.replaceSubrange(range.lowerBound...close, with: putVariables[name] ?? "")
        }
        var result = ""
        var rest = Substring(text)
        while let open = rest.range(of: "{{") {
            result += rest[..<open.lowerBound]
            guard let close = rest[open.upperBound...].range(of: "}}") else {
                result += rest[open.lowerBound...]
                rest = ""
                break
            }
            let expr = String(rest[open.upperBound..<close.lowerBound])
                .trimmingCharacters(in: .whitespaces)
            result += evalTemplateExpr(expr, root: root, key: key, page: page)
            rest = rest[close.upperBound...]
        }
        result += rest
        return result
    }

    private func evalTemplateExpr(_ expr: String, root: Any?, key: String, page: Int) -> String {
        if expr == "key" {
            var allowed = CharacterSet.alphanumerics
            allowed.insert(charactersIn: "-._~")
            return key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
        }
        if expr == "page" { return String(page) }
        // {{$.a##正则##替换}} 形式
        if expr.hasPrefix("$") {
            for alternative in expr.components(separatedBy: "||") {
                let value = applyRegexSuffix(
                    evalJSONPathString(alternative.trimmingCharacters(in: .whitespaces), root: root),
                    rule: alternative, alreadyApplied: true)
                if !value.isEmpty { return value }
            }
            return ""
        }
        setGlobal("page", page)
        setGlobal("key", key)
        if let value = evalJS(expr), !value.isUndefined, !value.isNull {
            return value.toString() ?? ""
        }
        return ""
    }

    private func evalJSONPathString(_ expr: String, root: Any?) -> String {
        let path = expr.components(separatedBy: "##").first ?? expr
        let values = JSONPath.eval(path, on: root)
        return values.map { JSONPath.stringify($0) }.joined(separator: "\n")
    }

    /// 处理规则尾部的 ##正则 或 ##正则##替换。
    private func applyRegexSuffix(_ value: String, rule: String, alreadyApplied: Bool = false) -> String {
        if rule.contains("###") {
            // ### 仅替换第一个匹配
            let parts = rule.components(separatedBy: "###")
            guard parts.count >= 2 else { return value }
            let pattern = parts[1].components(separatedBy: "##").first ?? parts[1]
            let replacement = parts.count >= 3 ? parts[2] : ""
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value))
            else { return value }
            return regex.stringByReplacingMatches(
                in: value, range: match.range, withTemplate: replacement)
        }
        let parts = rule.components(separatedBy: "##")
        guard parts.count >= 2 else { return value }
        let pattern = parts[1]
        let replacement = parts.count >= 3 ? parts[2] : ""
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return value }
        let range = NSRange(value.startIndex..., in: value)
        return regex.stringByReplacingMatches(in: value, range: range, withTemplate: replacement)
    }
}

extension SourceEngine {

    // MARK: 规则求值

    /// 对当前上下文对象求一条规则并返回字符串（java.getString 用）。
    func evalRuleString(_ rule: String) -> String {
        evalRule(rule, root: currentRoot, baseUrl: source.bookSourceUrl)
    }

    func evalRuleString(_ rule: String, content: String) -> String {
        evalRule(rule, root: parseBody(content), baseUrl: source.bookSourceUrl)
    }

    func evalRuleStringList(_ rule: String, content: String?) -> [String] {
        let root = content.map { parseBody($0) } ?? currentRoot ?? ""
        let items = evalBookList(rule, root: root, baseUrl: source.bookSourceUrl)
        if !items.isEmpty {
            return items.map { item in
                if let node = item as? HTMLNode { return node.text }
                return JSONPath.stringify(item)
            }
        }
        let single = evalRule(rule, root: root, baseUrl: source.bookSourceUrl)
        return single.isEmpty ? [] : single.components(separatedBy: "\n")
    }

    func evalRuleElements(_ rule: String, content: String?) -> [HTMLNode] {
        let root = content.map { parseBody($0) } ?? currentRoot ?? ""
        return evalBookList(rule, root: root, baseUrl: source.bookSourceUrl)
            .compactMap { $0 as? HTMLNode }
    }

    /// 根对象转字符串：HTML 节点取 outerHTML，JSON 取序列化，字符串原样。
    func rootString(_ root: Any?) -> String {
        guard let root = root else { return "" }
        if let node = root as? HTMLNode { return node.outerHTML }
        if let text = root as? String { return text }
        return JSONPath.stringify(root)
    }

    func rootNodes(_ root: Any?) -> [HTMLNode] {
        if let node = root as? HTMLNode { return [node] }
        if let text = root as? String, text.contains("<") {
            return [HTMLNode.parse(text)]
        }
        return []
    }

    /// 规则求值主入口。root 为解析后的 JSON 对象或字符串。
    func evalRule(_ rawRule: String, root inputRoot: Any?, baseUrl: String) -> String {
        let rule = rawRule.trimmingCharacters(in: .whitespacesAndNewlines)
        if rule.isEmpty { return "" }
        var root = inputRoot
        if let text = root as? String {
            let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if (trimmedText.hasPrefix("{") || trimmedText.hasPrefix("[")),
               rule.hasPrefix("$") || rule.hasPrefix("@json:") {
                root = parseBody(text)
            }
        }
        currentRoot = root
        setGlobal("baseUrl", baseUrl)
        setGlobal("src", rootString(root))

        // 换行分段：上一段结果喂下一段（如 $..name\n<js>...</js>）
        let lines = rule.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if lines.count > 1 {
            var current: Any? = root
            var value = ""
            for line in lines {
                value = evalRule(line, root: current, baseUrl: baseUrl)
                current = parseBody(value)
                setGlobal("result", value)
                setGlobal("src", value)
            }
            return value
        }

        // @put:{k: 字段} 后缀：先求值存变量，再继续主体
        var working = rule
        if let putRange = working.range(of: "@put:{") {
            if let close = working[putRange.upperBound...].firstIndex(of: "}") {
                let inside = String(working[putRange.upperBound..<close])
                for pair in inside.split(separator: ",") {
                    let kv = pair.split(separator: ":", maxSplits: 1)
                    if kv.count == 2 {
                        let name = kv[0].trimmingCharacters(in: .whitespaces)
                        let field = kv[1].trimmingCharacters(in: .whitespaces)
                        putVariables[name] = evalRule(field, root: root, baseUrl: baseUrl)
                    }
                }
                working = String(working[..<putRange.lowerBound])
                    + String(working[working.index(after: close)...])
            }
        }

        // || 首个非空（不在 {{}} 内的简单切分）
        let alternatives = splitTopLevel(working, separator: "||")
        if alternatives.count > 1 {
            for alternative in alternatives {
                let value = evalRule(alternative, root: root, baseUrl: baseUrl)
                if !value.isEmpty { return value }
            }
            return ""
        }

        // && 拼接
        let joined = splitTopLevel(working, separator: "&&")
        if joined.count > 1 {
            let parts = joined.map { evalRule($0, root: root, baseUrl: baseUrl) }
                .filter { !$0.isEmpty }
            return parts.joined(separator: "\n")
        }

        // 规则<js>...</js> 后处理 / 纯 <js>
        if let jsOpen = working.range(of: "<js>"),
           let jsClose = working.range(of: "</js>", range: jsOpen.upperBound..<working.endIndex) {
            let before = String(working[..<jsOpen.lowerBound])
                .trimmingCharacters(in: .whitespaces)
            let code = String(working[jsOpen.upperBound..<jsClose.lowerBound])
            let baseValue = before.isEmpty
                ? rootString(root)
                : evalRule(before, root: root, baseUrl: baseUrl)
            if code.trimmingCharacters(in: .whitespaces).hasPrefix("##") {
                // B 源怪癖：<js>##正则</js> 当正则删除处理
                return applyRegexSuffix(baseValue, rule: "x" + code.trimmingCharacters(in: .whitespaces))
            }
            setGlobal("result", baseValue)
            setGlobal("src", baseValue)
            let after = String(working[jsClose.upperBound...])
                .trimmingCharacters(in: .whitespaces)
            if let value = evalJS(code), !value.isUndefined, !value.isNull {
                let jsText = jsValueToString(value)
                if !after.isEmpty {
                    // <js>生成HTML</js>div.item 形态：JS 结果再走后续规则
                    return evalRule(after, root: parseBody(jsText), baseUrl: baseUrl)
                }
                return jsText
            }
            // 整段 JS 失败时返回空，不要把整页原文当结果（会显示成网页乱码）
            return before.isEmpty ? "" : baseValue
        }

        // 字段@js:表达式 / @js:整段
        if let jsRange = working.range(of: "@js:") {
            let before = String(working[..<jsRange.lowerBound])
                .trimmingCharacters(in: .whitespaces)
            let code = String(working[jsRange.upperBound...])
            let baseValue = before.isEmpty
                ? rootString(root)
                : evalRule(before, root: root, baseUrl: baseUrl)
            setGlobal("result", baseValue)
            if let value = evalJS(code), !value.isUndefined, !value.isNull {
                return jsValueToString(value)
            }
            return before.isEmpty ? "" : baseValue
        }

        // ##正则 后缀
        let mainPart = working.components(separatedBy: "###").first?
            .components(separatedBy: "##").first ?? working
        let value = evalMainRule(mainPart, root: root, baseUrl: baseUrl)
        return applyRegexSuffix(value, rule: working)
    }


    /// 主规则求值：JSONPath / HTML 选择器 / XPath / 正则 / 模板 / 字面量。
    private func evalMainRule(_ mainPart: String, root: Any?, baseUrl: String) -> String {
        let rule = mainPart.trimmingCharacters(in: .whitespaces)
        if rule.isEmpty { return "" }
        let lower = rule.lowercased()
        // 显式前缀
        if lower.hasPrefix("@json:") {
            let path = String(rule.dropFirst(6))
            return JSONPath.eval(path, on: root)
                .map { JSONPath.stringify($0) }.joined(separator: "\n")
        }
        if lower.hasPrefix("@css:") || lower.hasPrefix("@xpath:") {
            return evalHTMLRule(rule, root: root)
        }
        // 正则捕获组 $1 $2（AllInOne 正则列表的字段规则）
        if let regex = try? NSRegularExpression(pattern: "^\\$(\\d+)$"),
           let match = regex.firstMatch(in: rule, range: NSRange(rule.startIndex..., in: rule)),
           let range = Range(match.range(at: 1), in: rule),
           let dict = root as? [String: Any] {
            return JSONPath.stringify(dict["$\(rule[range])"] ?? dict["group\(rule[range])"])
        }
        // :正则 规则（对根字符串匹配，取捕获组拼接）
        if rule.hasPrefix(":") && rule.count > 1 {
            return evalRegexRule(String(rule.dropFirst()), root: root)
        }
        if rule.contains("{{") {
            return expandTemplate(rule, root: root)
        }
        if let node = root as? HTMLNode,
           rule.range(of: "^[a-zA-Z][\\w-]*$", options: .regularExpression) != nil,
           !["class", "id", "tag", "text", "children"].contains(rule.lowercased()) || rule.lowercased() == "text" {
            // 字段规则直接写属性名：text / href / src / content 等
            let value = node.attr(rule)
            if !value.isEmpty || rule.lowercased() == "text" { return value }
        }
        // HTML 规则：根是节点，或规则像选择器
        if root is HTMLNode || isHTMLRule(rule) {
            let value = evalHTMLRule(rule, root: root)
            if !value.isEmpty { return value }
            if root is HTMLNode { return "" }
        }
        if rule.hasPrefix("$") || isBareField(rule) {
            return JSONPath.eval(rule, on: root)
                .map { JSONPath.stringify($0) }.joined(separator: "\n")
        }
        return expandTemplate(rule, root: root)
    }

    private func isHTMLRule(_ rule: String) -> Bool {
        let prefixes = ["class.", "id.", "tag.", "text.", "children", "@css:", "@xpath:"]
        if prefixes.contains(where: { rule.lowercased().hasPrefix($0) }) { return true }
        if rule.hasPrefix("/") || rule.hasPrefix("./") || rule.hasPrefix("../") { return true }
        if rule.contains("@text") || rule.contains("@href") || rule.contains("@src")
            || rule.contains("@html") || rule.contains("@ownText") || rule.contains("@content") {
            return true
        }
        return HTMLRule.looksLikeCSS(rule)
    }

    /// HTML 规则求值：选择器链 + 尾部 @属性（默认 text）。
    private func evalHTMLRule(_ rule: String, root: Any?) -> String {
        let nodes = rootNodes(root)
        guard !nodes.isEmpty else { return "" }
        var selector = rule.trimmingCharacters(in: .whitespaces)
        var attribute = "text"
        // XPath 末尾 /@attr 或 /text()
        if selector.hasPrefix("/") || selector.lowercased().hasPrefix("@xpath:") {
            if let regex = try? NSRegularExpression(pattern: "/@([\\w-]+)$"),
               let match = regex.firstMatch(in: selector, range: NSRange(selector.startIndex..., in: selector)),
               let range = Range(match.range(at: 1), in: selector) {
                attribute = String(selector[range])
                let endIndex = selector.index(
                    selector.startIndex, offsetBy: match.range.location)
                selector = String(selector[..<endIndex])
            } else if selector.hasSuffix("/text()") {
                attribute = "text"
                selector = String(selector.dropLast(7))
            }
        } else {
            // 尾部 @属性：最后一个 @ 段若是已知属性或普通属性名
            let segments = splitChainSegments(selector)
            if segments.count >= 2, let last = segments.last {
                // 只剥已知属性段。尾部裸标签（@li/@a/@div）是选择器段，
                // 不是属性——剥掉会让 class.dir clear@li 只剩容器节点，
                // 目录取不到章节（笔趣阁⛅目录为空的真因）。
                let known = ["text", "owntext", "textnodes", "html", "outerhtml", "all",
                             "data", "val", "href", "src", "content", "title", "alt",
                             "value", "onclick", "poster", "background"]
                let attrName = last.lowercased()
                let isSelectorSegment = ["class.", "id.", "tag.", "text.", "children"]
                    .contains { last.hasPrefix($0) }
                if !isSelectorSegment && (known.contains(attrName)
                    || attrName.hasPrefix("data-")) {
                    attribute = last
                    selector = segments.dropLast().joined(separator: "@")
                }
            }
        }
        let matched = HTMLRule.select(selector, from: nodes)
        return matched.map { $0.attr(attribute) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    private func splitChainSegments(_ text: String) -> [String] {
        var parts: [String] = []
        var depth = 0
        var current = ""
        for char in text {
            if char == "[" { depth += 1 }
            if char == "]" { depth = max(depth - 1, 0) }
            if char == "@" && depth == 0 {
                parts.append(current); current = ""
            } else {
                current.append(char)
            }
        }
        parts.append(current)
        return parts
    }

    /// :正则 规则：返回所有匹配的捕获组（无组取整段），换行拼接。
    private func evalRegexRule(_ pattern: String, root: Any?) -> String {
        let text = rootString(root)
        guard let regex = try? NSRegularExpression(
            pattern: pattern, options: [.dotMatchesLineSeparators]) else { return "" }
        var results: [String] = []
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            if match.numberOfRanges > 1 {
                for index in 1..<match.numberOfRanges {
                    if let range = Range(match.range(at: index), in: text) {
                        results.append(String(text[range]))
                    }
                }
            } else if let range = Range(match.range, in: text) {
                results.append(String(text[range]))
            }
        }
        return results.joined(separator: "\n")
    }

    /// 正则列表：每条匹配转 dict，字段规则用 $1/$2 取组，$0 整段。
    private func evalRegexList(_ pattern: String, root: Any) -> [Any] {
        let text = rootString(root)
        guard let regex = try? NSRegularExpression(
            pattern: pattern, options: [.dotMatchesLineSeparators]) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
            var dict: [String: Any] = [:]
            for index in 0..<match.numberOfRanges {
                if let range = Range(match.range(at: index), in: text) {
                    dict["$\(index)"] = String(text[range])
                }
            }
            return dict as Any
        }
    }

    private func isBareField(_ text: String) -> Bool {
        // 裸字段名：字母/下划线开头，后接字母数字下划线，可带 [n]/[*]
        guard let first = text.first, first.isLetter || first == "_" else { return false }
        return text.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "[" || $0 == "]" || $0 == "*" }
    }

    private func splitTopLevel(_ text: String, separator: String) -> [String] {
        var parts: [String] = []
        var depth = 0
        var current = ""
        var quote: Character? = nil
        var index = text.startIndex
        while index < text.endIndex {
            let char = text[index]
            if let q = quote {
                current.append(char)
                if char == q { quote = nil }
                index = text.index(after: index)
                continue
            }
            if text[index...].hasPrefix("{{") {
                depth += 1
                current += "{{"
                index = text.index(index, offsetBy: 2)
                continue
            }
            if text[index...].hasPrefix("}}") {
                depth = max(depth - 1, 0)
                current += "}}"
                index = text.index(index, offsetBy: 2)
                continue
            }
            if char == "'" || char == "\"" {
                quote = char
                current.append(char)
                index = text.index(after: index)
                continue
            }
            if char == "[" || char == "(" { depth += 1 }
            if char == "]" || char == ")" { depth = max(depth - 1, 0) }
            if depth == 0 && text[index...].hasPrefix(separator) {
                parts.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
                index = text.index(index, offsetBy: separator.count)
                continue
            }
            current.append(char)
            index = text.index(after: index)
        }
        parts.append(current.trimmingCharacters(in: .whitespaces))
        return parts
    }

    private func jsValueToString(_ value: JSValue) -> String {
        if value.isString { return value.toString() ?? "" }
        if value.isNumber {
            let number = value.toNumber() ?? 0
            if number.doubleValue == Double(number.int64Value) {
                return String(number.int64Value)
            }
            return number.stringValue
        }
        if value.isBoolean { return value.toBool() ? "true" : "false" }
        if let dict = value.toDictionary(),
           let data = try? JSONSerialization.data(withJSONObject: dict),
           let text = String(data: data, encoding: .utf8) {
            return text
        }
        if let array = value.toArray(),
           let data = try? JSONSerialization.data(withJSONObject: array),
           let text = String(data: data, encoding: .utf8) {
            return text
        }
        return value.toString() ?? ""
    }

    /// 解析响应体：JSON 对象/数组、HTML DOM，或原样字符串。
    private func parseBody(_ body: String) -> Any {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if (trimmed.hasPrefix("{") || trimmed.hasPrefix("[")),
           let data = trimmed.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) {
            return object
        }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("<!doctype") || lower.hasPrefix("<html")
            || (trimmed.hasPrefix("<") && trimmed.contains(">") && lower.contains("</")) {
            return HTMLNode.parse(body)
        }
        return body
    }

    /// bookList 求值：JSONPath / HTML 选择器 / XPath / 正则 / JS 返回数组。
    private func evalBookList(_ rule: String, root: Any, baseUrl: String) -> [Any] {
        var trimmed = rule.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return [] }
        // 倒序标记
        var reversed = false
        if trimmed.hasPrefix("-") && !trimmed.hasPrefix("-$") {
            let rest = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
            if rest.hasPrefix("$") || rest.hasPrefix("/") || isHTMLRule(rest) {
                reversed = true
                trimmed = rest
            }
        }
        // || 多路
        let alternatives = splitTopLevel(trimmed, separator: "||")
        if alternatives.count > 1 {
            for alternative in alternatives {
                let items = evalBookList(alternative, root: root, baseUrl: baseUrl)
                if !items.isEmpty { return reversed ? Array(items.reversed()) : items }
            }
            return []
        }
        // @put 后缀先执行
        if let putRange = trimmed.range(of: "@put:{") {
            _ = evalRule(trimmed, root: root, baseUrl: baseUrl)
            if let close = trimmed[putRange.upperBound...].firstIndex(of: "}") {
                trimmed = String(trimmed[..<putRange.lowerBound])
                    + String(trimmed[trimmed.index(after: close)...])
                trimmed = trimmed.trimmingCharacters(in: .whitespaces)
            }
        }
        let items: [Any]
        if trimmed.hasPrefix("<js>") || trimmed.hasPrefix("@js:") {
            let code = trimmed.hasPrefix("<js>")
                ? String(trimmed.dropFirst(4).dropLast(trimmed.hasSuffix("</js>") ? 5 : 0))
                : String(trimmed.dropFirst(4))
            setGlobal("result", rootString(root))
            setGlobal("baseUrl", baseUrl)
            currentRoot = root
            if let value = evalJS(code) {
                if let array = value.toArray() {
                    items = array
                } else if let text = value.toString(),
                          let data = text.data(using: .utf8),
                          let array = (try? JSONSerialization.jsonObject(with: data)) as? [Any] {
                    items = array
                } else {
                    items = []
                }
            } else {
                items = []
            }
        } else if trimmed.hasPrefix(":") && trimmed.count > 1 {
            items = evalRegexList(String(trimmed.dropFirst()), root: root)
        } else if trimmed.lowercased().hasPrefix("@json:") {
            items = JSONPath.eval(String(trimmed.dropFirst(6)), on: root)
        } else if isHTMLRule(trimmed) || root is HTMLNode {
            // HTML 列表：去掉尾部 @属性段后选节点
            var selector = trimmed.components(separatedBy: "##").first ?? trimmed
            if !selector.hasPrefix("/") {
                let segments = splitChainSegments(selector)
                if segments.count >= 2, let last = segments.last,
                   !["class.", "id.", "tag.", "text.", "children"].contains(where: { last.hasPrefix($0) }),
                   // 列表规则尾部 @li/@a 等裸标签是选择器段，只剥已知属性段
                   ["text", "owntext", "textnodes", "html", "outerhtml", "all",
                    "data", "val", "href", "src", "content", "title", "alt",
                    "value", "onclick", "poster", "background"].contains(last.lowercased())
                    || last.lowercased().hasPrefix("data-") {
                    selector = segments.dropLast().joined(separator: "@")
                }
            }
            let nodes = rootNodes(root)
            items = nodes.isEmpty ? [] : HTMLRule.select(selector, from: nodes)
        } else {
            let path = trimmed.components(separatedBy: "##").first ?? trimmed
            items = JSONPath.eval(path, on: root)
        }
        return reversed ? Array(items.reversed()) : items
    }

    private func makeBook(item: Any, rules: [String: String], baseUrl: String) -> Book? {
        putVariables = [:]
        // name 先行，保证 @put 在 bookUrl 的 @get 之前执行
        let name = evalRule(rules["name"] ?? "", root: item, baseUrl: baseUrl)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        var book = Book(
            sourceUrl: source.bookSourceUrl,
            sourceName: source.bookSourceName,
            bookUrl: resolveUrl(evalRule(rules["bookUrl"] ?? "", root: item, baseUrl: baseUrl), base: baseUrl),
            title: name
        )
        book.author = evalRule(rules["author"] ?? "", root: item, baseUrl: baseUrl)
        book.intro = evalRule(rules["intro"] ?? "", root: item, baseUrl: baseUrl)
        book.category = evalRule(rules["kind"] ?? "", root: item, baseUrl: baseUrl)
            .replacingOccurrences(of: "\n", with: " · ")
        book.coverUrl = resolveUrl(evalRule(rules["coverUrl"] ?? "", root: item, baseUrl: baseUrl), base: baseUrl)
        book.lastChapterTitle = evalRule(rules["lastChapter"] ?? "", root: item, baseUrl: baseUrl)
        book.wordCountText = evalRule(rules["wordCount"] ?? "", root: item, baseUrl: baseUrl)
        if !putVariables.isEmpty,
           let data = try? JSONSerialization.data(withJSONObject: putVariables) {
            book.variable = String(data: data, encoding: .utf8) ?? ""
        }
        return book
    }
}

extension SourceEngine {

    private func run<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do { continuation.resume(returning: try work()) }
                catch { continuation.resume(throwing: error) }
            }
        }
    }

    func invalidateHeaders() {
        queue.async { [weak self] in self?.cachedHeaders = nil }
    }

    /// 解析 searchUrl/exploreUrl：@js:/<js> 返回 URL，普通模板展开 {{key}}/{{page}}。
    private func resolveRuleUrl(_ raw: String, key: String = "", page: Int = 1) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("@js:") || trimmed.hasPrefix("<js>") {
            let code = trimmed.hasPrefix("<js>")
                ? String(trimmed.dropFirst(4).dropLast(trimmed.hasSuffix("</js>") ? 5 : 0))
                : String(trimmed.dropFirst(4))
            setGlobal("key", key)
            setGlobal("page", page)
            setGlobal("baseUrl", source.bookSourceUrl)
            let value = evalJS(code)
            if let value = value, !value.isUndefined, !value.isNull {
                return jsValueToString(value).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return ""
        }
        return expandTemplate(trimmed, root: nil, key: key, page: page)
    }

    // MARK: 搜索

    func search(keyword: String, page: Int = 1) async throws -> [Book] {
        try await run { [self] in
            guard !source.searchUrl.isEmpty else {
                throw EngineError.message("这个书源没有搜索规则")
            }
            let url = resolveRuleUrl(source.searchUrl, key: keyword, page: page)
            guard !url.isEmpty else { throw EngineError.message("搜索地址生成失败") }
            let response = try fetch(urlString: url)
            let root = parseBody(response.body)
            let rules = source.rule("ruleSearch")
            let items = evalBookList(rules["bookList"] ?? "", root: root, baseUrl: url)
            let books = items.compactMap { makeBook(item: $0, rules: rules, baseUrl: url) }
            if books.isEmpty {
                if lastJSError.contains("暂不支持") {
                    throw EngineError.message(lastJSError)
                }
                throw EngineError.message(
                    "没搜到结果（HTTP \(response.statusCode)，响应 \(response.body.count) 字）")
            }
            return books
        }
    }

    // MARK: 发现

    /// [{title,url,style}] 数组转分类；url 为空的是分组标题。
    private static func categories(fromJSONArray array: [Any]) -> [ExploreCategory] {
        array.compactMap { item in
            guard let dict = item as? [String: Any] else { return nil }
            let title = (dict["title"] as? String) ?? JSONPath.stringify(dict["title"])
            let url = (dict["url"] as? String) ?? ""
            if title.isEmpty && url.isEmpty { return nil }
            return ExploreCategory(title: title, url: url)
        }
    }

    func exploreCategories() async throws -> [ExploreCategory] {
        try await run { [self] in
            let raw = source.exploreUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty else { return [] }
            var lines: [String] = []
            if raw.hasPrefix("<js>") || raw.hasPrefix("@js:") {
                let code = raw.hasPrefix("<js>")
                    ? String(raw.dropFirst(4).dropLast(raw.hasSuffix("</js>") ? 5 : 0))
                    : String(raw.dropFirst(4))
                setGlobal("page", 1)
                let value = evalJS(code)
                // @js 可直接返回数组，或返回 JSON.stringify([{title,url},...]) 字符串
                if let value = value, value.isObject, let array = value.toArray() {
                    return Self.categories(fromJSONArray: array)
                }
                let text = (value?.toString() ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if text.hasPrefix("["),
                   let data = text.data(using: .utf8),
                   let array = (try? JSONSerialization.jsonObject(with: data)) as? [Any] {
                    return Self.categories(fromJSONArray: array)
                }
                lines = text.components(separatedBy: "\n")
            } else if raw.hasPrefix("[") {
                // JSON 数组 [{title,url}]
                if let data = raw.data(using: .utf8),
                   let array = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] {
                    return array.map {
                        ExploreCategory(
                            title: $0["title"] as? String ?? "",
                            url: $0["url"] as? String ?? ""
                        )
                    }
                }
                return []
            } else {
                lines = raw.components(separatedBy: "\n")
            }
            return lines.compactMap { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty { return nil }
                if let separator = trimmed.range(of: "::") {
                    return ExploreCategory(
                        title: String(trimmed[..<separator.lowerBound]),
                        url: String(trimmed[separator.upperBound...])
                    )
                }
                return ExploreCategory(title: trimmed, url: "")
            }
        }
    }

    func exploreBooks(category: ExploreCategory, page: Int = 1) async throws -> [Book] {
        try await run { [self] in
            let rawUrl = category.url.trimmingCharacters(in: .whitespaces)
            guard !rawUrl.isEmpty else { return [] }
            let url = resolveRuleUrl(rawUrl, page: page)
            guard !url.isEmpty else { return [] }
            let response = try fetch(urlString: url)
            let root = parseBody(response.body)
            let rules = source.rule("ruleExplore")
            let items = evalBookList(rules["bookList"] ?? "", root: root, baseUrl: url)
            return items.compactMap { makeBook(item: $0, rules: rules, baseUrl: url) }
        }
    }

    // MARK: 详情 + 目录

    func fetchBookDetail(_ book: Book) async throws -> Book {
        try await run { [self] in
            var result = book
            bookBridge?.book = book
            let infoRules = source.rule("ruleBookInfo")
            if !infoRules.isEmpty, !book.bookUrl.isEmpty {
                let response = try fetch(urlString: book.bookUrl, base: source.bookSourceUrl)
                var root = parseBody(response.body)
                if let initRule = infoRules["init"], !initRule.isEmpty {
                    let items = evalBookList(initRule, root: root, baseUrl: book.bookUrl)
                    if let first = items.first {
                        root = first
                    } else {
                        let text = evalRule(initRule, root: root, baseUrl: book.bookUrl)
                        if !text.isEmpty { root = parseBody(text) }
                    }
                }
                func field(_ key: String) -> String {
                    evalRule(infoRules[key] ?? "", root: root, baseUrl: book.bookUrl)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }
                let name = field("name")
                if !name.isEmpty { result.title = name }
                let author = field("author")
                if !author.isEmpty { result.author = author }
                let intro = field("intro")
                if !intro.isEmpty { result.intro = intro }
                let kind = field("kind")
                if !kind.isEmpty { result.category = kind.replacingOccurrences(of: "\n", with: " · ") }
                let cover = field("coverUrl")
                if !cover.isEmpty { result.coverUrl = resolveUrl(cover, base: book.bookUrl) }
                let lastChapter = field("lastChapter")
                if !lastChapter.isEmpty { result.lastChapterTitle = lastChapter }
                let wordCount = field("wordCount")
                if !wordCount.isEmpty { result.wordCountText = wordCount }
                let tocUrl = field("tocUrl")
                result.tocUrl = tocUrl.isEmpty ? book.bookUrl : resolveUrl(tocUrl, base: book.bookUrl)
            }
            if result.tocUrl.isEmpty { result.tocUrl = result.bookUrl }
            result.chapters = try fetchToc(book: result)
            bookBridge?.book = result
            return result
        }
    }

    private func fetchToc(book: Book) throws -> [Chapter] {
        let tocRules = source.rule("ruleToc")
        guard let listRule = tocRules["chapterList"], !listRule.isEmpty else { return [] }
        bookBridge?.book = book
        var chapters: [Chapter] = []
        var seenUrls: Set<String> = []
        var pageUrl: String? = book.tocUrl
        var pageCount = 0
        while let currentUrl = pageUrl, !currentUrl.isEmpty, pageCount < 50 {
            pageCount += 1
            if seenUrls.contains(currentUrl) { break }
            seenUrls.insert(currentUrl)
            let response = try fetch(urlString: currentUrl, base: book.bookUrl)
            let root = parseBody(response.body)
            setGlobal("result", response.body)
            setGlobal("baseUrl", currentUrl)
            currentRoot = root
            let items = evalBookList(listRule, root: root, baseUrl: currentUrl)
            for item in items {
                putVariables = [:]
                let name = evalRule(tocRules["chapterName"] ?? "", root: item, baseUrl: currentUrl)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let url = evalRule(tocRules["chapterUrl"] ?? "", root: item, baseUrl: currentUrl)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if name.isEmpty && url.isEmpty { continue }
                let isVolumeText = evalRule(tocRules["isVolume"] ?? "", root: item, baseUrl: currentUrl)
                var chapter = Chapter(
                    title: name.isEmpty ? "第 \(chapters.count + 1) 章" : name,
                    url: url.isEmpty ? currentUrl : resolveUrl(url, base: currentUrl),
                    isVolume: isVolumeText == "true" || isVolumeText == "1"
                )
                if !putVariables.isEmpty,
                   let data = try? JSONSerialization.data(withJSONObject: putVariables) {
                    chapter.variable = String(data: data, encoding: .utf8) ?? ""
                }
                chapters.append(chapter)
            }
            // 下一页目录
            if let nextRule = tocRules["nextTocUrl"], !nextRule.isEmpty {
                let next = evalRule(nextRule, root: root, baseUrl: currentUrl)
                    .components(separatedBy: "\n").first?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                pageUrl = next.isEmpty ? nil : resolveUrl(next, base: currentUrl)
            } else {
                pageUrl = nil
            }
        }
        // 去重：详情页常有「最新章节」块 + 完整目录块（如笔趣阁⛅），
        // 同一章出现两次。保留最后一次出现的位置，完整目录的顺序才对。
        var lastIndexByUrl: [String: Int] = [:]
        for (index, chapter) in chapters.enumerated() where !chapter.isVolume && !chapter.url.isEmpty {
            lastIndexByUrl[chapter.url] = index
        }
        return chapters.enumerated().compactMap { index, chapter in
            if chapter.isVolume || chapter.url.isEmpty { return chapter }
            return lastIndexByUrl[chapter.url] == index ? chapter : nil
        }
    }

    // MARK: 正文

    func fetchContent(book: Book, chapter: Chapter) async throws -> String {
        try await fetchContentResult(book: book, chapter: chapter).text
    }

    func fetchContentResult(book: Book, chapter: Chapter) async throws -> ChapterContentResult {
        try await run { [self] in
            bookBridge?.book = book
            chapterBridge?.chapter = chapter
            let contentRules = source.rule("ruleContent")
            var parts: [String] = []
            var comments: [ParagraphComment] = []
            var authorSay = ""
            var seenUrls: Set<String> = []
            var pageUrl: String? = chapter.url
            var pageCount = 0
            while let currentUrl = pageUrl, !currentUrl.isEmpty, pageCount < 20 {
                pageCount += 1
                if seenUrls.contains(currentUrl) { break }
                seenUrls.insert(currentUrl)
                let response = try fetch(urlString: currentUrl, base: book.bookUrl)
                let root = parseBody(response.body)
                setGlobal("result", response.body)
                setGlobal("baseUrl", currentUrl)
                currentRoot = root
                var text: String
                if let contentRule = contentRules["content"], !contentRule.isEmpty {
                    text = evalRule(contentRule, root: root, baseUrl: currentUrl)
                } else {
                    text = response.body
                }
                if let replace = contentRules["replaceRegex"], !replace.isEmpty {
                    text = applyRegexSuffix(text, rule: "x" + replace)
                }
                // 作者说：源在 ruleContent 里给了 authorSay 类字段就单独取
                if authorSay.isEmpty {
                    for key in ["authorSay", "authorWords", "authorNote", "say"] {
                        if let sayRule = contentRules[key], !sayRule.isEmpty {
                            let say = Self.htmlToText(
                                evalRule(sayRule, root: root, baseUrl: currentUrl))
                                .trimmingCharacters(in: .whitespacesAndNewlines)
                            if !say.isEmpty { authorSay = say; break }
                        }
                    }
                }
                let extracted = Self.extractParagraphComments(from: text)
                let cleaned = Self.htmlToText(extracted.text)
                if !cleaned.isEmpty {
                    // 气泡段落下标换算到全章段落序号
                    let baseParagraph = parts.joined(separator: "\n\n")
                        .components(separatedBy: "\n")
                        .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
                    for var comment in extracted.comments {
                        comment.id = comments.count
                        comment.paragraphIndex += baseParagraph
                        if !comment.url.isEmpty {
                            comment.url = resolveUrl(comment.url, base: currentUrl)
                        }
                        comments.append(comment)
                    }
                    parts.append(cleaned)
                }
                if let nextRule = contentRules["nextContentUrl"], !nextRule.isEmpty {
                    let next = evalRule(nextRule, root: root, baseUrl: currentUrl)
                        .components(separatedBy: "\n").first?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    // 下一页若是下一章地址则停（与目录中下一章同址时由调用方避免）
                    pageUrl = next.isEmpty ? nil : resolveUrl(next, base: currentUrl)
                } else {
                    pageUrl = nil
                }
            }
            var fullText = parts.joined(separator: "\n\n")
            // 作者说兜底：正文尾部「作者的话/作者说」段落拆出来单独成卡
            if authorSay.isEmpty {
                let split = Self.splitAuthorSay(from: fullText)
                fullText = split.text
                authorSay = split.authorSay
                if !authorSay.isEmpty {
                    let kept = fullText.components(separatedBy: "\n")
                        .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
                    comments = comments.filter { $0.paragraphIndex < kept }
                }
            }
            return ChapterContentResult(text: fullText, comments: comments, authorSay: authorSay)
        }
    }

    /// 从正文 HTML 里摘出段评标记，替换成占位符再走 htmlToText，
    /// 最后按占位符所在段落算出气泡位置。支持：
    /// <comment count="N" onClick="java.startBrowser('URL','段评')"/>
    /// <img onclick="...startBrowser/showBrowser('URL')...">、<a href="URL"><img 评论图></a>
    /// onclick 里没有 URL 的（如 showQdCmt(bid,cid,para)）保留 JS 动作，点击时在源上下文执行。
    static func extractParagraphComments(from html: String)
        -> (text: String, comments: [ParagraphComment]) {
        var comments: [ParagraphComment] = []
        var text = html

        func decodeEntities(_ value: String) -> String {
            value.replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&#39;", with: "'")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
        }
        func attr(_ name: String, in tag: String) -> String? {
            let pattern = name + "\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)')"
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let match = regex.firstMatch(
                    in: tag, range: NSRange(location: 0, length: (tag as NSString).length))
            else { return nil }
            for group in 1...2 where match.range(at: group).location != NSNotFound {
                return decodeEntities((tag as NSString).substring(with: match.range(at: group)))
            }
            return nil
        }
        func parseAction(_ rawAction: String) -> (url: String, action: String) {
            let action = decodeEntities(rawAction)
            // startBrowser('URL',...) / showBrowser("URL",...)
            let pattern = "(?:startBrowser|showBrowser|startBrowserAwait|openUrl)\\s*\\(\\s*['\"]([^'\"]+)['\"]"
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
               let match = regex.firstMatch(
                in: action, range: NSRange(location: 0, length: (action as NSString).length)),
               match.range(at: 1).location != NSNotFound {
                let url = (action as NSString).substring(with: match.range(at: 1))
                if url.hasPrefix("http") || url.hasPrefix("/") || url.hasPrefix("//") {
                    return (url, "")
                }
            }
            // 没有现成 URL：保留整段 JS 动作，点击时在源上下文执行
            let trimmed = action.trimmingCharacters(in: .whitespacesAndNewlines)
            return ("", trimmed)
        }
        func placeholder(_ comment: ParagraphComment) -> String {
            comments.append(comment)
            return " \u{E000}\(comments.count - 1)\u{E001} "
        }

        // 1) <comment .../> 标记（qimo 番茄/七猫段评版）
        if let regex = try? NSRegularExpression(
            pattern: "<comment\\b[^>]*?/?>", options: [.caseInsensitive]) {
            let ns = text as NSString
            var rebuilt = ""
            var lastEnd = 0
            for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                rebuilt += ns.substring(with: NSRange(location: lastEnd, length: match.range.location - lastEnd))
                let tag = ns.substring(with: match.range)
                let count = attr("count", in: tag).flatMap { Int($0) }
                let rawAction = attr("onClick", in: tag) ?? attr("onclick", in: tag) ?? ""
                let parsed = parseAction(rawAction)
                if !parsed.url.isEmpty || !parsed.action.isEmpty {
                    rebuilt += placeholder(ParagraphComment(
                        id: 0, count: count, url: parsed.url, action: parsed.action))
                }
                lastEnd = match.range.location + match.range.length
            }
            rebuilt += ns.substring(from: lastEnd)
            text = rebuilt
        }

        // 2) 带 onclick 的 img（起点 qimo 气泡图等）
        if let regex = try? NSRegularExpression(
            pattern: "<img\\b[^>]*>", options: [.caseInsensitive]) {
            let ns = text as NSString
            var rebuilt = ""
            var lastEnd = 0
            for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                rebuilt += ns.substring(with: NSRange(location: lastEnd, length: match.range.location - lastEnd))
                let tag = ns.substring(with: match.range)
                if let rawAction = attr("onclick", in: tag) ?? attr("onClick", in: tag),
                   !rawAction.isEmpty {
                    let parsed = parseAction(rawAction)
                    var count: Int? = nil
                    for name in ["alt", "title", "data-count", "data-num"] {
                        if let value = attr(name, in: tag), let number = Int(value) {
                            count = number
                            break
                        }
                    }
                    if !parsed.url.isEmpty || !parsed.action.isEmpty {
                        rebuilt += placeholder(ParagraphComment(
                            id: 0, count: count, url: parsed.url, action: parsed.action))
                    } else {
                        rebuilt += tag
                    }
                } else {
                    rebuilt += tag
                }
                lastEnd = match.range.location + match.range.length
            }
            rebuilt += ns.substring(from: lastEnd)
            text = rebuilt
        }

        // 3) <a href="评论页"><img ...></a>
        if let regex = try? NSRegularExpression(
            pattern: "<a\\b[^>]*href\\s*=\\s*[\"']([^\"']+)[\"'][^>]*>\\s*<img\\b[^>]*>\\s*</a>",
            options: [.caseInsensitive]) {
            let ns = text as NSString
            var rebuilt = ""
            var lastEnd = 0
            for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let whole = ns.substring(with: match.range)
                let href = decodeEntities(ns.substring(with: match.range(at: 1)))
                let looksLikeComment = whole.range(
                    of: "comment|review|duanping|dp\\.|段评",
                    options: [.regularExpression, .caseInsensitive]) != nil
                rebuilt += ns.substring(with: NSRange(location: lastEnd, length: match.range.location - lastEnd))
                if looksLikeComment, href.hasPrefix("http") || href.hasPrefix("/") {
                    rebuilt += placeholder(ParagraphComment(id: 0, url: href))
                } else {
                    rebuilt += whole
                }
                lastEnd = match.range.location + match.range.length
            }
            rebuilt += ns.substring(from: lastEnd)
            text = rebuilt
        }

        // 占位符换算段落下标：先按 htmlToText 同样口径切段，再定位
        let cleaned = htmlToText(text)
        var paragraphs = splitParagraphs(cleaned)
        if !comments.isEmpty {
            for index in paragraphs.indices {
                while let open = paragraphs[index].range(of: "\u{E000}"),
                      let close = paragraphs[index].range(
                        of: "\u{E001}", range: open.upperBound..<paragraphs[index].endIndex) {
                    let numberText = String(paragraphs[index][open.upperBound..<close.lowerBound])
                    if let number = Int(numberText), comments.indices.contains(number) {
                        comments[number].paragraphIndex = index
                    }
                    paragraphs[index].removeSubrange(open.lowerBound..<close.upperBound)
                    paragraphs[index] = paragraphs[index]
                        .trimmingCharacters(in: .whitespaces)
                }
            }
            // 占位符独占一段会留下空段：删空段并把气泡下标重映射到新段落序号
            // （空段上的气泡挂到前一段，没有前段挂第一段），与阅读页切段口径一致。
            var remap: [Int: Int] = [:]
            var kept: [String] = []
            for (oldIndex, paragraph) in paragraphs.enumerated() {
                if paragraph.isEmpty {
                    remap[oldIndex] = max(kept.count - 1, 0)
                } else {
                    remap[oldIndex] = kept.count
                    kept.append(paragraph)
                }
            }
            for index in comments.indices {
                comments[index].paragraphIndex =
                    remap[comments[index].paragraphIndex] ?? comments[index].paragraphIndex
            }
            return (kept.joined(separator: "\n\n"), comments)
        }
        return (cleaned, comments)
    }

    /// 正文尾部「作者的话」拆分：标记段出现在最后几段才拆，避免误伤正文。
    static func splitAuthorSay(from text: String) -> (text: String, authorSay: String) {
        let paragraphs = splitParagraphs(text)
        guard paragraphs.count > 2 else { return (text, "") }
        let markers = ["作者的话", "作者说", "作家的话", "作者感言", "PS：", "ps："]
        let searchStart = max(0, paragraphs.count - 6)
        for index in searchStart..<paragraphs.count {
            let paragraph = paragraphs[index]
            for marker in markers where paragraph.hasPrefix(marker) {
                let body = Array(paragraphs[index...]).joined(separator: "\n")
                let head = Array(paragraphs[..<index]).joined(separator: "\n\n")
                if !head.isEmpty {
                    return (head, body)
                }
            }
        }
        return (text, "")
    }

    // MARK: 章评（本章说）

    var hasReviewRule: Bool {
        let rules = source.rule("ruleReview")
        return ["reviewUrl", "review", "reviewList", "list"].contains {
            !(rules[$0] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// 原生解析 ruleReview 渲染章评列表。源没给规则返回空数组，
    /// 调用方回退 WebView 或提示不支持。
    func fetchReviews(book: Book, chapter: Chapter) async throws -> [ReviewComment] {
        try await run { [self] in
            let rules = source.rule("ruleReview")
            let listRule = ["reviewList", "list", "review"]
                .map { rules[$0] ?? "" }
                .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? ""
            guard !listRule.isEmpty else { return [] }
            bookBridge?.book = book
            chapterBridge?.chapter = chapter
            // 评论接口地址：reviewUrl 模板优先，没有就抓章节页本身解析
            var pageUrl = chapter.url
            if let reviewUrl = rules["reviewUrl"],
               !reviewUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                setGlobal("baseUrl", chapter.url)
                let expanded = expandTemplate(reviewUrl, root: nil)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !expanded.isEmpty {
                    pageUrl = resolveUrl(expanded, base: chapter.url)
                }
            }
            let response = try fetch(urlString: pageUrl, base: book.bookUrl)
            let root = parseBody(response.body)
            setGlobal("result", response.body)
            setGlobal("baseUrl", pageUrl)
            currentRoot = root
            let items = evalBookList(listRule, root: root, baseUrl: pageUrl)
            func field(_ keys: [String], _ item: Any) -> String {
                for key in keys {
                    if let rule = rules[key], !rule.isEmpty {
                        let value = evalRule(rule, root: item, baseUrl: pageUrl)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        if !value.isEmpty { return value }
                    }
                }
                return ""
            }
            var reviews: [ReviewComment] = []
            for item in items {
                let content = Self.htmlToText(
                    field(["contentRule", "content"], item))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let name = field(["nameRule", "name", "userNameRule", "userName"], item)
                if content.isEmpty && name.isEmpty { continue }
                var avatar = field(["avatarRule", "avatar"], item)
                if !avatar.isEmpty { avatar = resolveUrl(avatar, base: pageUrl) }
                reviews.append(ReviewComment(
                    id: reviews.count,
                    avatarUrl: avatar,
                    name: name.isEmpty ? "书友" : name,
                    content: content,
                    time: field(["postTimeRule", "timeRule", "time"], item),
                    likeCount: field(["likeRule", "likeCountRule", "likes"], item)
                ))
                if reviews.count >= 100 { break }
            }
            return reviews
        }
    }

    /// 在源 JS 上下文里执行一段动作（段评气泡 onclick 没有 URL 时用，
    /// 如 showQdCmt(...)，内部会走 java.showBrowser 打开评论页）。
    func runSourceAction(_ action: String, book: Book, chapter: Chapter) async {
        _ = try? await run { [self] in
            bookBridge?.book = book
            chapterBridge?.chapter = chapter
            _ = evalJS(action)
            return true
        }
    }

    /// 正文 HTML 转纯文本段落（段评气泡图保留为 💬数字）。
    static func htmlToText(_ html: String) -> String {
        var text = html
        // 去掉 svg/script/style 整块
        for tag in ["svg", "script", "style"] {
            while let open = text.range(of: "<\(tag)", options: .caseInsensitive),
                  let close = text.range(of: "</\(tag)>", options: .caseInsensitive,
                                         range: open.lowerBound..<text.endIndex) {
                text.removeSubrange(open.lowerBound..<close.upperBound)
            }
        }
        // 段评气泡图保留为 💬数字（源正文里的评论标记 img，数字在 alt/title/data 属性里）
        if let imgRegex = try? NSRegularExpression(pattern: "<img[^>]*>", options: [.caseInsensitive]) {
            let nsText = text as NSString
            var rebuilt = ""
            var lastEnd = 0
            for match in imgRegex.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
                rebuilt += nsText.substring(with: NSRange(location: lastEnd, length: match.range.location - lastEnd))
                let tag = nsText.substring(with: match.range)
                var bubble = ""
                if let numRegex = try? NSRegularExpression(
                    pattern: "(?:alt|title|data-count|data-num|data-comment)\\s*=\\s*[\"']?(\\d+)",
                    options: [.caseInsensitive]),
                   let numMatch = numRegex.firstMatch(in: tag, range: NSRange(location: 0, length: (tag as NSString).length)),
                   numMatch.numberOfRanges > 1 {
                    bubble = " 💬" + (tag as NSString).substring(with: numMatch.range(at: 1)) + " "
                } else if tag.range(of: "comment|review|duanping|dp\\.", options: [.regularExpression, .caseInsensitive]) != nil {
                    bubble = " 💬 "
                }
                rebuilt += bubble
                lastEnd = match.range.location + match.range.length
            }
            rebuilt += nsText.substring(from: lastEnd)
            text = rebuilt
        }
        // 块级标签一律转段落分隔：<p>/<div>/<section> 等开闭标签、
        // <br> 单换行。有些源正文整章没有换行，靠连续 &nbsp;/全角空格
        // 缩进分段，这里先把连续空白实体转成换行再解码。
        text = text.replacingOccurrences(
            of: "(?:&nbsp;|&#160;|&emsp;|&ensp;|\\u{3000}){2,}",
            with: "\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "<br\\s*/?>", with: "\n",
                                         options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(
            of: "</?(?:p|div|section|article|li|blockquote|h[1-6])\\b[^>]*>",
            with: "\n\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "<[^>]+>", with: "",
                                         options: .regularExpression)
        let entities: [(String, String)] = [
            ("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
            ("&quot;", "\""), ("&#39;", "'"), ("&lrm;", ""), ("&hellip;", "…")
        ]
        for (entity, replacement) in entities {
            text = text.replacingOccurrences(of: entity, with: replacement)
        }
        return splitParagraphs(text).joined(separator: "\n\n")
    }

    /// 正文段落拆分（引擎与阅读页共用同一口径，段评下标才对得上）。
    /// 处理：\r\n/\r、字面量 \n、单 \n 分段、连续空行合并；
    /// 整章无换行时靠段首全角空格（　　）或句末连续空格分段。
    static func splitParagraphs(_ text: String) -> [String] {
        var normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        // 有些源返回字面量 \n 而不是真换行
        if normalized.contains("\\n"),
           normalized.components(separatedBy: "\n").count < 3 {
            normalized = normalized.replacingOccurrences(of: "\\n", with: "\n")
        }
        // 行内全角空格缩进 = 新段落开头（如「。　　下一段」）
        normalized = normalized.replacingOccurrences(
            of: "(?<=\\S)\\u{3000}{2,}", with: "\n",
            options: .regularExpression)
        // 句末连续半角空格分段（个别源用四个空格当缩进）
        normalized = normalized.replacingOccurrences(
            of: "(?<=[。！？…」』”]) {4,}", with: "\n",
            options: .regularExpression)
        return normalized.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    // MARK: 登录动作

    func runLoginAction(_ action: String) async throws -> String {
        try await run { [self] in
            cachedHeaders = nil
            let value = evalJS(action)
            return value?.toString() ?? ""
        }
    }
}

// MARK: - HTML DOM（轻量解析器，供 Legado CSS/XPath 规则使用）

final class HTMLNode {
    var tag: String
    var attributes: [String: String] = [:]
    var children: [HTMLNode] = []
    var textValue: String = ""
    weak var parent: HTMLNode?
    /// #document 节点保存解析前的原始 HTML，规则 JS 的 result 必须是原文
    var rawHTML: String?

    init(tag: String) { self.tag = tag.lowercased() }

    var isText: Bool { tag == "#text" }
    var elementChildren: [HTMLNode] { children.filter { !$0.isText } }

    var ownText: String {
        children.filter { $0.isText }.map { $0.textValue }.joined()
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var text: String {
        if isText { return textValue }
        if tag == "script" || tag == "style" { return "" }
        var parts: [String] = []
        for child in children {
            let value = child.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { parts.append(value) }
        }
        return parts.joined(separator: " ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var innerHTML: String { children.map { $0.outerHTML }.joined() }

    var outerHTML: String {
        if isText {
            // script/style 内容原样输出，转义会弄坏里面的 JSON/JS
            if let parentTag = parent?.tag, parentTag == "script" || parentTag == "style" {
                return textValue
            }
            return HTMLNode.escapeHTML(textValue)
        }
        if tag == "#document" { return rawHTML ?? innerHTML }
        let attrs = attributes.keys.sorted().map { key in
            " \(key)=\"\(HTMLNode.escapeHTML(attributes[key] ?? ""))\""
        }.joined()
        if HTMLNode.voidTags.contains(tag) { return "<\(tag)\(attrs)>" }
        return "<\(tag)\(attrs)>\(innerHTML)</\(tag)>"
    }

    func attr(_ name: String) -> String {
        let key = name.lowercased()
        if key == "text" { return text }
        if key == "owntext" { return ownText }
        if key == "textnodes" {
            return children.filter { $0.isText }.map { $0.textValue }
                .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if key == "html" { return innerHTML }
        if key == "outerhtml" || key == "all" { return outerHTML }
        if key == "data" { return children.filter { $0.isText }.map { $0.textValue }.joined() }
        if key == "val" { return attributes["value"] ?? "" }
        return attributes[key] ?? ""
    }

    func descendants(includeSelf: Bool = false) -> [HTMLNode] {
        var result: [HTMLNode] = includeSelf && !isText && tag != "#document" ? [self] : []
        for child in elementChildren {
            result.append(child)
            result.append(contentsOf: child.descendants())
        }
        return result
    }

    static let voidTags: Set<String> = [
        "area", "base", "br", "col", "embed", "hr", "img", "input",
        "link", "meta", "param", "source", "track", "wbr"
    ]

    static func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func decodeEntities(_ text: String) -> String {
        var result = text
        let named: [(String, String)] = [
            ("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
            ("&quot;", "\""), ("&apos;", "'"), ("&#39;", "'"), ("&hellip;", "…"),
            ("&mdash;", "—"), ("&ndash;", "–"), ("&ldquo;", "“"), ("&rdquo;", "”"),
            ("&lsquo;", "‘"), ("&rsquo;", "’"), ("&copy;", "©"), ("&reg;", "®"),
            ("&middot;", "·"), ("&bull;", "•"), ("&laquo;", "«"), ("&raquo;", "»")
        ]
        for (entity, replacement) in named {
            result = result.replacingOccurrences(of: entity, with: replacement, options: .caseInsensitive)
        }
        // 数字实体 &#123; / &#x1f600;
        if let regex = try? NSRegularExpression(pattern: "&#(x[0-9a-fA-F]+|\\d+);") {
            var output = ""
            var lastEnd = result.startIndex
            for match in regex.matches(in: result, range: NSRange(result.startIndex..., in: result)) {
                guard let range = Range(match.range, in: result),
                      let codeRange = Range(match.range(at: 1), in: result) else { continue }
                output += result[lastEnd..<range.lowerBound]
                let codeText = String(result[codeRange])
                let value: UInt32?
                if codeText.lowercased().hasPrefix("x") {
                    value = UInt32(codeText.dropFirst(), radix: 16)
                } else {
                    value = UInt32(codeText)
                }
                if let value = value, let scalar = UnicodeScalar(value) {
                    output.append(Character(scalar))
                }
                lastEnd = range.upperBound
            }
            output += result[lastEnd...]
            result = output
        }
        return result
    }

    static func parse(_ html: String) -> HTMLNode {
        let root = HTMLNode(tag: "#document")
        root.rawHTML = html
        var stack: [HTMLNode] = [root]
        let chars = Array(html)
        var i = 0

        func appendText(_ raw: String) {
            let decoded = decodeEntities(raw)
            if decoded.isEmpty { return }
            let node = HTMLNode(tag: "#text")
            node.textValue = decoded
            node.parent = stack.last
            stack.last?.children.append(node)
        }

        while i < chars.count {
            if chars[i] == "<" {
                // 注释 / doctype / CDATA
                if i + 3 < chars.count, chars[i + 1] == "!", chars[i + 2] == "-", chars[i + 3] == "-" {
                    var j = i + 4
                    while j + 2 < chars.count, !(chars[j] == "-" && chars[j + 1] == "-" && chars[j + 2] == ">") { j += 1 }
                    i = min(j + 3, chars.count)
                    continue
                }
                if i + 8 < chars.count, String(chars[i..<(i + 9)]) == "<![CDATA[" {
                    var j = i + 9
                    var content = ""
                    while j + 2 < chars.count, !(chars[j] == "]" && chars[j + 1] == "]" && chars[j + 2] == ">") {
                        content.append(chars[j]); j += 1
                    }
                    appendText(content)
                    i = min(j + 3, chars.count)
                    continue
                }
                // 找标签结束（跳过引号内 >）
                var j = i + 1
                var quote: Character? = nil
                while j < chars.count {
                    let c = chars[j]
                    if let q = quote {
                        if c == q { quote = nil }
                    } else if c == "\"" || c == "'" {
                        quote = c
                    } else if c == ">" {
                        break
                    }
                    j += 1
                }
                if j >= chars.count {
                    appendText(String(chars[i...]))
                    break
                }
                let inside = String(chars[(i + 1)..<j])
                i = j + 1
                let trimmed = inside.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("!") || trimmed.hasPrefix("?") { continue }
                if trimmed.hasPrefix("/") {
                    let name = trimmed.dropFirst()
                        .split(whereSeparator: { $0.isWhitespace }).first.map(String.init)?.lowercased() ?? ""
                    // 弹栈到匹配标签
                    if let index = stack.lastIndex(where: { $0.tag == name }), index > 0 {
                        stack.removeLast(stack.count - index)
                    }
                    continue
                }
                let selfClosing = trimmed.hasSuffix("/")
                let tagText = selfClosing ? String(trimmed.dropLast()) : trimmed
                let (name, attrs) = parseTag(tagText)
                if name.isEmpty { continue }
                // 常见隐式闭合
                let implicitClose: [String: Set<String>] = [
                    "li": ["li"], "p": ["p"], "tr": ["tr"], "td": ["td", "th"],
                    "th": ["td", "th"], "option": ["option"], "dt": ["dt", "dd"], "dd": ["dt", "dd"]
                ]
                if let closes = implicitClose[name], let top = stack.last, closes.contains(top.tag) {
                    stack.removeLast()
                }
                let node = HTMLNode(tag: name)
                node.attributes = attrs
                node.parent = stack.last
                stack.last?.children.append(node)
                if name == "script" || name == "style" {
                    // 原样吞到闭合标签，避免 JS 里的 < 干扰
                    let closeTag = "</\(name)>"
                    let rest = String(chars[i...])
                    if let range = rest.range(of: closeTag, options: .caseInsensitive) {
                        let content = String(rest[..<range.lowerBound])
                        let textNode = HTMLNode(tag: "#text")
                        textNode.textValue = content
                        textNode.parent = node
                        node.children.append(textNode)
                        i += rest.distance(from: rest.startIndex, to: range.upperBound)
                    } else {
                        i = chars.count
                    }
                    continue
                }
                if !selfClosing && !voidTags.contains(name) {
                    stack.append(node)
                }
            } else {
                var j = i
                while j < chars.count, chars[j] != "<" { j += 1 }
                appendText(String(chars[i..<j]))
                i = j
            }
        }
        return root
    }

    private static func parseTag(_ text: String) -> (String, [String: String]) {
        var attrs: [String: String] = [:]
        var index = text.startIndex
        while index < text.endIndex, !text[index].isWhitespace { index = text.index(after: index) }
        let name = String(text[..<index]).lowercased()
        while index < text.endIndex {
            while index < text.endIndex, text[index].isWhitespace { index = text.index(after: index) }
            guard index < text.endIndex else { break }
            var keyEnd = index
            while keyEnd < text.endIndex, !text[keyEnd].isWhitespace, text[keyEnd] != "=" {
                keyEnd = text.index(after: keyEnd)
            }
            let key = String(text[index..<keyEnd]).lowercased()
            index = keyEnd
            while index < text.endIndex, text[index].isWhitespace { index = text.index(after: index) }
            var value = ""
            if index < text.endIndex, text[index] == "=" {
                index = text.index(after: index)
                while index < text.endIndex, text[index].isWhitespace { index = text.index(after: index) }
                if index < text.endIndex, text[index] == "\"" || text[index] == "'" {
                    let quote = text[index]
                    index = text.index(after: index)
                    let start = index
                    while index < text.endIndex, text[index] != quote { index = text.index(after: index) }
                    value = String(text[start..<index])
                    if index < text.endIndex { index = text.index(after: index) }
                } else {
                    let start = index
                    while index < text.endIndex, !text[index].isWhitespace { index = text.index(after: index) }
                    value = String(text[start..<index])
                }
            }
            if !key.isEmpty { attrs[key] = decodeEntities(value) }
        }
        return (name, attrs)
    }
}

// MARK: - Legado HTML 规则（class/id/tag/text 链 + CSS 子集 + XPath 子集）

enum HTMLRule {
    /// 返回匹配节点数组。rule 不含尾部 @属性。
    static func select(_ rule: String, from roots: [HTMLNode]) -> [HTMLNode] {
        var text = rule.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return roots }
        if text.lowercased().hasPrefix("@css:") {
            return cssSelect(String(text.dropFirst(5)), from: roots)
        }
        if text.lowercased().hasPrefix("@xpath:") {
            return xpathSelect(String(text.dropFirst(7)), from: roots)
        }
        if text.hasPrefix("/") || text.hasPrefix("./") || text.hasPrefix("../") {
            return xpathSelect(text, from: roots)
        }
        // Legado 链式：段以 @ 分隔；若看起来是普通 CSS（空格/组合符/#/. 开头且非 class. 等），走 CSS
        let legadoPrefixes = ["class.", "id.", "tag.", "text.", "children"]
        let isLegado = legadoPrefixes.contains { text.hasPrefix($0) }
        if !isLegado && looksLikeCSS(text) {
            return cssSelect(text, from: roots)
        }
        var current = roots
        for segment in splitChain(text) {
            current = applyLegadoSegment(segment, to: current)
            if current.isEmpty { break }
        }
        return current
    }

    static func looksLikeCSS(_ text: String) -> Bool {
        if text.hasPrefix("#") || text.hasPrefix(".") || text.hasPrefix("[") || text.hasPrefix("*") {
            return true
        }
        if text.contains(" > ") || text.contains(" + ") || text.contains(" ~ ") { return true }
        // tag.class / tag#id / tag[attr] / 后代组合（空格分隔且每段像选择器）
        if let regex = try? NSRegularExpression(
            pattern: "^[a-zA-Z][\\w-]*(\\.[\\w-]+|#[\\w-]+|\\[[^\\]]+\\]|:[a-z-]+(\\([^)]*\\))?)+(\\s+.*)?$"
        ), regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil {
            return true
        }
        if text.contains(" ") {
            let parts = text.split(separator: " ").map(String.init)
            if parts.count > 1, parts.allSatisfy({ part in
                part.range(of: "^[a-zA-Z#.*\\[]", options: .regularExpression) != nil
            }) { return true }
        }
        return false
    }

    private static func splitChain(_ text: String) -> [String] {
        // @ 分隔，但属性选择器 [...] 内的 @ 不算（Legado 链一般没有）
        var parts: [String] = []
        var depth = 0
        var current = ""
        for char in text {
            if char == "[" { depth += 1 }
            if char == "]" { depth = max(depth - 1, 0) }
            if char == "@" && depth == 0 {
                parts.append(current)
                current = ""
            } else {
                current.append(char)
            }
        }
        parts.append(current)
        return parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// 段格式：class.name[.索引][!排除] / id.name / tag.name / text.文本 / children
    private static func applyLegadoSegment(_ segment: String, to nodes: [HTMLNode]) -> [HTMLNode] {
        var body = segment
        var exclude: Set<Int> = []
        if let bang = body.firstIndex(of: "!") {
            let tail = String(body[body.index(after: bang)...])
            body = String(body[..<bang])
            for piece in tail.split(separator: ":") {
                if let value = Int(piece) { exclude.insert(value) }
            }
        }
        var indexes: [Int]? = nil
        // 尾部 .0 / .0:2 / .-1 索引（名字本身可含 -，但纯数字段才算索引）
        // class.foo.0 / tag.p.0 是三段；裸标签 p.0 / a.0 是两段，也要认
        let dotParts = body.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        if dotParts.count >= 3
            || (dotParts.count == 2
                && !["class", "id", "tag", "text"].contains(dotParts[0])) {
            let last = dotParts[dotParts.count - 1]
            let indexPieces = last.split(separator: ":").map(String.init)
            if !indexPieces.isEmpty, indexPieces.allSatisfy({ Int($0) != nil }) {
                indexes = indexPieces.compactMap { Int($0) }
                body = dotParts.dropLast().joined(separator: ".")
            }
        }
        var matched: [HTMLNode] = []
        if body == "children" {
            matched = nodes.flatMap { $0.elementChildren }
        } else if body.hasPrefix("class.") {
            // Legado/Jsoup 语义：class.dir clear 是同时带 dir 和 clear 两个
            // class 的交集，不是名为 "dir clear" 的单个 class
            let names = String(body.dropFirst(6))
                .split(whereSeparator: { $0.isWhitespace }).map(String.init)
            for node in nodes {
                matched.append(contentsOf: node.descendants().filter { candidate in
                    let classes = (candidate.attributes["class"] ?? "")
                        .split(whereSeparator: { $0.isWhitespace }).map(String.init)
                    return !names.isEmpty && names.allSatisfy { classes.contains($0) }
                })
            }
        } else if body.hasPrefix("id.") {
            let name = String(body.dropFirst(3))
            for node in nodes {
                matched.append(contentsOf: node.descendants(includeSelf: true).filter {
                    $0.attributes["id"] == name
                })
            }
        } else if body.hasPrefix("tag.") {
            // tag.h3 / tag.div.bg-light-secondary（标签+class 链）/ tag.div#id
            let rest = String(body.dropFirst(4))
            let name = rest.split(whereSeparator: { $0 == "." || $0 == "#" })
                .first.map(String.init)?.lowercased() ?? ""
            let classes = rest.split(separator: ".").dropFirst()
                .map { String($0.split(separator: "#").first ?? "") }
                .filter { !$0.isEmpty }
            let idName = rest.split(separator: "#").dropFirst().first.map(String.init)
            for node in nodes {
                matched.append(contentsOf: node.descendants().filter { candidate in
                    guard name == "*" || candidate.tag == name else { return false }
                    if let idName = idName, candidate.attributes["id"] != idName { return false }
                    let nodeClasses = (candidate.attributes["class"] ?? "")
                        .split(whereSeparator: { $0.isWhitespace }).map(String.init)
                    return classes.allSatisfy { nodeClasses.contains($0) }
                })
            }
        } else if body.hasPrefix("text.") {
            let needle = String(body.dropFirst(5))
            for node in nodes {
                // 取包含文本的最深元素
                let hits = node.descendants().filter { $0.ownText.contains(needle) }
                matched.append(contentsOf: hits)
            }
        } else {
            // 未知段按 CSS 处理
            matched = cssSelect(body, from: nodes)
        }
        matched = dedupe(matched)
        if !exclude.isEmpty {
            matched = matched.enumerated().filter { !exclude.contains($0.offset) }.map { $0.element }
        }
        if let indexes = indexes {
            var picked: [HTMLNode] = []
            for index in indexes {
                let resolved = index < 0 ? matched.count + index : index
                if resolved >= 0 && resolved < matched.count { picked.append(matched[resolved]) }
            }
            matched = picked
        }
        return matched
    }

    static func dedupe(_ nodes: [HTMLNode]) -> [HTMLNode] {
        var seen: Set<ObjectIdentifier> = []
        return nodes.filter { seen.insert(ObjectIdentifier($0)).inserted }
    }

    // MARK: CSS 子集

    /// 支持：tag、.class、#id、tag.class、[attr]、[attr=v]、[attr*=v]、[attr^=v]、[attr$=v]、
    /// 后代空格、子代 >、相邻 +、兄弟 ~、:first-child/:last-child/:nth-child(n)/:nth-of-type(n)/
    /// :first/:last/:eq(n)/:contains(text)/:not(sel) 常见伪类。
    static func cssSelect(_ selector: String, from roots: [HTMLNode]) -> [HTMLNode] {
        let groups = splitTopLevel(selector, separator: ",")
        var all: [HTMLNode] = []
        for group in groups {
            all.append(contentsOf: cssSelectGroup(group.trimmingCharacters(in: .whitespaces), from: roots))
        }
        return dedupe(all)
    }

    private static func splitTopLevel(_ text: String, separator: Character) -> [String] {
        var parts: [String] = []
        var depth = 0
        var current = ""
        var quote: Character? = nil
        for char in text {
            if let q = quote {
                current.append(char)
                if char == q { quote = nil }
                continue
            }
            if char == "\"" || char == "'" { quote = char; current.append(char); continue }
            if char == "[" || char == "(" { depth += 1 }
            if char == "]" || char == ")" { depth = max(depth - 1, 0) }
            if char == separator && depth == 0 {
                parts.append(current); current = ""
            } else {
                current.append(char)
            }
        }
        parts.append(current)
        return parts
    }

    private static func cssSelectGroup(_ selector: String, from roots: [HTMLNode]) -> [HTMLNode] {
        // 切分组合符
        var steps: [(combinator: String, simple: String)] = []
        var current = ""
        var depth = 0
        var quote: Character? = nil
        var pendingCombinator = " "
        var chars = Array(selector)
        var i = 0
        func flush() {
            let simple = current.trimmingCharacters(in: .whitespaces)
            if !simple.isEmpty {
                steps.append((pendingCombinator, simple))
                pendingCombinator = " "
            }
            current = ""
        }
        while i < chars.count {
            let c = chars[i]
            if let q = quote {
                current.append(c)
                if c == q { quote = nil }
                i += 1; continue
            }
            if c == "\"" || c == "'" { quote = c; current.append(c); i += 1; continue }
            if c == "[" || c == "(" { depth += 1; current.append(c); i += 1; continue }
            if c == "]" || c == ")" { depth = max(depth - 1, 0); current.append(c); i += 1; continue }
            if depth == 0 && (c == ">" || c == "+" || c == "~") {
                flush()
                pendingCombinator = String(c)
                i += 1
                while i < chars.count, chars[i].isWhitespace { i += 1 }
                continue
            }
            if depth == 0 && c.isWhitespace {
                // 看后面是不是组合符
                var j = i
                while j < chars.count, chars[j].isWhitespace { j += 1 }
                if j < chars.count, chars[j] == ">" || chars[j] == "+" || chars[j] == "~" {
                    i = j; continue
                }
                flush()
                i = j
                continue
            }
            current.append(c)
            i += 1
        }
        flush()
        _ = chars
        var currentNodes = roots
        for (index, step) in steps.enumerated() {
            var candidates: [HTMLNode] = []
            for node in currentNodes {
                switch step.combinator {
                case ">":
                    candidates.append(contentsOf: node.elementChildren)
                case "+":
                    if let parent = node.parent {
                        let siblings = parent.elementChildren
                        if let pos = siblings.firstIndex(where: { $0 === node }), pos + 1 < siblings.count {
                            candidates.append(siblings[pos + 1])
                        }
                    }
                case "~":
                    if let parent = node.parent {
                        let siblings = parent.elementChildren
                        if let pos = siblings.firstIndex(where: { $0 === node }) {
                            candidates.append(contentsOf: siblings[(pos + 1)...])
                        }
                    }
                default:
                    candidates.append(contentsOf: node.descendants(includeSelf: index == 0))
                }
            }
            currentNodes = dedupe(candidates).filter { matchSimpleSelector(step.simple, node: $0) }
            // :eq/:first/:last 作用于结果集
            currentNodes = applySetPseudo(step.simple, to: currentNodes)
            if currentNodes.isEmpty { break }
        }
        return currentNodes
    }

    private static func applySetPseudo(_ simple: String, to nodes: [HTMLNode]) -> [HTMLNode] {
        var result = nodes
        if simple.contains(":first") && !simple.contains(":first-child") && !simple.contains(":first-of-type") {
            result = Array(result.prefix(1))
        }
        if simple.contains(":last") && !simple.contains(":last-child") && !simple.contains(":last-of-type") {
            result = Array(result.suffix(1))
        }
        if let regex = try? NSRegularExpression(pattern: ":eq\\((-?\\d+)\\)"),
           let match = regex.firstMatch(in: simple, range: NSRange(simple.startIndex..., in: simple)),
           let range = Range(match.range(at: 1), in: simple),
           let index = Int(simple[range]) {
            let resolved = index < 0 ? result.count + index : index
            result = (resolved >= 0 && resolved < result.count) ? [result[resolved]] : []
        }
        return result
    }

    private static func matchSimpleSelector(_ simple: String, node: HTMLNode) -> Bool {
        var rest = Substring(simple)
        // tag
        if let first = rest.first, first.isLetter || first == "*" {
            var name = ""
            while let c = rest.first, c.isLetter || c.isNumber || c == "-" || c == "_" || c == "*" {
                name.append(c); rest = rest.dropFirst()
            }
            if name != "*" && node.tag != name.lowercased() { return false }
        }
        while let c = rest.first {
            if c == "." || c == "#" {
                rest = rest.dropFirst()
                var name = ""
                while let ch = rest.first, ch.isLetter || ch.isNumber || ch == "-" || ch == "_" {
                    name.append(ch); rest = rest.dropFirst()
                }
                if c == "." {
                    let classes = (node.attributes["class"] ?? "")
                        .split(whereSeparator: { $0.isWhitespace }).map(String.init)
                    if !classes.contains(name) { return false }
                } else if node.attributes["id"] != name {
                    return false
                }
            } else if c == "[" {
                guard let close = rest.firstIndex(of: "]") else { return false }
                let inside = String(rest[rest.index(after: rest.startIndex)..<close])
                rest = rest[rest.index(after: close)...]
                if !matchAttributeSelector(inside, node: node) { return false }
            } else if c == ":" {
                rest = rest.dropFirst()
                var name = ""
                while let ch = rest.first, ch.isLetter || ch == "-" {
                    name.append(ch); rest = rest.dropFirst()
                }
                var argument = ""
                if rest.first == "(" {
                    var depth = 0
                    var collected = ""
                    while let ch = rest.first {
                        rest = rest.dropFirst()
                        if ch == "(" { depth += 1; if depth == 1 { continue } }
                        if ch == ")" { depth -= 1; if depth == 0 { break } }
                        collected.append(ch)
                    }
                    argument = collected
                }
                if !matchPseudo(name, argument: argument, node: node) { return false }
            } else {
                rest = rest.dropFirst()
            }
        }
        return true
    }

    private static func matchAttributeSelector(_ inside: String, node: HTMLNode) -> Bool {
        let operators = ["*=", "^=", "$=", "~=", "|=", "!="]
        for op in operators where inside.contains(op) {
            let parts = inside.components(separatedBy: op)
            guard parts.count >= 2 else { return false }
            let name = parts[0].trimmingCharacters(in: .whitespaces).lowercased()
            let expected = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'"))
            let actual = node.attributes[name] ?? ""
            switch op {
            case "*=": return actual.contains(expected)
            case "^=": return actual.hasPrefix(expected)
            case "$=": return actual.hasSuffix(expected)
            case "~=": return actual.split(whereSeparator: { $0.isWhitespace }).map(String.init).contains(expected)
            case "|=": return actual == expected || actual.hasPrefix(expected + "-")
            case "!=": return actual != expected
            default: return false
            }
        }
        if inside.contains("=") {
            let parts = inside.components(separatedBy: "=")
            let name = parts[0].trimmingCharacters(in: .whitespaces).lowercased()
            let expected = parts.dropFirst().joined(separator: "=")
                .trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'"))
            return (node.attributes[name] ?? "") == expected
        }
        return node.attributes[inside.trimmingCharacters(in: .whitespaces).lowercased()] != nil
    }

    private static func matchPseudo(_ name: String, argument: String, node: HTMLNode) -> Bool {
        let siblings = node.parent?.elementChildren ?? [node]
        let position = (siblings.firstIndex(where: { $0 === node }) ?? 0) + 1
        switch name {
        case "first-child": return position == 1
        case "last-child": return position == siblings.count
        case "only-child": return siblings.count == 1
        case "nth-child": return matchNth(argument, position: position)
        case "first-of-type":
            return siblings.first(where: { $0.tag == node.tag }) === node
        case "last-of-type":
            return siblings.last(where: { $0.tag == node.tag }) === node
        case "nth-of-type":
            let sameTag = siblings.filter { $0.tag == node.tag }
            let pos = (sameTag.firstIndex(where: { $0 === node }) ?? 0) + 1
            return matchNth(argument, position: pos)
        case "contains":
            return node.text.contains(argument.trimmingCharacters(in: CharacterSet(charactersIn: "\"'")))
        case "not":
            return !matchSimpleSelector(argument, node: node)
        case "has":
            return !cssSelect(argument, from: [node]).isEmpty
        case "empty":
            return node.elementChildren.isEmpty && node.ownText.isEmpty
        case "first", "last", "eq", "even", "odd":
            return true  // 集合型伪类在 applySetPseudo 处理
        default:
            return true
        }
    }

    private static func matchNth(_ argument: String, position: Int) -> Bool {
        let text = argument.replacingOccurrences(of: " ", with: "").lowercased()
        if text == "odd" { return position % 2 == 1 }
        if text == "even" { return position % 2 == 0 }
        if let value = Int(text) { return position == value }
        // an+b
        if let regex = try? NSRegularExpression(pattern: "^(-?\\d*)n([+-]\\d+)?$"),
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) {
            var a = 1
            if let range = Range(match.range(at: 1), in: text) {
                let aText = String(text[range])
                a = aText == "-" ? -1 : (Int(aText) ?? 1)
            }
            var b = 0
            if match.range(at: 2).location != NSNotFound,
               let range = Range(match.range(at: 2), in: text) {
                b = Int(text[range]) ?? 0
            }
            if a == 0 { return position == b }
            let diff = position - b
            return diff % a == 0 && diff / a >= 0
        }
        return false
    }

    // MARK: XPath 子集

    /// 支持 //tag、/a/b、.//tag、*、[@attr='v']、[contains(@attr,'v')]、[contains(text(),'v')]、
    /// [text()='v']、[n]、[last()]、..、following-sibling::、preceding-sibling::、parent::、
    /// 末尾 /@attr、/text()（由调用方拆属性时也可直接处理）。
    static func xpathSelect(_ xpath: String, from roots: [HTMLNode]) -> [HTMLNode] {
        var path = xpath.trimmingCharacters(in: .whitespaces)
        // 去掉末尾 /@attr 与 /text()，属性提取由上层负责；这里只选节点
        if let regex = try? NSRegularExpression(pattern: "/(@[\\w-]+|text\\(\\))$") {
            path = regex.stringByReplacingMatches(
                in: path, range: NSRange(path.startIndex..., in: path), withTemplate: "")
        }
        var current = roots
        var rest = Substring(path)
        var descendantNext = false
        if rest.hasPrefix(".//") {
            descendantNext = true; rest = rest.dropFirst(3)
        } else if rest.hasPrefix("//") {
            descendantNext = true; rest = rest.dropFirst(2)
            // 绝对路径从文档根开始
            current = roots.map { node -> HTMLNode in
                var top = node
                while let parent = top.parent { top = parent }
                return top
            }
        } else if rest.hasPrefix("/") {
            rest = rest.dropFirst()
            current = roots.map { node -> HTMLNode in
                var top = node
                while let parent = top.parent { top = parent }
                return top
            }
        } else if rest.hasPrefix("./") {
            rest = rest.dropFirst(2)
        }
        while !rest.isEmpty {
            // 读一步（到 / 为止，[] 内除外）
            var step = ""
            var depth = 0
            var quote: Character? = nil
            while let c = rest.first {
                if let q = quote {
                    step.append(c); rest = rest.dropFirst()
                    if c == q { quote = nil }
                    continue
                }
                if c == "\"" || c == "'" { quote = c; step.append(c); rest = rest.dropFirst(); continue }
                if c == "[" { depth += 1 }
                if c == "]" { depth = max(depth - 1, 0) }
                if c == "/" && depth == 0 { break }
                step.append(c); rest = rest.dropFirst()
            }
            current = applyXPathStep(step, to: current, descendant: descendantNext)
            descendantNext = false
            if current.isEmpty { break }
            if rest.hasPrefix("//") {
                descendantNext = true; rest = rest.dropFirst(2)
            } else if rest.hasPrefix("/") {
                rest = rest.dropFirst()
            }
        }
        return dedupe(current)
    }

    private static func applyXPathStep(_ step: String, to nodes: [HTMLNode], descendant: Bool) -> [HTMLNode] {
        var body = step.trimmingCharacters(in: .whitespaces)
        if body.isEmpty || body == "." { return nodes }
        if body == ".." {
            return dedupe(nodes.compactMap { $0.parent }.filter { $0.tag != "#document" })
        }
        var axis = ""
        if let range = body.range(of: "::") {
            axis = String(body[..<range.lowerBound])
            body = String(body[range.upperBound...])
        }
        // 谓词
        var predicates: [String] = []
        while let open = body.firstIndex(of: "["),
              let close = body[open...].firstIndex(of: "]") {
            predicates.append(String(body[body.index(after: open)..<close]))
            body = String(body[..<open]) + String(body[body.index(after: close)...])
        }
        let tag = body.trimmingCharacters(in: .whitespaces).lowercased()
        var candidates: [HTMLNode] = []
        for node in nodes {
            switch axis {
            case "parent":
                if let parent = node.parent, parent.tag != "#document" { candidates.append(parent) }
            case "following-sibling":
                if let parent = node.parent {
                    let siblings = parent.elementChildren
                    if let pos = siblings.firstIndex(where: { $0 === node }) {
                        candidates.append(contentsOf: siblings[(pos + 1)...])
                    }
                }
            case "preceding-sibling":
                if let parent = node.parent {
                    let siblings = parent.elementChildren
                    if let pos = siblings.firstIndex(where: { $0 === node }) {
                        candidates.append(contentsOf: siblings[..<pos])
                    }
                }
            case "ancestor":
                var parent = node.parent
                while let current = parent, current.tag != "#document" {
                    candidates.append(current)
                    parent = current.parent
                }
            case "descendant", "descendant-or-self":
                candidates.append(contentsOf: node.descendants(includeSelf: axis == "descendant-or-self"))
            case "child", "":
                candidates.append(contentsOf: descendant ? node.descendants() : node.elementChildren)
            default:
                candidates.append(contentsOf: descendant ? node.descendants() : node.elementChildren)
            }
        }
        var matched = dedupe(candidates).filter { tag == "*" || tag.isEmpty || $0.tag == tag }
        for predicate in predicates {
            matched = applyXPathPredicate(predicate.trimmingCharacters(in: .whitespaces), to: matched)
        }
        return matched
    }

    private static func applyXPathPredicate(_ predicate: String, to nodes: [HTMLNode]) -> [HTMLNode] {
        if let index = Int(predicate) {
            // XPath 位置按父节点分组
            var groups: [ObjectIdentifier: [HTMLNode]] = [:]
            var order: [ObjectIdentifier] = []
            for node in nodes {
                let key = node.parent.map { ObjectIdentifier($0) } ?? ObjectIdentifier(node)
                if groups[key] == nil { order.append(key) }
                groups[key, default: []].append(node)
            }
            return order.compactMap { key in
                let group = groups[key] ?? []
                return (index >= 1 && index <= group.count) ? group[index - 1] : nil
            }
        }
        if predicate == "last()" {
            return Array(nodes.suffix(1))
        }
        if predicate.hasPrefix("position()") {
            if let regex = try? NSRegularExpression(pattern: "(<=|>=|<|>|=)\\s*(\\d+)"),
               let match = regex.firstMatch(in: predicate, range: NSRange(predicate.startIndex..., in: predicate)),
               let opRange = Range(match.range(at: 1), in: predicate),
               let numRange = Range(match.range(at: 2), in: predicate),
               let value = Int(predicate[numRange]) {
                let op = String(predicate[opRange])
                return nodes.enumerated().filter { offset, _ in
                    let pos = offset + 1
                    switch op {
                    case "<": return pos < value
                    case "<=": return pos <= value
                    case ">": return pos > value
                    case ">=": return pos >= value
                    default: return pos == value
                    }
                }.map { $0.element }
            }
            return nodes
        }
        // contains(@attr,'v') / contains(text(),'v') / contains(.,'v')
        if let regex = try? NSRegularExpression(
            pattern: "contains\\(\\s*(@[\\w-]+|text\\(\\)|\\.)\\s*,\\s*['\"]([^'\"]*)['\"]\\s*\\)"
        ), let match = regex.firstMatch(in: predicate, range: NSRange(predicate.startIndex..., in: predicate)),
           let targetRange = Range(match.range(at: 1), in: predicate),
           let valueRange = Range(match.range(at: 2), in: predicate) {
            let target = String(predicate[targetRange])
            let value = String(predicate[valueRange])
            return nodes.filter { node in
                if target.hasPrefix("@") {
                    return (node.attributes[String(target.dropFirst())] ?? "").contains(value)
                }
                return node.text.contains(value)
            }
        }
        // @attr='v' / text()='v' / @attr
        if let regex = try? NSRegularExpression(
            pattern: "^(@[\\w-]+|text\\(\\))\\s*=\\s*['\"]([^'\"]*)['\"]$"
        ), let match = regex.firstMatch(in: predicate, range: NSRange(predicate.startIndex..., in: predicate)),
           let targetRange = Range(match.range(at: 1), in: predicate),
           let valueRange = Range(match.range(at: 2), in: predicate) {
            let target = String(predicate[targetRange])
            let value = String(predicate[valueRange])
            return nodes.filter { node in
                if target.hasPrefix("@") {
                    return (node.attributes[String(target.dropFirst())] ?? "") == value
                }
                return node.ownText == value || node.text == value
            }
        }
        if predicate.hasPrefix("@") {
            let name = String(predicate.dropFirst()).lowercased()
            return nodes.filter { $0.attributes[name] != nil }
        }
        if predicate.hasPrefix("not(") {
            let inner = String(predicate.dropFirst(4).dropLast())
            let excluded = Set(applyXPathPredicate(inner, to: nodes).map { ObjectIdentifier($0) })
            return nodes.filter { !excluded.contains(ObjectIdentifier($0)) }
        }
        return nodes
    }
}

// MARK: - Jsoup 风格 Element 桥（java.getElements 等）

@objc protocol ElementBridgeExport: JSExport {
    func text() -> String
    func ownText() -> String
    func html() -> String
    func outerHtml() -> String
    func data() -> String
    func val() -> String
    func attr(_ name: String) -> String
    func hasAttr(_ name: String) -> Bool
    func id() -> String
    func className() -> String
    func tagName() -> String
    func select(_ rule: String) -> JSValue
    func selectFirst(_ rule: String) -> JSValue
    func getElementsByClass(_ name: String) -> JSValue
    func getElementsByTag(_ name: String) -> JSValue
    func getElementById(_ name: String) -> JSValue
    func children() -> JSValue
    func parent() -> JSValue
    func nextElementSibling() -> JSValue
    func previousElementSibling() -> JSValue
    func hasText() -> Bool
    func remove()
    func eq(_ index: Int) -> JSValue
}

@objc final class ElementBridge: NSObject, ElementBridgeExport {
    let node: HTMLNode
    private weak var context: JSContext?
    init(node: HTMLNode, context: JSContext) {
        self.node = node
        self.context = context
    }
    private func wrap(_ value: Any) -> JSValue { JSValue(object: value, in: context!) }
    func text() -> String { node.text }
    func ownText() -> String { node.ownText }
    func html() -> String { node.innerHTML }
    func outerHtml() -> String { node.outerHTML }
    func data() -> String { node.attr("data") }
    func val() -> String { node.attr("val") }
    func attr(_ name: String) -> String { node.attr(name) }
    func hasAttr(_ name: String) -> Bool { node.attributes[name.lowercased()] != nil }
    func id() -> String { node.attributes["id"] ?? "" }
    func className() -> String { node.attributes["class"] ?? "" }
    func tagName() -> String { node.tag }
    func select(_ rule: String) -> JSValue {
        wrap(ElementsBridge(nodes: HTMLRule.select(rule, from: [node]), context: context!))
    }
    func selectFirst(_ rule: String) -> JSValue {
        let nodes = HTMLRule.select(rule, from: [node])
        guard let first = nodes.first else { return JSValue(nullIn: context!) }
        return wrap(ElementBridge(node: first, context: context!))
    }
    func getElementsByClass(_ name: String) -> JSValue { select("class.\(name)") }
    func getElementsByTag(_ name: String) -> JSValue { select("tag.\(name)") }
    func getElementById(_ name: String) -> JSValue { selectFirst("id.\(name)") }
    func children() -> JSValue {
        wrap(ElementsBridge(nodes: node.elementChildren, context: context!))
    }
    func parent() -> JSValue {
        guard let parent = node.parent, parent.tag != "#document" else {
            return JSValue(nullIn: context!)
        }
        return wrap(ElementBridge(node: parent, context: context!))
    }
    func nextElementSibling() -> JSValue {
        guard let parent = node.parent else { return JSValue(nullIn: context!) }
        let siblings = parent.elementChildren
        guard let pos = siblings.firstIndex(where: { $0 === node }), pos + 1 < siblings.count else {
            return JSValue(nullIn: context!)
        }
        return wrap(ElementBridge(node: siblings[pos + 1], context: context!))
    }
    func previousElementSibling() -> JSValue {
        guard let parent = node.parent else { return JSValue(nullIn: context!) }
        let siblings = parent.elementChildren
        guard let pos = siblings.firstIndex(where: { $0 === node }), pos > 0 else {
            return JSValue(nullIn: context!)
        }
        return wrap(ElementBridge(node: siblings[pos - 1], context: context!))
    }
    func hasText() -> Bool { !node.text.isEmpty }
    func remove() {
        node.parent?.children.removeAll { $0 === node }
    }
    func eq(_ index: Int) -> JSValue {
        index == 0 ? wrap(self) : JSValue(nullIn: context!)
    }
}

@objc protocol ElementsBridgeExport: JSExport {
    func size() -> Int
    func get(_ index: Int) -> JSValue
    func first() -> JSValue
    func last() -> JSValue
    func text() -> String
    func html() -> String
    func attr(_ name: String) -> String
    func select(_ rule: String) -> JSValue
    func isEmpty() -> Bool
    func remove()
    func eq(_ index: Int) -> JSValue
    func each(_ callback: JSValue)
}

@objc final class ElementsBridge: NSObject, ElementsBridgeExport {
    let nodes: [HTMLNode]
    private weak var context: JSContext?
    init(nodes: [HTMLNode], context: JSContext) {
        self.nodes = nodes
        self.context = context
    }
    private func wrap(_ value: Any) -> JSValue { JSValue(object: value, in: context!) }
    func size() -> Int { nodes.count }
    func get(_ index: Int) -> JSValue {
        let resolved = index < 0 ? nodes.count + index : index
        guard resolved >= 0, resolved < nodes.count else { return JSValue(nullIn: context!) }
        return wrap(ElementBridge(node: nodes[resolved], context: context!))
    }
    func first() -> JSValue { get(0) }
    func last() -> JSValue { get(nodes.count - 1) }
    func text() -> String { nodes.map { $0.text }.joined(separator: " ") }
    func html() -> String { nodes.map { $0.innerHTML }.joined(separator: "\n") }
    func attr(_ name: String) -> String { nodes.first?.attr(name) ?? "" }
    func select(_ rule: String) -> JSValue {
        wrap(ElementsBridge(nodes: HTMLRule.select(rule, from: nodes), context: context!))
    }
    func isEmpty() -> Bool { nodes.isEmpty }
    func remove() {
        for node in nodes { node.parent?.children.removeAll { $0 === node } }
    }
    func eq(_ index: Int) -> JSValue {
        let resolved = index < 0 ? nodes.count + index : index
        guard resolved >= 0, resolved < nodes.count else {
            return wrap(ElementsBridge(nodes: [], context: context!))
        }
        return wrap(ElementsBridge(nodes: [nodes[resolved]], context: context!))
    }
    func each(_ callback: JSValue) {
        for (index, node) in nodes.enumerated() {
            _ = callback.call(withArguments: [index, ElementBridge(node: node, context: context!)])
        }
    }
}

@objc protocol ChapterBridgeExport: JSExport {
    var title: String { get }
    var url: String { get }
    var index: Int { get }
    func getVariable(_ key: String) -> String
    func putVariable(_ key: String, _ value: String)
}

@objc final class ChapterBridge: NSObject, ChapterBridgeExport {
    var chapter: Chapter?
    var chapterIndex: Int = 0
    var title: String { chapter?.title ?? "" }
    var url: String { chapter?.url ?? "" }
    var index: Int { chapterIndex }
    private func dict() -> [String: String] {
        guard let raw = chapter?.variable, !raw.isEmpty,
              let data = raw.data(using: .utf8),
              let value = (try? JSONSerialization.jsonObject(with: data)) as? [String: String]
        else { return [:] }
        return value
    }
    func getVariable(_ key: String) -> String { dict()[key] ?? "" }
    func putVariable(_ key: String, _ value: String) {
        var values = dict()
        values[key] = value
        if let data = try? JSONSerialization.data(withJSONObject: values) {
            chapter?.variable = String(data: data, encoding: .utf8) ?? ""
        }
    }
}
