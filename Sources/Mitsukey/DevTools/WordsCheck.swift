import Foundation
import MitsukeyCore
import MitsukeyLink

// 使い方: Mitsukey.app/Contents/MacOS/Mitsukey --check-words <ユーザ辞書のファイル> [変更の通知名]
//
// ユーザ辞書を読み込むたびに、語数と、変換エンジンに反映されたかを表示し続ける（⌃C で終了）
// 通知名を省略した場合は、UserDictionary の既定の通知を待つ
extension Tools {
    /// macOS のアップデート後に、ユーザ辞書を読み込めるかと、変更が変換エンジンに届くかを確認する
    static func checkWords(_ path: String, notification: String?) {
        setvbuf(stdout, nil, _IOLBF, 0)
        let client = EngineClient()
        let file = URL(fileURLWithPath: path)
        let words = notification.map { UserDictionary(file, notification: $0) } ?? UserDictionary(file)
        let now = DateFormatter()
        now.dateFormat = "HH:mm:ss.SSS"
        var settings = EngineClient.Configuration()
        settings.learns = false
        words.onUpdate = {
            let list = words.words
            let count = list.count
            let read = now.string(from: Date())
            settings.words = list
            client.start(settings)
            // 依頼は順に処理されるため、応答が届いた時点で新しい語が反映されている
            client.list("よみ", left: "") { c in
                let answered = Date()
                DispatchQueue.main.async {
                    print(
                        "\(read) に読み込み \(count)語（入力中の変換にも使う語 \(list.count(where: \.isLive))） \(now.string(from: answered)) 変換エンジンに\(c == nil ? "未反映" : "反映")"
                    )
                }
            }
        }
        client.start(settings)
        words.open()
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
            if words.words.isEmpty { print("30秒たっても読めないか、1語も登録されていません") }
        }
        RunLoop.main.run()
    }
}
