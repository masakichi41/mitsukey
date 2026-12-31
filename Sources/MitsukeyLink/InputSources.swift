import Carbon

/// システムに登録された入力ソースの一覧
public enum InputSources {
    /// includingDisabled が true の場合は、ユーザーが追加していない入力ソースも含める
    public static func list(_ filter: [CFString: Any]? = nil, includingDisabled: Bool = false) -> [TISInputSource] {
        TISCreateInputSourceList(filter.map { $0 as CFDictionary }, includingDisabled)?.takeRetainedValue()
            as? [TISInputSource] ?? []
    }

    public static var current: TISInputSource? { TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() }
}

extension TISInputSource {
    public func value<T>(_ key: CFString) -> T? {
        TISGetInputSourceProperty(self, key).map { Unmanaged<CFTypeRef>.fromOpaque($0).takeUnretainedValue() } as? T
    }
    public var bundleID: String? { value(kTISPropertyBundleID) }
    /// 入力メソッドの本体（親）は選択できず、入力モード（子）だけが選択できる
    public var isSelectable: Bool { value(kTISPropertyInputSourceIsSelectCapable) ?? false }
}
