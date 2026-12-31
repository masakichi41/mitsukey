import AppKit
import Carbon
import MitsukeyCore

/// 設定アプリとアップデーターから IME 本体への依頼
/// URL を開く Apple Event を使うと、未起動でも配信され、ユーザーの許可も不要になる
public enum Errand: Codable, Equatable, Sendable {
    case resetLearning, showKeys
    case readDictionary
    /// アップデートのために終了する
    case requestExit
    case forget(Word)
    case restore(Word)

    public static let eventClass = AEEventClass(kInternetEventClass), eventID = AEEventID(kAEGetURL)

    public var event: NSAppleEventDescriptor {
        let e = NSAppleEventDescriptor(
            eventClass: Self.eventClass, eventID: Self.eventID, targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        e.setParam(
            NSAppleEventDescriptor(
                string: (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""),
            forKeyword: keyDirectObject)
        return e
    }

    public init?(_ event: NSAppleEventDescriptor) {
        guard let text = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
            let e = try? JSONDecoder().decode(Self.self, from: Data(text.utf8))
        else { return nil }
        self = e
    }

    /// IME 本体が動いていない場合は、システムが起動してから配信する
    public func send(to host: URL) async throws {
        let c = NSWorkspace.OpenConfiguration()
        c.activates = false
        c.addsToRecentItems = false
        c.appleEvent = event
        try await NSWorkspace.shared.openApplication(at: host, configuration: c)
    }
}
