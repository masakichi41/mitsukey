import AppKit
import Carbon
import MitsukeyCore

final class KeyRecorder {
    enum Outcome {
        case pressed(Shortcut)
        case refused(Shortcut.Refusal)
        /// macOS のショートカットと重複しているが、🌐 キーとの組み合わせと区別できない場合がある
        case taken(Shortcut)
        /// 修飾キーだけが届いた場合で、macOS かほかのアプリがキーを使用しているとみられる
        /// 値は、同じ修飾キーを使う macOS のショートカット
        case missing([Shortcut])
        /// 修飾キーなしの return、delete、esc で、キーボードだけで操作を完了できるようにする
        case confirmed, cleared, cancelled
    }

    private var monitor: Any?
    /// 文字キーが届く前に押された修飾キー
    private var held: NSEvent.ModifierFlags = []

    func start(_ done: @escaping (Outcome) -> Void) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] e in
            guard let self else { return e }
            let flags = e.modifierFlags.intersection([.control, .option, .shift, .command])
            if e.type == .keyDown {
                held = []
                let bare: [Int: Outcome] = [
                    kVK_Return: .confirmed, kVK_ANSI_KeypadEnter: .confirmed, kVK_Delete: .cleared,
                    kVK_Escape: .cancelled,
                ]
                if flags.isEmpty, let o = bare[Int(e.keyCode)] {
                    done(o)
                    return nil
                }
                switch Shortcut.read(KeyPress(code: e.keyCode, flags)) {
                case .success(let s): done(SystemShortcuts.all.contains(s) ? .taken(s) : .pressed(s))
                case .failure(let r): done(.refused(r))
                }
            } else if flags.isEmpty {
                if held.contains(.control) || held.contains(.option) {
                    done(.missing(SystemShortcuts.all.filter { $0.flags == self.held }))
                }
                held = []
            } else {
                held.formUnion(flags)
            }
            return nil
        }
    }

    func stop() {
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
        held = []
    }
}

extension Shortcut {
    fileprivate var isOnFnLayer: Bool {
        function != nil
            || ["left", "right", "up", "down", "home", "end", "pageup", "pagedown", "forwarddelete"].contains(name)
    }
    fileprivate var flags: NSEvent.ModifierFlags {
        [control ? .control : [], option ? .option : [], shift ? .shift : []]
    }
}

extension KeyPress {
    init(_ e: NSEvent) { self.init(code: e.keyCode, e.modifierFlags) }

    fileprivate init(code: UInt16, _ m: NSEvent.ModifierFlags) {
        self.init(
            code: code, shift: m.contains(.shift), control: m.contains(.control), option: m.contains(.option),
            command: m.contains(.command), base: Self.letter(code))
    }

    /// 未確定文字列の入力中は IME が配列を ABC に固定するため、現在の配列ではなく ABC で変換する
    private static func letter(_ code: UInt16) -> Character? {
        guard let abc, let p = TISGetInputSourceProperty(abc, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(p).takeUnretainedValue() as Data
        var dead: UInt32 = 0
        var n = 0
        var out = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes {
            UCKeyTranslate(
                $0.bindMemory(to: UCKeyboardLayout.self).baseAddress!, code, UInt16(kUCKeyActionDown), 0,
                UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &n, &out)
        }
        return status == noErr && n == 1 ? Character(UnicodeScalar(out[0]) ?? " ") : nil
    }
    private static let abc =
        (TISCreateInputSourceList([kTISPropertyInputSourceID: "com.apple.keylayout.ABC"] as CFDictionary, true)?
        .takeRetainedValue() as? [TISInputSource])?.first
}

/// macOS が使用し、IME に届かないキー（ほかのアプリが使用するキーは取得できない）
enum SystemShortcuts {
    static var all: [Shortcut] {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let all = list?.takeRetainedValue() as? [[String: Any]] else {
            return []
        }
        var seen: Set<Shortcut> = []
        return all.compactMap { h in
            guard h[kHISymbolicHotKeyEnabled] as? Bool == true, let code = h[kHISymbolicHotKeyCode] as? Int,
                let code = UInt16(exactly: code), let m = h[kHISymbolicHotKeyModifiers] as? Int
            else { return nil }
            let flags: NSEvent.ModifierFlags = [
                m & controlKey != 0 ? .control : [], m & optionKey != 0 ? .option : [], m & shiftKey != 0 ? .shift : [],
                m & cmdKey != 0 ? .command : [],
            ]
            // 矢印キーや F キーには常に fn が付き、ほかのキーでは 🌐 との組み合わせを表すため除く
            guard let s = try? Shortcut.read(KeyPress(code: code, flags)).get(),
                s.isOnFnLayer || m & kEventKeyModifierFnMask == 0, seen.insert(s).inserted
            else { return nil }
            return s
        }
    }
}
