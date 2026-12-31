import Carbon
import Foundation
import MitsukeyCore
import MitsukeyLink

/// コマンドラインから使う機能
/// --register はインストーラーと設定アプリが使い、ほかは開発時の確認用（DevTools/）
enum Tools {
    /// 不明な引数のまま IME として起動すると動作中の IME の接続を奪うため、使い方を表示して終了する
    /// 「-名前 値」は Cocoa の設定の上書きのため、IME として起動する
    static func run(_ arguments: [String]) -> Bool {
        let given = arguments.dropFirst()
        let names = given.enumerated().filter { $0.offset.isMultiple(of: 2) }.map(\.element)
        if given.count.isMultiple(of: 2), names.allSatisfy({ $0.count > 2 && $0.hasPrefix("-") && !$0.hasPrefix("--") })
        {
            return false
        }
        switch arguments.dropFirst().first {
        case "--register": register()
        case "--check-engine":
            let count = arguments.dropFirst(2).first.map { Int($0) ?? 0 } ?? 200
            guard count > 0 else { usage() }
            checkEngine(count: count)
        case "--check-words" where arguments.count >= 3:
            checkWords(arguments[2], notification: arguments.dropFirst(3).first)
        case "--replay" where arguments.count >= 3: Replay.run(arguments[2])
        case "--soak" where arguments.count >= 5:
            soak(path: arguments[2], seconds: Double(arguments[3]) ?? 60, fault: arguments[4])
        default: usage()
        }
        return true
    }

    private static func usage() -> Never {
        print(
            "使い方: \(Bundle.main.infoDictionary?["CFBundleName"] as? String ?? "") --register                入力ソースとして有効にする"
        )
        print("        … --check-engine [回数] | --check-words <ファイル> | --replay <場面> | --soak <ファイル> <秒> <壊し方>")
        exit(64)
    }

    // MARK: 入力ソースの登録

    private static func register() {
        let id = Bundle.main.bundleIdentifier ?? ""
        let status = TISRegisterInputSource(Bundle.main.bundleURL as CFURL)
        guard status == noErr else {
            print("登録できません(\(status))")
            exit(1)
        }
        let mine = InputSources.list(includingDisabled: true).filter { $0.bundleID == id }
        func isSelectable(_ s: TISInputSource) -> Bool? { s.value(kTISPropertyInputSourceIsSelectCapable) }
        // 親（入力メソッド）、子（ひらがな）の順に有効にする
        for s in mine.sorted(by: { isSelectable($0) == false && isSelectable($1) == true }) { TISEnableInputSource(s) }

        // 初回はシステムがユーザーに許可を求め、直後の状態は信頼できないため、一覧に載るまで待つ
        for i in 0..<120 {
            // 許可の前でも、子だけは有効と報告される
            if !mine.isEmpty, InputSources.list().count(where: { $0.bundleID == id }) == mine.count {
                print("入力ソースに追加されています")
                exit(0)
            }
            if i == 4 { print("システム設定に「“Mitsukey”を有効にすることを許可しますか?」と出ていたら、「許可」を押してください(1分待ちます)") }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        }
        print("入力ソースに追加されていません。システム設定 > キーボード > 入力ソースでMitsukeyを追加してください")
        exit(1)
    }
}
