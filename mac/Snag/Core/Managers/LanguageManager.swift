import Foundation
import Combine

@MainActor
final class LanguageManager: ObservableObject {
    static let shared = LanguageManager()
    
    @Published var currentLanguage: Language {
        didSet {
            UserDefaults.standard.set(currentLanguage.rawValue, forKey: "AppLanguage")
            loadBundle()
            NotificationCenter.default.post(name: .languageDidChange, object: nil)
        }
    }
    
    enum Language: String, CaseIterable, Identifiable {
        case auto = "auto"
        case english = "en"
        case japanese = "ja"
        case korean = "ko"
        case vietnamese = "vi"
        
        var id: String { rawValue }
        
        var displayName: String {
            switch self {
            case .auto: return "Auto"
            case .english: return "English"
            case .japanese: return "Japanese"
            case .korean: return "Korean"
            case .vietnamese: return "Vietnamese"
            }
        }
    }
    
    private init() {
        if let savedLanguage = UserDefaults.standard.string(forKey: "AppLanguage"),
           let language = Language(rawValue: savedLanguage) {
            self.currentLanguage = language
        } else {
            self.currentLanguage = .auto
        }
        loadBundle()
    }
    
    private func loadBundle() {
        guard currentLanguage != .auto,
              let path = Bundle.main.path(forResource: currentLanguage.rawValue, ofType: "lproj")
        else {
            LocalizationBundle.shared.set(nil)
            return
        }
        LocalizationBundle.shared.set(Bundle(path: path))
    }
}

/// The language bundle `.localized` reads. The language is picked on the main
/// actor, but strings are looked up from any thread, so access is locked.
final class LocalizationBundle: @unchecked Sendable {
    static let shared = LocalizationBundle()

    private let lock = NSLock()
    private var bundle: Bundle?

    func set(_ newBundle: Bundle?) {
        lock.lock()
        defer { lock.unlock() }
        bundle = newBundle
    }

    /// A nil bundle means "Auto": the system's preferred language.
    func localizedString(_ key: String) -> String {
        lock.lock()
        let current = bundle
        lock.unlock()
        return current?.localizedString(forKey: key, value: nil, table: nil) ?? NSLocalizedString(key, comment: "")
    }
}

extension Notification.Name {
    static let languageDidChange = Notification.Name("languageDidChange")
}

extension String {
    var localized: String {
        LocalizationBundle.shared.localizedString(self)
    }
    
    func localized(with arguments: CVarArg...) -> String {
        return String(format: self.localized, arguments: arguments)
    }
}
