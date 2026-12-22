import SwiftUI

/// Every text size the app uses.
enum TextSize: CGFloat {
    /// Badges and counts.
    case caption = 10
    /// Labels, metadata and controls.
    case label = 11
    /// Names, messages and other content.
    case body = 12
    /// Headings.
    case title = 13
    /// The main numbers of an overview.
    case figure = 17
    /// The picture of an empty pane.
    case symbol = 28
}

extension Font {
    static func snag(_ size: TextSize, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size.rawValue, weight: weight)
    }
}

enum Radius {
    static let badge: CGFloat = 4
    static let control: CGFloat = 6
}

enum BarHeight {
    static let toolbar: CGFloat = 36
    static let columnHeader: CGFloat = 26
}
