import Foundation
import JavaScriptCore
import CryptoKit

// MARK: - JS 环境与 Legado java / source / cookie 桥接
// 每个引擎操作（搜索/目录/正文…）创建一个 JSEnv，注入 jsLib 后执行规则里的 JS。
// 不提供 Java/Packages/AES 签名垫片。

final class JSEnv {
    let source: BookSourceModel
    let context: JSContext
    var vars: [String: String] = [:]          // @put / java.put 变量（本次操作内）
    var key: String = ""
    var page: Int = 1
    var baseUrl: String = ""
    var lastError: String?
    private var currentCtx: RuleContext?
    private var bookDict: [String: Any]?
    private var chapterDict: [String: Any]?
    private var cachedSourceHeaders: [String: String]?
    private var resolvingHeaders = false

    init(source: BookSourceModel) {
        self.source = source
        self.context = JSContext()!
        context.exceptionHandler = { [weak self] _, exception in
            self?.lastError = exception?.toString() ?? "JS 执行错误"
        }
        installBridges()
        loadJsLib()
    }

    func setBook(_ book: Book) {
        bookDict = [
            "name": book.name, "author": book.author, "coverUrl": book.coverUrl,
            "intro": book.intro, "kind": book.kind, "lastChapter": book.lastChapter,
            "wordCount": book.wordCount, "bookUrl": book.bookUrl,
            "tocUrl": book.tocUrl ?? "", "origin": book.sourceUrl,
            "originName": book.sourceName,
        ]
    }

    func setChapter(_ chapter: Chapter) {
        chapterDict = [
            "title": chapter.title, "url": chapter.url, "index": chapter.index,
            "isVolume": chapter.isVolume, "isVip": chapter.isVip,
        ]
    }

    // MARK: 执行

    /// 执行 JS 规则代码，返回字符串数组（JS 返回数组时逐项）
    func evalJS(_ code: String, ctx: RuleContext, result: Any) -> [String] {
        guard let value = evalRaw(code, ctx: ctx, result: result) else { return [""] }
        if value.isUndefined || value.isNull { return [""] }
        if value.isArray {
            let length = Int(value.forProperty("length")?.toInt32() ?? 0)
            var out: [String] = []
            for i in 0..<length {
                if let item = value.atIndex(i) {
                    out.append(stringify(item))
                }
            }
            return out.isEmpty ? [""] : out
        }
        return [stringify(value)]
    }

    /// 执行 {{表达式}}，返回字符串
    func evalExpression(_ expr: String, ctx: RuleContext) -> String {
        let result: Any
        if let node = ctx.node {
            result = node.tag == "#document" ? ctx.string : node.outerHTML
        } else if let json = ctx.json {
            result = (json is [String: Any] || json is [Any]) ? JSONPathEngine.jsonString(json) : json
        } else {
            result = ctx.string
        }
        guard let value = evalRaw(expr, ctx: ctx, result: result) else { return "" }
        if value.isUndefined || value.isNull { return "" }
        return stringify(value)
    }

    @discardableResult
    func evalRaw(_ code: String, ctx: RuleContext?, result: Any?) -> JSValue? {
        prepareGlobals(ctx: ctx, result: result)
        let previousCtx = currentCtx
        if let ctx = ctx { currentCtx = ctx }
        defer { currentCtx = previousCtx }
        lastError = nil
        var value = context.evaluateScript(code)
        if lastError != nil, code.contains("return") {
            // 顶层 return 的写法包一层函数再试
            lastError = nil
            value = context.evaluateScript("(function(){\n\(code)\n})()")
        }
        if let error = lastError {
            print("[JSBridge] \(source.bookSourceName) JS 错误: \(error)")
        }
        return value
    }

    private func prepareGlobals(ctx: RuleContext?, result: Any?) {
        let global = context.globalObject!
        if let result = result {
            global.setObject(result, forKeyedSubscript: "result" as NSString)
            global.setObject(result, forKeyedSubscript: "src" as NSString)
        }
        let base = ctx?.baseUrl ?? baseUrl
        global.setObject(base, forKeyedSubscript: "baseUrl" as NSString)
        global.setObject(key, forKeyedSubscript: "key" as NSString)
        global.setObject(page, forKeyedSubscript: "page" as NSString)
        global.setObject(key, forKeyedSubscript: "searchKey" as NSString)
        global.setObject(page, forKeyedSubscript: "searchPage" as NSString)
        if let bookDict = bookDict {
            global.setObject(bookDict, forKeyedSubscript: "book" as NSString)
        }
        if let chapterDict = chapterDict {
            global.setObject(chapterDict, forKeyedSubscript: "chapter" as NSString)
            global.setObject(chapterDict["title"] as? String ?? "", forKeyedSubscript: "title" as NSString)
        }
    }

    func stringify(_ value: JSValue) -> String {
        if value.isUndefined || value.isNull { return "" }
        if value.isString { return value.toString() ?? "" }
        if value.isBoolean { return value.toBool() ? "true" : "false" }
        if value.isNumber {
            let d = value.toDouble()
            if d == d.rounded(), abs(d) < 9.0e15 { return String(Int64(d)) }
            return String(d)
        }
        if value.isArray {
            let length = Int(value.forProperty("length")?.toInt32() ?? 0)
            var parts: [String] = []
            for i in 0..<length {
                if let item = value.atIndex(i) { parts.append(stringify(item)) }
            }
            return parts.joined(separator: ",")
        }
        // 对象：JSON.stringify
        if let stringifyFn = context.evaluateScript("JSON.stringify"),
           let json = stringifyFn.call(withArguments: [value]),
           !json.isUndefined, let text = json.toString(), text != "undefined" {
            return text
        }
        return value.toString() ?? ""
    }

    // MARK: jsLib

    private func loadJsLib() {
        guard var lib = source.jsLib?.trimmingCharacters(in: .whitespacesAndNewlines),
              !lib.isEmpty else { return }
        if lib.hasPrefix("<js>"), lib.hasSuffix("</js>") {
            lib = String(lib.dropFirst(4).dropLast(5))
        }
        if (lib.hasPrefix("http://") || lib.hasPrefix("https://")),
           !lib.contains(" "), !lib.contains("\n") {
            // jsLib 是远程脚本地址
            if let resp = Net.syncFetch(url: lib, method: "GET", body: nil, headers: [:], charset: nil) {
                lib = resp.body
            } else {
                return
            }
        }
        lastError = nil
        _ = context.evaluateScript(lib)
        if let error = lastError {
            print("[JSBridge] \(source.bookSourceName) jsLib 错误: \(error)")
            lastError = nil
        }
    }

    // MARK: 持久化变量 / 登录信息

    private var variableKey: String { "legado.sourceVariable.\(source.bookSourceUrl)" }
    private var loginInfoKey: String { "legado.loginInfo.\(source.bookSourceUrl)" }
    private var loginHeaderKey: String { "legado.loginHeader.\(source.bookSourceUrl)" }

    func sourceVariable(_ key: String) -> String {
        let dict = UserDefaults.standard.dictionary(forKey: variableKey) as? [String: String] ?? [:]
        return dict[key] ?? ""
    }

    func putSourceVariable(_ key: String, _ value: String) {
        var dict = UserDefaults.standard.dictionary(forKey: variableKey) as? [String: String] ?? [:]
        if value.isEmpty {
            dict.removeValue(forKey: key)
        } else {
            dict[key] = value
        }
        UserDefaults.standard.set(dict, forKey: variableKey)
    }

    func loginInfo() -> String {
        UserDefaults.standard.string(forKey: loginInfoKey) ?? ""
    }

    func putLoginInfo(_ info: String) {
        if info.isEmpty {
            UserDefaults.standard.removeObject(forKey: loginInfoKey)
        } else {
            UserDefaults.standard.set(info, forKey: loginInfoKey)
        }
    }

    func loginHeaders() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: loginHeaderKey) as? [String: String] ?? [:]
    }

    func putLoginHeaders(_ headers: [String: String]) {
        if headers.isEmpty {
            UserDefaults.standard.removeObject(forKey: loginHeaderKey)
        } else {
            UserDefaults.standard.set(headers, forKey: loginHeaderKey)
        }
    }

    /// 书源 header 字段解析出的请求头（带缓存，防 @js header 递归）
    func sourceHeaders() -> [String: String] {
        if let cached = cachedSourceHeaders { return cached }
        if resolvingHeaders { return [:] }
        resolvingHeaders = true
        defer { resolvingHeaders = false }
        let headers = Net.parseHeaderField(source.header, env: self)
        cachedSourceHeaders = headers
        return headers
    }

    // MARK: 桥接安装

    private typealias Block = @convention(block) (JSValue, JSValue, JSValue) -> JSValue

    private func install(_ object: JSValue, _ name: String, _ block: @escaping Block) {
        object.setObject(block, forKeyedSubscript: name as NSString)
    }

    private func undefined() -> JSValue {
        JSValue(undefinedIn: context)
    }

    private func jsString(_ value: JSValue) -> String? {
        if value.isUndefined || value.isNull { return nil }
        return stringify(value)
    }

    private func jsHeaders(_ value: JSValue) -> [String: String] {
        if value.isUndefined || value.isNull { return [:] }
        if value.isString {
            let text = value.toString() ?? ""
            if let data = text.data(using: .utf8),
               let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                return obj.mapValues { JSONPathEngine.stringify($0) }
            }
            return [:]
        }
        if let dict = value.toDictionary() as? [String: Any] {
            return dict.mapValues { JSONPathEngine.stringify($0) }
        }
        return [:]
    }

    private func responseObject(_ resp: NetResponse) -> JSValue {
        let obj = JSValue(newObjectIn: context)!
        let body = resp.body
        let headers = resp.headers
        let status = resp.status
        let finalUrl = resp.finalUrl
        install(obj, "body") { [weak self] _, _, _ in
            guard let self = self else { return JSValue(undefinedIn: JSContext.current()) }
            return JSValue(object: body, in: self.context)
        }
        install(obj, "headers") { [weak self] _, _, _ in
            guard let self = self else { return JSValue(undefinedIn: JSContext.current()) }
            return JSValue(object: headers, in: self.context)
        }
        install(obj, "code") { [weak self] _, _, _ in
            guard let self = self else { return JSValue(undefinedIn: JSContext.current()) }
            return JSValue(object: status, in: self.context)
        }
        install(obj, "message") { [weak self] _, _, _ in
            guard let self = self else { return JSValue(undefinedIn: JSContext.current()) }
            return JSValue(object: HTTPURLResponse.localizedString(forStatusCode: status), in: self.context)
        }
        install(obj, "url") { [weak self] _, _, _ in
            guard let self = self else { return JSValue(undefinedIn: JSContext.current()) }
            return JSValue(object: finalUrl, in: self.context)
        }
        install(obj, "toString") { [weak self] _, _, _ in
            guard let self = self else { return JSValue(undefinedIn: JSContext.current()) }
            return JSValue(object: body, in: self.context)
        }
        return obj
    }

    private func httpRequest(url rawUrl: String, method: String, body: String?,
                             extraHeaders: [String: String]) -> NetResponse? {
        var headers = sourceHeaders()
        for (k, v) in loginHeaders() { headers[k] = v }
        for (k, v) in extraHeaders { headers[k] = v }
        let url = Net.resolveURL(rawUrl, base: baseUrl.isEmpty ? source.bookSourceUrl : baseUrl)
        return Net.syncFetch(url: url, method: method, body: body, headers: headers, charset: nil)
    }

    private func installBridges() {
        let global = context.globalObject!

        // ---- java ----
        let java = JSValue(newObjectIn: context)!
        global.setObject(java, forKeyedSubscript: "java" as NSString)

        install(java, "ajax") { [weak self] urlValue, headersValue, _ in
            guard let self = self, let url = self.jsString(urlValue) else {
                return JSValue(object: "", in: JSContext.current())
            }
            var method = "GET"
            var body: String? = nil
            var headers = self.jsHeaders(headersValue)
            // 第二参数也可以是 {method, body, headers} 选项对象
            if let dict = headersValue.toDictionary() as? [String: Any],
               dict["method"] != nil || dict["body"] != nil {
                method = (dict["method"] as? String) ?? "GET"
                body = dict["body"].map { JSONPathEngine.stringify($0) }
                if let h = dict["headers"] as? [String: Any] {
                    headers = h.mapValues { JSONPathEngine.stringify($0) }
                } else {
                    headers = [:]
                }
            }
            let resp = self.httpRequest(url: url, method: method, body: body, extraHeaders: headers)
            return JSValue(object: resp?.body ?? "", in: self.context)
        }
        install(java, "get") { [weak self] arg, headersValue, _ in
            guard let self = self, let text = self.jsString(arg) else {
                return JSValue(undefinedIn: JSContext.current())
            }
            // java.get(key) 取变量；java.get(url, headers) 发请求
            if text.hasPrefix("http://") || text.hasPrefix("https://") {
                let resp = self.httpRequest(url: text, method: "GET", body: nil,
                                            extraHeaders: self.jsHeaders(headersValue))
                if let resp = resp { return self.responseObject(resp) }
                return JSValue(object: "", in: self.context)
            }
            return JSValue(object: self.vars[text] ?? self.sourceVariable(text), in: self.context)
        }
        install(java, "post") { [weak self] urlValue, bodyValue, headersValue in
            guard let self = self, let url = self.jsString(urlValue) else {
                return JSValue(undefinedIn: JSContext.current())
            }
            let resp = self.httpRequest(url: url, method: "POST", body: self.jsString(bodyValue),
                                        extraHeaders: self.jsHeaders(headersValue))
            if let resp = resp { return self.responseObject(resp) }
            return JSValue(object: "", in: self.context)
        }
        install(java, "head") { [weak self] urlValue, headersValue, _ in
            guard let self = self, let url = self.jsString(urlValue) else {
                return JSValue(undefinedIn: JSContext.current())
            }
            let resp = self.httpRequest(url: url, method: "HEAD", body: nil,
                                        extraHeaders: self.jsHeaders(headersValue))
            if let resp = resp { return self.responseObject(resp) }
            return JSValue(object: "", in: self.context)
        }
        install(java, "put") { [weak self] keyValue, valueValue, _ in
            guard let self = self, let key = self.jsString(keyValue) else {
                return JSValue(undefinedIn: JSContext.current())
            }
            let value = self.jsString(valueValue) ?? ""
            self.vars[key] = value
            return JSValue(object: value, in: self.context)
        }
        install(java, "getVariable") { [weak self] keyValue, _, _ in
            guard let self = self, let key = self.jsString(keyValue) else {
                return JSValue(object: "", in: JSContext.current())
            }
            return JSValue(object: self.vars[key] ?? self.sourceVariable(key), in: self.context)
        }
        install(java, "putVariable") { [weak self] keyValue, valueValue, _ in
            guard let self = self, let key = self.jsString(keyValue) else {
                return JSValue(undefinedIn: JSContext.current())
            }
            self.vars[key] = self.jsString(valueValue) ?? ""
            return JSValue(undefinedIn: self.context)
        }
        install(java, "md5Encode") { [weak self] value, _, _ in
            guard let self = self else { return JSValue(object: "", in: JSContext.current()) }
            return JSValue(object: CryptoUtil.md5Hex(self.jsString(value) ?? ""), in: self.context)
        }
        install(java, "md5Encode16") { [weak self] value, _, _ in
            guard let self = self else { return JSValue(object: "", in: JSContext.current()) }
            let hex = CryptoUtil.md5Hex(self.jsString(value) ?? "")
            return JSValue(object: String(hex.dropFirst(8).prefix(16)), in: self.context)
        }
        install(java, "base64Encode") { [weak self] value, _, _ in
            guard let self = self else { return JSValue(object: "", in: JSContext.current()) }
            let text = self.jsString(value) ?? ""
            return JSValue(object: Data(text.utf8).base64EncodedString(), in: self.context)
        }
        install(java, "base64EncodeToString") { [weak self] value, _, _ in
            guard let self = self else { return JSValue(object: "", in: JSContext.current()) }
            let text = self.jsString(value) ?? ""
            return JSValue(object: Data(text.utf8).base64EncodedString(), in: self.context)
        }
        install(java, "base64Decode") { [weak self] value, _, _ in
            guard let self = self else { return JSValue(object: "", in: JSContext.current()) }
            let text = (self.jsString(value) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard let data = Data(base64Encoded: text) else {
                return JSValue(object: "", in: self.context)
            }
            let decoded = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .isoLatin1) ?? ""
            return JSValue(object: decoded, in: self.context)
        }
        install(java, "timeFormat") { [weak self] a, b, _ in
            guard let self = self else { return JSValue(object: "", in: JSContext.current()) }
            return JSValue(object: self.formatTime(a, b, utc: false), in: self.context)
        }
        install(java, "timeFormatUTC") { [weak self] a, b, _ in
            guard let self = self else { return JSValue(object: "", in: JSContext.current()) }
            return JSValue(object: self.formatTime(a, b, utc: true), in: self.context)
        }
        install(java, "encodeURI") { [weak self] value, _, _ in
            guard let self = self else { return JSValue(object: "", in: JSContext.current()) }
            let text = self.jsString(value) ?? ""
            var allowed = CharacterSet.alphanumerics
            allowed.insert(charactersIn: "-_.!~*'();/?:@&=+$,#")
            return JSValue(object: text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text,
                           in: self.context)
        }
        install(java, "htmlFormat") { [weak self] value, _, _ in
            guard let self = self else { return JSValue(object: "", in: JSContext.current()) }
            return JSValue(object: SourceEngine.htmlToText(self.jsString(value) ?? "",
                                                            baseUrl: self.baseUrl),
                           in: self.context)
        }
        install(java, "getString") { [weak self] ruleValue, _, _ in
            guard let self = self, let rule = self.jsString(ruleValue) else {
                return JSValue(object: "", in: JSContext.current())
            }
            let ctx = self.currentCtx ?? RuleContext(node: nil, json: nil, string: "",
                                                     baseUrl: self.baseUrl, env: self)
            return JSValue(object: RuleEvaluator.string(rule, ctx), in: self.context)
        }
        install(java, "getStringList") { [weak self] ruleValue, _, _ in
            guard let self = self, let rule = self.jsString(ruleValue) else {
                return JSValue(object: [String](), in: JSContext.current())
            }
            let ctx = self.currentCtx ?? RuleContext(node: nil, json: nil, string: "",
                                                     baseUrl: self.baseUrl, env: self)
            return JSValue(object: RuleEvaluator.strings(rule, ctx), in: self.context)
        }
        install(java, "getElements") { [weak self] ruleValue, _, _ in
            guard let self = self, let rule = self.jsString(ruleValue) else {
                return JSValue(object: [String](), in: JSContext.current())
            }
            let ctx = self.currentCtx ?? RuleContext(node: nil, json: nil, string: "",
                                                     baseUrl: self.baseUrl, env: self)
            let items = RuleEvaluator.list(rule, ctx).map { $0.node?.outerHTML ?? $0.string }
            return JSValue(object: items, in: self.context)
        }
        install(java, "getElement") { [weak self] ruleValue, _, _ in
            guard let self = self, let rule = self.jsString(ruleValue) else {
                return JSValue(object: "", in: JSContext.current())
            }
            let ctx = self.currentCtx ?? RuleContext(node: nil, json: nil, string: "",
                                                     baseUrl: self.baseUrl, env: self)
            let first = RuleEvaluator.list(rule, ctx).first
            return JSValue(object: first?.node?.outerHTML ?? first?.string ?? "", in: self.context)
        }
        install(java, "HMacHex") { [weak self] dataValue, algorithmValue, keyValue in
            guard let self = self else { return JSValue(object: "", in: JSContext.current()) }
            let digest = CryptoUtil.hmac(data: self.jsString(dataValue) ?? "",
                                         algorithm: self.jsString(algorithmValue) ?? "HmacSHA256",
                                         key: self.jsString(keyValue) ?? "")
            return JSValue(object: CryptoUtil.hex(digest), in: self.context)
        }
        install(java, "HMacBase64") { [weak self] dataValue, algorithmValue, keyValue in
            guard let self = self else { return JSValue(object: "", in: JSContext.current()) }
            let digest = CryptoUtil.hmac(data: self.jsString(dataValue) ?? "",
                                         algorithm: self.jsString(algorithmValue) ?? "HmacSHA256",
                                         key: self.jsString(keyValue) ?? "")
            return JSValue(object: digest.base64EncodedString(), in: self.context)
        }
        install(java, "digestHex") { [weak self] dataValue, algorithmValue, _ in
            guard let self = self else { return JSValue(object: "", in: JSContext.current()) }
            let digest = CryptoUtil.digest(data: self.jsString(dataValue) ?? "",
                                           algorithm: self.jsString(algorithmValue) ?? "MD5")
            return JSValue(object: CryptoUtil.hex(digest), in: self.context)
        }
        install(java, "randomUUID") { [weak self] _, _, _ in
            guard let self = self else { return JSValue(object: "", in: JSContext.current()) }
            return JSValue(object: UUID().uuidString.lowercased(), in: self.context)
        }
        install(java, "getWebViewUA") { [weak self] _, _, _ in
            guard let self = self else { return JSValue(object: "", in: JSContext.current()) }
            return JSValue(object: Net.defaultUserAgent, in: self.context)
        }
        install(java, "webView") { [weak self] urlValue, _, _ in
            // 无 WebView 渲染，退化为普通请求取 HTML
            guard let self = self, let url = self.jsString(urlValue) else {
                return JSValue(object: "", in: JSContext.current())
            }
            let resp = self.httpRequest(url: url, method: "GET", body: nil, extraHeaders: [:])
            return JSValue(object: resp?.body ?? "", in: self.context)
        }
        // 空实现：提示、日志、浏览器跳转、刷新类
        for name in ["toast", "longToast", "log", "startBrowser", "startBrowserAwait",
                     "refreshBookInfo", "refreshToc", "refreshContent", "refreshExplore",
                     "openVideoPlayer", "showBrowser"] {
            install(java, name) { [weak self] value, _, _ in
                if let self = self, name == "log" {
                    print("[JSBridge] \(self.source.bookSourceName) log: \(self.jsString(value) ?? "")")
                }
                return JSValue(object: "", in: JSContext.current())
            }
        }
        install(java, "androidId") { [weak self] _, _, _ in
            guard let self = self else { return JSValue(object: "", in: JSContext.current()) }
            return JSValue(object: "", in: self.context)
        }
        install(java, "deviceID") { [weak self] _, _, _ in
            guard let self = self else { return JSValue(object: "", in: JSContext.current()) }
            return JSValue(object: "", in: self.context)
        }

        // ---- source ----
        let sourceObj = JSValue(newObjectIn: context)!
        global.setObject(sourceObj, forKeyedSubscript: "source" as NSString)
        sourceObj.setObject(source.bookSourceName, forKeyedSubscript: "bookSourceName" as NSString)
        sourceObj.setObject(source.bookSourceUrl, forKeyedSubscript: "bookSourceUrl" as NSString)
        sourceObj.setObject(source.bookSourceUrl, forKeyedSubscript: "key" as NSString)
        sourceObj.setObject(source.bookSourceGroup ?? "", forKeyedSubscript: "bookSourceGroup" as NSString)

        install(sourceObj, "getVariable") { [weak self] keyValue, _, _ in
            guard let self = self, let key = self.jsString(keyValue) else {
                return JSValue(object: "", in: JSContext.current())
            }
            return JSValue(object: self.sourceVariable(key), in: self.context)
        }
        install(sourceObj, "putVariable") { [weak self] keyValue, valueValue, _ in
            guard let self = self, let key = self.jsString(keyValue) else {
                return JSValue(undefinedIn: JSContext.current())
            }
            self.putSourceVariable(key, self.jsString(valueValue) ?? "")
            return JSValue(undefinedIn: self.context)
        }
        install(sourceObj, "getLoginInfo") { [weak self] _, _, _ in
            guard let self = self else { return JSValue(object: "", in: JSContext.current()) }
            return JSValue(object: self.loginInfo(), in: self.context)
        }
        install(sourceObj, "putLoginInfo") { [weak self] value, _, _ in
            guard let self = self else { return JSValue(undefinedIn: JSContext.current()) }
            self.putLoginInfo(self.jsString(value) ?? "")
            return JSValue(undefinedIn: self.context)
        }
        install(sourceObj, "removeLoginInfo") { [weak self] _, _, _ in
            guard let self = self else { return JSValue(undefinedIn: JSContext.current()) }
            self.putLoginInfo("")
            return JSValue(undefinedIn: self.context)
        }
        install(sourceObj, "getLoginHeaderMap") { [weak self] _, _, _ in
            guard let self = self else { return JSValue(object: [String: String](), in: JSContext.current()) }
            return JSValue(object: self.loginHeaders(), in: self.context)
        }
        install(sourceObj, "putLoginHeader") { [weak self] value, _, _ in
            guard let self = self else { return JSValue(undefinedIn: JSContext.current()) }
            self.putLoginHeaders(self.jsHeaders(value))
            return JSValue(undefinedIn: self.context)
        }
        install(sourceObj, "removeLoginHeader") { [weak self] _, _, _ in
            guard let self = self else { return JSValue(undefinedIn: JSContext.current()) }
            self.putLoginHeaders([:])
            return JSValue(undefinedIn: self.context)
        }
        install(sourceObj, "login") { [weak self] _, _, _ in
            guard let self = self else { return JSValue(undefinedIn: JSContext.current()) }
            self.runLoginFunction()
            return JSValue(undefinedIn: self.context)
        }
        install(sourceObj, "refreshExplore") { [weak self] _, _, _ in
            guard let self = self else { return JSValue(undefinedIn: JSContext.current()) }
            return JSValue(undefinedIn: self.context)
        }

        // ---- cookie ----
        let cookieObj = JSValue(newObjectIn: context)!
        global.setObject(cookieObj, forKeyedSubscript: "cookie" as NSString)
        install(cookieObj, "getCookie") { [weak self] urlValue, _, _ in
            guard let self = self, let url = self.jsString(urlValue) else {
                return JSValue(object: "", in: JSContext.current())
            }
            return JSValue(object: CookieJar.getCookie(url: url), in: self.context)
        }
        install(cookieObj, "setCookie") { [weak self] urlValue, cookieValue, _ in
            guard let self = self, let url = self.jsString(urlValue) else {
                return JSValue(undefinedIn: JSContext.current())
            }
            CookieJar.setCookie(url: url, cookie: self.jsString(cookieValue) ?? "")
            return JSValue(undefinedIn: self.context)
        }
        install(cookieObj, "removeCookie") { [weak self] urlValue, _, _ in
            guard let self = self, let url = self.jsString(urlValue) else {
                return JSValue(undefinedIn: JSContext.current())
            }
            CookieJar.removeCookie(url: url)
            return JSValue(undefinedIn: self.context)
        }
        install(cookieObj, "replaceCookie") { [weak self] urlValue, cookieValue, _ in
            guard let self = self, let url = self.jsString(urlValue) else {
                return JSValue(undefinedIn: JSContext.current())
            }
            CookieJar.removeCookie(url: url)
            CookieJar.setCookie(url: url, cookie: self.jsString(cookieValue) ?? "")
            return JSValue(undefinedIn: self.context)
        }
        // java 上也挂 cookie 方法（部分书源这样写）
        install(java, "getCookie") { [weak self] urlValue, _, _ in
            guard let self = self, let url = self.jsString(urlValue) else {
                return JSValue(object: "", in: JSContext.current())
            }
            return JSValue(object: CookieJar.getCookie(url: url), in: self.context)
        }
        install(java, "setCookie") { [weak self] urlValue, cookieValue, _ in
            guard let self = self, let url = self.jsString(urlValue) else {
                return JSValue(undefinedIn: JSContext.current())
            }
            CookieJar.setCookie(url: url, cookie: self.jsString(cookieValue) ?? "")
            return JSValue(undefinedIn: self.context)
        }
    }

    /// 执行 loginUrl 里的 login() 函数（只做变量保存类逻辑，网页登录由界面层处理）
    func runLoginFunction() {
        guard let loginUrl = source.loginUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
              loginUrl.contains("function") else { return }
        _ = evalRaw(loginUrl + "\n;if (typeof login === 'function') { login(); }", ctx: nil, result: nil)
    }

    private func formatTime(_ a: JSValue, _ b: JSValue, utc: Bool) -> String {
        var format = "yyyy-MM-dd HH:mm:ss"
        var date = Date()
        if let bText = jsString(b), !bText.isEmpty {
            format = bText
            date = parseTimeValue(a) ?? Date()
        } else if let aText = jsString(a), aText.contains("yyyy") || aText.contains("MM") {
            format = aText
        } else {
            date = parseTimeValue(a) ?? Date()
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        if utc { formatter.timeZone = TimeZone(secondsFromGMT: 0) }
        return formatter.string(from: date)
    }

    private func parseTimeValue(_ value: JSValue) -> Date? {
        if value.isNumber {
            let d = value.toDouble()
            if d > 1.0e12 { return Date(timeIntervalSince1970: d / 1000) }
            if d > 1.0e9 { return Date(timeIntervalSince1970: d) }
            return Date(timeIntervalSince1970: d)
        }
        if let text = jsString(value), let d = Double(text) {
            if d > 1.0e12 { return Date(timeIntervalSince1970: d / 1000) }
            return Date(timeIntervalSince1970: d)
        }
        return nil
    }
}

// MARK: - Cookie 存取（系统 Cookie 存储）

enum CookieJar {
    static func getCookie(url: String) -> String {
        guard let url = URL(string: url),
              let cookies = HTTPCookieStorage.shared.cookies(for: url) else { return "" }
        return cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    static func setCookie(url: String, cookie: String) {
        guard let url = URL(string: url), let host = url.host else { return }
        for pair in cookie.split(separator: ";") {
            let parts = pair.split(separator: "=", maxSplits: 1).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            guard parts.count == 2, !parts[0].isEmpty else { continue }
            let name = parts[0].lowercased()
            if ["path", "domain", "expires", "max-age", "secure", "httponly", "samesite"].contains(name) {
                continue
            }
            let properties: [HTTPCookiePropertyKey: Any] = [
                .name: parts[0],
                .value: parts[1],
                .domain: host,
                .path: "/",
            ]
            if let httpCookie = HTTPCookie(properties: properties) {
                HTTPCookieStorage.shared.setCookie(httpCookie)
            }
        }
    }

    static func removeCookie(url: String) {
        guard let url = URL(string: url),
              let cookies = HTTPCookieStorage.shared.cookies(for: url) else { return }
        for cookie in cookies {
            HTTPCookieStorage.shared.deleteCookie(cookie)
        }
    }
}

// MARK: - 摘要 / HMAC

enum CryptoUtil {
    static func hex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    static func md5Hex(_ text: String) -> String {
        hex(Data(Insecure.MD5.hash(data: Data(text.utf8))))
    }

    static func digest(data: String, algorithm: String) -> Data {
        let bytes = Data(data.utf8)
        switch algorithm.uppercased().replacingOccurrences(of: "-", with: "") {
        case "SHA1":
            return Data(Insecure.SHA1.hash(data: bytes))
        case "SHA256":
            return Data(SHA256.hash(data: bytes))
        case "SHA512":
            return Data(SHA512.hash(data: bytes))
        default:
            return Data(Insecure.MD5.hash(data: bytes))
        }
    }

    static func hmac(data: String, algorithm: String, key: String) -> Data {
        let name = algorithm.uppercased().replacingOccurrences(of: "-", with: "")
        let blockSize = name.contains("SHA512") ? 128 : 64
        var keyBytes = [UInt8](key.utf8)
        if keyBytes.count > blockSize {
            keyBytes = [UInt8](digest(data: key, algorithm: name.replacingOccurrences(of: "HMAC", with: "")))
        }
        if keyBytes.count < blockSize {
            keyBytes += [UInt8](repeating: 0, count: blockSize - keyBytes.count)
        }
        let innerPad = keyBytes.map { $0 ^ 0x36 }
        let outerPad = keyBytes.map { $0 ^ 0x5c }
        let algo = name.replacingOccurrences(of: "HMAC", with: "")
        let inner = digestBytes(Data(innerPad) + Data(data.utf8), algorithm: algo)
        return digestBytes(Data(outerPad) + inner, algorithm: algo)
    }

    private static func digestBytes(_ bytes: Data, algorithm: String) -> Data {
        switch algorithm {
        case "SHA1":
            return Data(Insecure.SHA1.hash(data: bytes))
        case "SHA256":
            return Data(SHA256.hash(data: bytes))
        case "SHA512":
            return Data(SHA512.hash(data: bytes))
        default:
            return Data(Insecure.MD5.hash(data: bytes))
        }
    }
}
