import Foundation

/// App-wide display language (`zh-Hans` / `en`) supporting instant runtime switching without restart.
public enum ArmilLanguage: String, CaseIterable, Equatable, Codable, Sendable {
    case zhHans = "zh-Hans"
    case en = "en"

    public var nativeName: String {
        switch self {
        case .zhHans: return "简体中文"
        case .en: return "English"
        }
    }

    public var shortCode: String {
        switch self {
        case .zhHans: return "中文"
        case .en: return "EN"
        }
    }

    public var locale: Locale {
        Locale(identifier: rawValue)
    }

    public func t(_ zh: String, _ en: String) -> String {
        switch self {
        case .zhHans: return zh
        case .en: return en
        }
    }

    public static func systemDefault() -> ArmilLanguage {
        let preferred = Locale.preferredLanguages.first?.lowercased() ?? "zh"
        return preferred.hasPrefix("zh") ? .zhHans : .en
    }
}

/// Thread-safe, `UserDefaults`-persisted language store accessible from both `ArmilCore` and SwiftUI views.
public final class ArmilLanguageStore: @unchecked Sendable {
    private static let defaultsKey = "armil.app.language"
    private static let shared = ArmilLanguageStore()

    private let lock = NSLock()
    private var cached: ArmilLanguage?

    private init() {}

    public static var current: ArmilLanguage {
        get { shared.readCurrent() }
        set { shared.writeCurrent(newValue) }
    }

    private func readCurrent() -> ArmilLanguage {
        lock.lock()
        defer { lock.unlock() }
        if let cached {
            return cached
        }
        let resolved: ArmilLanguage
        if let raw = UserDefaults.standard.string(forKey: Self.defaultsKey),
           let parsed = ArmilLanguage(rawValue: raw) {
            resolved = parsed
        } else {
            resolved = ArmilLanguage.systemDefault()
        }
        cached = resolved
        return resolved
    }

    private func writeCurrent(_ newValue: ArmilLanguage) {
        lock.lock()
        cached = newValue
        lock.unlock()
        UserDefaults.standard.set(newValue.rawValue, forKey: Self.defaultsKey)
    }
}

/// Convenience helper for bilingual string resolution in `ArmilCore` and SwiftUI.
public func armilText(_ zh: String, _ en: String, language: ArmilLanguage = ArmilLanguageStore.current) -> String {
    language.t(zh, en)
}
