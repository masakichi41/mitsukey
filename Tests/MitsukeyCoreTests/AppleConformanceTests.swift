import Foundation
import Testing

@testable import MitsukeyCore

private let directory = "/System/Library/PrivateFrameworks/CoreJapaneseEngine.framework/Versions/A/Resources/"
private let rules = directory + "RomajiRule_Default.txt"
private let keySetting = directory + "KeySetting_Default.plist"
/// 非公開のフレームワークの中にあるため、ファイルの無い macOS ではテストを飛ばす
private let hasAppleFiles = [rules, keySetting].allSatisfy(FileManager.default.fileExists)

private func keys() throws -> [String: [String: Any]] {
    let plist = try PropertyListSerialization.propertyList(
        from: Data(contentsOf: URL(fileURLWithPath: keySetting)), format: nil)
    return try #require((plist as? [String: Any])?["keys"] as? [String: [String: Any]])
}

/// ローマ字の規則とキーの割り当てを、macOS に入っている Apple の日本語入力の設定ファイルと比べる
@Suite(.enabled(if: hasAppleFiles, "Apple の設定ファイルが無い")) struct AppleConformance {
    @Suite struct Tables {
        @Test func romajiRulesMatch() throws {
            var count = 0
            for line in try String(contentsOfFile: rules, encoding: .utf8).split(separator: "\n")
            where !line.hasPrefix("#") {
                let f = line.split(separator: "\t").map(String.init)
                // 濁点を後から入力する規則は、かな入力専用のため除く
                guard f.count >= 2, !f[0].contains("゛"), !f[0].contains("゜") else { continue }
                var b = RomajiBuffer()
                f[0].forEach { b.insert($0) }
                #expect(b.kana + b.pending == (f[0] == "n-" ? "んー" : f[1]), "\(f[0])")
                count += 1
            }
            #expect(count > 300)
        }

        @Test func symbolsMatch() throws {
            var count = 0
            for (k, v) in try #require(try keys()["*"]) {
                guard k.count == 3, k.hasPrefix("'"), k.hasSuffix("'"),
                    let s = (v as? [String: Any])?["character"] as? String, !s.isEmpty
                else { continue }
                var b = RomajiBuffer()
                b.insert(k.dropFirst().first!)
                #expect(b.kana == s, "\(k)")
                count += 1
            }
            #expect(count > 25)
        }
    }

    @Suite struct Keys {
        private static let special: [String: UInt16] = [
            "F6": 97, "F7": 98, "F9": 101, "F10": 109, "tab": 48, "' '": 49, "insertNewline:": 36,
            "cancelOperation:": 53,
            "deleteBackward:": 51, "delete:": 117,
            "moveLeft:": 123, "moveRight:": 124, "moveDown:": 125, "moveUp:": 126, "scrollPageUp:": 116,
            "scrollPageDown:": 121, "scrollToBeginningOfDocument:": 115, "scrollToEndOfDocument:": 119,
        ]

        /// 「control+'j'」「shift+tab」「moveLeftAndModifySelection:」などを KeyPress に変換する
        private func press(_ spec: String) -> KeyPress? {
            var p = KeyPress(code: 0)
            var rest = spec
            while let m = ["shift+", "control+", "option+", "keypad+"].first(where: rest.hasPrefix) {
                switch m {
                case "shift+": p.shift = true
                case "control+": p.control = true
                case "option+": p.option = true
                default: p.isKeypad = true
                }
                rest.removeFirst(m.count)
            }
            if rest.hasSuffix("AndModifySelection:") {
                p.shift = true
                rest = rest.replacingOccurrences(of: "AndModifySelection", with: "")
            }
            if let c = Self.special[rest] {
                p.code = c
                return p
            }
            if rest == "'#39'" { rest = "'''" }
            guard rest.count == 3, rest.hasPrefix("'"), rest.hasSuffix("'"), let c = rest.dropFirst().first, c.isASCII
            else { return nil }
            p.base = c
            p.typed = c
            return p
        }

        /// Apple の設定ファイルのコマンドに対応する Key
        private static let commands: [String: Key] = [
            "transliterate_hiragana": .script(.hiragana), "transliterate_katakana": .script(.katakana),
            "transliterate_wide_roman": .script(.wideRoman), "transliterate_roman": .script(.roman),
            "delete_all": .delete, "insertNewline:": .enter, "cancelOperation:": .escape, "moveLeft:": .left,
            "moveRight:": .right, "moveUp:": .up, "moveDown:": .down,
            "forward_candidate": .down, "backward_candidate": .up, "forward_segment": .right, "backward_segment": .left,
            "shorten_segment": .shiftLeft, "lengthen_segment": .shiftRight,
            "forward_page_candidate": .pageDown, "backward_page_candidate": .pageUp, "home_candidate": .home,
            "end_candidate": .end, "delete_character,confirm_without_accept": .backspace,
            "cancel_all_conversion": .escape, "hide_candidate,forward_segment": .enter,
            "forward_candidate_sortstyle": .tab,
            "backward_candidate_sortstyle": .shiftTab,
        ]

        @Test func assignmentsMatch() throws {
            let states = try keys()
            var count = 0
            for state in ["*", "selecting_candidate"] {
                for (spec, v) in try #require(states[state]) {
                    guard let v = v as? [String: Any], let command = (v["command"] ?? v["selector"]) as? String,
                        let expected = Self.commands[command], let p = press(spec)
                    else { continue }
                    // スペースは、一覧の中では ↓↑ と同じ扱いのため除く
                    if spec.hasSuffix("' '") { continue }
                    // ⌃A だけは Apple（半角英字）と違い、全文再変換に割り当てる
                    let ours = spec == "control+'a'" ? Key.whole : expected
                    #expect(Key(p) == ours, "\(state) \(spec) → \(command)")
                    count += 1
                }
            }
            #expect(count > 45)
        }
    }
}
