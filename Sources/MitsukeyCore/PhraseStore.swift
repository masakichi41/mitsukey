import Foundation

/// 確定した文の履歴（続きの予測をすぐに出せるよう、変換エンジンではなく IME 本体に置く）
@MainActor public final class PhraseStore {
    public private(set) var phrases = Phrases()
    /// プライベートモードでは false
    public var learns = true { didSet { if !learns { flush() } } }
    public var offered: Phrases { learns ? phrases : Phrases() }
    /// nil の場合は保存しない
    private var file: URL?
    private let queue = DispatchQueue(label: "mitsukey.phrases", qos: .utility)
    /// stuck は、読めないファイルを上書きしないよう保存を止めた状態
    private enum State { case loading, ready, stuck }
    private var state = State.ready
    private var hasUnsavedChanges = false
    /// 再変換で確定し直したときに、直前の文を入れ替えるための記録
    private var lastAdded: (words: [Learned], before: Phrases)?
    /// 削除を取り消すためのデータ
    private var forgotten: [Word: [(at: Int, phrase: Phrases.Phrase)]] = [:]
    /// 設定アプリからの要求は、読み込みの完了前に届くことがある
    private var pendingRequests: [() -> Void] = []

    private let delay: Double

    public init(delay: Double = 2) { self.delay = delay }

    public func open(_ file: URL) {
        self.file = file
        state = .loading
        queue.async {
            let old = Self.read(file)
            DispatchQueue.main.async { self.loaded(old) }
        }
    }

    private func loaded(_ old: Phrases?) {
        guard state == .loading else { return }
        guard let old else {
            state = .stuck
            pendingRequests = []
            return
        }
        state = .ready
        let newer = phrases
        phrases = old
        lastAdded = nil
        if newer != Phrases() {
            phrases.add(newer)
            save()
        }
        pendingRequests.forEach { $0() }
        pendingRequests = []
    }

    /// 直前に記録した文の末尾が replaced（再変換前の文字列）と一致すれば入れ替える
    public func add(_ words: [Learned], replacing replaced: String? = nil) {
        guard learns else { return }
        var words = words
        if let replaced, let lastAdded, let kept = Self.removing(replaced, from: lastAdded.words) {
            phrases = lastAdded.before
            words = kept + words
        }
        lastAdded = (words, phrases)
        phrases.add(words)
        save()
    }

    /// 末尾の text に当たる語を除く（語の区切りが合わなければ nil）
    private static func removing(_ text: String, from words: [Learned]) -> [Learned]? {
        var rest = words[...]
        var end = ""
        while end.count < text.count, let w = rest.popLast() { end = w.surface + end }
        // クライアントから読み戻した文は、句読点の種類が異なることがある
        return Punctuation.both.read(end) == Punctuation.both.read(text) ? Array(rest) : nil
    }

    /// 続きの予測に出ないよう、その語を含む文も削除する
    public func forget(_ word: Word) {
        guard state != .loading else { return pendingRequests.append { [weak self] in self?.forget(word) } }
        let found = phrases.remove(containing: word)
        guard !found.isEmpty else { return }
        forgotten[word] = found
        // 再変換時の入れ替えで、削除前の状態に戻るのを防ぐ
        lastAdded = nil
        save()
        flush()
    }

    public func restore(_ word: Word) {
        guard state != .loading else { return pendingRequests.append { [weak self] in self?.restore(word) } }
        guard let found = forgotten.removeValue(forKey: word) else { return }
        phrases.put(back: found)
        lastAdded = nil
        save()
        flush()
    }

    public func clear() {
        phrases = Phrases()
        lastAdded = nil
        forgotten = [:]
        pendingRequests = []
        hasUnsavedChanges = false
        guard let file else { return }
        queue.sync {
            for f in [file, Self.unfinished(file), Self.broken(file)] { try? FileManager.default.removeItem(at: f) }
        }
        state = .ready
    }

    private func save() {
        guard file != nil, state == .ready, !hasUnsavedChanges else { return }
        hasUnsavedChanges = true
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.write(waits: false) }
    }

    public func flush() { write(waits: true) }

    private func write(waits: Bool) {
        guard let file, hasUnsavedChanges else { return }
        hasUnsavedChanges = false
        let work = { @Sendable [phrases] in Self.write(phrases.text, to: file) }
        if waits { queue.sync(execute: work) } else { queue.async(execute: work) }
    }

    // MARK: ファイル

    nonisolated private static func unfinished(_ file: URL) -> URL { file.appendingPathExtension("new") }
    nonisolated private static func broken(_ file: URL) -> URL { file.appendingPathExtension("broken") }

    /// 読めないファイルは上書きしないよう退避する（退避できなければ nil）
    nonisolated private static func read(_ file: URL) -> Phrases? {
        var info = stat()
        if lstat(file.path, &info) != 0, errno == ENOENT { return Phrases() }
        if let data = try? Data(contentsOf: file) {
            let old = Phrases(utf8: data)
            if data.isEmpty || old != Phrases() { return old }
        }
        return rename(file.path, broken(file).path) == 0 ? Phrases() : nil
    }

    /// 書き込み中に異常終了しても元の内容が残るよう、別名で書いてから置き換える
    nonisolated private static func write(_ text: String, to file: URL) {
        let new = unfinished(file)
        try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let fd = Foundation.open(new.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        guard fd >= 0 else { return }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            // 異常終了で残ったファイルには、open の権限指定が効かない
            fchmod(fd, 0o600)
            try handle.write(contentsOf: Data(text.utf8))
            try handle.synchronize()
            rename(new.path, file.path)
        } catch {
            unlink(new.path)
        }
    }
}
