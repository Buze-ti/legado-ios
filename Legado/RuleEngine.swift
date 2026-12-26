import Foundation

// MARK: - 轻量 DOM（自己实现的 HTML 解析，不引入第三方库）

final class DOMNode {
    var tag: String                 // 小写标签名；"#document" / "#text"
    var attrs: [String: String] = [:]
    var children: [DOMNode] = []
    var text: String = ""           // 仅 #text 节点
    weak var parent: DOMNode?

    init(tag: String) { self.tag = tag }

    var isElement: Bool { !tag.hasPrefix("#") }

    var elementChildren: [DOMNode] { children.filter { $0.isElement } }

    func attr(_ name: String) -> String? {
        attrs[name.lowercased()]
    }

    var classList: [String] {
        (attrs["class"] ?? "").split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }).map(String.init)
    }

    /// 全部后代元素（不含自身），文档序
    func descendants() -> [DOMNode] {
        var out: [DOMNode] = []
        func walk(_ node: DOMNode) {
            for child in node.children where child.isElement {
                out.append(child)
                walk(child)
            }
        }
        walk(self)
        return out
    }

    var rootNode: DOMNode {
        var node = self
        while let p = node.parent { node = p }
        return node
    }

    /// 文本内容（排除 script/style）
    var textContent: String {
        if tag == "#text" { return text }
        if tag == "script" || tag == "style" { return "" }
        return children.map { $0.textContent }.joined()
    }

    /// 直接子文本节点拼接
    var ownText: String {
        children.filter { $0.tag == "#text" }.map { $0.text }.joined()
    }

    /// 直接子文本节点，逐行
    var textNodes: String {
        children.filter { $0.tag == "#text" }
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    var innerHTML: String {
        children.map { $0.outerHTML }.joined()
    }

    var outerHTML: String {
        if tag == "#text" { return HTMLEntities.escape(text) }
        if tag == "#document" { return innerHTML }
        let attrText = attrs.keys.sorted().map { key in
            " \(key)=\"\(HTMLEntities.escape(attrs[key] ?? ""))\""
        }.joined()
        if HTMLParser.voidTags.contains(tag) {
            return "<\(tag)\(attrText)>"
        }
        return "<\(tag)\(attrText)>\(innerHTML)</\(tag)>"
    }
}

enum HTMLEntities {
    static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}",
        "copy": "©", "reg": "®", "trade": "™", "hellip": "…", "mdash": "—", "ndash": "–",
        "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "laquo": "«", "raquo": "»",
        "middot": "·", "bull": "•", "deg": "°", "plusmn": "±", "times": "×", "divide": "÷",
        "cent": "¢", "pound": "£", "yen": "¥", "euro": "€", "sect": "§", "para": "¶",
        "ensp": " ", "emsp": " ", "thinsp": " ", "zwnj": "", "zwj": "",
        "larr": "←", "rarr": "→", "uarr": "↑", "darr": "↓", "harr": "↔",
        "hearts": "♥", "spades": "♠", "clubs": "♣", "diams": "♦", "check": "✓",
    ]

    static func decode(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = ""
        out.reserveCapacity(s.count)
        var i = s.startIndex
        while i < s.endIndex {
            let ch = s[i]
            if ch == "&", let semi = s[i...].firstIndex(of: ";"),
               s.distance(from: i, to: semi) <= 10 {
                let body = String(s[s.index(after: i)..<semi])
                if body.hasPrefix("#x") || body.hasPrefix("#X") {
                    if let n = UInt32(body.dropFirst(2), radix: 16), let scalar = Unicode.Scalar(n) {
                        out.append(Character(scalar))
                        i = s.index(after: semi)
                        continue
                    }
                } else if body.hasPrefix("#") {
                    if let n = UInt32(body.dropFirst()), let scalar = Unicode.Scalar(n) {
                        out.append(Character(scalar))
                        i = s.index(after: semi)
                        continue
                    }
                } else if let replacement = named[body] {
                    out += replacement
                    i = s.index(after: semi)
                    continue
                }
            }
            out.append(ch)
            i = s.index(after: i)
        }
        return out
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

enum HTMLParser {
    static let voidTags: Set<String> = [
        "area", "base", "br", "col", "embed", "hr", "img", "input",
        "link", "meta", "param", "source", "track", "wbr",
    ]
    static let rawTextTags: Set<String> = ["script", "style", "textarea", "title"]
    /// 打开新标签时自动关闭的同类/相关标签
    static let autoClose: [String: Set<String>] = [
        "p": ["p"],
        "li": ["li"],
        "tr": ["tr", "td", "th"],
        "td": ["td", "th"],
        "th": ["td", "th"],
        "option": ["option"],
        "dt": ["dt", "dd"],
        "dd": ["dt", "dd"],
    ]
    static let pClosers: Set<String> = [
        "address", "article", "aside", "blockquote", "div", "dl", "fieldset",
        "footer", "form", "h1", "h2", "h3", "h4", "h5", "h6", "header", "hr",
        "main", "nav", "ol", "pre", "section", "table", "ul",
    ]

    static func parse(_ html: String) -> DOMNode {
        let root = DOMNode(tag: "#document")
        var stack: [DOMNode] = [root]
        let chars = Array(html)
        var i = 0
        let n = chars.count

        func appendText(_ raw: String) {
            guard !raw.isEmpty else { return }
            let node = DOMNode(tag: "#text")
            node.text = HTMLEntities.decode(raw)
            node.parent = stack.last
            stack.last?.children.append(node)
        }
        func appendNode(_ node: DOMNode) {
            node.parent = stack.last
            stack.last?.children.append(node)
        }

        while i < n {
            if chars[i] == "<", i + 1 < n {
                // 注释 / doctype / 处理指令
                if chars[i + 1] == "!" || chars[i + 1] == "?" {
                    if i + 3 < n, chars[i + 2] == "-", chars[i + 3] == "-" {
                        var j = i + 4
                        while j + 2 < n, !(chars[j] == "-" && chars[j + 1] == "-" && chars[j + 2] == ">") { j += 1 }
                        i = min(n, j + 3)
                    } else {
                        var j = i + 2
                        while j < n, chars[j] != ">" { j += 1 }
                        i = min(n, j + 1)
                    }
                    continue
                }
                // 结束标签
                if chars[i + 1] == "/" {
                    var j = i + 2
                    var name = ""
                    while j < n, chars[j] != ">", chars[j] != " ", chars[j] != "\t" {
                        name.append(chars[j])
                        j += 1
                    }
                    while j < n, chars[j] != ">" { j += 1 }
                    i = min(n, j + 1)
                    let tag = name.lowercased()
                    if let idx = stack.lastIndex(where: { $0.tag == tag }), idx > 0 {
                        stack.removeLast(stack.count - idx)
                    }
                    continue
                }
                // 开始标签
                if chars[i + 1].isLetter {
                    var j = i + 1
                    var name = ""
                    while j < n, chars[j].isLetter || chars[j].isNumber || chars[j] == "-" || chars[j] == "_" || chars[j] == ":" {
                        name.append(chars[j])
                        j += 1
                    }
                    let tag = name.lowercased()
                    var attrs: [String: String] = [:]
                    var selfClosing = false
                    while j < n {
                        while j < n, chars[j] == " " || chars[j] == "\t" || chars[j] == "\n" || chars[j] == "\r" { j += 1 }
                        guard j < n else { break }
                        if chars[j] == ">" { j += 1; break }
                        if chars[j] == "/" {
                            if j + 1 < n, chars[j + 1] == ">" {
                                selfClosing = true
                                j += 2
                                break
                            }
                            j += 1
                            continue
                        }
                        var attrName = ""
                        while j < n, chars[j] != "=", chars[j] != ">", chars[j] != " ",
                              chars[j] != "\t", chars[j] != "\n", chars[j] != "/" {
                            attrName.append(chars[j])
                            j += 1
                        }
                        while j < n, chars[j] == " " || chars[j] == "\t" { j += 1 }
                        var attrValue = ""
                        if j < n, chars[j] == "=" {
                            j += 1
                            while j < n, chars[j] == " " || chars[j] == "\t" { j += 1 }
                            if j < n, chars[j] == "\"" || chars[j] == "'" {
                                let quote = chars[j]
                                j += 1
                                while j < n, chars[j] != quote {
                                    attrValue.append(chars[j])
                                    j += 1
                                }
                                if j < n { j += 1 }
                            } else {
                                while j < n, chars[j] != " ", chars[j] != "\t", chars[j] != "\n", chars[j] != ">" {
                                    attrValue.append(chars[j])
                                    j += 1
                                }
                            }
                        }
                        if !attrName.isEmpty {
                            attrs[attrName.lowercased()] = HTMLEntities.decode(attrValue)
                        }
                    }
                    // 自动闭合
                    if let closes = autoClose[tag] {
                        while stack.count > 1, let top = stack.last, closes.contains(top.tag) {
                            stack.removeLast()
                        }
                    }
                    if pClosers.contains(tag) {
                        while stack.count > 1, stack.last?.tag == "p" {
                            stack.removeLast()
                        }
                    }
                    let node = DOMNode(tag: tag)
                    node.attrs = attrs
                    appendNode(node)
                    i = j
                    if voidTags.contains(tag) || selfClosing {
                        continue
                    }
                    if rawTextTags.contains(tag) {
                        // 找对应的结束标签，中间按原文
                        let closeSeq = Array("</" + tag)
                        var k = i
                        var found = -1
                        while k + closeSeq.count <= n {
                            var match = true
                            for t in 0..<closeSeq.count {
                                if chars[k + t].lowercased() != String(closeSeq[t]) { match = false; break }
                            }
                            if match { found = k; break }
                            k += 1
                        }
                        let rawEnd = found >= 0 ? found : n
                        if rawEnd > i {
                            let textNode = DOMNode(tag: "#text")
                            let raw = String(chars[i..<rawEnd])
                            textNode.text = (tag == "textarea" || tag == "title") ? HTMLEntities.decode(raw) : raw
                            textNode.parent = node
                            node.children.append(textNode)
                        }
                        if found >= 0 {
                            var k2 = found + closeSeq.count
                            while k2 < n, chars[k2] != ">" { k2 += 1 }
                            i = min(n, k2 + 1)
                        } else {
                            i = n
                        }
                        continue
                    }
                    stack.append(node)
                    continue
                }
            }
            // 普通文本，直到下一个 '<'
            var j = i
            if chars[j] == "<" { j += 1 }
            while j < n, chars[j] != "<" { j += 1 }
            appendText(String(chars[i..<j]))
            i = j
        }
        return root
    }
}

// MARK: - CSS 选择器（常用子集 + Legado 的 .序号 索引语法）

struct CSSCompound {
    var tag: String? = nil          // nil = 任意
    var id: String? = nil
    var classes: [String] = []
    var attrs: [(name: String, op: String, value: String)] = []
    var pseudos: [(name: String, arg: String?)] = []
    var index: Int? = nil           // Legado p.0 / a.1：取第 N 个匹配
}

enum CSSSelector {
    /// 在 contexts 的后代中按选择器查找；首段无结果且 context 自身匹配时包含自身
    static func select(_ selector: String, from contexts: [DOMNode]) -> [DOMNode] {
        var results: [DOMNode] = []
        for group in splitTopLevel(selector, separator: ",") {
            let trimmed = group.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let steps = parseComplex(trimmed)
            guard !steps.isEmpty else { continue }
            var current = contexts
            for (stepIndex, step) in steps.enumerated() {
                var next: [DOMNode] = []
                var seen = Set<ObjectIdentifier>()
                func add(_ node: DOMNode) {
                    let oid = ObjectIdentifier(node)
                    if !seen.contains(oid) {
                        seen.insert(oid)
                        next.append(node)
                    }
                }
                for ctx in current {
                    switch step.combinator {
                    case .descendant:
                        for node in ctx.descendants() where matches(node, step.compound) { add(node) }
                        if stepIndex == 0, ctx.isElement, matches(ctx, step.compound) {
                            // 字段规则作用在列表项自身上时（如项本身就是 a 标签）
                            if next.isEmpty { add(ctx) }
                        }
                    case .child:
                        for node in ctx.elementChildren where matches(node, step.compound) { add(node) }
                    case .adjacent:
                        if let sib = nextElementSibling(ctx), matches(sib, step.compound) { add(sib) }
                    case .generalSibling:
                        for sib in followingElementSiblings(ctx) where matches(sib, step.compound) { add(sib) }
                    }
                }
                if let idx = step.compound.index {
                    let real = idx < 0 ? next.count + idx : idx
                    next = (real >= 0 && real < next.count) ? [next[real]] : []
                }
                current = next
                if current.isEmpty { break }
            }
            for node in current where !results.contains(where: { $0 === node }) {
                results.append(node)
            }
        }
        return results
    }

    enum Combinator { case descendant, child, adjacent, generalSibling }
    struct Step { var combinator: Combinator; var compound: CSSCompound }

    static func parseComplex(_ s: String) -> [Step] {
        var steps: [Step] = []
        let chars = Array(s)
        var i = 0
        let n = chars.count
        var pending: Combinator = .descendant
        while i < n {
            while i < n, chars[i] == " " || chars[i] == "\t" || chars[i] == "\n" { i += 1 }
            guard i < n else { break }
            if chars[i] == ">" || chars[i] == "+" || chars[i] == "~" {
                pending = chars[i] == ">" ? .child : (chars[i] == "+" ? .adjacent : .generalSibling)
                i += 1
                continue
            }
            var depth = 0
            var quote: Character? = nil
            var compoundText = ""
            while i < n {
                let ch = chars[i]
                if let q = quote {
                    compoundText.append(ch)
                    if ch == q { quote = nil }
                    i += 1
                    continue
                }
                if ch == "\"" || ch == "'" { quote = ch; compoundText.append(ch); i += 1; continue }
                if ch == "[" || ch == "(" { depth += 1 }
                if ch == "]" || ch == ")" { depth -= 1 }
                if depth == 0, ch == " " || ch == "\t" || ch == "\n" || ch == ">" || ch == "+" || ch == "~" {
                    break
                }
                compoundText.append(ch)
                i += 1
            }
            if !compoundText.isEmpty {
                steps.append(Step(combinator: pending, compound: parseCompound(compoundText)))
                pending = .descendant
            }
        }
        return steps
    }

    static func parseCompound(_ s: String) -> CSSCompound {
        var compound = CSSCompound()
        let chars = Array(s)
        var i = 0
        let n = chars.count
        func readName() -> String {
            var name = ""
            while i < n {
                let ch = chars[i]
                if ch.isLetter || ch.isNumber || ch == "-" || ch == "_" || ch == "*" {
                    name.append(ch)
                    i += 1
                } else if ch == "\\", i + 1 < n {
                    name.append(chars[i + 1])
                    i += 2
                } else {
                    break
                }
            }
            return name
        }
        // 标签名
        if i < n, chars[i].isLetter || chars[i] == "*" {
            let name = readName()
            if name != "*" { compound.tag = name.lowercased() }
        }
        while i < n {
            let ch = chars[i]
            if ch == "." {
                i += 1
                var negative = false
                if i < n, chars[i] == "-" {
                    // 可能是 .-1 索引，也可能是 .-foo 类名
                    if i + 1 < n, chars[i + 1].isNumber { negative = true; i += 1 }
                }
                let name = readName()
                if !name.isEmpty, name.allSatisfy({ $0.isNumber }), let idx = Int(name) {
                    compound.index = negative ? -idx : idx
                } else if !name.isEmpty {
                    compound.classes.append(negative ? "-" + name : name)
                }
            } else if ch == "#" {
                i += 1
                compound.id = readName()
            } else if ch == "[" {
                i += 1
                var inner = ""
                var quote: Character? = nil
                while i < n {
                    let c = chars[i]
                    if let q = quote {
                        inner.append(c)
                        if c == q { quote = nil }
                        i += 1
                        continue
                    }
                    if c == "\"" || c == "'" { quote = c; inner.append(c); i += 1; continue }
                    if c == "]" { i += 1; break }
                    inner.append(c)
                    i += 1
                }
                compound.attrs.append(parseAttrSelector(inner))
            } else if ch == ":" {
                i += 1
                if i < n, chars[i] == ":" { i += 1 }
                let name = readName().lowercased()
                var arg: String? = nil
                if i < n, chars[i] == "(" {
                    i += 1
                    var depth = 1
                    var text = ""
                    var quote: Character? = nil
                    while i < n, depth > 0 {
                        let c = chars[i]
                        if let q = quote {
                            text.append(c)
                            if c == q { quote = nil }
                            i += 1
                            continue
                        }
                        if c == "\"" || c == "'" { quote = c; text.append(c); i += 1; continue }
                        if c == "(" { depth += 1 }
                        if c == ")" {
                            depth -= 1
                            if depth == 0 { i += 1; break }
                        }
                        text.append(c)
                        i += 1
                    }
                    arg = text
                }
                if !name.isEmpty {
                    compound.pseudos.append((name, arg))
                }
            } else {
                i += 1
            }
        }
        return compound
    }

    static func parseAttrSelector(_ inner: String) -> (name: String, op: String, value: String) {
        let ops = ["*=", "^=", "$=", "~=", "|=", "!="]
        for op in ops {
            if let range = inner.range(of: op) {
                let name = String(inner[..<range.lowerBound]).trimmingCharacters(in: .whitespaces).lowercased()
                var value = String(inner[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                value = stripQuotes(value)
                return (name, op, value)
            }
        }
        if let range = inner.range(of: "=") {
            let name = String(inner[..<range.lowerBound]).trimmingCharacters(in: .whitespaces).lowercased()
            var value = String(inner[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            // 去掉尾部的 i/s 修饰符
            if value.hasSuffix(" i") || value.hasSuffix(" s") { value = String(value.dropLast(2)) }
            return (name, "=", stripQuotes(value))
        }
        return (inner.trimmingCharacters(in: .whitespaces).lowercased(), "", "")
    }

    static func stripQuotes(_ s: String) -> String {
        var v = s.trimmingCharacters(in: .whitespaces)
        if v.count >= 2, (v.hasPrefix("\"") && v.hasSuffix("\"")) || (v.hasPrefix("'") && v.hasSuffix("'")) {
            v = String(v.dropFirst().dropLast())
        }
        return v
    }

    static func matches(_ node: DOMNode, _ compound: CSSCompound) -> Bool {
        guard node.isElement else { return false }
        if let tag = compound.tag, node.tag != tag { return false }
        if let id = compound.id, node.attr("id") != id { return false }
        if !compound.classes.isEmpty {
            let list = node.classList
            for cls in compound.classes where !list.contains(cls) { return false }
        }
        for attr in compound.attrs {
            let value = node.attr(attr.name)
            switch attr.op {
            case "":
                if value == nil { return false }
            case "=":
                if value != attr.value { return false }
            case "!=":
                if value == attr.value { return false }
            case "*=":
                if !(value?.contains(attr.value) ?? false) { return false }
            case "^=":
                if !(value?.hasPrefix(attr.value) ?? false) { return false }
            case "$=":
                if !(value?.hasSuffix(attr.value) ?? false) { return false }
            case "~=":
                let parts = (value ?? "").split(separator: " ").map(String.init)
                if !parts.contains(attr.value) { return false }
            case "|=":
                if !(value == attr.value || (value?.hasPrefix(attr.value + "-") ?? false)) { return false }
            default:
                break
            }
        }
        for pseudo in compound.pseudos {
            if !matchesPseudo(node, name: pseudo.name, arg: pseudo.arg) { return false }
        }
        return true
    }

    static func matchesPseudo(_ node: DOMNode, name: String, arg: String?) -> Bool {
        switch name {
        case "first-child":
            return elementSiblings(node).first === node
        case "last-child":
            return elementSiblings(node).last === node
        case "only-child":
            return elementSiblings(node).count == 1
        case "first-of-type":
            return elementSiblings(node).filter { $0.tag == node.tag }.first === node
        case "last-of-type":
            return elementSiblings(node).filter { $0.tag == node.tag }.last === node
        case "nth-child":
            let pos = (elementSiblings(node).firstIndex(where: { $0 === node }) ?? -1) + 1
            return nthMatches(arg ?? "", position: pos)
        case "nth-last-child":
            let sibs = elementSiblings(node)
            let pos = sibs.count - (sibs.firstIndex(where: { $0 === node }) ?? 0)
            return nthMatches(arg ?? "", position: pos)
        case "nth-of-type":
            let same = elementSiblings(node).filter { $0.tag == node.tag }
            let pos = (same.firstIndex(where: { $0 === node }) ?? -1) + 1
            return nthMatches(arg ?? "", position: pos)
        case "nth-last-of-type":
            let same = elementSiblings(node).filter { $0.tag == node.tag }
            let pos = same.count - (same.firstIndex(where: { $0 === node }) ?? 0)
            return nthMatches(arg ?? "", position: pos)
        case "empty":
            return node.elementChildren.isEmpty &&
                node.ownText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case "root":
            return node.parent?.tag == "#document"
        case "not":
            guard let arg = arg else { return true }
            // :not(选择器) —— 节点自身不能匹配参数选择器（参数可含 :has 等）
            return select(arg, from: [node]).isEmpty ||
                !select(arg, from: [node.rootNode]).contains(where: { $0 === node })
        case "has":
            guard let arg = arg else { return false }
            if arg.trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                let inner = String(arg.trimmingCharacters(in: .whitespaces).dropFirst())
                let compound = parseCompound(inner.trimmingCharacters(in: .whitespaces))
                return node.elementChildren.contains { matches($0, compound) }
            }
            return !select(arg, from: [node]).isEmpty
        case "contains":
            let text = stripQuotes(arg ?? "")
            return node.textContent.contains(text)
        case "containsown":
            let text = stripQuotes(arg ?? "")
            return node.ownText.contains(text)
        case "eq":
            // jQuery 风格，位置从 0 起（近似实现）
            let pos = elementSiblings(node).firstIndex(where: { $0 === node }) ?? -1
            return pos == (Int(arg ?? "") ?? -1)
        case "lt":
            let pos = elementSiblings(node).firstIndex(where: { $0 === node }) ?? -1
            return pos < (Int(arg ?? "") ?? 0)
        case "gt":
            let pos = elementSiblings(node).firstIndex(where: { $0 === node }) ?? -1
            return pos > (Int(arg ?? "") ?? 0)
        default:
            // 未知伪类不拦截，避免整条规则失效
            return true
        }
    }

    static func nthMatches(_ expr: String, position: Int) -> Bool {
        let e = expr.replacingOccurrences(of: " ", with: "").lowercased()
        if e == "odd" { return position % 2 == 1 }
        if e == "even" { return position % 2 == 0 }
        if let n = Int(e) { return position == n }
        // an+b
        guard let nIdx = e.firstIndex(of: "n") else { return false }
        let aPart = String(e[..<nIdx])
        let bPart = String(e[e.index(after: nIdx)...])
        let a: Int
        if aPart.isEmpty || aPart == "+" { a = 1 }
        else if aPart == "-" { a = -1 }
        else { a = Int(aPart) ?? 0 }
        let b = Int(bPart) ?? 0
        if a == 0 { return position == b }
        let diff = position - b
        return diff % a == 0 && diff / a >= 0
    }

    static func elementSiblings(_ node: DOMNode) -> [DOMNode] {
        node.parent?.elementChildren ?? [node]
    }

    static func nextElementSibling(_ node: DOMNode) -> DOMNode? {
        let sibs = elementSiblings(node)
        guard let idx = sibs.firstIndex(where: { $0 === node }), idx + 1 < sibs.count else { return nil }
        return sibs[idx + 1]
    }

    static func followingElementSiblings(_ node: DOMNode) -> [DOMNode] {
        let sibs = elementSiblings(node)
        guard let idx = sibs.firstIndex(where: { $0 === node }) else { return [] }
        return Array(sibs[(idx + 1)...])
    }

    /// 按顶层分隔符切分（忽略 []、()、引号内部）
    static func splitTopLevel(_ s: String, separator: Character) -> [String] {
        var parts: [String] = []
        var current = ""
        var depth = 0
        var quote: Character? = nil
        for ch in s {
            if let q = quote {
                current.append(ch)
                if ch == q { quote = nil }
                continue
            }
            if ch == "\"" || ch == "'" { quote = ch; current.append(ch); continue }
            if ch == "[" || ch == "(" { depth += 1 }
            if ch == "]" || ch == ")" { depth -= 1 }
            if ch == separator, depth == 0 {
                parts.append(current)
                current = ""
                continue
            }
            current.append(ch)
        }
        parts.append(current)
        return parts
    }
}

// MARK: - XPath（常用子集，自己写解析器）
// 支持 //、/、.、..、*、[@attr='v']、[@attr]、[contains(@attr,'v')]、
// [contains(text(),'v')]、[text()='v']、[n]、[last()]、末尾 /text() 与 /@attr

enum XPathEngine {
    enum Result {
        case nodes([DOMNode])
        case strings([String])
    }

    static func evaluate(_ xpath: String, from contexts: [DOMNode]) -> Result {
        var expr = xpath.trimmingCharacters(in: .whitespaces)
        if expr.hasPrefix("xpath:") { expr = String(expr.dropFirst(6)) }
        // union
        let unions = CSSSelector.splitTopLevel(expr, separator: "|")
        if unions.count > 1 {
            var allNodes: [DOMNode] = []
            var allStrings: [String] = []
            var sawStrings = false
            for part in unions {
                switch evaluate(part, from: contexts) {
                case .nodes(let ns):
                    for n in ns where !allNodes.contains(where: { $0 === n }) { allNodes.append(n) }
                case .strings(let ss):
                    sawStrings = true
                    allStrings.append(contentsOf: ss)
                }
            }
            return sawStrings && allNodes.isEmpty ? .strings(allStrings) : .nodes(allNodes)
        }

        var current: [DOMNode]
        var rest = expr
        var descendantFirst = false
        if rest.hasPrefix("//") {
            descendantFirst = true
            rest = String(rest.dropFirst(2))
            current = contexts
        } else if rest.hasPrefix("/") {
            rest = String(rest.dropFirst(1))
            current = contexts.map { $0.rootNode }
        } else if rest.hasPrefix("./") {
            rest = String(rest.dropFirst(2))
            current = contexts
        } else {
            current = contexts
        }

        let steps = splitSteps(rest)
        var stringResult: [String]? = nil
        for (index, rawStep) in steps.enumerated() {
            var step = rawStep
            var descendant = descendantFirst && index == 0
            if step.hasPrefix("/") {
                // 步内残留的 // 表示后代轴
                descendant = true
                step = String(step.drop(while: { $0 == "/" }))
            }
            if step.isEmpty { continue }
            if step == "." { continue }
            if step == ".." {
                current = current.compactMap { $0.parent }.filter { $0.isElement || $0.tag == "#document" }
                continue
            }
            if step == "text()" {
                stringResult = current.map { $0.textContent }
                continue
            }
            if step.hasPrefix("@") {
                let name = String(step.dropFirst()).lowercased()
                stringResult = current.compactMap { $0.attr(name) }
                continue
            }
            // tag[predicate][predicate]
            var tag = step
            var predicates: [String] = []
            if let bracket = step.firstIndex(of: "[") {
                tag = String(step[..<bracket])
                var remaining = String(step[bracket...])
                while remaining.hasPrefix("[") {
                    if let close = matchingBracket(remaining) {
                        predicates.append(String(remaining[remaining.index(after: remaining.startIndex)..<close]))
                        remaining = String(remaining[remaining.index(after: close)...])
                    } else {
                        break
                    }
                }
            }
            tag = tag.trimmingCharacters(in: .whitespaces).lowercased()
            var next: [DOMNode] = []
            var seen = Set<ObjectIdentifier>()
            for ctx in current {
                let candidates: [DOMNode]
                if descendant {
                    var pool = ctx.descendants()
                    if ctx.isElement { pool.insert(ctx, at: 0) }
                    candidates = pool
                } else {
                    candidates = ctx.elementChildren
                }
                for node in candidates where tag == "*" || tag.isEmpty || node.tag == tag {
                    let oid = ObjectIdentifier(node)
                    if !seen.contains(oid) {
                        seen.insert(oid)
                        next.append(node)
                    }
                }
            }
            for predicate in predicates {
                next = applyPredicate(predicate.trimmingCharacters(in: .whitespaces), to: next)
            }
            current = next
            if current.isEmpty { break }
        }
        if let strings = stringResult {
            return .strings(strings)
        }
        return .nodes(current)
    }

    static func splitSteps(_ s: String) -> [String] {
        var steps: [String] = []
        var current = ""
        var depth = 0
        var quote: Character? = nil
        let chars = Array(s)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if let q = quote {
                current.append(ch)
                if ch == q { quote = nil }
                i += 1
                continue
            }
            if ch == "\"" || ch == "'" { quote = ch; current.append(ch); i += 1; continue }
            if ch == "[" { depth += 1 }
            if ch == "]" { depth -= 1 }
            if ch == "/", depth == 0 {
                steps.append(current)
                current = ""
                // 连续 // 保留一个前导 / 标记后代轴
                if i + 1 < chars.count, chars[i + 1] == "/" {
                    current = "/"
                    i += 1
                }
                i += 1
                continue
            }
            current.append(ch)
            i += 1
        }
        steps.append(current)
        return steps
    }

    static func matchingBracket(_ s: String) -> String.Index? {
        var depth = 0
        var quote: Character? = nil
        var idx = s.startIndex
        while idx < s.endIndex {
            let ch = s[idx]
            if let q = quote {
                if ch == q { quote = nil }
            } else if ch == "\"" || ch == "'" {
                quote = ch
            } else if ch == "[" {
                depth += 1
            } else if ch == "]" {
                depth -= 1
                if depth == 0 { return idx }
            }
            idx = s.index(after: idx)
        }
        return nil
    }

    static func applyPredicate(_ predicate: String, to nodes: [DOMNode]) -> [DOMNode] {
        let p = predicate
        if let n = Int(p) {
            // [n] 从 1 起
            return (n >= 1 && n <= nodes.count) ? [nodes[n - 1]] : []
        }
        if p == "last()" {
            return nodes.last.map { [$0] } ?? []
        }
        if p.hasPrefix("position()") {
            if let eq = p.range(of: "="), let n = Int(p[eq.upperBound...].trimmingCharacters(in: .whitespaces)) {
                return (n >= 1 && n <= nodes.count) ? [nodes[n - 1]] : []
            }
            return nodes
        }
        if p.hasPrefix("not("), p.hasSuffix(")") {
            let inner = String(p.dropFirst(4).dropLast())
            let kept = applyPredicate(inner.trimmingCharacters(in: .whitespaces), to: nodes)
            return nodes.filter { node in !kept.contains(where: { $0 === node }) }
        }
        if p.hasPrefix("contains("), p.hasSuffix(")") {
            let inner = String(p.dropFirst(9).dropLast())
            let args = CSSSelector.splitTopLevel(inner, separator: ",")
            guard args.count >= 2 else { return nodes }
            let target = args[0].trimmingCharacters(in: .whitespaces)
            let needle = CSSSelector.stripQuotes(args[1].trimmingCharacters(in: .whitespaces))
            return nodes.filter { node in
                if target.hasPrefix("@") {
                    return node.attr(String(target.dropFirst()).lowercased())?.contains(needle) ?? false
                }
                return node.textContent.contains(needle)
            }
        }
        if p.hasPrefix("starts-with("), p.hasSuffix(")") {
            let inner = String(p.dropFirst(12).dropLast())
            let args = CSSSelector.splitTopLevel(inner, separator: ",")
            guard args.count >= 2 else { return nodes }
            let target = args[0].trimmingCharacters(in: .whitespaces)
            let needle = CSSSelector.stripQuotes(args[1].trimmingCharacters(in: .whitespaces))
            return nodes.filter { node in
                if target.hasPrefix("@") {
                    return node.attr(String(target.dropFirst()).lowercased())?.hasPrefix(needle) ?? false
                }
                return node.textContent.hasPrefix(needle)
            }
        }
        if p.hasPrefix("@") {
            if let eq = p.range(of: "=") {
                let name = String(p[p.index(after: p.startIndex)..<eq.lowerBound])
                    .trimmingCharacters(in: .whitespaces).lowercased()
                let value = CSSSelector.stripQuotes(String(p[eq.upperBound...]).trimmingCharacters(in: .whitespaces))
                return nodes.filter { $0.attr(name) == value }
            }
            let name = String(p.dropFirst()).trimmingCharacters(in: .whitespaces).lowercased()
            return nodes.filter { $0.attr(name) != nil }
        }
        if p.hasPrefix("text()") {
            if let eq = p.range(of: "=") {
                let value = CSSSelector.stripQuotes(String(p[eq.upperBound...]).trimmingCharacters(in: .whitespaces))
                return nodes.filter {
                    $0.textContent.trimmingCharacters(in: .whitespacesAndNewlines) == value
                }
            }
            return nodes
        }
        // 子元素存在性谓词，如 [span] / [a[@href]]
        if p.first?.isLetter == true {
            return nodes.filter { node in
                !evaluate(p.hasPrefix("/") ? p : "//" + p, from: [node]).nodesValue.isEmpty
            }
        }
        return nodes
    }
}

extension XPathEngine.Result {
    var nodesValue: [DOMNode] {
        if case .nodes(let ns) = self { return ns }
        return []
    }
}

// MARK: - JSONPath（常用子集）
// 支持 $.a.b、$..a、[*]、[0]、[-1]、['key']、[?(@.x==1)] 基础过滤、.length

enum JSONPathEngine {
    static func evaluate(_ path: String, on root: Any) -> [Any] {
        var expr = path.trimmingCharacters(in: .whitespaces)
        if expr.hasPrefix("json:") { expr = String(expr.dropFirst(5)) }
        guard expr.hasPrefix("$") else { return [] }
        expr = String(expr.dropFirst())
        var current: [Any] = [root]
        let chars = Array(expr)
        var i = 0
        let n = chars.count
        while i < n {
            if chars[i] == "." {
                var recursive = false
                i += 1
                if i < n, chars[i] == "." {
                    recursive = true
                    i += 1
                }
                if i < n, chars[i] == "*" {
                    i += 1
                    current = current.flatMap { wildcard($0, recursive: recursive) }
                    continue
                }
                var name = ""
                while i < n, chars[i] != ".", chars[i] != "[" {
                    name.append(chars[i])
                    i += 1
                }
                if name.isEmpty { continue }
                if recursive {
                    current = current.flatMap { recursiveValues($0, key: name) }
                } else if name == "length" {
                    current = current.map { value -> Any in
                        if let a = value as? [Any] { return a.count }
                        if let s = value as? String { return s.count }
                        if let d = value as? [String: Any] { return d.count }
                        return 0
                    }
                } else {
                    current = current.flatMap { childValues($0, key: name) }
                }
            } else if chars[i] == "[" {
                var depth = 1
                var j = i + 1
                var quote: Character? = nil
                while j < n, depth > 0 {
                    let ch = chars[j]
                    if let q = quote {
                        if ch == q { quote = nil }
                    } else if ch == "\"" || ch == "'" {
                        quote = ch
                    } else if ch == "[" {
                        depth += 1
                    } else if ch == "]" {
                        depth -= 1
                        if depth == 0 { break }
                    }
                    j += 1
                }
                let inner = String(chars[(i + 1)..<min(j, n)]).trimmingCharacters(in: .whitespaces)
                i = min(n, j + 1)
                current = applyBracket(inner, to: current)
            } else {
                i += 1
            }
            if current.isEmpty { break }
        }
        return current
    }

    static func childValues(_ value: Any, key: String) -> [Any] {
        if let dict = value as? [String: Any] {
            if let v = dict[key] { return [v] }
            return []
        }
        if let array = value as? [Any] {
            // $.a.b 其中 a 是数组时自动展开
            return array.flatMap { childValues($0, key: key) }
        }
        return []
    }

    static func wildcard(_ value: Any, recursive: Bool) -> [Any] {
        var out: [Any] = []
        if let array = value as? [Any] {
            out.append(contentsOf: array)
        } else if let dict = value as? [String: Any] {
            for key in dict.keys.sorted() {
                if let v = dict[key] { out.append(v) }
            }
        }
        if recursive {
            for item in out {
                out.append(contentsOf: wildcard(item, recursive: true))
            }
        }
        return out
    }

    static func recursiveValues(_ value: Any, key: String) -> [Any] {
        var out: [Any] = []
        func walk(_ v: Any) {
            if let dict = v as? [String: Any] {
                if let hit = dict[key] { out.append(hit) }
                for k in dict.keys.sorted() {
                    if let child = dict[k] { walk(child) }
                }
            } else if let array = v as? [Any] {
                for item in array { walk(item) }
            }
        }
        walk(value)
        return out
    }

    static func applyBracket(_ inner: String, to current: [Any]) -> [Any] {
        if inner == "*" {
            return current.flatMap { wildcard($0, recursive: false) }
        }
        if inner.hasPrefix("?("), inner.hasSuffix(")") {
            let condition = String(inner.dropFirst(2).dropLast())
            return current.flatMap { value -> [Any] in
                let items = (value as? [Any]) ?? [value]
                return items.filter { matchesFilter(condition, item: $0) }
            }
        }
        // 切片 [start:end]
        if inner.contains(":"), !inner.contains("'"), !inner.contains("\"") {
            let parts = inner.split(separator: ":", omittingEmptySubsequences: false)
            return current.flatMap { value -> [Any] in
                guard let array = value as? [Any] else { return [] }
                let start = parts.count > 0 ? (Int(parts[0]) ?? 0) : 0
                let end = parts.count > 1 && !parts[1].isEmpty ? (Int(parts[1]) ?? array.count) : array.count
                let s = max(0, start < 0 ? array.count + start : start)
                let e = min(array.count, end < 0 ? array.count + end : end)
                guard s < e else { return [] }
                return Array(array[s..<e])
            }
        }
        let parts = CSSSelector.splitTopLevel(inner, separator: ",")
        var out: [Any] = []
        for part in parts {
            let p = part.trimmingCharacters(in: .whitespaces)
            if let idx = Int(p) {
                for value in current {
                    if let array = value as? [Any] {
                        let real = idx < 0 ? array.count + idx : idx
                        if real >= 0, real < array.count { out.append(array[real]) }
                    } else if idx == 0 {
                        out.append(value)
                    }
                }
            } else {
                let key = CSSSelector.stripQuotes(p)
                for value in current {
                    out.append(contentsOf: childValues(value, key: key))
                }
            }
        }
        return out
    }

    static func matchesFilter(_ condition: String, item: Any) -> Bool {
        // 形如 @.price > 10 / @.name == 'x' / @.tag contains 'y' / @.vip
        let ops = ["==", "!=", ">=", "<=", ">", "<", " contains ", "=~"]
        for op in ops {
            if let range = condition.range(of: op) {
                let lhs = String(condition[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                let rhs = String(condition[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                let lhsValue = filterOperand(lhs, item: item)
                let rhsText = CSSSelector.stripQuotes(rhs)
                switch op.trimmingCharacters(in: .whitespaces) {
                case "==": return stringify(lhsValue) == rhsText
                case "!=": return stringify(lhsValue) != rhsText
                case "contains": return stringify(lhsValue).contains(rhsText)
                case "=~":
                    return stringify(lhsValue).range(of: rhsText, options: .regularExpression) != nil
                default:
                    let a = Double(stringify(lhsValue)) ?? 0
                    let b = Double(rhsText) ?? 0
                    switch op {
                    case ">": return a > b
                    case "<": return a < b
                    case ">=": return a >= b
                    case "<=": return a <= b
                    default: return false
                    }
                }
            }
        }
        let value = filterOperand(condition.trimmingCharacters(in: .whitespaces), item: item)
        if value == nil || value is NSNull { return false }
        if let b = value as? Bool { return b }
        return !stringify(value).isEmpty
    }

    static func filterOperand(_ expr: String, item: Any) -> Any? {
        if expr.hasPrefix("@") {
            let path = "$" + String(expr.dropFirst())
            return evaluate(path, on: item).first
        }
        return CSSSelector.stripQuotes(expr)
    }

    static func stringify(_ value: Any?) -> String {
        guard let value = value, !(value is NSNull) else { return "" }
        if let s = value as? String { return s }
        if let b = value as? Bool, type(of: value) is Bool.Type || String(describing: type(of: value)) == "Bool" {
            return b ? "true" : "false"
        }
        if let n = value as? NSNumber {
            // JSONSerialization 的布尔也是 NSNumber，用 objCType 区分
            if String(cString: n.objCType) == "c" {
                return n.boolValue ? "true" : "false"
            }
            let d = n.doubleValue
            if d == d.rounded(), abs(d) < 9.0e15 {
                return String(Int64(d))
            }
            return String(d)
        }
        if let array = value as? [Any] {
            return array.map { stringify($0) }.filter { !$0.isEmpty }.joined(separator: ",")
        }
        if let dict = value as? [String: Any] {
            if let data = try? JSONSerialization.data(withJSONObject: dict),
               let s = String(data: data, encoding: .utf8) {
                return s
            }
            return ""
        }
        return String(describing: value)
    }

    static func jsonString(_ value: Any) -> String {
        if let s = value as? String { return s }
        if JSONSerialization.isValidJSONObject(value),
           let data = try? JSONSerialization.data(withJSONObject: value),
           let s = String(data: data, encoding: .utf8) {
            return s
        }
        // 标量包一层数组再取出来
        if let data = try? JSONSerialization.data(withJSONObject: [value]),
           let s = String(data: data, encoding: .utf8), s.count >= 2 {
            return String(s.dropFirst().dropLast())
        }
        return stringify(value)
    }
}

// MARK: - 规则上下文与求值
// 支持 Legado 规则组合：||（或）&&（拼接）%%（交错）##正则##替换##、
// @put:{}/@get:{} 变量、{{js}}/{{$.jsonpath}} 内嵌、@js:/<js> JS 规则、
// CSS / Legado 简化语法（class./id./tag./text./children）/ XPath / JSONPath / :正则

struct RuleContext {
    var node: DOMNode?
    var json: Any?
    var string: String
    var baseUrl: String
    var env: JSEnv

    func withNode(_ node: DOMNode) -> RuleContext {
        RuleContext(node: node, json: nil, string: node.outerHTML, baseUrl: baseUrl, env: env)
    }

    func withJSON(_ value: Any) -> RuleContext {
        RuleContext(node: nil, json: value, string: JSONPathEngine.jsonString(value),
                    baseUrl: baseUrl, env: env)
    }

    func withString(_ value: String) -> RuleContext {
        RuleContext(node: nil, json: nil, string: value, baseUrl: baseUrl, env: env)
    }

    /// 需要 DOM 时按需解析（字符串上下文可能是 HTML 片段）
    func domNode() -> DOMNode {
        if let node = node { return node }
        return HTMLParser.parse(string)
    }

    /// 需要 JSON 时按需解析
    func jsonRoot() -> Any? {
        if let json = json { return json }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{") || trimmed.hasPrefix("["),
              let data = trimmed.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) else {
            return nil
        }
        return obj
    }

    var displayText: String {
        if let node = node { return node.textContent }
        if let json = json { return JSONPathEngine.stringify(json) }
        return string
    }
}

enum ChainValue {
    case contexts([RuleContext])
    case strings([String])

    var isEmptyValue: Bool {
        switch self {
        case .contexts(let cs): return cs.isEmpty
        case .strings(let ss): return ss.allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }
    }
}

enum RuleEvaluator {
    // MARK: 对外接口

    static func string(_ rule: String?, _ ctx: RuleContext) -> String {
        guard let rule = rule, !rule.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return ""
        }
        return strings(rule, ctx)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    static func strings(_ rule: String, _ ctx: RuleContext) -> [String] {
        switch evaluate(rule, ctx) {
        case .strings(let ss):
            return ss
        case .contexts(let cs):
            return cs.map { $0.displayText }
        }
    }

    static func list(_ rule: String, _ ctx: RuleContext) -> [RuleContext] {
        let value = evaluate(rule, ctx)
        var contexts: [RuleContext]
        switch value {
        case .contexts(let cs):
            contexts = cs
        case .strings(let ss):
            contexts = ss.map { ctx.withString($0) }
        }
        // 单个 JSON 数组自动展开（bookList 写 $.data 而不是 $.data[*] 时）
        if contexts.count == 1, let only = contexts.first {
            if let array = only.json as? [Any] {
                return array.map { only.withJSON($0) }
            }
            let trimmed = only.string.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("["),
               let data = trimmed.data(using: .utf8),
               let array = (try? JSONSerialization.jsonObject(with: data)) as? [Any],
               array.contains(where: { $0 is [String: Any] }) {
                return array.map { only.withJSON($0) }
            }
        }
        return contexts
    }

    static func bool(_ rule: String?, _ ctx: RuleContext) -> Bool {
        let value = string(rule, ctx).lowercased()
        if ["true", "1", "yes", "y", "vip", "付费"].contains(value) { return true }
        if let n = Int(value), n > 0 { return true }
        return false
    }

    // MARK: 组合规则

    static func evaluate(_ rule: String, _ ctx: RuleContext) -> ChainValue {
        var text = rule.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return .strings([""]) }
        // 前置 @put:{...}
        if text.hasPrefix("@put:") {
            if let (puts, rest) = extractPut(String(text.dropFirst(5))) {
                applyPuts(puts, ctx)
                text = rest.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty { return .strings([""]) }
            }
        }
        // || 或：第一个非空
        let alternatives = splitOperators(text, op: "||")
        if alternatives.count > 1 {
            var last: ChainValue = .strings([""])
            for alt in alternatives {
                let value = evaluate(alt, ctx)
                if !value.isEmptyValue { return value }
                last = value
            }
            return last
        }
        // && 拼接
        let concatParts = splitOperators(text, op: "&&")
        if concatParts.count > 1 {
            let values = concatParts.map { evaluate($0, ctx) }
            if values.allSatisfy({ if case .contexts = $0 { return true }; return false }) {
                var merged: [RuleContext] = []
                for value in values {
                    if case .contexts(let cs) = value { merged.append(contentsOf: cs) }
                }
                return .contexts(merged)
            }
            let joined = values.map { value -> String in
                switch value {
                case .strings(let ss): return ss.joined(separator: "\n")
                case .contexts(let cs): return cs.map { $0.displayText }.joined(separator: "\n")
                }
            }.joined()
            return .strings([joined])
        }
        // %% 交错合并
        let interleaveParts = splitOperators(text, op: "%%")
        if interleaveParts.count > 1 {
            let values = interleaveParts.map { evaluate($0, ctx) }
            if values.allSatisfy({ if case .contexts = $0 { return true }; return false }) {
                var lists: [[RuleContext]] = values.map {
                    if case .contexts(let cs) = $0 { return cs }
                    return []
                }
                var merged: [RuleContext] = []
                while lists.contains(where: { !$0.isEmpty }) {
                    for i in lists.indices where !lists[i].isEmpty {
                        merged.append(lists[i].removeFirst())
                    }
                }
                return .contexts(merged)
            }
            var lists: [[String]] = values.map {
                switch $0 {
                case .strings(let ss): return ss
                case .contexts(let cs): return cs.map { $0.displayText }
                }
            }
            var merged: [String] = []
            while lists.contains(where: { !$0.isEmpty }) {
                for i in lists.indices where !lists[i].isEmpty {
                    merged.append(lists[i].removeFirst())
                }
            }
            return .strings(merged)
        }
        return evaluateAlternative(text, ctx)
    }

    /// 单条规则：核心规则 + ##正则##替换## 尾巴
    static func evaluateAlternative(_ rule: String, _ ctx: RuleContext) -> ChainValue {
        let parts = splitOperators(rule, op: "##")
        let core = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var value: ChainValue
        if core.isEmpty {
            value = .strings([ctx.displayText])
        } else {
            value = evaluateCore(core, ctx)
        }
        if parts.count > 1 {
            var replacements: [(regex: String, replacement: String)] = []
            var i = 1
            while i < parts.count {
                let regex = parts[i]
                let replacement = i + 1 < parts.count ? parts[i + 1] : ""
                replacements.append((regex, replacement))
                i += 2
            }
            switch value {
            case .strings(let ss):
                value = .strings(ss.map { applyReplacements($0, replacements) })
            case .contexts(let cs):
                value = .contexts(cs.map { c in
                    c.withString(applyReplacements(c.displayText, replacements))
                })
            }
        }
        return value
    }

    static func applyReplacements(_ text: String, _ replacements: [(regex: String, replacement: String)]) -> String {
        var result = text
        for (pattern, replacement) in replacements where !pattern.isEmpty {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: replacement)
        }
        return result
    }

    // MARK: 核心规则

    static func evaluateCore(_ rule: String, _ ctx: RuleContext) -> ChainValue {
        // {{...}} 模板（URL 字面量、{{$.x}}、{{js 表达式}}）
        if rule.contains("{{"), !rule.hasPrefix("@js:"), !rule.contains("<js>") {
            return .strings([substituteTemplates(rule, ctx)])
        }
        // :正则 提取
        if rule.hasPrefix(":") {
            let pattern = String(rule.dropFirst())
            return .strings(regexExtract(pattern, from: ctx.string))
        }
        // @ 链式
        let segments = splitChain(rule)
        var value: ChainValue = .contexts([ctx])
        for (index, rawSegment) in segments.enumerated() {
            let segment = rawSegment.trimmingCharacters(in: .whitespacesAndNewlines)
            if segment.isEmpty { continue }
            if segment.hasPrefix("js:") {
                let code = String(segment.dropFirst(3))
                let result = resultValue(of: value, ctx: ctx)
                value = .strings(ctx.env.evalJS(code, ctx: ctx, result: result))
                continue
            }
            if segment.hasPrefix("get:") {
                let key = parseGetKey(String(segment.dropFirst(4)))
                value = .strings([ctx.env.vars[key] ?? ctx.env.sourceVariable(key)])
                continue
            }
            if segment.hasPrefix("put:") {
                if let (puts, _) = extractPut(String(segment.dropFirst(4))) {
                    applyPuts(puts, ctx)
                }
                continue
            }
            let isLast = index == segments.count - 1
            if isAttributeSegment(segment, index: index, isLast: isLast) {
                value = extractAttribute(segment, from: value)
                continue
            }
            value = applySelector(segment, to: value, ctx: ctx)
        }
        // 字面量兜底：固定 URL、纯中文分类名等不是选择器的规则
        if value.isEmptyValue {
            let isLiteralURL = (rule.hasPrefix("http://") || rule.hasPrefix("https://"))
                && !rule.contains(" ") && !rule.contains("@")
            let isPlainText = !rule.contains(where: { ".#[]:@/>$* ".contains($0) })
                && rule.contains(where: { !$0.isASCII })
            if isLiteralURL || isPlainText {
                return .strings([rule])
            }
        }
        return value
    }

    static let attributeKeywords: Set<String> = [
        "text", "textnodes", "html", "owntext", "all", "href", "src",
    ]
    static let commonTags: Set<String> = [
        "a", "p", "div", "span", "li", "ul", "ol", "img", "h1", "h2", "h3", "h4", "h5", "h6",
        "td", "tr", "th", "table", "thead", "tbody", "em", "strong", "b", "i", "u", "s",
        "font", "section", "article", "header", "footer", "nav", "main", "aside",
        "button", "input", "form", "select", "option", "textarea", "label",
        "dl", "dt", "dd", "small", "sub", "sup", "br", "hr", "video", "audio", "source",
        "figure", "figcaption", "blockquote", "pre", "code", "title", "body", "head",
    ]

    static func isAttributeSegment(_ segment: String, index: Int, isLast: Bool) -> Bool {
        let lower = segment.lowercased()
        if attributeKeywords.contains(lower) { return true }
        guard index > 0, isLast else { return false }
        // 单个单词且不是常见标签名 -> 属性名（如 @title、@data-src、@alt）
        let isWord = segment.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        guard isWord, segment.first?.isLetter == true else { return false }
        return !commonTags.contains(lower)
    }

    static func extractAttribute(_ segment: String, from value: ChainValue) -> ChainValue {
        let name = segment.lowercased()
        switch value {
        case .strings(let ss):
            // 字符串上下文取 text/html 即自身
            if ["text", "html", "all", "owntext", "textnodes"].contains(name) {
                return .strings(ss)
            }
            return .strings(ss.map { _ in "" })
        case .contexts(let cs):
            return .strings(cs.map { c in
                if let node = c.node {
                    switch name {
                    case "text": return node.textContent
                    case "textnodes": return node.textNodes
                    case "owntext": return node.ownText
                    case "html": return node.innerHTML
                    case "all": return node.outerHTML
                    case "src":
                        return node.attr("src") ?? node.attr("data-src")
                            ?? node.attr("data-original") ?? node.attr("data-lazy-src") ?? ""
                    default:
                        return node.attr(name) ?? ""
                    }
                }
                if let json = c.json {
                    if ["text", "html", "all"].contains(name) {
                        return JSONPathEngine.stringify(json)
                    }
                    if let dict = json as? [String: Any], let v = dict[segment] {
                        return JSONPathEngine.stringify(v)
                    }
                    return ""
                }
                return c.string
            })
        }
    }

    static func applySelector(_ segment: String, to value: ChainValue, ctx: RuleContext) -> ChainValue {
        let contexts: [RuleContext]
        switch value {
        case .contexts(let cs):
            contexts = cs
        case .strings(let ss):
            contexts = ss.map { ctx.withString($0) }
        }
        // JSONPath
        if segment.hasPrefix("$") || segment.hasPrefix("json:") {
            var out: [RuleContext] = []
            for c in contexts {
                guard let root = c.jsonRoot() else { continue }
                for item in JSONPathEngine.evaluate(segment, on: root) {
                    out.append(c.withJSON(item))
                }
            }
            return .contexts(out)
        }
        // XPath
        if segment.hasPrefix("/") || segment.hasPrefix("xpath:") {
            var nodes: [DOMNode] = []
            var strings: [String] = []
            var sawStrings = false
            for c in contexts {
                switch XPathEngine.evaluate(segment, from: [c.domNode()]) {
                case .nodes(let ns):
                    for n in ns where !nodes.contains(where: { $0 === n }) { nodes.append(n) }
                case .strings(let ss):
                    sawStrings = true
                    strings.append(contentsOf: ss)
                }
            }
            if sawStrings, nodes.isEmpty { return .strings(strings) }
            let base = contexts.first ?? ctx
            return .contexts(nodes.map { base.withNode($0) })
        }
        // Legado 简化语法
        if segment.hasPrefix("class.") {
            let rest = String(segment.dropFirst(6))
            return .contexts(cssSelect(classSelector(from: rest), contexts: contexts))
        }
        if segment.hasPrefix("id.") {
            let rest = String(segment.dropFirst(3))
            let (name, index) = splitIndexSuffix(rest)
            let selector = "#" + name + (index.map { ".\($0)" } ?? "")
            return .contexts(cssSelect(selector, contexts: contexts))
        }
        if segment.hasPrefix("tag.") {
            let rest = String(segment.dropFirst(4))
            let (name, index) = splitIndexSuffix(rest)
            let selector = name + (index.map { ".\($0)" } ?? "")
            return .contexts(cssSelect(selector, contexts: contexts))
        }
        if segment.hasPrefix("text.") {
            let needle = String(segment.dropFirst(5))
            var out: [RuleContext] = []
            for c in contexts {
                for node in textSearch(needle, in: c.domNode()) {
                    out.append(c.withNode(node))
                }
            }
            return .contexts(out)
        }
        if segment == "children" || segment.hasPrefix("children.") {
            var index: Int? = nil
            if segment.hasPrefix("children.") {
                index = Int(segment.dropFirst(9))
            }
            var out: [RuleContext] = []
            for c in contexts {
                let kids = c.domNode().elementChildren
                if let index = index {
                    let real = index < 0 ? kids.count + index : index
                    if real >= 0, real < kids.count { out.append(c.withNode(kids[real])) }
                } else {
                    out.append(contentsOf: kids.map { c.withNode($0) })
                }
            }
            return .contexts(out)
        }
        // CSS
        var selector = segment
        if selector.hasPrefix("css:") { selector = String(selector.dropFirst(4)) }
        return .contexts(cssSelect(selector, contexts: contexts))
    }

    static func cssSelect(_ selector: String, contexts: [RuleContext]) -> [RuleContext] {
        var out: [RuleContext] = []
        for c in contexts {
            for node in CSSSelector.select(selector, from: [c.domNode()]) {
                out.append(c.withNode(node))
            }
        }
        return out
    }

    /// class.dir clear -> .dir.clear ；class.item.0 -> .item.0
    static func classSelector(from rest: String) -> String {
        let trimmed = rest.trimmingCharacters(in: .whitespaces)
        let spaceParts = trimmed.split(separator: " ").map(String.init)
        var classes: [String] = []
        var index: Int? = nil
        for part in spaceParts {
            let (name, idx) = splitIndexSuffix(part)
            if !name.isEmpty { classes.append(name) }
            if let idx = idx { index = idx }
        }
        var selector = classes.map { "." + $0 }.joined()
        if selector.isEmpty { selector = "*" }
        if let index = index { selector += ".\(index)" }
        return selector
    }

    /// "item.0" -> ("item", 0)；"item" -> ("item", nil)
    static func splitIndexSuffix(_ s: String) -> (String, Int?) {
        let parts = s.split(separator: ".").map(String.init)
        guard parts.count > 1, let last = parts.last else { return (s, nil) }
        if let idx = Int(last) {
            return (parts.dropLast().joined(separator: "."), idx)
        }
        if last.hasPrefix("-"), let idx = Int(last) {
            return (parts.dropLast().joined(separator: "."), idx)
        }
        return (s, nil)
    }

    static func textSearch(_ needle: String, in root: DOMNode) -> [DOMNode] {
        guard !needle.isEmpty else { return [] }
        let all = root.descendants().filter { $0.textContent.contains(needle) }
        // 只留最内层（子元素文本不再包含的）
        let leafMost = all.filter { node in
            !node.elementChildren.contains { $0.textContent.contains(needle) }
        }
        return leafMost.isEmpty ? all : leafMost
    }

    // MARK: 模板 {{...}}

    static func substituteTemplates(_ rule: String, _ ctx: RuleContext) -> String {
        var result = ""
        var rest = Substring(rule)
        while let open = rest.range(of: "{{") {
            result += rest[..<open.lowerBound]
            let afterOpen = rest[open.upperBound...]
            guard let close = matchingTemplateClose(afterOpen) else {
                result += rest[open.lowerBound...]
                rest = ""
                break
            }
            let expr = String(afterOpen[..<close.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            result += templateValue(expr, ctx)
            rest = afterOpen[close.upperBound...]
        }
        result += rest
        return result
    }

    static func matchingTemplateClose(_ s: Substring) -> Range<Substring.Index>? {
        var depth = 0
        var quote: Character? = nil
        var idx = s.startIndex
        while idx < s.endIndex {
            let ch = s[idx]
            let next = s.index(after: idx)
            if let q = quote {
                if ch == q { quote = nil }
                idx = next
                continue
            }
            if ch == "\"" || ch == "'" || ch == "`" {
                quote = ch
                idx = next
                continue
            }
            if ch == "{" {
                depth += 1
                idx = next
                continue
            }
            if ch == "}" {
                if depth > 0 {
                    depth -= 1
                    idx = next
                    continue
                }
                if next < s.endIndex, s[next] == "}" {
                    return idx..<s.index(after: next)
                }
            }
            idx = next
        }
        return nil
    }

    static func templateValue(_ expr: String, _ ctx: RuleContext) -> String {
        if expr.isEmpty { return "" }
        if expr.hasPrefix("$") {
            guard let root = ctx.jsonRoot() else { return "" }
            let values = JSONPathEngine.evaluate(expr, on: root)
            return values.map { JSONPathEngine.stringify($0) }.joined(separator: ",")
        }
        if expr.hasPrefix("@get:") {
            let key = parseGetKey(String(expr.dropFirst(5)))
            return ctx.env.vars[key] ?? ctx.env.sourceVariable(key)
        }
        if expr == "key" || expr == "searchKey" { return ctx.env.key }
        if expr == "page" || expr == "searchPage" { return String(ctx.env.page) }
        if expr == "baseUrl" { return ctx.baseUrl }
        // JS 表达式
        return ctx.env.evalExpression(expr, ctx: ctx)
    }

    // MARK: @put / @get

    /// 解析 {"k":"规则",...} 并返回剩余部分
    static func extractPut(_ s: String) -> (puts: [String: String], rest: String)? {
        let trimmed = s.drop(while: { $0 == " " || $0 == "\t" })
        guard trimmed.hasPrefix("{") else { return nil }
        var depth = 0
        var quote: Character? = nil
        var idx = trimmed.startIndex
        while idx < trimmed.endIndex {
            let ch = trimmed[idx]
            if let q = quote {
                if ch == q { quote = nil }
            } else if ch == "\"" || ch == "'" {
                quote = ch
            } else if ch == "{" {
                depth += 1
            } else if ch == "}" {
                depth -= 1
                if depth == 0 {
                    let jsonText = String(trimmed[trimmed.startIndex...idx])
                    let rest = String(trimmed[trimmed.index(after: idx)...])
                    guard let data = jsonText.data(using: .utf8),
                          let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                        return nil
                    }
                    var puts: [String: String] = [:]
                    for (k, v) in obj {
                        puts[k] = JSONPathEngine.stringify(v)
                    }
                    return (puts, rest)
                }
            }
            idx = trimmed.index(after: idx)
        }
        return nil
    }

    static func applyPuts(_ puts: [String: String], _ ctx: RuleContext) {
        for (key, rule) in puts {
            ctx.env.vars[key] = string(rule, ctx)
        }
    }

    static func parseGetKey(_ s: String) -> String {
        var key = s.trimmingCharacters(in: .whitespaces)
        if key.hasPrefix("{"), key.hasSuffix("}") {
            key = String(key.dropFirst().dropLast())
        }
        return CSSSelector.stripQuotes(key.trimmingCharacters(in: .whitespaces))
    }

    // MARK: 正则提取

    static func regexExtract(_ pattern: String, from text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).map { match in
            if match.numberOfRanges > 1, let r = Range(match.range(at: 1), in: text) {
                return String(text[r])
            }
            if let r = Range(match.range, in: text) {
                return String(text[r])
            }
            return ""
        }
    }

    // MARK: 切分工具

    /// 按顶层运算符切分（忽略引号、括号内；@js: 之后整体不切；<js>...</js> 内不切）
    static func splitOperators(_ s: String, op: String) -> [String] {
        var parts: [String] = []
        var current = ""
        let chars = Array(s)
        let opChars = Array(op)
        var i = 0
        var depth = 0
        var quote: Character? = nil
        while i < chars.count {
            // @js: 之后是 JS 代码，不再切分
            if depth == 0, quote == nil, i + 4 <= chars.count,
               String(chars[i..<min(i + 4, chars.count)]) == "@js:" {
                current += String(chars[i...])
                i = chars.count
                break
            }
            // <js>...</js> 整体保留
            if depth == 0, quote == nil, i + 4 <= chars.count,
               String(chars[i..<min(i + 4, chars.count)]) == "<js>" {
                if let end = findJSClose(chars, from: i) {
                    current += String(chars[i..<end])
                    i = end
                    continue
                }
            }
            let ch = chars[i]
            if let q = quote {
                current.append(ch)
                if ch == q, i == 0 || chars[i - 1] != "\\" { quote = nil }
                i += 1
                continue
            }
            if ch == "\"" || ch == "'" { quote = ch; current.append(ch); i += 1; continue }
            if ch == "(" || ch == "[" || ch == "{" { depth += 1 }
            if ch == ")" || ch == "]" || ch == "}" { depth = max(0, depth - 1) }
            if depth == 0, i + opChars.count <= chars.count,
               Array(chars[i..<(i + opChars.count)]) == opChars {
                parts.append(current)
                current = ""
                i += opChars.count
                continue
            }
            current.append(ch)
            i += 1
        }
        parts.append(current)
        return parts
    }

    static func findJSClose(_ chars: [Character], from start: Int) -> Int? {
        let close = Array("</js>")
        var i = start + 4
        while i + close.count <= chars.count {
            if Array(chars[i..<(i + close.count)]) == close {
                return i + close.count
            }
            i += 1
        }
        return nil
    }

    /// 按 @ 切链（忽略 []、{}、引号内；@js: 之后整体为一段；<js>...</js> 转成 js: 段）
    static func splitChain(_ rule: String) -> [String] {
        // 先把 <js>...</js> 替换成占位段
        var segments: [String] = []
        var current = ""
        let chars = Array(rule)
        var i = 0
        var depth = 0
        var quote: Character? = nil
        func flush() {
            segments.append(current)
            current = ""
        }
        while i < chars.count {
            if depth == 0, quote == nil, i + 4 <= chars.count,
               String(chars[i..<min(i + 4, chars.count)]) == "<js>",
               let end = findJSClose(chars, from: i) {
                flush()
                let code = String(chars[(i + 4)..<(end - 5)])
                segments.append("js:" + code)
                i = end
                // 跳过紧跟的 @
                if i < chars.count, chars[i] == "@" { i += 1 }
                continue
            }
            let ch = chars[i]
            if let q = quote {
                current.append(ch)
                if ch == q, i == 0 || chars[i - 1] != "\\" { quote = nil }
                i += 1
                continue
            }
            if ch == "\"" || ch == "'" { quote = ch; current.append(ch); i += 1; continue }
            if ch == "[" || ch == "{" || ch == "(" { depth += 1 }
            if ch == "]" || ch == "}" || ch == ")" { depth = max(0, depth - 1) }
            if ch == "@", depth == 0 {
                // @js: 之后整体一段
                if i + 4 <= chars.count, String(chars[i..<min(i + 4, chars.count)]) == "@js:" {
                    flush()
                    segments.append("js:" + String(chars[(i + 4)...]))
                    current = ""
                    i = chars.count
                    break
                }
                flush()
                i += 1
                continue
            }
            current.append(ch)
            i += 1
        }
        if !current.isEmpty || segments.isEmpty {
            flush()
        }
        return segments
    }

    /// 传给 JS 的 result 值
    static func resultValue(of value: ChainValue, ctx: RuleContext) -> Any {
        switch value {
        case .strings(let ss):
            return ss.count == 1 ? ss[0] : ss
        case .contexts(let cs):
            if cs.count == 1, let only = cs.first {
                if let node = only.node {
                    // 整页上下文传原始 HTML，避免序列化转义破坏 script 里的 JSON
                    if node.tag == "#document" { return only.string }
                    return node.outerHTML
                }
                if let json = only.json {
                    if json is [String: Any] || json is [Any] {
                        return JSONPathEngine.jsonString(json)
                    }
                    return json
                }
                return only.string
            }
            return cs.map { c -> String in
                if let node = c.node { return node.outerHTML }
                return c.string
            }
        }
    }
}
