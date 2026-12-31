import Foundation
import MitsukeyCore

/// 「辞書」画面に並べる、学習した語またはユーザ辞書の語
public struct WordEntry: Sendable, Hashable, Identifiable {
    public enum Source: Sendable { case learned, emoji, dictionary }
    public let word: Word, source: Source
    /// 最後に使った日時（ユーザ辞書の語と、旧バージョンで選んだ絵文字は nil）
    public let last: Date?
    /// 候補から選択した語は true、入力時に自動で学習した語は false
    public let isPicked: Bool
    private let key: String
    public var id: Self { self }

    init(_ word: Word, _ source: Source, last: Date? = nil, isPicked: Bool = true) {
        self.word = word
        self.source = source
        self.last = last
        self.isPicked = isPicked
        key = Self.key(word.reading) + "\n" + Self.key(word.surface)
    }

    public init(_ word: UserWord) { self.init(Word(word.surface, word.reading), .dictionary) }

    fileprivate static func key(_ s: String) -> String {
        Punctuation.both.read(s).folding(options: [.caseInsensitive, .widthInsensitive], locale: nil).hiragana
    }
    fileprivate func has(_ key: String) -> Bool { self.key.contains(key) }
}

extension [WordEntry] {
    public func matching(_ text: String) -> [WordEntry] {
        let key = WordEntry.key(text.trimmingCharacters(in: .whitespacesAndNewlines))
        return key.isEmpty ? self : filter { $0.has(key) }
    }
}

/// 変換エンジンが保存したファイル（engine/src/learned.rs）を直接読む
/// ほかのアプリに学習内容を取得されるのを防ぐため、IME 本体に取得用の API は設けない
@MainActor public final class LearnedWords {
    /// 新しい順
    public private(set) var items: [WordEntry] = []
    public var onUpdate: () -> Void = {}
    private let folder: URL
    private let watch = FolderWatch()

    public init(_ folder: URL = LearningFiles.folder) { self.folder = folder }

    public func reload() {
        watch.start(folder) { [weak self] in self?.reload() }
        let new = Self.read(
            (try? String(contentsOf: folder.appending(path: LearningFiles.engine[0]), encoding: .utf8)) ?? "")
        guard new != items else { return }
        items = new
        onUpdate()
    }

    nonisolated static func read(_ text: String) -> [WordEntry] {
        var items: [WordEntry] = []
        var faces: [String: [Substring]] = [:]
        func date(_ s: Substring) -> Date? {
            TimeInterval(s).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
        }
        for line in text.split(separator: "\n") {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false)
            switch f[0] {
            case "#絵文字" where f.count == 3: faces[String(f[1])] = f[2].split(separator: " ")
            case "#絵文字の時刻" where f.count == 3:
                let reading = String(f[1])
                items += zip(faces.removeValue(forKey: reading) ?? [], f[2].split(separator: " ")).map {
                    WordEntry(Word(String($0), reading), .emoji, last: date($1))
                }
            // 読みが空の行は、数字の表記の学習
            case let r where f.count == 8 && !r.isEmpty && !r.hasPrefix("#"):
                items.append(
                    WordEntry(Word(String(f[1]), String(r)), .learned, last: date(f[5]), isPicked: Int(f[4]) ?? 0 > 0))
            default: break
            }
        }
        // 旧バージョンが保存した、時刻のない絵文字
        for (r, all) in faces { items += all.map { WordEntry(Word(String($0), r), .emoji) } }
        return items.sorted {
            ($0.last ?? .distantPast, $1.word.reading, $1.word.surface) > (
                $1.last ?? .distantPast, $0.word.reading, $0.word.surface
            )
        }
    }
}

/// ファイルは別名で書き込んでから置き換えられるため、フォルダの変更として監視する
@MainActor final class FolderWatch {
    private var source: (any DispatchSourceFileSystemObject)?, place: URL?

    /// フォルダがない場合は、存在するいちばん近い親フォルダを監視する
    /// onUpdate の中で再び呼ぶと、作成されたフォルダに監視対象を移す
    func start(_ folder: URL, _ onUpdate: @escaping @MainActor () -> Void) {
        var nearest = folder
        while !FileManager.default.fileExists(atPath: nearest.path), nearest.pathComponents.count > 1 {
            nearest.deleteLastPathComponent()
        }
        guard nearest != place else { return }
        source?.cancel()
        source = nil
        place = nil
        let fd = open(nearest.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let s = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .delete, .rename], queue: .main)
        s.setEventHandler { [weak self, weak s] in
            MainActor.assumeIsolated {
                // 監視中のフォルダが削除された場合は、次の start で探し直す
                if let s, !s.data.isDisjoint(with: [.delete, .rename]) { self?.place = nil }
                onUpdate()
            }
        }
        s.setCancelHandler { close(fd) }
        s.resume()
        source = s
        place = nearest
    }
}
