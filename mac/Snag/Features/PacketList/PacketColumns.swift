import CoreGraphics

/// Which columns fit beside a name wide enough to tell requests apart.
struct PacketColumns: Equatable {
    static let status: CGFloat = 60
    static let method: CGFloat = 56
    static let duration: CGFloat = 62
    static let size: CGFloat = 66
    static let timing: CGFloat = 120
    static let time: CGFloat = 86
    static let spacing: CGFloat = 10
    static let horizontalPadding: CGFloat = 12
    static let minimumName: CGFloat = 200

    let showsSize: Bool
    let showsTiming: Bool
    let showsTime: Bool

    init(width: CGFloat) {
        var needed = Self.status + Self.method + Self.minimumName + Self.duration
            + Self.spacing * 3 + Self.horizontalPadding * 2
        needed += Self.size + Self.spacing
        showsSize = width >= needed
        needed += Self.timing + Self.spacing
        showsTiming = width >= needed
        needed += Self.time + Self.spacing
        showsTime = width >= needed
    }
}
