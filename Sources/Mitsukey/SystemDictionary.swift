import CoreServices
import Foundation
import MitsukeyCore

/// 引数の形が変わった非公開関数を呼ぶと本体が落ちるため、動作を確認した macOS でのみ許可する
/// 新しい macOS で動作を確認したら checked を上げる
nonisolated enum PrivateCalls {
    static let checked = 27
    static let isAllowed = ProcessInfo.processInfo.operatingSystemVersion.majorVersion <= checked
}

/// 内蔵の国語辞典から、読みと表記の両方が一致する項目を検索する
/// 公開 API の DCSCopyTextDefinition は「機関」で「からくり」を返すことがあるため使わない
nonisolated enum SystemDictionary {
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

    /// 最初の候補で待たせないよう、辞書を読み込んでおく
    ///
    /// 非公開関数を呼ぶため、表示しない設定では触れない
    static func warmUp() {
        guard Settings.isOn(.showsNotes) else { return }
        queue.async { _ = entries(.init("辞書", "じしょ")) }
    }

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
