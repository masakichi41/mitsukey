import Foundation
import SQLite3
import notify

public struct UserWord: Sendable, Hashable, Codable {
    /// ひらがなか小文字のつづり（記号を含むこともある）
    public let reading: String
    public let surface: String

    /// 入力できない読みは nil（数字だけの読みは、iPhone 用に登録されることがあるため使える）
    public init?(_ reading: String, _ surface: String) {
        // 記号はかな入力中に全角になる
        let r = reading.hiragana.lowercased().map { RomajiTable.symbols[$0] ?? String($0) }.joined()
        guard !r.isEmpty, !surface.isEmpty, !r.contains(where: \.isWhitespace),
            r.allSatisfy(\.isASCIIDigit) || !r.contains(where: \.isNumber)
        else { return nil }
        self.reading = r
        self.surface = surface
    }

    public var isLatin: Bool { reading.allSatisfy { $0.isASCII && $0.isLetter } }

    /// 入力中の変換にも使うか（false の場合は候補にだけ出す）
    /// 短い読みを入力するたびに「よろしくお願いします」のような長い語に変わるのを防ぐ
    public var isLive: Bool {
        isLatin || !reading.allSatisfy(\.isASCIIDigit) && reading.count > 1 && surface.count * 10 <= reading.count * 16
    }
}

extension UserWord {
    /// 確定後に残る形（つづりで登録した語は、かなに変換した読みでも残る）
    var forms: [Word] {
        isLatin ? [Word(surface, reading), Word(surface, KeyWord("", keys: reading).kana)] : [Word(surface, reading)]
    }
}

/// IME 本体が書き、設定アプリが表示する（語の内容は含めない）
public struct DictionaryStatus: Sendable, Equatable {
    public enum Failure: String, Error, Sendable, Codable { case missing, unreadable, wrongShape }
    /// UserDefaults のキー名
    public static let key = "dictionaryStatus"
    /// 最後に読み込めたときの語数と時刻
    public var count = 0, read: Date?
    /// 最後の読み込みが失敗した理由（登録が 0 件の場合は nil）
    public var failure: Failure?
}

extension DictionaryStatus: RawRepresentable {
    private struct Saved: Codable { var count: Int, read: Date?, failure: Failure? }
    public init?(rawValue: String) {
        guard let s = try? JSONDecoder().decode(Saved.self, from: Data(rawValue.utf8)) else { return nil }
        self.init(count: s.count, read: s.read, failure: s.failure)
    }
    /// 文字列の比較で同じ値とみなせるよう、キーの順番を固定する
    public var rawValue: String {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        return (try? e.encode(Saved(count: count, read: read, failure: failure))).map {
            String(decoding: $0, as: UTF8.self)
        } ?? ""
    }
}

extension Character {
    fileprivate var isASCIIDigit: Bool { isASCII && isNumber }
}

/// macOS のユーザ辞書（システム設定 > キーボード）を読み込む
/// iCloud で同期されるファイルのため、絶対に書き込まない
@MainActor public final class UserDictionary {
    /// 新しく登録した順
    public private(set) var words: [UserWord] = []
    public var onUpdate: () -> Void = {}
    /// 読み込みの成否が分かるたびに呼ぶ
    public var onStatusChange: (DictionaryStatus) -> Void = { _ in }
    private var status = DictionaryStatus()
    private let file: URL, notification: String
    /// 通知が連続することがあるため、読み込みを遅らせる
    private let delay: Double
    private let queue = DispatchQueue(label: "mitsukey.words", qos: .utility)
    private var scheduled: (time: DispatchTime, work: DispatchWorkItem)?
    private var failures = 0

    nonisolated public static let standard = URL.homeDirectory.appending(
        path: "Library/KeyboardServices/TextReplacements.db")
    /// notification はユーザ辞書の変更時にシステムが送る通知（iCloud の同期を含む）
    public init(
        _ file: URL = standard, notification: String = "KSTextReplacementDidChangeNotification", delay: Double = 0.2
    ) {
        self.file = file
        self.notification = notification
        self.delay = delay
    }

    /// 1度だけ呼ぶ
    public func open() {
        var token: Int32 = 0
        notify_register_dispatch(notification, &token, .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        reload(after: 0)
    }

    public func retry() {
        failures = 0
        reload(after: 0)
    }

    private func reload(after seconds: Double? = nil) {
        let time = DispatchTime.now() + (seconds ?? delay)
        if let scheduled {
            guard time < scheduled.time else { return }
            scheduled.work.cancel()
        }
        let work = DispatchWorkItem { [self] in
            // 読み込み中に届いた通知でも読み直す
            scheduled = nil
            queue.async { [self, file] in
                let new = Result { () throws(DictionaryStatus.Failure) in try Self.read(file) }
                DispatchQueue.main.async { self.loaded(new) }
            }
        }
        scheduled = (time, work)
        DispatchQueue.main.asyncAfter(deadline: time, execute: work)
    }

    private func loaded(_ result: Result<[UserWord], DictionaryStatus.Failure>) {
        if case .success(let new) = result {
            status = DictionaryStatus(count: new.count, read: Date())
        } else if case .failure(let f) = result {
            status.failure = f
        }
        onStatusChange(status)
        guard case .success(let new) = result else {
            // 起動直後は一時的に読めないことがあるため、間隔を空けて再試行する
            failures += 1
            if failures <= 6 { reload(after: delay * pow(2, Double(failures))) }
            return
        }
        failures = 0
        guard new != words else { return }
        words = new
        onUpdate()
    }

    /// ユーザ辞書を有効にする前に、件数だけを知らせるために使う
    nonisolated public static func count(_ file: URL = standard) -> Result<Int, DictionaryStatus.Failure> {
        Result { () throws(DictionaryStatus.Failure) in try read(file).count }
    }

    nonisolated static func read(_ file: URL) throws(DictionaryStatus.Failure) -> [UserWord] {
        guard FileManager.default.fileExists(atPath: file.path) else { throw .missing }
        // 新しい変更は -wal にあり、readonly_shm が無いと読み取りだけでも -shm に書き込まれる
        let hasLog = FileManager.default.fileExists(atPath: file.path + "-wal")
        guard let path = file.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            throw .unreadable
        }
        var db: OpaquePointer?
        var row: OpaquePointer?
        defer {
            sqlite3_finalize(row)
            sqlite3_close(db)
        }
        // テーブルや列が無い場合は SQLITE_ERROR、データベースでない場合は SQLITE_NOTADB
        func failure(_ code: Int32) -> DictionaryStatus.Failure {
            [SQLITE_ERROR, SQLITE_NOTADB].contains(code) ? .wrongShape : .unreadable
        }
        guard
            sqlite3_open_v2(
                "file:\(path)?mode=ro&\(hasLog ? "readonly_shm" : "immutable")=1", &db,
                SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK,
            sqlite3_busy_timeout(db, 500) == SQLITE_OK
        else { throw .unreadable }
        let prepared = sqlite3_prepare_v2(
            db,
            "SELECT ZSHORTCUT, ZPHRASE FROM ZTEXTREPLACEMENTENTRY WHERE ifnull(ZWASDELETED, 0) = 0 ORDER BY ZTIMESTAMP DESC",
            -1, &row, nil)
        guard prepared == SQLITE_OK else { throw failure(prepared) }
        var words: [UserWord] = []
        var seen = Set<UserWord>()
        while true {
            switch sqlite3_step(row) {
            case SQLITE_ROW:
                guard let r = sqlite3_column_text(row, 0), let s = sqlite3_column_text(row, 1),
                    let w = UserWord(String(cString: r), String(cString: s))
                else { continue }
                if seen.insert(w).inserted { words.append(w) }
            case SQLITE_DONE: return words
            case let code: throw failure(code)
            }
        }
    }
}
