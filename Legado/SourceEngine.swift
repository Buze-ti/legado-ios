import Foundation

// MARK: - 网络层

struct NetResponse {
    var body: String
    var finalUrl: String
    var status: Int
    var headers: [String: String]
}

enum Net {
    static let defaultUserAgent =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"

    struct RequestSpec {
        var url: String
        var method: String = "GET"
        var body: String? = nil
        var headers: [String: String] = [:]
        var charset: String? = nil
        var bodyJs: String? = nil
    }

    // MARK: URL 处理

    /// 把相对地址解析为绝对地址，并对非 ASCII 字符做百分号编码
    static func resolveURL(_ ref: String, base: String) -> String {
        var text = ref.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return "" }
        if text.hasPrefix("data:") || text.hasPrefix("javascript:") || text.hasPrefix("mailto:") {
            return text
        }
        if text.hasPrefix("//") {
            let scheme = base.hasPrefix("https") ? "https:" : "http:"
            text = scheme + text
        }
        let encoded = encodeURLString(text)
        if encoded.hasPrefix("http://") || encoded.hasPrefix("https://") {
            return encoded
        }
        let baseEncoded = encodeURLString(base.trimmingCharacters(in: .whitespacesAndNewlines))
        if let baseURL = URL(string: baseEncoded),
           let resolved = URL(string: encoded, relativeTo: baseURL) {
            return resolved.absoluteString
        }
        return encoded
    }

    static func encodeURLString(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~:/?#[]@!$&'()*+,;=%")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    /// 关键词编码（按书源 charset，如 GBK 站点用 GBK 字节百分号编码）
    static func encodeKeyword(_ key: String, charset: String?) -> String {
        let encoding: String.Encoding = charset.flatMap { Self.encoding(forCharset: -e) } ?? .utf8
        guard let data = key.data(using: encoding) else {
            return key.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? key
        }
        var out = ""
        for byte in data {
            let scalar = Unicode.Scalar(byte)
            if CharacterSet.alphanumerics.contains(scalar)
                || byte == 0x2D || byte == 0x2E || byte == 0x5F || byte == 0x7E {
                out.append(Character(scalar))
            } else {
                out += String(format: "%%%02X", byte)
            }
        }
        return out
    }

    // MARK: charset 解码

    static func encoding(forCharset name: String) -> String.Encoding? {
        let normalized = name.trimmingCharacters(in: .whitespaces).lowercased()
            .replacingOccurrences(of: "_", with: "-")
        switch normalized {
        case "utf-8", "utf8", "unicode":
            return .utf8
        case "gbk", "gb2312", "gb-2312", "gb18030", "gb-18030", "euc-cn", "x-gbk", "windows-936":
            return ianaEncoding("GB18030")
        case "big5", "big-5", "cn-big5", "x-x-big5":
            return ianaEncoding("Big5")
        case "iso-8859-1", "latin1":
            return .isoLatin1
        case "ascii", "us-ascii":
            return .ascii
        default:
            return ianaEncoding(name)
        }
    }

    private static func ianaEncoding(_ name: String) -> String.Encoding? {
        let cfEncoding = CFStringConvertIANACharSetNameToEncoding(name as CFString)
        if cfEncoding == CFStringEncoding(UInt32.max) { return nil }
        let nsEncoding = CFStringConvertEncodingToNSStringEncoding(cfEncoding)
        if nsEncoding == UInt(UInt32.max) { return nil }
        return String.Encoding(rawValue: nsEncoding)
    }

    static func decodeBody(data: Data, charset: String?, contentType: String?) -> String {
        if let charset = charset, let encoding = encoding(forCharset: charset),
           let text = String(data: data, encoding: encoding) {
            return text
        }
        if let contentType = contentType,
           let range = contentType.range(of: "charset=", options: .caseInsensitive) {
            let name = String(contentType[range.upperBound...])
                .split(separator: ";").first.map(String.init) ?? ""
            if let encoding = encoding(forCharset: name),
               let text = String(data: data, encoding: encoding) {
                return text
            }
        }
        // 嗅探 <meta charset=...>
        let head = String(decoding: data.prefix(4096), as: UTF8.self).lowercased()
        if let range = head.range(of: "charset") {
            let tail = head[range.upperBound...].prefix(40)
            let name = tail.drop(while: { $0 == "=" || $0 == "\"" || $0 == "'" || $0 == " " })
                .prefix(while: { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
            if !name.isEmpty, let encoding = encoding(forCharset: String(name)),
               let text = String(data: data, encoding: encoding) {
                return text
            }
        }
        if let text = String(data: data, encoding: .utf8) { return text }
        if let encoding = encoding(forCharset: "GB18030"),
           let text = String(data: data, encoding: encoding) {
            return text
        }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: header 字段

    static func parseHeaderField(_ header: String?, env: JSEnv) -> [String: String] {
        guard var text = header?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { return [:] }
        if text.hasPrefix("@js:") {
            let ctx = RuleContext(node: nil, json: nil, string: "",
                                  baseUrl: env.source.bookSourceUrl, env: env)
            text = env.evalJS(String(text.dropFirst(4)), ctx: ctx, result: "").first ?? ""
        } else if text.hasPrefix("<js>"), text.hasSuffix("</js>") {
            let ctx = RuleContext(node: nil, json: nil, string: "",
                                  baseUrl: env.source.bookSourceUrl, env: env)
            text = env.evalJS(String(text.dropFirst(4).dropLast(5)), ctx: ctx, result: "").first ?? ""
        }
        if let data = text.data(using: .utf8),
           let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            return obj.mapValues { JSONPathEngine.stringify($0) }
        }
        // "Key: Value" 多行形式
        var headers: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            if parts.count == 2, !parts[0].isEmpty {
                headers[parts[0]] = parts[1]
            }
        }
        return headers
    }

    // MARK: Legado URL 规范解析
    // 形如 url,{"method":"POST","body":"...","headers":{...},"charset":"gbk","bodyJs":"..."}
    // 支持 {{key}}/{{page}}/{{js}}、searchKey/searchPage、<1,2,3> 页码表达式

    static func parseSpec(raw: String, env: JSEnv, baseUrl: String) -> RequestSpec {
        var urlPart = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var options: [String: Any] = [:]
        // 找 ",{" 且其后能完整解析为 JSON 对象的切分点
        var searchStart = urlPart.startIndex
        while let range = urlPart.range(of: ",{", range: searchStart..<urlPart.endIndex) {
            let jsonText = String(urlPart[urlPart.index(after: range.lowerBound)...])
            if let data = jsonText.data(using: .utf8),
               let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                options = obj
                urlPart = String(urlPart[..<range.lowerBound])
                break
            }
            searchStart = range.upperBound
        }

        var spec = RequestSpec(url: "")
        spec.method = ((options["method"] as? String) ?? "GET").uppercased()
        spec.charset = options["charset"] as? String
        spec.bodyJs = options["bodyJs"] as? String

        let ctx = RuleContext(node: nil, json: nil, string: "", baseUrl: baseUrl, env: env)
        var url = substituteURLTemplates(urlPart, env: env, ctx: ctx, charset: spec.charset)
        url = applyPageExpression(url, page: env.page)
        if !env.key.isEmpty, url.contains("searchKey") {
            url = url.replacingOccurrences(of: "searchKey",
                                           with: encodeKeyword(env.key, charset: spec.charset))
        }
        if url.contains("searchPage") {
            url = url.replacingOccurrences(of: "searchPage", with: String(env.page))
        }
        // 选项 js：用 JS 变换 URL（result 为当前 URL）
        if let js = options["js"] as? String, !js.isEmpty {
            let transformed = env.evalJS(js, ctx: ctx, result: url).first ?? ""
            if !transformed.isEmpty { url = transformed }
        }
        spec.url = resolveURL(url, base: baseUrl)

        if let bodyValue = options["body"] {
            if let bodyText = bodyValue as? String {
                spec.body = substituteURLTemplates(bodyText, env: env, ctx: ctx, charset: spec.charset)
                    .replacingOccurrences(of: "searchKey",
                                          with: encodeKeyword(env.key, charset: spec.charset))
                    .replacingOccurrences(of: "searchPage", with: String(env.page))
            } else if let bodyDict = bodyValue as? [String: Any] {
                spec.body = bodyDict.keys.sorted().map { key in
                    "\(key)=\(encodeKeyword(JSONPathEngine.stringify(bodyDict[key]), charset: spec.charset))"
                }.joined(separator: "&")
            }
            if spec.method == "GET", spec.body != nil {
                spec.method = "POST"
            }
        }

        var headers = env.sourceHeaders()
        for (k, v) in env.loginHeaders() { headers[k] = v }
        if let headerValue = options["headers"] {
            var optionHeaders: [String: String] = [:]
            if let dict = headerValue as? [String: Any] {
                optionHeaders = dict.mapValues { JSONPathEngine.stringify($0) }
            } else if let text = headerValue as? String,
                      let data = text.data(using: .utf8),
                      let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                optionHeaders = dict.mapValues { JSONPathEngine.stringify($0) }
            }
            for (k, v) in optionHeaders {
                headers[k] = substituteURLTemplates(v, env: env, ctx: ctx, charset: spec.charset)
            }
        }
        if !headers.keys.contains(where: { $0.lowercased() == "user-agent" }) {
            headers["User-Agent"] = defaultUserAgent
        }
        if !headers.keys.contains(where: { $0.lowercased() == "accept-language" }) {
            headers["Accept-Language"] = "zh-CN,zh;q=0.9"
        }
        spec.headers = headers
        return spec
    }

    /// URL 模板替换：{{key}} 做编码，其余 {{...}} 走规则模板逻辑
    static func substituteURLTemplates(_ text: String, env: JSEnv, ctx: RuleContext,
                                       charset: String?) -> String {
        var result = ""
        var rest = Substring(text)
        while let open = rest.range(of: "{{") {
            result += rest[..<open.lowerBound]
            let afterOpen = rest[open.upperBound...]
            guard let close = RuleEvaluator.matchingTemplateClose(afterOpen) else {
                result += rest[open.lowerBound...]
                rest = ""
                break
            }
            let expr = String(afterOpen[..<close.lowerBound])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if expr == "key" || expr == "searchKey" {
                result += encodeKeyword(env.key, charset: charset)
            } else {
                result += RuleEvaluator.templateValue(expr, ctx)
            }
            rest = afterOpen[close.upperBound...]
        }
        result += rest
        return result
    }

    /// <1,2,3> 页码表达式：第 page 页取第 page 个值，超出取最后一个
    static func applyPageExpression(_ url: String, page: Int) -> String {
        guard let regex = try? NSRegularExpression(pattern: "<([^<>]*,[^<>]*)>") else { return url }
        var result = url
        while let match = regex.firstMatch(in: result, range: NSRange(result.startIndex..., in: result)),
              let fullRange = Range(match.range, in: result),
              let innerRange = Range(match.range(at: 1), in: result) {
            let parts = result[innerRange].split(separator: ",", omittingEmptySubsequences: false)
                .map(String.init)
            let index = min(max(page - 1, 0), parts.count - 1)
            result.replaceSubrange(fullRange, with: parts[index])
        }
        return result
    }

    // MARK: 请求执行

    static func buildRequest(spec: RequestSpec) -> URLRequest? {
        guard let url = URL(string: spec.url) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = spec.method
        request.timeoutInterval = 30
        for (k, v) in spec.headers {
            request.setValue(v, forHTTPHeaderField: k)
        }
        if let body = spec.body, spec.method != "GET", spec.method != "HEAD" {
            let encoding: String.Encoding = spec.charset.flatMap { Self.encoding(forCharset: -e) } ?? .utf8
            request.httpBody = body.data(using: encoding) ?? Data(body.utf8)
            if request.value(forHTTPHeaderField: "Content-Type") == nil {
                if body.trimmingCharacters(in: .whitespaces).hasPrefix("{") {
                    request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
                } else {
                    request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
                }
            }
        }
        return request
    }

    static func fetch(spec: RequestSpec, env: JSEnv) async throws -> NetResponse {
        guard let request = buildRequest(spec: spec) else {
            throw EngineError.message("URL 无效：\(spec.url.prefix(120))")
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch let error as URLError {
            throw EngineError.message("网络请求失败：\(error.localizedDescription)")
        } catch {
            throw EngineError.message("网络请求失败：\(error.localizedDescription)")
        }
        var status = 200
        var headers: [String: String] = [:]
        var contentType: String? = nil
        if let http = response as? HTTPURLResponse {
            status = http.statusCode
            for (k, v) in http.allHeaderFields {
                headers[String(describing: k)] = String(describing: v)
            }
            contentType = http.value(forHTTPHeaderField: "Content-Type")
        }
        let finalUrl = response.url?.absoluteString ?? spec.url
        if status >= 400 {
            throw EngineError.message("请求失败（HTTP \(status)）：\(URL(string: spec.url)?.host ?? spec.url)")
        }
        var body = decodeBody(data: data, charset: spec.charset, contentType: contentType)
        if let bodyJs = spec.bodyJs, !bodyJs.isEmpty {
            let ctx = RuleContext(node: nil, json: nil, string: body,
                                  baseUrl: finalUrl, env: env)
            let transformed = env.evalJS(bodyJs, ctx: ctx, result: body).first ?? ""
            if !transformed.isEmpty { body = transformed }
        }
        return NetResponse(body: body, finalUrl: finalUrl, status: status, headers: headers)
    }

    /// 同步请求（供 JS java.ajax/get/post 使用）
    static func syncFetch(url: String, method: String, body: String?,
                          headers: [String: String], charset: String?) -> NetResponse? {
        var spec = RequestSpec(url: resolveURL(url, base: url))
        spec.method = method.uppercased()
        spec.body = body
        spec.headers = headers
        spec.charset = charset
        if !spec.headers.keys.contains(where: { $0.lowercased() == "user-agent" }) {
            spec.headers["User-Agent"] = defaultUserAgent
        }
        guard let request = buildRequest(spec: spec) else { return nil }
        let semaphore = DispatchSemaphore(value: 0)
        var result: NetResponse? = nil
        let task = URLSession.shared.dataTask(with: request) { data, response, _ in
            defer { semaphore.signal() }
            guard let data = data else { return }
            var status = 200
            var responseHeaders: [String: String] = [:]
            var contentType: String? = nil
            if let http = response as? HTTPURLResponse {
                status = http.statusCode
                for (k, v) in http.allHeaderFields {
                    responseHeaders[String(describing: k)] = String(describing: v)
                }
                contentType = http.value(forHTTPHeaderField: "Content-Type")
            }
            result = NetResponse(
                body: decodeBody(data: data, charset: charset, contentType: contentType),
                finalUrl: response?.url?.absoluteString ?? spec.url,
                status: status,
                headers: responseHeaders
            )
        }
        task.resume()
        _ = semaphore.wait(timeout: .now() + 35)
        return result
    }

    /// 简单抓取文本（书源导入用）
    static func fetchText(urlString: String) async throws -> String {
        let url = resolveURL(urlString, base: urlString)
        guard let requestURL = URL(string: url) else {
            throw EngineError.message("URL 无效：\(urlString.prefix(120))")
        }
        var request = URLRequest(url: requestURL)
        request.timeoutInterval = 30
        request.setValue(defaultUserAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw EngineError.message("请求失败（HTTP \(http.statusCode)）：\(requestURL.host ?? url)")
        }
        let contentType = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")
        return decodeBody(data: data, charset: nil, contentType: contentType)
    }
}

// MARK: - 书源引擎

final class SourceEngine {
    static let shared = SourceEngine()
    private init() {}

    // MARK: 搜索 / 发现

    func search(source: BookSourceModel, keyword: String, page: Int) async throws -> [Book] {
        guard let searchUrl = source.searchUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
              !searchUrl.isEmpty else {
            throw EngineError.message("这个书源没有搜索地址")
        }
        let env = JSEnv(source: source)
        env.key = keyword
        env.page = max(page, 1)
        env.baseUrl = source.bookSourceUrl
        let spec = Net.parseSpec(raw: searchUrl, env: env, baseUrl: source.bookSourceUrl)
        let resp = try await Net.fetch(spec: spec, env: env)
        let ctx = makeContext(resp: resp, env: env)
        let rule = source.ruleSearch ?? SearchRule()
        var books = parseBookList(rule: rule, ctx: ctx, source: source, baseUrl: resp.finalUrl)
        if books.isEmpty, matchesBookUrlPattern(source: source, url: resp.finalUrl) {
            // 搜索直接跳到详情页
            let placeholder = Book(bookUrl: resp.finalUrl, sourceUrl: source.bookSourceUrl,
                                   sourceName: source.bookSourceName)
            if let detail = try? await bookInfo(source: source, book: placeholder),
               !detail.name.isEmpty {
                books = [detail]
            }
        }
        return books
    }

    func explore(source: BookSourceModel, url: String, page: Int) async throws -> [Book] {
        let env = JSEnv(source: source)
        env.page = max(page, 1)
        env.baseUrl = source.bookSourceUrl
        let spec = Net.parseSpec(raw: url, env: env, baseUrl: source.bookSourceUrl)
        let resp = try await Net.fetch(spec: spec, env: env)
        let ctx = makeContext(resp: resp, env: env)
        let rule = source.ruleExplore?.asSearchRule ?? source.ruleSearch ?? SearchRule()
        return parseBookList(rule: rule, ctx: ctx, source: source, baseUrl: resp.finalUrl)
    }

    /// 解析发现分类：标题::url 多行 / JSON 数组 / @js: 生成
    func exploreCategories(source: BookSourceModel) -> [(title: String, url: String)] {
        guard var raw = source.exploreUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return [] }
        if raw.hasPrefix("@js:") || (raw.hasPrefix("<js>") && raw.hasSuffix("</js>")) {
            let env = JSEnv(source: source)
            env.page = 1
            env.baseUrl = source.bookSourceUrl
            let code: String
            if raw.hasPrefix("@js:") {
                code = String(raw.dropFirst(4))
            } else {
                code = String(raw.dropFirst(4).dropLast(5))
            }
            let ctx = RuleContext(node: nil, json: nil, string: "",
                                  baseUrl: source.bookSourceUrl, env: env)
            raw = env.evalJS(code, ctx: ctx, result: "").first ?? ""
            if raw.isEmpty { return [] }
        }
        // JSON 数组格式 [{"title":"...","url":"..."}]
        if raw.hasPrefix("["),
           let data = raw.data(using: .utf8),
           let array = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] {
            return array.compactMap { item in
                let title = (item["title"] as? String) ?? ""
                let url = (item["url"] as? String) ?? ""
                if url.trimmingCharacters(in: .whitespaces).isEmpty { return nil }
                return (title: title.isEmpty ? "发现" : title, url: url)
            }
        }
        // 标题::url 多行（也支持 && 分隔）
        var categories: [(title: String, url: String)] = []
        for line in raw.split(separator: "\n") {
            let segments = String(line).components(separatedBy: "&&")
            for segment in segments {
                let text = segment.trimmingCharacters(in: .whitespaces)
                if text.isEmpty { continue }
                if let range = text.range(of: "::") {
                    let title = String(text[..<range.lowerBound])
                        .trimmingCharacters(in: .whitespaces)
                    let url = String(text[range.upperBound...])
                        .trimmingCharacters(in: .whitespaces)
                    if !url.isEmpty {
                        categories.append((title: title.isEmpty ? "发现" : title, url: url))
                    }
                } else {
                    categories.append((title: "发现", url: text))
                }
            }
        }
        return categories
    }

    // MARK: 详情

    func bookInfo(source: BookSourceModel, book: Book) async throws -> Book {
        var result = book
        guard let rule = source.ruleBookInfo else {
            if result.tocUrl == nil { result.tocUrl = result.bookUrl }
            return result
        }
        let env = JSEnv(source: source)
        env.setBook(book)
        env.baseUrl = book.bookUrl
        let spec = Net.parseSpec(raw: book.bookUrl, env: env, baseUrl: source.bookSourceUrl)
        let resp = try await Net.fetch(spec: spec, env: env)
        var ctx = makeContext(resp: resp, env: env)
        if let initRule = rule.`init`?.trimmingCharacters(in: .whitespacesAndNewlines),
           !initRule.isEmpty {
            // init 规则预处理响应（JS 或选择器提取）
            let transformed = RuleEvaluator.string(initRule, ctx)
            if !transformed.isEmpty {
                ctx = makeContext(body: transformed, finalUrl: resp.finalUrl, env: env)
            }
        }
        let name = Self.cleanLine(RuleEvaluator.string(rule.name, ctx))
        if !name.isEmpty { result.name = name }
        let author = Self.cleanAuthor(RuleEvaluator.string(rule.author, ctx))
        if !author.isEmpty { result.author = author }
        let cover = RuleEvaluator.string(rule.coverUrl, ctx)
        if !cover.isEmpty { result.coverUrl = Net.resolveURL(cover, base: resp.finalUrl) }
        let intro = Self.cleanIntro(RuleEvaluator.string(rule.intro, ctx))
        if !intro.isEmpty { result.intro = intro }
        let kind = Self.cleanKind(RuleEvaluator.string(rule.kind, ctx))
        if !kind.isEmpty { result.kind = kind }
        let lastChapter = Self.cleanLine(RuleEvaluator.string(rule.lastChapter, ctx))
        if !lastChapter.isEmpty { result.lastChapter = lastChapter }
        let wordCount = Self.cleanLine(RuleEvaluator.string(rule.wordCount, ctx))
        if !wordCount.isEmpty { result.wordCount = wordCount }
        let tocUrl = RuleEvaluator.string(rule.tocUrl, ctx)
        if !tocUrl.isEmpty {
            result.tocUrl = Self.resolveWithOptions(tocUrl, base: resp.finalUrl)
        } else if result.tocUrl == nil {
            result.tocUrl = resp.finalUrl
        }
        return result
    }

    // MARK: 目录

    func toc(source: BookSourceModel, book: Book) async throws -> [Chapter] {
        guard let rule = source.ruleToc,
              var chapterListRule = rule.chapterList?.trimmingCharacters(in: .whitespacesAndNewlines),
              !chapterListRule.isEmpty else {
            throw EngineError.message("这个书源没有目录规则")
        }
        var reversed = false
        if chapterListRule.hasPrefix("-") {
            reversed = true
            chapterListRule = String(chapterListRule.dropFirst())
                .trimmingCharacters(in: .whitespaces)
        }
        let env = JSEnv(source: source)
        env.setBook(book)
        env.baseUrl = book.tocUrl ?? book.bookUrl
        if let preUpdateJs = rule.preUpdateJs?.trimmingCharacters(in: .whitespacesAndNewlines),
           !preUpdateJs.isEmpty {
            let ctx = RuleContext(node: nil, json: nil, string: "",
                                  baseUrl: env.baseUrl, env: env)
            _ = env.evalJS(preUpdateJs, ctx: ctx, result: "")
        }
        var chapters: [Chapter] = []
        var seen = Set<String>()
        var visitedUrls = Set<String>()
        var nextUrl: String? = book.tocUrl ?? book.bookUrl
        var pageCount = 0
        while let url = nextUrl, pageCount < 50 {
            pageCount += 1
            let spec = Net.parseSpec(raw: url, env: env, baseUrl: source.bookSourceUrl)
            if visitedUrls.contains(spec.url) { break }
            visitedUrls.insert(spec.url)
            let resp = try await Net.fetch(spec: spec, env: env)
            let ctx = makeContext(resp: resp, env: env)
            let items = RuleEvaluator.list(chapterListRule, ctx)
            var added = 0
            for item in items {
                var title = Self.cleanLine(RuleEvaluator.string(rule.chapterName, item))
                if let formatJs = rule.formatJs?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !formatJs.isEmpty {
                    let formatted = env.evalJS(formatJs, ctx: item, result: title).first ?? ""
                    if !formatted.isEmpty { title = Self.cleanLine(formatted) }
                }
                let rawUrl = RuleEvaluator.string(rule.chapterUrl, item)
                let chapterUrl = rawUrl.isEmpty ? "" : Self.resolveWithOptions(rawUrl, base: resp.finalUrl)
                if title.isEmpty, chapterUrl.isEmpty { continue }
                let dedupeKey = chapterUrl + "|" + title
                if seen.contains(dedupeKey) { continue }
                seen.insert(dedupeKey)
                let isVolume = RuleEvaluator.bool(rule.isVolume, item) || chapterUrl.isEmpty
                let isVip = RuleEvaluator.bool(rule.isVip, item) || RuleEvaluator.bool(rule.isPay, item)
                chapters.append(Chapter(title: title, url: chapterUrl, index: 0,
                                        isVolume: isVolume, isVip: isVip))
                added += 1
            }
            if added == 0 { break }
            let next = RuleEvaluator.string(rule.nextTocUrl, ctx)
            if next.isEmpty {
                nextUrl = nil
            } else {
                let resolved = Self.resolveWithOptions(next, base: resp.finalUrl)
                nextUrl = visitedUrls.contains(resolved) ? nil : resolved
            }
        }
        if reversed { chapters.reverse() }
        for i in chapters.indices { chapters[i].index = i }
        if chapters.isEmpty {
            throw EngineError.message("目录为空，可能书源规则已失效或需要登录")
        }
        return chapters
    }

    // MARK: 正文

    func content(source: BookSourceModel, book: Book, chapter: Chapter) async throws -> String {
        guard let rule = source.ruleContent,
              let contentRule = rule.content?.trimmingCharacters(in: .whitespacesAndNewlines),
              !contentRule.isEmpty else {
            throw EngineError.message("这个书源没有正文规则")
        }
        let env = JSEnv(source: source)
        env.setBook(book)
        env.setChapter(chapter)
        env.baseUrl = chapter.url
        var pages: [String] = []
        var visitedUrls = Set<String>()
        var nextUrl: String? = chapter.url
        var pageCount = 0
        while let url = nextUrl, pageCount < 10 {
            pageCount += 1
            let spec = Net.parseSpec(raw: url, env: env, baseUrl: source.bookSourceUrl)
            if visitedUrls.contains(spec.url) { break }
            visitedUrls.insert(spec.url)
            let resp = try await Net.fetch(spec: spec, env: env)
            let ctx = makeContext(resp: resp, env: env)
            var raw = RuleEvaluator.strings(contentRule, ctx)
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .joined(separator: "\n")
            if let replaceRegex = rule.replaceRegex?.trimmingCharacters(in: .whitespacesAndNewlines),
               !replaceRegex.isEmpty {
                raw = Self.applyReplaceRegex(raw, replaceRegex: replaceRegex)
            }
            let text = Self.htmlToText(raw, baseUrl: resp.finalUrl)
            if !text.isEmpty, pages.last != text {
                pages.append(text)
            }
            let next = RuleEvaluator.string(rule.nextContentUrl, ctx)
            // 有些书源把 nextContentUrl 写成“下一章”链接，跟随会把后续章节全合并进来
            let nextRuleText = rule.nextContentUrl ?? ""
            let looksLikeNextChapter = (nextRuleText.contains("下一章") || nextRuleText.contains("下一节"))
                && !nextRuleText.contains("下一页")
            if next.isEmpty || looksLikeNextChapter {
                nextUrl = nil
            } else {
                let resolved = Self.resolveWithOptions(next, base: resp.finalUrl)
                // 指向章节自身或已访问过则停止（防 nextContentUrl 写成“下一章”时无限合并）
                nextUrl = (visitedUrls.contains(resolved) || resolved == chapter.url) ? nil : resolved
            }
        }
        let fullText = pages.joined(separator: "\n")
        if fullText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw EngineError.message("正文为空，可能需要登录或书源规则已失效")
        }
        return fullText
    }

    // MARK: 测试

    func testSearch(source: BookSourceModel) async -> String {
        let keyword = source.ruleSearch?.checkKeyWord?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let books = try await search(source: source,
                                         keyword: (keyword?.isEmpty == false) ? keyword! : "斗罗大陆",
                                         page: 1)
            if books.isEmpty {
                return "搜索无结果（0 本）"
            }
            return "成功：找到 \(books.count) 本书"
        } catch {
            return "失败：\(error.localizedDescription)"
        }
    }

    // MARK: 内部工具

    private func makeContext(resp: NetResponse, env: JSEnv) -> RuleContext {
        makeContext(body: resp.body, finalUrl: resp.finalUrl, env: env)
    }

    private func makeContext(body: String, finalUrl: String, env: JSEnv) -> RuleContext {
        env.baseUrl = finalUrl
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("["),
           let data = trimmed.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) {
            return RuleContext(node: nil, json: obj, string: body, baseUrl: finalUrl, env: env)
        }
        return RuleContext(node: HTMLParser.parse(body), json: nil, string: body,
                           baseUrl: finalUrl, env: env)
    }

    private func matchesBookUrlPattern(source: BookSourceModel, url: String) -> Bool {
        guard let pattern = source.bookUrlPattern?.trimmingCharacters(in: .whitespacesAndNewlines),
              !pattern.isEmpty,
              let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        return regex.firstMatch(in: url, range: NSRange(url.startIndex..., in: url)) != nil
    }

    private func parseBookList(rule: SearchRule, ctx: RuleContext,
                               source: BookSourceModel, baseUrl: String) -> [Book] {
        guard let bookListRule = rule.bookList?.trimmingCharacters(in: .whitespacesAndNewlines),
              !bookListRule.isEmpty else { return [] }
        let items = RuleEvaluator.list(bookListRule, ctx)
        var books: [Book] = []
        var seen = Set<String>()
        for item in items {
            let name = Self.cleanLine(RuleEvaluator.string(rule.name, item))
            let rawBookUrl = RuleEvaluator.string(rule.bookUrl, item)
            let bookUrl = rawBookUrl.isEmpty ? "" : Self.resolveWithOptions(rawBookUrl, base: baseUrl)
            if name.isEmpty, bookUrl.isEmpty { continue }
            let dedupeKey = bookUrl + "|" + name
            if seen.contains(dedupeKey) { continue }
            seen.insert(dedupeKey)
            let cover = RuleEvaluator.string(rule.coverUrl, item)
            books.append(Book(
                name: name,
                author: Self.cleanAuthor(RuleEvaluator.string(rule.author, item)),
                coverUrl: cover.isEmpty ? "" : Net.resolveURL(cover, base: baseUrl),
                intro: Self.cleanIntro(RuleEvaluator.string(rule.intro, item)),
                kind: Self.cleanKind(RuleEvaluator.string(rule.kind, item)),
                lastChapter: Self.cleanLine(RuleEvaluator.string(rule.lastChapter, item)),
                wordCount: Self.cleanLine(RuleEvaluator.string(rule.wordCount, item)),
                bookUrl: bookUrl,
                tocUrl: nil,
                sourceUrl: source.bookSourceUrl,
                sourceName: source.bookSourceName,
                originOrder: source.customOrder ?? 0
            ))
        }
        return books
    }

    /// 解析可能带 ,{选项} 后缀的 URL（只解析前半段，保留选项）
    static func resolveWithOptions(_ ref: String, base: String) -> String {
        let text = ref.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = text.range(of: ",{") {
            let head = String(text[..<range.lowerBound])
            let tail = String(text[range.lowerBound...])
            return Net.resolveURL(head, base: base) + tail
        }
        return Net.resolveURL(text, base: base)
    }

    static func applyReplaceRegex(_ text: String, replaceRegex: String) -> String {
        let parts = replaceRegex.components(separatedBy: "##")
        var replacements: [(regex: String, replacement: String)] = []
        var i = 0
        while i < parts.count {
            let regex = parts[i]
            let replacement = i + 1 < parts.count ? parts[i + 1] : ""
            if !regex.isEmpty {
                replacements.append((regex, replacement))
            }
            i += 2
        }
        return RuleEvaluator.applyReplacements(text, replacements)
    }

    // MARK: 文本清洗

    static func cleanLine(_ text: String) -> String {
        var value = text
        if value.contains("<") {
            value = stripTags(value)
        }
        value = HTMLEntities.decode(value)
        let parts = value.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" || $0 == "\u{00A0}" })
        return parts.joined(separator: " ")
    }

    static func cleanAuthor(_ text: String) -> String {
        var value = cleanLine(text)
        for prefix in ["作者：", "作者:", "作者 ", "著：", "著:"] {
            if value.hasPrefix(prefix) {
                value = String(value.dropFirst(prefix.count))
                    .trimmingCharacters(in: .whitespaces)
            }
        }
        return value
    }

    static func cleanIntro(_ text: String) -> String {
        var value = text.contains("<") ? htmlToText(text, baseUrl: "") : text
        value = HTMLEntities.decode(value)
        value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["简介：", "简介:", "内容简介：", "内容简介:"] {
            if value.hasPrefix(prefix) {
                value = String(value.dropFirst(prefix.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return value
    }

    static func cleanKind(_ text: String) -> String {
        let separators: Set<Character> = ["\n", ",", "，", "、", "/", "|", "·", " "]
        var seen = Set<String>()
        var parts: [String] = []
        for part in text.split(whereSeparator: { separators.contains($0) }) {
            let value = cleanLine(String(part))
            if !value.isEmpty, !seen.contains(value) {
                seen.insert(value)
                parts.append(value)
            }
        }
        return parts.joined(separator: ",")
    }

    static func stripTags(_ html: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "<[^>]+>") else { return html }
        return regex.stringByReplacingMatches(
            in: html, range: NSRange(html.startIndex..., in: html), withTemplate: " ")
    }

    /// HTML 转纯文本段落；图片保留为 <img src="..."> 占位行
    static func htmlToText(_ html: String, baseUrl: String) -> String {
        var text = html
        if !text.contains("<") {
            return normalizeParagraphs(text)
        }
        // 去掉 script/style
        for tag in ["script", "style"] {
            if let regex = try? NSRegularExpression(
                pattern: "<\(tag)\\b[^>]*>[\\s\\S]*?</\(tag)>", options: [.caseInsensitive]) {
                text = regex.stringByReplacingMatches(
                    in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
            }
        }
        // 图片占位
        if let imgRegex = try? NSRegularExpression(pattern: "<img\\b[^>]*>", options: [.caseInsensitive]) {
            var result = ""
            var lastEnd = text.startIndex
            for match in imgRegex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let range = Range(match.range, in: text) else { continue }
                result += text[lastEnd..<range.lowerBound]
                let tagText = String(text[range])
                if let src = extractImageSource(tagText) {
                    let resolved = baseUrl.isEmpty ? src : Net.resolveURL(src, base: baseUrl)
                    result += "\n<img src=\"\(resolved)\">\n"
                }
                lastEnd = range.upperBound
            }
            result += text[lastEnd...]
            text = result
        }
        // 段落类标签转换行
        let blockPatterns = [
            "<br\\s*/?>", "</p\\s*>", "</div\\s*>", "</li\\s*>", "</tr\\s*>",
            "</h[1-6]\\s*>", "</blockquote\\s*>", "<p\\b[^>]*>", "<div\\b[^>]*>",
        ]
        for pattern in blockPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                text = regex.stringByReplacingMatches(
                    in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "\n")
            }
        }
        text = stripTags(text)
        text = HTMLEntities.decode(text)
        return normalizeParagraphs(text)
    }

    private static func extractImageSource(_ tagText: String) -> String? {
        for attr in ["data-src", "data-original", "data-lazy-src", "src"] {
            let pattern = "\(attr)\\s*=\\s*[\"']([^\"']+)[\"']"
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
               let match = regex.firstMatch(in: tagText, range: NSRange(tagText.startIndex..., in: tagText)),
               let range = Range(match.range(at: 1), in: tagText) {
                let value = String(tagText[range]).trimmingCharacters(in: .whitespaces)
                if !value.isEmpty, !value.hasPrefix("data:") {
                    return value
                }
            }
        }
        return nil
    }

    static func normalizeParagraphs(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    static func splitParagraphs(_ text: String) -> [String] {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}
