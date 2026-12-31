import AppKit

/// 辞書の項目（XML）から用例や注記を省き、Apple 日本語入力と同じ体裁に整形する
struct DictionaryText {
    private static let hidden: Set<String> = ["pr", "eg", "note", "xrgBlock", "subEntryBlock", "gg", "infg"]
    private static let ink = NSColor(name: nil) {
        $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .white : .black
    }
    /// 灰色の背景でも読めるよう、固定の灰色ではなく文字色を薄くして使う
    private static let gray = NSColor(name: nil) {
        ($0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor.white : .black).withAlphaComponent(0.55)
    }

    /// 見出し、「一（名）」のような品詞の行、語義
    private enum Row { case head, label, item }
    private let out = NSMutableAttributedString()
    private var last: Row?
    private var style = NSParagraphStyle()
    /// 番号だけを出力し、語義がまだ続いていない
    private var isNumberOnly = false

    static func make(_ entries: [String]) -> NSAttributedString {
        var text = DictionaryText()
        for e in entries { if let root = try? XMLDocument(xmlString: e, options: []).rootElement() { text.walk(root) } }
        return text.out
    }

    private mutating func walk(_ node: XMLElement) {
        for case let e as XMLElement in node.children ?? [] {
            let kinds = Self.kinds(e)
            if !kinds.isDisjoint(with: Self.hidden) { continue }
            if kinds.contains("hg") {
                start(.head)
                add(e, "hw", Self.font(13, bold: true))
                add(e, "vg", Self.font(11), Self.gray)
                add(e, "fg", Self.font(12))
            } else if kinds.contains("x_xdh") {
                isNumberOnly = Self.find(e, "sn").first.map { !Self.kinds($0).contains("x_rrbg") } ?? false
                start(isNumberOnly ? .item : .label)
                label(e)
            } else if kinds.contains("msDict") {
                let number = (e.children ?? []).compactMap { $0 as? XMLElement }.first { Self.kinds($0).contains("sn") }
                let meanings = Self.find(e, "df").map { Self.plain($0) }.filter { !$0.isEmpty }
                // 成句への参照だけの項目は、用例を省くと空になる
                if number == nil, meanings.isEmpty { continue }
                if number != nil || !isNumberOnly { start(.item, indent: 11) }
                if let number { add(Self.plain(number), Self.font(11), Self.gray) }
                let source = Self.find(e, "etym").map { Self.plain($0) }.joined()
                if !source.isEmpty {
                    add(
                        (out.string.hasSuffix("\n") ? "" : " ") + source,
                        NSFontManager.shared.convert(.boldSystemFont(ofSize: 11), toHaveTrait: .italicFontMask))
                }
                for m in meanings { add((isAtLineStart ? "" : source.isEmpty ? " " : "") + m, Self.font(11)) }
                isNumberOnly = false
            } else {
                walk(e)
            }
        }
    }

    /// 例: 「一（名）」「二（形動）文ナリ」
    private mutating func label(_ e: XMLElement) {
        let kinds = Self.kinds(e)
        if kinds.contains("sn") {
            kinds.contains("x_rrbg")
                ? out.append(Self.box(Self.plain(e), isFilled: true, style))
                : add(Self.plain(e), Self.font(11), Self.gray)
        } else if kinds.contains("posg") {
            add((isAtLineStart ? "" : " ") + Self.plain(e), Self.font(10, bold: true), Self.gray)
        } else if kinds.contains("lbl") {
            add(" ", Self.font(10))
            out.append(Self.box(Self.plain(e), isFilled: false, style))
        } else if kinds.contains("sy") {
            Self.find(e, "lbl").forEach { label($0) }
            add(" " + Self.plain(e, without: ["lbl"]), Self.font(10, bold: true))
        } else {
            for case let x as XMLElement in e.children ?? [] { label(x) }
        }
    }

    // MARK: 行

    private var isAtLineStart: Bool { out.length == 0 || out.string.hasSuffix("\n") }

    /// 行の高さと段落の間隔は Apple 日本語入力に合わせる
    private mutating func start(_ row: Row, indent: CGFloat = 0) {
        let p = NSMutableParagraphStyle()
        p.firstLineHeadIndent = row == .label ? 2 : indent
        p.headIndent = p.firstLineHeadIndent + 11
        p.minimumLineHeight = row == .head ? 18.2 : 15.4
        p.maximumLineHeight = p.minimumLineHeight
        p.paragraphSpacingBefore =
            switch (last, row) {
            case (nil, _): 0
            case (_, .head): 9.8
            case (.head, _): 8.6
            case (.label, .item): 3.4
            case (_, .label): 9.4
            default: 7.3
            }
        if out.length > 0 {
            out.append(NSAttributedString(string: "\n", attributes: [.font: Self.font(11), .paragraphStyle: style]))
        }
        style = p
        last = row
    }

    private func add(_ s: String, _ font: NSFont, _ color: NSColor = ink) {
        out.append(
            NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style]))
    }

    private func add(_ e: XMLElement, _ kind: String, _ font: NSFont, _ color: NSColor = ink) {
        for x in Self.find(e, kind) {
            let t = Self.plain(x)
            if !t.isEmpty { add((isAtLineStart ? "" : " ") + t, font, color) }
        }
    }

    // MARK: 部品

    private static func kinds(_ e: XMLElement) -> Set<String> {
        Set((e.attribute(forName: "class")?.stringValue ?? "").split(separator: " ").map(String.init))
    }

    private static func find(_ e: XMLElement, _ kind: String) -> [XMLElement] {
        (e.children ?? []).compactMap { $0 as? XMLElement }.flatMap { x in
            let k = kinds(x)
            return k.contains(kind) ? [x] : k.isDisjoint(with: hidden) && !k.contains("msDict") ? find(x, kind) : []
        }
    }

    /// ふりがなと注記を除いた文字列
    private static func plain(_ e: XMLElement, without: Set<String> = []) -> String {
        func text(_ n: XMLNode) -> String {
            guard let e = n as? XMLElement else { return n.stringValue ?? "" }
            let k = kinds(e)
            return k.isDisjoint(with: without) && (k.contains("gg") || k.isDisjoint(with: hidden))
                ? (e.children ?? []).map(text).joined() : ""
        }
        return (e.children ?? []).map(text).joined().replacingOccurrences(of: "\n", with: "").replacingOccurrences(
            of: " 】", with: "】"
        ).trimmingCharacters(in: .whitespaces)
    }

    private static func font(_ size: CGFloat, bold: Bool = false) -> NSFont {
        let base =
            NSFont(name: bold ? "HiraKakuProN-W6" : "HiraKakuProN-W3", size: size)
            ?? .systemFont(ofSize: size, weight: bold ? .semibold : .regular)
        // 句読点や括弧の余白を詰める（字形を置き換える方式では《》が «» になる）
        let packed = base.fontDescriptor.addingAttributes([
            .featureSettings: [
                [
                    NSFontDescriptor.FeatureKey.typeIdentifier: kTextSpacingType,
                    .selectorIdentifier: kAltProportionalTextSelector,
                ]
            ]
        ])
        return NSFont(descriptor: packed, size: size) ?? base
    }

    /// 「一」は塗りつぶし、「文」は枠線のみの四角にする
    private static func box(_ text: String, isFilled: Bool, _ style: NSParagraphStyle) -> NSAttributedString {
        let image = NSImage(size: NSSize(width: 13, height: 14), flipped: false) { r in
            let path = NSBezierPath(roundedRect: isFilled ? r : r.insetBy(dx: 0.5, dy: 0.5), xRadius: 2, yRadius: 2)
            gray.set()
            isFilled ? path.fill() : path.stroke()
            let s = NSAttributedString(
                string: text, attributes: [.font: font(isFilled ? 10 : 9, bold: isFilled), .foregroundColor: gray])
            let n = s.size()
            NSGraphicsContext.current?.compositingOperation = isFilled ? .destinationOut : .sourceOver
            s.draw(at: NSPoint(x: r.midX - n.width / 2, y: r.midY - n.height / 2))
            return true
        }
        let a = NSTextAttachment()
        a.image = image
        a.bounds = NSRect(x: 0, y: -3, width: 13, height: 14)
        let out = NSMutableAttributedString(attachment: a)
        out.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: out.length))
        return out
    }
}
