import AppKit
import InputMethodKit
import MitsukeyCore
import MitsukeyLink

// 使い方: Mitsukey.app/Contents/MacOS/Mitsukey --replay <場面のファイル>
// 環境変数 WORDS を指定すると、システム設定のユーザ辞書も読み込む
//
// 場面のファイルは1行に「名前<TAB>手順」で、# で始まる行は読み飛ばす
// 手順は空白で区切り、次のものを並べる
//   t:<文字列>       1文字ずつ打つ（間隔は gap）
//   gap:<ミリ秒>     t: の打鍵の間隔（初期値 90）
//   w:<ミリ秒>       待つ
//   ctx:<文字列>     入力欄にある文字列を設定し、末尾にカーソルを置く
//   sel:<位置>,<長さ> 入力欄の選択範囲
//   <キー>           SP RET TAB BS ESC L R D U PGUP PGDN HOME END F6〜F10 KANA か1文字
//                    S- C- O- を前に付けると shift、control、option を押す
//                    ! を前に付けると、前の操作から間を空けずに押す
//   EISU             英数キー（確定して ABC に切り替わった状態にする）
//   STAP             shift だけを押して離す
//   TAKEN MUTE NOMARK  アプリ側の特殊な挙動（press(named:) のコメントを参照）
// 上記以外で「:」を含む手順は読み飛ばす
//
// 出力は1行に「経過ミリ秒<TAB>直前のキー<TAB>種類<TAB>内容」で、種類は
// 場面、表示（未確定文字列）、確定、候補、命令（IME が処理しなかったキー）、本文、遅い打鍵、不明

/// 画面を使わずに InputController へキー入力を送り、クライアントへの表示と確定を出力する
final class Replay {
    private let client = FakeClient()
    private var controller: InputController!
    private var began = DispatchTime.now(), last = "-"
    private var isABC = false

    static func run(_ path: String) {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            print("場面を読めません: \(path)")
            exit(2)
        }
        // 実行する Mac の設定に結果が左右されないよう、数字と句読点の設定を固定する
        UserDefaults.standard.setVolatileDomain(
            UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain).merging([
                Switch.digitsFromApple.key: false, Switch.punctuationFromApple.key: false,
            ]) { $1 }, forName: UserDefaults.argumentDomain)
        // WORDS=1 の場合は、システム設定のユーザ辞書も読み込む
        if ProcessInfo.processInfo.environment["WORDS"] != nil { Shared.words.open() }
        while ProcessInfo.processInfo.environment["WORDS"] != nil, Shared.words.words.isEmpty {
            RunLoop.main.run(until: .now + 0.05)
        }
        var settings = Settings.link
        settings.learns = false
        Shared.engine.start(settings)
        Composer.prepare()
        let replay = Replay()
        Task {
            while !Shared.engine.isReady { try? await Task.sleep(for: .milliseconds(20)) }
            for line in text.split(separator: "\n") where !line.hasPrefix("#") {
                let f = line.split(separator: "\t", maxSplits: 1).map(String.init)
                if f.count == 2 { await replay.play(f[0], f[1]) }
            }
            exit(0)
        }
        RunLoop.main.run()
    }

    private func note(_ kind: String, _ text: String) {
        print(
            String(format: "%.0f", Double(DispatchTime.now().uptimeNanoseconds - began.uptimeNanoseconds) / 1e6), last,
            kind, text, separator: "\t")
    }

    private func play(_ name: String, _ steps: String) async {
        Shared.last = []
        Shared.context = ("", "")
        makeController()
        client.note = { [weak self] in self?.note($0, $1) }
        client.reset()
        began = .now()
        last = "-"
        isABC = false
        note("場面", name + "\t" + steps)
        var gap = 90.0
        func sleep(_ ms: Double) async { try? await Task.sleep(for: .microseconds(Int(ms * 1000))) }
        for raw in steps.split(separator: " ").map(String.init) {
            if raw.hasPrefix("t:") {
                for c in raw.dropFirst(2) {
                    await sleep(gap)
                    last = String(c)
                    press(c)
                }
            } else if raw.hasPrefix("gap:") {
                gap = Double(raw.dropFirst(4)) ?? gap
            } else if raw.hasPrefix("w:") {
                await sleep(Double(raw.dropFirst(2)) ?? 0)
            } else if raw.hasPrefix("ctx:") {
                client.text = NSMutableString(string: String(raw.dropFirst(4)))
                client.selection = NSRange(location: client.text.length, length: 0)
            } else if raw.hasPrefix("sel:") {
                let v = raw.dropFirst(4).split(separator: ",").compactMap { Int($0) }
                guard v.count == 2 else {
                    note("不明", raw)
                    continue
                }
                client.selection = NSRange(location: v[0], length: v[1])
            } else if raw.contains(":") || raw == "classes" {
                continue
            } else {
                await sleep(raw.hasPrefix("!") ? 30 : 280)
                let key = raw.hasPrefix("!") ? String(raw.dropFirst()) : raw
                last = key
                press(named: key)
                await sleep(120)
            }
        }
        await sleep(300)
        last = "後始末"
        controller.commitComposition(client)
        note("本文", client.text as String)
    }

    private func makeController() {
        controller = InputController(server: nil, delegate: nil, client: nil)
        controller.prepareForReplay(client) { [weak self] in self?.note("候補", $0) }
    }

    // MARK: キーイベントの生成

    private static let codes: [String: UInt16] = [
        "SP": KeyCode.space, "RET": KeyCode.return, "TAB": KeyCode.tab, "BS": KeyCode.delete, "ESC": KeyCode.escape,
        "L": KeyCode.left, "R": KeyCode.right, "D": KeyCode.down, "U": KeyCode.up, "PGUP": KeyCode.pageUp,
        "PGDN": KeyCode.pageDown, "HOME": KeyCode.home, "END": KeyCode.end,
        "F6": KeyCode.f6, "F7": KeyCode.f7, "F8": KeyCode.f8, "F9": KeyCode.f9, "F10": KeyCode.f10,
        "KANA": KeyCode.kana,
    ]
    /// US 配列の文字キーを、キーコードの順に並べる
    private static let letters: [Character: UInt16] = {
        var m: [Character: UInt16] = [:]
        for (first, keys) in [(0, "asdfhgzxcv"), (11, "bqweryt123465=97-80]ou[ip"), (37, "lj'k;\\,/nm."), (50, "`")]
            as [(UInt16, String)]
        {
            for (i, c) in keys.enumerated() { m[c] = first + UInt16(i) }
        }
        return m
    }()

    private func press(named name: String) {
        var flags: NSEvent.ModifierFlags = []
        var n = name[...]
        while n.count > 2, n.dropFirst().first == "-" {
            switch n.first {
            case "S": flags.insert(.shift)
            case "C": flags.insert(.control)
            case "O": flags.insert(.option)
            default: break
            }
            n = n.dropFirst(2)
        }
        switch n {
        case "EISU":
            // システムは英数キーを渡さず、ABC への切り替え前に確定を要求する
            controller.commitComposition(client)
            Shared.lastKana = 0
            isABC = true
        case "KANA" where isABC:
            // 切り替えに使ったかなキーは、切り替え後に新しい InputController へ届く
            isABC = false
            makeController()
            controller.takeOver()
            send(.keyDown, KeyCode.kana, [], "", "")
        case "TAKEN":
            // Safari で変換中にページが入力欄を再生成し、未確定文字列が本文になった状態
            client.marked = NSRange(location: NSNotFound, length: 0)
            controller.commitComposition(client)
        case "MUTE":
            // 問い合わせに応答しないクライアント（Safari でカーソルが別の入力欄へ移るときなど）
            client.isMute = true
            controller.commitComposition(client)
            client.isMute = false
        case "NOMARK":
            // markedRange を常に返さないアプリ
            client.hidesMarked = true
        case "STAP":
            for down in [true, false] { send(.flagsChanged, KeyCode.leftShift, down ? .shift : [], "", "") }
        default:
            if let code = Self.codes[String(n)] {
                send(.keyDown, code, flags, "\u{F700}", "\u{F700}")
            } else if let c = n.first {
                press(c, flags)
            }
        }
    }

    private func press(_ c: Character, _ flags: NSEvent.ModifierFlags = []) {
        var flags = flags
        if c.isUppercase { flags.insert(.shift) }
        let shifted = Dictionary(uniqueKeysWithValues: zip("!@#$%^&*()_+{}|:\"<>?~", "1234567890-=[]\\;',./`"))
        if shifted[c] != nil { flags.insert(.shift) }
        let base = shifted[c] ?? Character(c.lowercased())
        guard let code = Self.letters[base] else {
            note("不明", String(c))
            return
        }
        send(.keyDown, code, flags, String(c), String(base))
    }

    private func send(
        _ type: NSEvent.EventType, _ code: UInt16, _ flags: NSEvent.ModifierFlags, _ characters: String, _ base: String
    ) {
        guard
            let e = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: 0, context: nil,
                characters: characters, charactersIgnoringModifiers: base, isARepeat: false, keyCode: code
            )
        else { return }
        let t = DispatchTime.now().uptimeNanoseconds
        if !controller.handle(e, client: client) { client.pass(code, characters) }
        let ms = Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6
        if ms > 5 { note("遅い打鍵", String(format: "%.1f ms", ms)) }
    }
}

private final class FakeClient: NSObject, IMKTextInput {
    var text = NSMutableString(), selection = NSRange(location: 0, length: 0),
        marked = NSRange(location: NSNotFound, length: 0)
    var note: (String, String) -> Void = { _, _ in }
    var isMute = false, hidesMarked = false

    func reset() {
        text = NSMutableString()
        selection = NSRange(location: 0, length: 0)
        marked = NSRange(location: NSNotFound, length: 0)
        hidesMarked = false
    }

    private func replace(_ s: String, _ range: NSRange) -> Int {
        let r = marked.location != NSNotFound ? marked : range.location != NSNotFound ? range : selection
        text.replaceCharacters(in: r, with: s)
        return r.location
    }

    /// IME が処理しなかったキーの、アプリ側での動作
    func pass(_ code: UInt16, _ characters: String) {
        note(
            "命令",
            "\(code) \(characters.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value < 0xF700 } ? characters : "")"
        )
        if code == KeyCode.delete, selection.location > 0 {
            text.deleteCharacters(in: NSRange(location: selection.location - 1, length: 1))
            selection.location -= 1
        }
    }

    func insertText(_ string: Any!, replacementRange: NSRange) {
        let s = string as? String ?? ""
        note("確定", s + (replacementRange.location == NSNotFound ? "" : "  置換\(replacementRange)"))
        let at = replace(s, replacementRange)
        marked = NSRange(location: NSNotFound, length: 0)
        selection = NSRange(location: at + (s as NSString).length, length: 0)
    }

    func setMarkedText(_ string: Any!, selectionRange: NSRange, replacementRange: NSRange) {
        let s = string as? NSAttributedString ?? NSAttributedString()
        var parts: [String] = []
        s.enumerateAttribute(.markedClauseSegment, in: NSRange(location: 0, length: s.length)) { _, r, _ in
            parts.append(
                "\(s.attribute(.underlineStyle, at: r.location, effectiveRange: nil) as? Int ?? 0):"
                    + (s.string as NSString).substring(with: r))
        }
        note(
            "表示",
            parts.joined(separator: "|") + "  選択\(selectionRange.location)+\(selectionRange.length)"
                + (replacementRange.location == NSNotFound ? "" : "  置換\(replacementRange)"))
        let at = replace(s.string, replacementRange)
        marked = s.length == 0 ? NSRange(location: NSNotFound, length: 0) : NSRange(location: at, length: s.length)
        selection = NSRange(location: at + selectionRange.location, length: selectionRange.length)
    }

    func selectedRange() -> NSRange { isMute ? NSRange(location: NSNotFound, length: 0) : selection }
    func markedRange() -> NSRange { isMute || hidesMarked ? NSRange(location: NSNotFound, length: 0) : marked }
    func attributedSubstring(from range: NSRange) -> NSAttributedString! {
        NSMaxRange(range) <= text.length ? NSAttributedString(string: text.substring(with: range)) : nil
    }
    func length() -> Int { text.length }
    func characterIndex(
        for point: NSPoint, tracking mappingMode: IMKLocationToOffsetMappingMode,
        inMarkedRange: UnsafeMutablePointer<ObjCBool>!
    ) -> Int { NSNotFound }
    func attributes(forCharacterIndex index: Int, lineHeightRectangle lineRect: UnsafeMutablePointer<NSRect>!)
        -> [AnyHashable: Any]!
    { [:] }
    func validAttributesForMarkedText() -> [Any]! { [] }
    func overrideKeyboard(withKeyboardNamed keyboardUniqueName: String!) {}
    func selectMode(_ modeIdentifier: String!) {}
    func supportsUnicode() -> Bool { true }
    func bundleIdentifier() -> String! { "dev.masakichi41.replay" }
    func windowLevel() -> CGWindowLevel { 0 }
    func supportsProperty(_ property: TSMDocumentPropertyTag) -> Bool { true }
    func uniqueClientIdentifierString() -> String! { "replay" }
    func string(from range: NSRange, actualRange: NSRangePointer!) -> String! {
        attributedSubstring(from: range)?.string
    }
    func firstRect(forCharacterRange aRange: NSRange, actualRange: NSRangePointer!) -> NSRect { .zero }
}
