import Foundation

/// Lightweight, pure-Swift HTML5 DOM parser with zero external dependencies.
/// Handles tags, attributes, void elements, comments, script/style raw text, and HTML entities.
final class HTMLNode {
    let tag: String // lowercase tag name, "#document", or "#text"
    let attributes: [String: String]
    let textContent: String
    weak var parent: HTMLNode?
    private(set) var children: [HTMLNode] = []
    fileprivate var idIndex: [String: HTMLNode]?

    init(tag: String, attributes: [String: String] = [:], textContent: String = "") {
        self.tag = tag
        self.attributes = attributes
        self.textContent = textContent
    }

    func append(_ child: HTMLNode) {
        child.parent = self
        children.append(child)
    }

    var id: String { attributes["id"] ?? "" }

    func hasClass(_ name: String) -> Bool {
        guard let raw = attributes["class"], !raw.isEmpty, !name.isEmpty else { return false }
        let rawUTF8 = raw.utf8
        let targetLen = name.utf8.count
        var i = rawUTF8.startIndex
        let end = rawUTF8.endIndex
        while i < end {
            while i < end && HTMLDocument.isASCIIWhitespace(rawUTF8[i]) { rawUTF8.formIndex(after: &i) }
            let start = i
            var len = 0
            while i < end && !HTMLDocument.isASCIIWhitespace(rawUTF8[i]) {
                rawUTF8.formIndex(after: &i)
                len += 1
            }
            if len == targetLen && rawUTF8[start..<i].elementsEqual(name.utf8) { return true }
        }
        return false
    }

    func attr(_ name: String) -> String {
        if let direct = attributes[name] { return direct }
        let lowered = HTMLDocument.asciiLowercased(name)
        return lowered == name ? "" : (attributes[lowered] ?? "")
    }

    func hasAttr(_ name: String) -> Bool {
        if attributes[name] != nil { return true }
        let lowered = HTMLDocument.asciiLowercased(name)
        return lowered != name && attributes[lowered] != nil
    }

    /// Collapsed whitespace text matching DOM `.text()` behavior.
    var text: String {
        var buffer = ""
        collectText(into: &buffer, preserveBreaks: false)
        return normalizeSpaces(buffer)
    }

    /// Text preserving `<br>` tags as explicit newlines (for gallery comments).
    var textWithLineBreaks: String {
        var buffer = ""
        collectText(into: &buffer, preserveBreaks: true)
        let lines = buffer.components(separatedBy: "\n").map { normalizeSpaces($0) }
        return lines.joined(separator: "\n")
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let blockSeparatorTags: Set<String> = [
        "div", "td", "th", "tr", "p", "li", "dd", "dt", "br",
        "h1", "h2", "h3", "h4", "h5", "h6",
        "section", "article", "header", "footer", "nav", "aside", "blockquote"
    ]

    private func collectText(into buffer: inout String, preserveBreaks: Bool) {
        if tag == "#text" {
            buffer.append(textContent)
            return
        }
        if tag == "script" || tag == "style" { return }
        if preserveBreaks && tag == "br" {
            buffer.append("\n")
            return
        }
        let isBlock = Self.blockSeparatorTags.contains(tag)
        if isBlock && !buffer.isEmpty && buffer.last != " " && buffer.last != "\n" {
            buffer.append(" ")
        }
        for child in children {
            child.collectText(into: &buffer, preserveBreaks: preserveBreaks)
        }
        if isBlock && !buffer.isEmpty && buffer.last != " " && buffer.last != "\n" {
            buffer.append(" ")
        }
    }

    private func normalizeSpaces(_ raw: String) -> String {
        var result = ""
        result.reserveCapacity(raw.count)
        var lastWasSpace = true
        for ch in raw {
            if ch.isWhitespace {
                if !lastWasSpace {
                    result.append(" ")
                    lastWasSpace = true
                }
            } else {
                result.append(ch)
                lastWasSpace = false
            }
        }
        if result.last == " " { result.removeLast() }
        return result
    }

    // MARK: - Query Helpers

    func first(where predicate: (HTMLNode) -> Bool) -> HTMLNode? {
        for child in children {
            if child.tag != "#text", predicate(child) { return child }
            if let found = child.first(where: predicate) { return found }
        }
        return nil
    }

    func all(where predicate: (HTMLNode) -> Bool) -> [HTMLNode] {
        var result: [HTMLNode] = []
        collectAll(where: predicate, into: &result)
        return result
    }

    private func collectAll(where predicate: (HTMLNode) -> Bool, into result: inout [HTMLNode]) {
        for child in children {
            if child.tag != "#text", predicate(child) {
                result.append(child)
            }
            child.collectAll(where: predicate, into: &result)
        }
    }

    func byId(_ id: String) -> HTMLNode? {
        if let index = idIndex {
            return index[id]
        }
        return first { $0.id == id }
    }

    func first(class className: String) -> HTMLNode? {
        first { $0.hasClass(className) }
    }

    func all(class className: String) -> [HTMLNode] {
        all { $0.hasClass(className) }
    }

    func first(tag tagName: String) -> HTMLNode? {
        let lower = HTMLDocument.asciiLowercased(tagName)
        return first { $0.tag == lower }
    }

    func all(tag tagName: String) -> [HTMLNode] {
        let lower = HTMLDocument.asciiLowercased(tagName)
        return all { $0.tag == lower }
    }
}

enum HTMLDocument {
    private static let voidTags: Set<String> = [
        "area", "base", "br", "col", "embed", "hr", "img", "input",
        "link", "meta", "param", "source", "track", "wbr"
    ]

    private static let skipWhitespaceParents: Set<String> = [
        "#document", "html", "head", "table", "tbody", "thead", "tfoot",
        "tr", "colgroup", "ul", "ol", "select"
    ]

    private static let autoCloseSiblings: [String: Set<String>] = [
        "tr": ["tr", "td", "th"],
        "td": ["td", "th"],
        "th": ["td", "th"],
        "li": ["li"],
        "option": ["option"],
        "p": ["p"]
    ]

    @inline(__always)
    static func isASCIIWhitespace(_ b: UInt8) -> Bool {
        b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D || b == 0x0C
    }

    @inline(__always)
    static func asciiLowercased(_ input: String) -> String {
        guard input.utf8.contains(where: { $0 >= 0x41 && $0 <= 0x5A }) else { return input }
        return String(decoding: input.utf8.map { ($0 >= 0x41 && $0 <= 0x5A) ? ($0 &+ 32) : $0 }, as: UTF8.self)
    }

    static func parse(_ html: String) -> HTMLNode {
        var mutable = html
        if let result = mutable.withUTF8({ parseBuffer($0) }) { return result }
        let bytes = Array(html.utf8)
        return bytes.withUnsafeBufferPointer { parseBuffer($0)! }
    }

    private static func parseBuffer(_ bytes: UnsafeBufferPointer<UInt8>) -> HTMLNode? {
        let root = HTMLNode(tag: "#document")
        var idIndex: [String: HTMLNode] = [:]
        var stack: [HTMLNode] = [root]
        stack.reserveCapacity(32)

        let n = bytes.count
        var i = 0

        @inline(__always)
        func slice(_ start: Int, _ end: Int) -> String {
            start < end ? String(decoding: UnsafeBufferPointer(rebasing: bytes[start..<end]), as: UTF8.self) : ""
        }

        @inline(__always)
        func sliceLowerASCII(_ start: Int, _ end: Int) -> String {
            guard start < end else { return "" }
            let raw = slice(start, end)
            return asciiLowercased(raw)
        }

        @inline(__always)
        func isTagNameChar(_ b: UInt8) -> Bool {
            (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) ||
            (b >= 0x30 && b <= 0x39) || b == 0x2D || b == 0x5F || b == 0x3A
        }

        while i < n {
            if bytes[i] == 0x3C { // '<'
                // Comment <!-- ... -->
                if i + 3 < n && bytes[i + 1] == 0x21 && bytes[i + 2] == 0x2D && bytes[i + 3] == 0x2D {
                    i += 4
                    while i + 2 < n {
                        if bytes[i] == 0x2D && bytes[i + 1] == 0x2D && bytes[i + 2] == 0x3E {
                            i += 3
                            break
                        }
                        i += 1
                    }
                    continue
                }
                // Doctype or declaration <! ... > or <? ... >
                if i + 1 < n && (bytes[i + 1] == 0x21 || bytes[i + 1] == 0x3F) {
                    i += 2
                    while i < n && bytes[i] != 0x3E { i += 1 }
                    if i < n { i += 1 }
                    continue
                }
                // Closing tag </tag>
                if i + 1 < n && bytes[i + 1] == 0x2F {
                    i += 2
                    let nameStart = i
                    while i < n && isTagNameChar(bytes[i]) { i += 1 }
                    let name = sliceLowerASCII(nameStart, i)
                    while i < n && bytes[i] != 0x3E { i += 1 }
                    if i < n { i += 1 }
                    if !name.isEmpty {
                        if let idx = stack.lastIndex(where: { $0.tag == name }), idx > 0 {
                            stack.removeSubrange(idx...)
                        }
                    }
                    continue
                }
                // Opening tag <tag ...>
                if i + 1 < n && isTagNameChar(bytes[i + 1]) {
                    i += 1
                    let nameStart = i
                    while i < n && isTagNameChar(bytes[i]) { i += 1 }
                    let tagName = sliceLowerASCII(nameStart, i)

                    var attrs: [String: String] = [:]
                    var selfClosing = false

                    while i < n {
                        while i < n && isASCIIWhitespace(bytes[i]) { i += 1 }
                        if i >= n { break }
                        if bytes[i] == 0x3E { // '>'
                            i += 1
                            break
                        }
                        if bytes[i] == 0x2F { // '/'
                            selfClosing = true
                            i += 1
                            if i < n && bytes[i] == 0x3E {
                                i += 1
                                break
                            }
                            continue
                        }
                        // Attribute name
                        let attrStart = i
                        while i < n && !isASCIIWhitespace(bytes[i]) && bytes[i] != 0x3D && bytes[i] != 0x3E && bytes[i] != 0x2F {
                            i += 1
                        }
                        let attrName = sliceLowerASCII(attrStart, i)
                        while i < n && isASCIIWhitespace(bytes[i]) { i += 1 }
                        var attrVal = ""
                        if i < n && bytes[i] == 0x3D { // '='
                            i += 1
                            while i < n && isASCIIWhitespace(bytes[i]) { i += 1 }
                            if i < n && (bytes[i] == 0x22 || bytes[i] == 0x27) {
                                let quote = bytes[i]
                                i += 1
                                let valStart = i
                                while i < n && bytes[i] != quote { i += 1 }
                                attrVal = decodeEntities(slice(valStart, i))
                                if i < n { i += 1 }
                            } else {
                                let valStart = i
                                while i < n && !isASCIIWhitespace(bytes[i]) && bytes[i] != 0x3E { i += 1 }
                                attrVal = decodeEntities(slice(valStart, i))
                            }
                        }
                        if !attrName.isEmpty {
                            attrs[attrName] = attrVal
                        }
                    }

                    // Implicitly close sibling tags like <td><td> or <tr><tr>
                    if let closers = autoCloseSiblings[tagName] {
                        while stack.count > 1 && closers.contains(stack.last!.tag) {
                            stack.removeLast()
                        }
                    }

                    let node = HTMLNode(tag: tagName, attributes: attrs)
                    stack.last?.append(node)
                    if let nodeId = attrs["id"], !nodeId.isEmpty, idIndex[nodeId] == nil {
                        idIndex[nodeId] = node
                    }

                    if tagName == "script" || tagName == "style" {
                        let rawStart = i
                        let closeNeedle = Array("</\(tagName)".utf8)
                        var foundEnd = n
                        while i < n {
                            if bytes[i] == 0x3C && i + closeNeedle.count <= n {
                                var matches = true
                                for k in 0..<closeNeedle.count {
                                    let b = bytes[i + k]
                                    let lower = (b >= 0x41 && b <= 0x5A) ? (b + 32) : b
                                    if lower != closeNeedle[k] {
                                        matches = false
                                        break
                                    }
                                }
                                if matches {
                                    foundEnd = i
                                    i += closeNeedle.count
                                    while i < n && bytes[i] != 0x3E { i += 1 }
                                    if i < n { i += 1 }
                                    break
                                }
                            }
                            i += 1
                        }
                        if foundEnd > rawStart {
                            node.append(HTMLNode(tag: "#text", textContent: slice(rawStart, foundEnd)))
                        }
                    } else if !selfClosing && !voidTags.contains(tagName) {
                        stack.append(node)
                    }
                    continue
                }
            }

            // Text node
            let textStart = i
            i += 1
            while i < n && bytes[i] != 0x3C { i += 1 }
            var allWS = true
            var k = textStart
            while k < i {
                if !isASCIIWhitespace(bytes[k]) {
                    allWS = false
                    break
                }
                k += 1
            }
            if allWS {
                if let parent = stack.last, !skipWhitespaceParents.contains(parent.tag) {
                    parent.append(HTMLNode(tag: "#text", textContent: " "))
                }
            } else {
                stack.last?.append(HTMLNode(tag: "#text", textContent: decodeEntities(slice(textStart, i))))
            }
        }

        root.idIndex = idIndex
        return root
    }

    static func decodeEntities(_ input: String) -> String {
        guard input.contains("&") else { return input }
        var output = ""
        output.reserveCapacity(input.count)
        var idx = input.startIndex
        while idx < input.endIndex {
            let ch = input[idx]
            if ch == "&" {
                let next = input.index(after: idx)
                let limit = input.index(next, offsetBy: 12, limitedBy: input.endIndex) ?? input.endIndex
                if let semi = input[next..<limit].firstIndex(of: ";") {
                    let entity = String(input[next..<semi])
                    if let decoded = decodeSingleEntity(entity) {
                        output.append(decoded)
                        idx = input.index(after: semi)
                        continue
                    }
                }
            }
            output.append(ch)
            idx = input.index(after: idx)
        }
        return output
    }

    private static func decodeSingleEntity(_ entity: String) -> String? {
        if entity.hasPrefix("#x") || entity.hasPrefix("#X") {
            let hex = entity.dropFirst(2)
            if let code = UInt32(hex, radix: 16), let scalar = UnicodeScalar(code) {
                return String(scalar)
            }
            return nil
        }
        if entity.hasPrefix("#") {
            let dec = entity.dropFirst(1)
            if let code = UInt32(dec, radix: 10), let scalar = UnicodeScalar(code) {
                return String(scalar)
            }
            return nil
        }
        switch entity {
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos", "#39": return "'"
        case "nbsp": return " "
        case "ndash": return "–"
        case "mdash": return "—"
        case "hellip": return "…"
        case "copy": return "©"
        case "reg": return "®"
        case "middot": return "·"
        case "times": return "×"
        case "hearts": return "♥"
        case "star": return "★"
        default: return nil
        }
    }
}
