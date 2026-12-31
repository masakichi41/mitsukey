import Testing

@testable import MitsukeyCore

/// 英語まじりの表示で末尾の語をかなに戻した記録を、次の文に持ち越さない
@Suite struct StaleKanaTailTests {
    private func rig() -> Rig {
        var r = Rig()
        r.keyWords["slackdehanasu"] = [
            KeyWord("Slack", keys: "slack"), KeyWord("で", keys: "de"), KeyWord("話す", keys: "hanasu"),
        ]
        r.keyWords["slackdehana"] = [
            KeyWord("Slack", keys: "slack"), KeyWord("で", keys: "de"), KeyWord("花", keys: "hana"),
        ]
        return r
    }

    /// 持ち越すと「花」が別の文節になり、学習もされない
    @Test func retypingTheSameKeysAfterCommitConvertsAsUsual() {
        var fresh = rig()
        fresh.type("slackdehana")
        #expect(fresh.shown == "Slackで花")
        fresh.key(.enter)

        var r = rig()
        r.type("slackdehanasu")
        r.key(.backspace)
        #expect(r.shown == "Slackで|はな")
        r.key(.enter)
        r.learned = []
        r.inserted = []
        r.type("slackdehana")
        #expect(r.shown == "Slackで花")
        r.key(.enter)
        #expect(r.inserted == ["Slackで花"])
        #expect(r.learned == fresh.learned)
        #expect(r.learned.last?.last == Learned("花", "はな", isChosen: false))
    }
}
