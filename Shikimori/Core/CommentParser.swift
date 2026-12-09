import SwiftUI
import ImageIO

/// Блок комментария: текст, цитата, картинка или спойлер.
enum CRun {
    case text(AttributedString)
    case smiley(URL)
}

enum CBlockKind {
    case text([CRun])
    case quote(author: String?, blocks: [CBlock])
    case image(URL, original: URL?)
    case spoiler(title: String, blocks: [CBlock])
    case video(thumb: URL?, link: URL, player: URL?, hosting: String)
    /// Сетка из колонок (в разметке сайта классы cc-2, cc-3, cc-4…): каждая ячейка со своим содержимым.
    case grid(columns: Int, cells: [[CBlock]])
}

struct CBlock: Identifiable {
    let id = UUID()
    let kind: CBlockKind
}

/// Простой узел разобранного HTML.
final class HNode {
    let tag: String
    var attrs: [String: String]
    var children: [HNode] = []
    var text: String?

    init(tag: String, attrs: [String: String] = [:], text: String? = nil) {
        self.tag = tag
        self.attrs = attrs
        self.text = text
    }

    func hasClass(_ c: String) -> Bool {
        (attrs["class"] ?? "").split(separator: " ").contains { $0 == c }
    }

    var plainText: String {
        if let text { return text }
        return children.map(\.plainText).joined()
    }

    func findFirst(_ test: (HNode) -> Bool) -> HNode? {
        for c in children {
            if test(c) { return c }
            if let f = c.findFirst(test) { return f }
        }
        return nil
    }

    func contains(_ other: HNode) -> Bool {
        for c in children {
            if c === other || c.contains(other) { return true }
        }
        return false
    }
}

enum HTMLMini {
    private static let voidTags: Set<String> = ["br", "img", "hr", "input", "meta", "link", "wbr"]

    static func decode(_ s: String) -> String {
        var t = s
        guard t.contains("&") else { return t }
        let named = ["&nbsp;": " ", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&laquo;": "«", "&raquo;": "»", "&hellip;": "…", "&mdash;": "—", "&ndash;": "–"]
        for (k, v) in named { t = t.replacingOccurrences(of: k, with: v) }
        if let regex = try? NSRegularExpression(pattern: "&#(x?)([0-9a-fA-F]+);") {
            let ns = t as NSString
            var result = ""
            var last = 0
            for m in regex.matches(in: t, range: NSRange(location: 0, length: ns.length)) {
                result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let isHex = ns.substring(with: m.range(at: 1)) == "x"
                let num = ns.substring(with: m.range(at: 2))
                if let code = UInt32(num, radix: isHex ? 16 : 10), let scalar = Unicode.Scalar(code) {
                    result += String(Character(scalar))
                }
                last = m.range.location + m.range.length
            }
            result += ns.substring(from: last)
            t = result
        }
        return t.replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func parseAttrs(_ s: String) -> [String: String] {
        var result: [String: String] = [:]
        guard let regex = try? NSRegularExpression(pattern: "([a-zA-Z_:][-\\w:.]*)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)')") else { return result }
        let ns = s as NSString
        for m in regex.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            let key = ns.substring(with: m.range(at: 1)).lowercased()
            let r = m.range(at: 2).location != NSNotFound ? m.range(at: 2) : m.range(at: 3)
            if r.location != NSNotFound { result[key] = decode(ns.substring(with: r)) }
        }
        return result
    }

    static func parse(_ html: String) -> HNode {
        let root = HNode(tag: "root")
        var stack = [root]
        let chars = Array(html)
        var i = 0
        var buffer = ""

        func flushText() {
            if !buffer.isEmpty {
                stack.last?.children.append(HNode(tag: "#text", text: buffer))
                buffer = ""
            }
        }

        while i < chars.count {
            let ch = chars[i]
            if ch == "<" {
                if i + 3 < chars.count, String(chars[i..<i + 4]) == "<!--" {
                    var j = i + 4
                    while j + 2 < chars.count, String(chars[j..<j + 3]) != "-->" { j += 1 }
                    i = min(chars.count, j + 3)
                    continue
                }
                var j = i + 1
                var quote: Character?
                while j < chars.count {
                    let c = chars[j]
                    if let q = quote { if c == q { quote = nil } }
                    else if c == "\"" || c == "'" { quote = c }
                    else if c == ">" { break }
                    j += 1
                }
                guard j < chars.count else { buffer.append(ch); i += 1; continue }
                let inner = String(chars[i + 1..<j])
                i = j + 1
                flushText()
                if inner.hasPrefix("/") {
                    let name = inner.dropFirst().trimmingCharacters(in: .whitespaces).lowercased()
                    if let idx = stack.lastIndex(where: { $0.tag == name }), idx > 0 {
                        stack.removeSubrange(idx...)
                    }
                } else {
                    let selfClosing = inner.hasSuffix("/")
                    let body = selfClosing ? String(inner.dropLast()) : inner
                    let name = String(body.prefix { !$0.isWhitespace }).lowercased()
                    guard !name.isEmpty else { continue }
                    let attrs = parseAttrs(String(body.dropFirst(name.count)))
                    let node = HNode(tag: name, attrs: attrs)
                    stack.last?.children.append(node)
                    if !selfClosing && !voidTags.contains(name) { stack.append(node) }
                }
            } else {
                buffer.append(ch)
                i += 1
            }
        }
        flushText()
        return root
    }
}

struct CommentStyle {
    var bold = false
    var italic = false
    var underline = false
    var color: Color?
    var link: URL?
    var noImages = false
    var pill = false
}

struct CommentRenderer {
    var blocks: [CBlock] = []
    var current = AttributedString()
    var pending: [CRun] = []
    var spoilerCount = 0

    static func render(html: String) -> [CBlock] {
        var r = CommentRenderer()
        let root = HTMLMini.parse(html)
        for c in root.children { r.walk(c, CommentStyle(), imageHref: nil) }
        r.flush()
        return r.blocks
    }

    private func absolute(_ path: String?) -> URL? {
        guard let path, !path.isEmpty else { return nil }
        if path.hasPrefix("//") { return URL(string: "https:" + path) }
        if path.hasPrefix("http") { return URL(string: path) }
        return URL(string: ShikiConfig.host + path)
    }

    private mutating func commitCurrent() {
        if !current.characters.isEmpty { pending.append(.text(current)) }
        current = AttributedString()
    }

    mutating func flush() {
        commitCurrent()
        guard !pending.isEmpty else { return }
        var runs = pending
        pending = []
        if case .text(var first) = runs[0] {
            while let f = first.characters.first, f.isNewline || f == " " { first.characters.removeFirst() }
            runs[0] = .text(first)
        }
        if case .text(var last) = runs[runs.count - 1] {
            while let l = last.characters.last, l.isNewline || l == " " { last.characters.removeLast() }
            runs[runs.count - 1] = .text(last)
        }
        runs = runs.filter { if case .text(let t) = $0 { return !t.characters.isEmpty } else { return true } }
        if !runs.isEmpty { blocks.append(CBlock(kind: .text(runs))) }
    }

    private mutating func appendText(_ s: String, _ st: CommentStyle) {
        var a = AttributedString(s)
        var intent: InlinePresentationIntent = []
        if st.bold { intent.insert(.stronglyEmphasized) }
        if st.italic { intent.insert(.emphasized) }
        if !intent.isEmpty { a.inlinePresentationIntent = intent }
        if st.underline { a.underlineStyle = .single }
        if let c = st.color { a.foregroundColor = c }
        if let l = st.link { a.link = l }
        if st.pill { a.backgroundColor = Color(UIColor.tertiarySystemFill) }
        current.append(a)
    }

    private mutating func walkChildren(_ n: HNode, _ st: CommentStyle, imageHref: String? = nil) {
        // у названий сайт показывает одно (русское, если есть); в разметке лежат оба: name-en и name-ru
        let hasRu = n.children.contains { $0.hasClass("name-ru") && !$0.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        for c in n.children {
            if hasRu && c.hasClass("name-en") { continue }
            walk(c, st, imageHref: imageHref)
        }
    }

    /// Число колонок у блока вида class="cc-3" (cc-2, cc-3, cc-4, cc-2a…); иначе nil.
    static func gridColumns(_ n: HNode) -> Int? {
        guard n.tag == "div" else { return nil }
        for c in (n.attrs["class"] ?? "").split(separator: " ") where c.hasPrefix("cc-") {
            if let d = c.dropFirst(3).first, let k = Int(String(d)), (2...6).contains(k) { return k }
        }
        return nil
    }

    /// Размер картинки из атрибута или из style (width: 16px).
    static func dimension(_ n: HNode, _ name: String) -> Double? {
        if let v = n.attrs[name], let d = Double(v.filter { $0.isNumber || $0 == "." }), !v.contains("%") { return d }
        if let style = n.attrs["style"],
           let r = style.range(of: "\(name)\\s*:\\s*([0-9.]+)px", options: .regularExpression) {
            let part = String(style[r]).split(separator: ":").last.map(String.init) ?? ""
            return Double(part.filter { $0.isNumber || $0 == "." })
        }
        return nil
    }

    mutating func walk(_ n: HNode, _ st: CommentStyle, imageHref: String?) {
        if n.tag == "#text" {
            let t = HTMLMini.decode(n.text ?? "").replacingOccurrences(of: "\n", with: " ")
            appendText(t, st)
            return
        }
        // подпись с размером картинки («1224x827») не нужна
        if n.hasClass("marker") || n.hasClass("image-sizes") { return }
        if n.hasClass("b-mention") {
            var s = st
            s.bold = true
            s.color = Theme.accent
            s.noImages = true
            walkChildren(n, s)
            return
        }
        if n.hasClass("b-user16") {
            var s = st
            s.bold = true
            s.noImages = true
            s.pill = true
            appendText(" ", st)
            walkChildren(n, s)
            appendText(" ", st)
            return
        }
        switch n.tag {
        case "br":
            appendText("\n", st)
        case "img":
            if st.noImages { return }
            let src = n.attrs["src"] ?? ""
            if n.hasClass("smiley") || src.contains("/smileys/") || n.hasClass("emoji") {
                if let url = absolute(src) {
                    commitCurrent()
                    pending.append(.smiley(url))
                }
                return
            }
            if src.contains("/system/users/") { return }
            // значки размером с букву (иконки сайтов, смайлики-картинки): внутри строки, а не отдельной большой картинкой
            if let w = Self.dimension(n, "width"), let h = Self.dimension(n, "height"), w <= 64, h <= 64, let url = absolute(src) {
                commitCurrent()
                pending.append(.smiley(url))
                return
            }
            // На экране показываем лёгкую картинку (src), оригинал по ссылке открывается на весь экран
            let original = imageHref.flatMap { absolute($0) }
            if let url = absolute(n.attrs["data-src"] ?? (src.isEmpty ? nil : src)) ?? original {
                flush()
                blocks.append(CBlock(kind: .image(url, original: original == url ? nil : original)))
            }
        case "b", "strong":
            var s = st; s.bold = true
            walkChildren(n, s)
        case "i", "em":
            var s = st; s.italic = true
            walkChildren(n, s)
        case "u":
            var s = st; s.underline = true
            walkChildren(n, s)
        case "a":
            if n.hasClass("b-mention") || n.hasClass("b-user16") {
                var s = st
                s.bold = true
                s.color = Theme.accent
                s.noImages = true
                walkChildren(n, s)
            } else if n.hasClass("b-image") || (n.findFirst { $0.tag == "img" } != nil
                        && n.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                walkChildren(n, st, imageHref: n.attrs["href"])
            } else {
                var s = st
                s.color = Theme.accent
                if let href = n.attrs["href"], let url = absolute(href) { s.link = url }
                walkChildren(n, s)
            }
        case "div", "p", "blockquote":
            if let cols = Self.gridColumns(n) {
                let cellNodes = n.children.filter { $0.tag != "#text" && $0.tag != "br" }
                var cells: [[CBlock]] = []
                for node in cellNodes {
                    var sub = CommentRenderer()
                    sub.walk(node, CommentStyle(), imageHref: nil)
                    sub.flush()
                    if !sub.blocks.isEmpty { cells.append(sub.blocks) }
                }
                flush()
                if !cells.isEmpty { blocks.append(CBlock(kind: .grid(columns: cols, cells: cells))) }
            } else if n.hasClass("b-quote") || n.tag == "blockquote" {
                var inner = n.children
                var author: String?
                if let user = n.findFirst({ $0.hasClass("b-user16") }) {
                    author = user.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                    inner.removeAll { $0 === user || ($0.hasClass("quoteable") && $0.contains(user)) }
                } else if let q = n.children.first(where: { $0.hasClass("quoteable") }) {
                    author = q.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                    inner.removeAll { $0 === q }
                }
                var sub = CommentRenderer()
                for c in inner { sub.walk(c, CommentStyle(), imageHref: nil) }
                sub.flush()
                flush()
                blocks.append(CBlock(kind: .quote(author: (author?.isEmpty ?? true) ? nil : author, blocks: sub.blocks)))
            } else if n.hasClass("b-spoiler_block") {
                let titleNode = n.children.first { $0.tag == "span" }
                let title = titleNode?.plainText.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let content = n.children.first { $0.tag == "div" }
                var sub = CommentRenderer()
                for c in (content?.children ?? []) { sub.walk(c, CommentStyle(), imageHref: nil) }
                sub.flush()
                flush()
                blocks.append(CBlock(kind: .spoiler(title: title.isEmpty ? "спойлер" : title, blocks: sub.blocks)))
            } else if n.hasClass("b-spoiler") {
                let title = n.findFirst { $0.tag == "label" }?.plainText.trimmingCharacters(in: .whitespacesAndNewlines) ?? "спойлер"
                let content = n.findFirst { $0.hasClass("inner") } ?? n
                var sub = CommentRenderer()
                for c in content.children where c.tag != "label" { sub.walk(c, CommentStyle(), imageHref: nil) }
                sub.flush()
                flush()
                blocks.append(CBlock(kind: .spoiler(title: title.isEmpty ? "спойлер" : title, blocks: sub.blocks)))
            } else if n.hasClass("b-replies") {
                return
            } else if n.hasClass("b-video") {
                let linkNode = n.findFirst { $0.tag == "a" && $0.hasClass("video-link") }
                    ?? n.findFirst { $0.tag == "a" }
                guard let linkNode, let link = absolute(linkNode.attrs["href"]) else { return }
                let thumb = absolute(linkNode.findFirst { $0.tag == "img" }?.attrs["src"])
                let player = absolute(linkNode.attrs["data-href"])
                let hosting = n.findFirst { $0.hasClass("marker") }?.plainText
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                flush()
                blocks.append(CBlock(kind: .video(thumb: thumb, link: link, player: player, hosting: hosting)))
            } else {
                flush()
                walkChildren(n, st)
                flush()
            }
        case "h1", "h2", "h3", "h4", "h5":
            flush()
            var s = st; s.bold = true
            walkChildren(n, s)
            flush()
        case "ul", "ol":
            flush()
            walkChildren(n, st)
            flush()
        case "li":
            flush()
            appendText("•  ", st)
            walkChildren(n, st)
            flush()
        case "span":
            if n.hasClass("b-spoiler_inline") {
                spoilerCount += 1
                var s = st
                s.link = URL(string: "shikispoiler://\(spoilerCount)")
                s.noImages = true
                walkChildren(n, s)
            } else {
                walkChildren(n, st, imageHref: imageHref)
            }
        case "script", "style", "label":
            return
        default:
            walkChildren(n, st, imageHref: imageHref)
        }
    }
}

extension Comment {
    /// Разбор комментария на блоки; если HTML нет, берём простой текст.
    func makeBlocks() -> [CBlock] {
        if let html = htmlBody, !html.isEmpty {
            let r = CommentRenderer.render(html: html)
            if !r.isEmpty { return r }
        }
        let t = plainBody
        return t.isEmpty ? [] : [CBlock(kind: .text([.text(AttributedString(t))]))]
    }
}

struct CommentBlocksView: View {
    let blocks: [CBlock]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(blocks) { block in
                switch block.kind {
                case .text(let runs):
                    CommentRichText(runs: runs)
                        .frame(maxWidth: .infinity, alignment: .leading)
                case .quote(let author, let inner):
                    AnyView(
                        HStack(alignment: .top, spacing: 10) {
                            Capsule().fill(Theme.accent).frame(width: 3)
                            VStack(alignment: .leading, spacing: 6) {
                                if let author {
                                    Text(author).font(.caption.weight(.bold)).foregroundStyle(Theme.accent)
                                }
                                CommentBlocksView(blocks: inner)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(UIColor.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    )
                case .image(let url, let original):
                    CommentImage(url: url, original: original)
                case .video(let thumb, let link, let player, let hosting):
                    CommentVideo(thumb: thumb, link: link, player: player, hosting: hosting)
                case .spoiler(let title, let inner):
                    SpoilerBlockView(title: title, blocks: inner)
                case .grid(let columns, let cells):
                    CommentGridView(columns: columns, cells: cells)
                }
            }
        }
    }
}
