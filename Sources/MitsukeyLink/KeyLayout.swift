import Carbon
import IOKit

public enum KeyLayout: Sendable {
    case us, jis

    /// 内蔵キーボードを優先し、ない場合は最後に使ったキーボードで判定する
    public static let detected: KeyLayout = {
        let isJIS = { (type: Int) in
            KBGetLayoutType(Int16(truncatingIfNeeded: type)) == PhysicalKeyboardLayoutType(kKeyboardJIS)
        }
        return (builtIn.map(isJIS) ?? isJIS(Int(LMGetKbdType()))) ? .jis : .us
    }()

    private static var builtIn: Int? {
        var all: io_iterator_t = 0
        guard
            IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOHIDEventService"), &all)
                == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(all) }
        var found: Int?
        while case let one = IOIteratorNext(all), one != 0 {
            func value(_ k: String) -> Any? {
                IORegistryEntryCreateCFProperty(one, k as CFString, nil, 0)?.takeRetainedValue()
            }
            if value("Built-In") as? Bool == true, let type = value("alt_handler_id") as? Int { found = type }
            IOObjectRelease(one)
        }
        return found
    }
}
