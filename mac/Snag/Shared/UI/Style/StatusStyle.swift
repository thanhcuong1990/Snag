import SwiftUI

extension Color {
    /// Selection, active filters and tabs, links and main buttons.
    static var snagAccent: Color { Color(nsColor: ThemeColor.rowSelectedColor) }
    static var separator: Color { Color(nsColor: ThemeColor.separatorColor) }
    static var bar: Color { Color(nsColor: ThemeColor.contentBarColor) }

    static func status(_ code: String?) -> Color {
        guard let code, !code.isEmpty, code != "---" else { return .secondaryLabelColor }
        switch code.first {
        case "2": return .statusGreen
        case "3": return .statusOrange
        case "4", "5", "E": return .statusRed
        default: return .secondaryLabelColor
        }
    }

    static func method(_ method: String?) -> Color {
        switch method?.uppercased() {
        case "GET": return .methodGet
        case "POST": return .methodPost
        case "PUT": return .methodPut
        case "PATCH": return .methodPatch
        case "DELETE": return .methodDelete
        default: return .secondaryLabelColor
        }
    }
}
