import AppKit

enum AppearanceMode: String, CaseIterable, Identifiable {
    case auto, light, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: "System".localized
        case .light: "Light".localized
        case .dark: "Dark".localized
        }
    }

    @MainActor func apply() {
        NSApp.appearance = switch self {
        case .auto: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}
