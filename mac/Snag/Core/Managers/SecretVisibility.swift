import Foundation
import Combine

/// Whether the window shows secrets, and the names the user added to the built-in list.
/// Secrets start hidden on every launch.
@MainActor
final class SecretVisibility: ObservableObject {

    static let shared = SecretVisibility()

    @Published var isRevealed = false {
        didSet { NotificationCenter.default.post(name: SnagNotifications.didChangeSecretVisibility, object: nil) }
    }

    @Published private(set) var extraNames: [String]
    @Published private(set) var rules: SecretRules

    private init() {
        let names = UserDefaults.standard.stringArray(forKey: SnagConstants.secretNamesKey) ?? []
        extraNames = names
        rules = SecretRules(extraNames: names)
    }

    /// Accepts names separated by commas or new lines.
    func setExtraNames(from text: String) {
        let names = text.split(whereSeparator: { $0 == "," || $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        UserDefaults.standard.set(names, forKey: SnagConstants.secretNamesKey)
        extraNames = names
        rules = SecretRules(extraNames: names)
        NotificationCenter.default.post(name: SnagNotifications.didChangeSecretVisibility, object: nil)
    }

    func url(_ url: String?) -> String? {
        guard let url, !isRevealed else { return url }
        return SecretMasking.maskURL(url, rules: rules)
    }

    func text(_ text: String) -> String {
        isRevealed ? text : SecretMasking.maskText(text, rules: rules)
    }
}

extension SnagPacket {

    /// The request as the window shows it: masked unless secrets are revealed.
    @MainActor var displayInfo: SnagRequestInfo? {
        guard let info = requestInfo else { return nil }
        let visibility = SecretVisibility.shared
        if visibility.isRevealed { return info }
        if let cache = maskedInfoCache, cache.source === info, cache.rules == visibility.rules {
            return cache.masked
        }
        let masked = info.masked(visibility.rules)
        maskedInfoCache = (info, visibility.rules, masked)
        return masked
    }
}
