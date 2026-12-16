/// The bytes of a parsed XML document, shared by the origins of its
/// elements.
public final class XMLSourceText: Sendable {
    let bytes: [UInt8]

    init(_ bytes: [UInt8]) { self.bytes = bytes }

    func text(_ r: Range<Int>) -> String { String(decoding: bytes[r], as: UTF8.self) }
}

/// Where a parsed element came from: its bytes, the spans of its
/// attributes, the text between its children, and the element as parsed.
/// `XcodeXML.writePreservingSource` uses it to write an element the code
/// did not change exactly as it was read, and a changed one with the
/// file's own layout (`specs/formats/xcode-xml.md`, Writing changes).
public final class XMLOrigin: Sendable {
    struct AttributeSpan: Sendable {
        /// From the whitespace before the name to the closing quote.
        let whole: Range<Int>
        /// The value between the quotes.
        let value: Range<Int>
    }

    let source: XMLSourceText
    /// The whole element, `<` to the end of its end tag (or `/>`).
    let range: Range<Int>
    /// The whitespace before the element on its line (nil: other content
    /// precedes it on that line).
    let indent: String?
    let attributes: [AttributeSpan]
    /// The whitespace after the last attribute and `>` or `/>`.
    let tail: Range<Int>
    /// The text around the children: before the first, between each two,
    /// after the last (children + 1 entries; empty for `<X/>`).
    let gaps: [Range<Int>]
    /// `</X>`; nil for a self-closing element.
    let endTag: Range<Int>?
    /// The element as parsed (its own origin nil).
    let original: XMLNode

    init(source: XMLSourceText, range: Range<Int>, indent: String?, attributes: [AttributeSpan], tail: Range<Int>,
         gaps: [Range<Int>], endTag: Range<Int>?, original: XMLNode) {
        self.source = source
        self.range = range
        self.indent = indent
        self.attributes = attributes
        self.tail = tail
        self.gaps = gaps
        self.endTag = endTag
        self.original = original
    }
}

extension XcodeXML {
    /// The layout new elements get: the document's own, read from the
    /// parsed elements (Xcode's when nothing says otherwise).
    struct Layout {
        var unit = "   "
        var attributesOnOwnLines = true
        var separator = " = "
        var newlines = true
        var selfClosesEmpty = false
    }

    /// Writes a document read by `parse`, keeping the bytes of every
    /// element the code did not change, and for the changed ones their
    /// attribute order and spacing, the text between children (comments
    /// too) and the end tags; new elements and attributes take the
    /// document's layout. A tree that was not parsed is written as
    /// `write` does. An unchanged document gives back its exact text.
    public static func writePreservingSource(_ root: XMLNode) -> String {
        guard let o = root.origin else { return write(root) }
        let w = PreservingWriter(layout: layout(of: root))
        let body = w.emit(root, indent: o.indent ?? "")
        return o.source.text(0..<o.range.lowerBound) + body + o.source.text(o.range.upperBound..<o.source.bytes.count)
    }

    static func layout(of root: XMLNode) -> Layout {
        var l = Layout()
        var sawAttribute = false, sawUnit = false, sawGap = false
        var selfClosed = 0, endTagged = 0
        func visit(_ n: XMLNode, parentIndent: String?) {
            guard let o = n.origin else { return }
            if !sawAttribute, let a = o.attributes.first, let name = n.attributes.first?.name {
                sawAttribute = true
                let lead = o.source.text(a.whole.lowerBound..<(a.value.lowerBound - 1))
                l.attributesOnOwnLines = lead.contains("\n")
                let afterSpace = lead.drop { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" }
                l.separator = String(afterSpace.dropFirst(name.count))
            }
            if !sawUnit, let p = parentIndent, let me = o.indent, me.count > p.count, me.hasPrefix(p) {
                sawUnit = true
                l.unit = String(me.dropFirst(p.count))
            }
            if !sawGap, let g = o.gaps.first, !n.children.isEmpty {
                sawGap = true
                l.newlines = o.source.text(g).contains("\n")
            }
            if n.children.isEmpty, n.text == nil {
                if o.endTag == nil { selfClosed += 1 } else { endTagged += 1 }
            }
            for c in n.children { visit(c, parentIndent: o.indent) }
        }
        visit(root, parentIndent: nil)
        // Empty elements as most of the file writes them (Xcode: end tags).
        l.selfClosesEmpty = selfClosed > endTagged
        return l
    }

    /// Attribute-value escaping for a value quoted with `quote`.
    static func escape(_ s: String, quote: Character) -> String {
        let e = escape(s)
        return quote == "'" ? e.replacingOccurrences(of: "'", with: "&apos;").replacingOccurrences(of: "&quot;", with: "\"") : e
    }
}

/// `XcodeXML.writePreservingSource`'s element writer.
struct PreservingWriter {
    let layout: XcodeXML.Layout

    /// The indentation a gap leaves for the element after it (nil: the
    /// element follows other content on its line).
    static func indent(after gap: String) -> String? {
        guard let nl = gap.lastIndex(of: "\n") else { return nil }
        let rest = gap[gap.index(after: nl)...]
        return rest.allSatisfy { $0 == " " || $0 == "\t" } ? String(rest) : nil
    }

    func emit(_ node: XMLNode, indent: String?) -> String {
        guard let o = node.origin else { return fresh(node, indent: indent ?? "") }
        // Moved to another depth: its old bytes would be indented wrongly.
        if let indent, let was = o.indent, indent != was { return fresh(node, indent: indent) }
        if node == o.original { return o.source.text(o.range) }
        let mine = o.indent ?? indent ?? ""
        guard node.text == o.original.text else { return fresh(node, indent: mine) }
        let hasContent = !node.children.isEmpty || node.text != nil
        var out = startTag(node, o, indent: mine, open: hasContent || o.endTag != nil)
        guard let endTag = o.endTag else {
            // `<X/>` that gained children.
            guard hasContent else { return out }
            let childIndent = mine + layout.unit
            for c in node.children { out += newGap(childIndent) + emit(c, indent: layout.newlines ? childIndent : nil) }
            return out + newGap(mine) + "</" + node.name + ">"
        }
        let src = o.source
        let orig = o.original.children
        let match = Self.match(node.children, to: orig)
        let siblingGap = orig.count >= 2 ? src.text(o.gaps[orig.count - 1]) : orig.count == 1 ? src.text(o.gaps[0]) : newGap(mine + layout.unit)
        var prev = -1
        for (i, c) in node.children.enumerated() {
            let gap: String
            if let k = match[i], k == prev + 1 {
                gap = src.text(o.gaps[k])
            } else if i == 0 {
                gap = orig.isEmpty ? newGap(mine + layout.unit) : src.text(o.gaps[0])
            } else {
                gap = siblingGap
            }
            // A rebuilt child equal to a parsed one is written as that one.
            let same = match[i].map { orig[$0] }.flatMap { c.origin == nil && $0 == c ? $0 : nil }
            out += gap + emit(same ?? c, indent: Self.indent(after: gap))
            prev = match[i] ?? -2
        }
        if !orig.isEmpty || node.children.isEmpty {
            out += src.text(o.gaps[orig.count])
        } else {
            out += newGap(mine)
        }
        return out + src.text(endTag)
    }

    /// Pairs each child with the parsed child it is: the same element, else
    /// the first unpaired one with the same content.
    static func match(_ children: [XMLNode], to orig: [XMLNode]) -> [Int?] {
        var used = Set<Int>()
        var out: [Int?] = children.map { c in
            guard let co = c.origin, let k = orig.firstIndex(where: { $0.origin === co }), !used.contains(k) else { return nil }
            used.insert(k)
            return k
        }
        for i in out.indices where out[i] == nil {
            let after = out[..<i].compactMap { $0 }.last ?? -1
            let pick = orig.indices.first { $0 > after && !used.contains($0) && orig[$0] == children[i] }
                ?? orig.indices.first { !used.contains($0) && orig[$0] == children[i] }
            if let pick { used.insert(pick); out[i] = pick }
        }
        return out
    }

    func newGap(_ indent: String) -> String { layout.newlines ? "\n" + indent : "" }

    /// The start tag: the parsed bytes when the attributes are the same;
    /// otherwise each kept attribute as it was written, a changed value in
    /// its old place and quotes, and new attributes in the file's layout.
    func startTag(_ node: XMLNode, _ o: XMLOrigin, indent: String, open: Bool) -> String {
        let src = o.source
        var tail = src.text(o.tail)
        if open, o.endTag == nil { tail = tail.replacingOccurrences(of: "/>", with: ">") }
        let was = o.original.attributes
        if was.count == node.attributes.count, zip(was, node.attributes).allSatisfy({ $0.name == $1.name && $0.value == $1.value }) {
            return src.text(o.range.lowerBound..<o.tail.lowerBound) + tail
        }
        var out = "<" + node.name
        let newLead: String
        if let last = o.attributes.last {
            let lead = src.text(last.whole)
            newLead = String(lead.prefix { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" })
        } else {
            newLead = layout.attributesOnOwnLines ? "\n" + indent + layout.unit : " "
        }
        for a in node.attributes {
            if let j = was.firstIndex(where: { $0.name == a.name }), j < o.attributes.count {
                let span = o.attributes[j]
                if was[j].value == a.value {
                    out += src.text(span.whole)
                } else {
                    let quote = Character(UnicodeScalar(src.bytes[span.value.lowerBound - 1]))
                    out += src.text(span.whole.lowerBound..<span.value.lowerBound) + XcodeXML.escape(a.value, quote: quote)
                        + src.text(span.value.upperBound..<span.whole.upperBound)
                }
            } else {
                out += newLead + a.name + layout.separator + "\"" + XcodeXML.escape(a.value) + "\""
            }
        }
        return out + tail
    }

    /// An element with no source (or moved), in the document's layout.
    func fresh(_ node: XMLNode, indent: String) -> String {
        var out = "<" + node.name
        for a in node.attributes {
            out += (layout.attributesOnOwnLines ? "\n" + indent + layout.unit : " ") + a.name + layout.separator + "\"" + XcodeXML.escape(a.value) + "\""
        }
        if node.children.isEmpty, node.text == nil, layout.selfClosesEmpty { return out + "/>" }
        out += ">"
        if let text = node.text { out += (layout.newlines ? "\n" : "") + XcodeXML.escapeText(text) }
        let childIndent = indent + layout.unit
        for c in node.children { out += newGap(childIndent) + fresh(c, indent: childIndent) }
        return out + newGap(indent) + "</" + node.name + ">"
    }
}
