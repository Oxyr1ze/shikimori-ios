import Foundation

/// Кэш скомпилированных регулярных выражений: разбор комментариев и страниц вызывает их сотни раз,
/// а компиляция каждый раз заново заметно тормозит.
enum RegexCache {
    private static let lock = NSLock()
    private static var storage: [String: NSRegularExpression] = [:]

    static func make(_ pattern: String, options: NSRegularExpression.Options = []) -> NSRegularExpression? {
        let key = "\(options.rawValue)|\(pattern)"
        lock.lock()
        defer { lock.unlock() }
        if let cached = storage[key] { return cached }
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        storage[key] = re
        return re
    }
}
