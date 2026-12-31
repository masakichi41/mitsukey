import AppKit
import CoreServices
import MitsukeyCore

/// 引数の形が変わった非公開関数を呼ぶと本体が落ちるため、動作を確認した macOS でのみ許可する
/// 新しい macOS で動作を確認したら checked を上げる
nonisolated enum PrivateCalls {
    static let checked = 27
    static let isAllowed = ProcessInfo.processInfo.operatingSystemVersion.majorVersion <= checked
}

/// 内蔵の国語辞典から、読みと表記の両方が一致する項目を検索する
/// 公開 API の DCSCopyTextDefinition は「機関」で「からくり」を返すことがあるため使わない
nonisolated enum Dictionary {
    private typealias Active = @convention(c) () -> Unmanaged<CFArray>?
    private typealias Search = @convention(c) (CFTypeRef, CFString, Int, Int) -> Unmanaged<CFArray>?
    private typealias Title = @convention(c) (CFTypeRef) -> Unmanaged<CFString>?
    private typealias Body = @convention(c) (CFTypeRef, Int) -> Unmanaged<CFString>?

    private static let functions: (active: Active, search: Search, title: Title, body: Body)? = {
        guard PrivateCalls.isAllowed else { return nil }
        let library = dlopen(
            "/System/Library/Frameworks/CoreServices.framework/Frameworks/DictionaryServices.framework/DictionaryServices",
            RTLD_NOW)
        func find<T>(_ name: String, _ type: T.Type) -> T? { dlsym(library, name).map { unsafeBitCast($0, to: type) } }
        guard let a = find("DCSGetActiveDictionaries", Active.self),
            let s = find("DCSCopyRecordsForSearchString", Search.self),
            let t = find("DCSRecordGetTitle", Title.self), let b = find("DCSRecordCopyData", Body.self)
        else { return nil }
        return (a, s, t, b)
    }()

    static let queue = DispatchQueue(label: "mitsukey.dictionary", qos: .userInitiated)

    /// 項目の本文（XML）
    static func entries(_ word: Word) -> [String] {
        guard let f = functions else { return [] }
        for d in (f.active()?.takeUnretainedValue() as [AnyObject]?) ?? [] {
            let records = (f.search(d, word.reading as CFString, 0, 100)?.takeRetainedValue() as [AnyObject]?) ?? []
            let hits = records.filter { f.title($0)?.takeUnretainedValue() as String? == word.surface }
            // 1つの項目が、見出しの表記の数だけ重複して返ることがある
            var seen = Set<String>()
            if !hits.isEmpty {
                return hits.compactMap { f.body($0, 0)?.takeRetainedValue() as String? }.filter {
                    seen.insert($0).inserted
                }
            }
        }
        return []
    }
}

/// 選択中の候補の意味を表示する吹き出し
final class NotesPopover {
    private static let delay = 0.55
    /// 吹き出しの矢印と縁に必要な外側の幅
    private static let margin: CGFloat = 13
    private let popover = NSPopover()
    private let text = NotesText(frame: NSRect(x: 0, y: 0, width: 390, height: 120))
    private var turn = 0

    init() {
        popover.behavior = .applicationDefined
        popover.animates = false
        text.drawsBackground = false
        text.isEditable = false
        text.isSelectable = false
        text.textContainerInset = NSSize(width: 21, height: 15)
        text.isVerticallyResizable = true
        // 行の高さは DictionaryText で決めるため、フォントの行間を加えない
        text.textLayoutManager?.usesFontLeading = false
        text.maxSize = NSSize(width: 390, height: CGFloat.greatestFiniteMagnitude)
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.documentView = text
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        // 自動の余白が付くと、スクロール不要な短い文だけが下にずれる
        scroll.automaticallyAdjustsContentInsets = false
        // 背景色を矢印の部分まで塗る
        let back = NotesBackground(
            frame: NSRect(x: 0, y: 0, width: 390 + Self.margin * 2, height: 120 + Self.margin * 2))
        back.addSubview(scroll)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let safe = back.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: safe.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
        ])
        popover.hasFullSizeContent = true
        let controller = NSViewController()
        controller.view = back
        popover.contentViewController = controller
    }

    func hide() {
        turn += 1
        if popover.isShown { popover.close() }
    }

    /// anchor は辞書の項目の有無を受け取り、吹き出しの表示位置を返す
    func follow(_ choice: Choice, height: CGFloat, anchor: @escaping (Bool) -> (NSView, NSRect)?) {
        hide()
        let mine = turn
        // 複数の文節にわたる候補では先頭の語の意味しか出せないため、表示しない
        guard choice.mark == .none, ClauseSplitter.split(choice.words).count == 1,
            let word = choice.words.first(where: { w in w.surface != w.reading && w.reading.count > 0 })
        else { return }
        Dictionary.queue.async {
            let entries = Dictionary.entries(word)
            DispatchQueue.main.async {
                guard self.turn == mine, anchor(!entries.isEmpty) != nil, !entries.isEmpty else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.delay) {
                    guard self.turn == mine, let (view, rect) = anchor(true) else { return }
                    self.text.textStorage?.setAttributedString(DictionaryText.make(entries))
                    self.text.scroll(.zero)
                    let size = NSSize(width: 390 + Self.margin * 2, height: height + Self.margin * 2)
                    // 初回表示では view のサイズが優先されるため、contentSize と揃える
                    self.popover.contentViewController?.view.setFrameSize(size)
                    self.popover.contentSize = size
                    self.popover.show(relativeTo: rect, of: view, preferredEdge: .maxX)
                    self.center(on: view.window)
                }
            }
        }
    }

    /// Apple 日本語入力と同じく、本体は候補ウィンドウの中央に置き、矢印だけを選択行に向ける
    /// 画面の端で本体をずらすための NSPopover の非公開メソッドを使う
    private func center(on panel: NSWindow?) {
        let update = Selector(("_updateAnchorPoint"))
        guard PrivateCalls.isAllowed, let panel, let screen = panel.screen?.visibleFrame,
            let window = popover.contentViewController?.view.window, popover.responds(to: update)
        else { return }
        let height = window.frame.height
        let y = min(max(panel.frame.midY - height / 2, screen.minY), screen.maxY - height)
        window.setFrameOrigin(NSPoint(x: window.frame.minX, y: y))
        popover.perform(update)
    }
}

/// vibrancy が有効だと、番号などの灰色の文字が読めないほど薄くなる
private final class NotesText: NSTextView {
    override var allowsVibrancy: Bool { false }
}

/// ダークモードで白いページに重なっても読めるよう、Apple 日本語入力の吹き出しに近い色を敷く
private final class NotesBackground: NSView {
    override func draw(_ dirtyRect: NSRect) {
        guard effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua else { return }
        NSColor(white: 0.326, alpha: 0.306).setFill()
        bounds.fill()
    }
}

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
