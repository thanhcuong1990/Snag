import CoreGraphics

/// Which columns fit beside a name wide enough to tell requests apart.
struct PacketColumns: Equatable {
    static let status: CGFloat = 75
    static let method: CGFloat = 60
    static let duration: CGFloat = 70
    static let size: CGFloat = 70
    static let time: CGFloat = 100
    static let horizontalPadding: CGFloat = 16
    static let minimumName: CGFloat = 180

    let showsRequestSize: Bool
    let showsResponseSize: Bool

    init(width: CGFloat) {
        let always = Self.status + Self.method + Self.duration + Self.time
            + Self.horizontalPadding * 2 + Self.minimumName
        showsResponseSize = width >= always + Self.size
        showsRequestSize = width >= always + Self.size * 2
    }
}
