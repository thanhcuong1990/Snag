import SwiftUI
import AppKit

struct CurlHighlightedTextView: NSViewRepresentable {
    let text: String
    @Environment(\.colorScheme) var colorScheme

    private static let boldFont = NSFont.monospacedSystemFont(ofSize: TextSize.body.rawValue, weight: .semibold)

    private static let curlRegex = try? NSRegularExpression(pattern: "^curl\\b", options: [])
    private static let shortOptionRegex = try? NSRegularExpression(pattern: "-(H|X|d|u|A|e|k|L|s|I|v|b|c|o|f)\\b", options: [])
    private static let longOptionRegex = try? NSRegularExpression(pattern: "--[a-z][a-z-]*", options: [])
    private static let singleQuoteRegex = try? NSRegularExpression(pattern: "'[^']*'", options: [])
    private static let doubleQuoteRegex = try? NSRegularExpression(pattern: "\"[^\"]*\"", options: [])
    private static let urlRegex = try? NSRegularExpression(pattern: "https?://[\\w.\\-/\\?&%=~_:#@\\[\\]!$*+,;•]+", options: [])
    private static let backslashRegex = try? NSRegularExpression(pattern: "\\\\", options: [])

    func makeNSView(context: Context) -> NSScrollView {
        CodeText.makeScrollView().0
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        let textView = nsView.documentView as! NSTextView

        if let appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua) {
            appearance.performAsCurrentDrawingAppearance {
                textView.textStorage?.setAttributedString(highlightedText(from: text))
                nsView.drawsBackground = true
                nsView.backgroundColor = DetailsTheme.jsonViewerBackgroundNSColor()
            }
        }
    }

    private func highlightedText(from content: String) -> NSAttributedString {
        let attributedString = NSMutableAttributedString(string: content, attributes: [
            .foregroundColor: ThemeColor.textColor,
            .font: CodeText.font,
            .paragraphStyle: CodeText.paragraph(hangingIndent: 40)
        ])

        // Safety check first — bail before any regex work for very large text.
        if content.count > 100 * 1024 { // 100KB threshold
            return attributedString
        }

        let range = NSRange(content.startIndex..., in: content)

        func apply(_ regex: NSRegularExpression?, color: NSColor, bold: Bool = false) {
            guard let regex else { return }
            regex.enumerateMatches(in: content, options: [], range: range) { match, _, _ in
                if let matchRange = match?.range {
                    attributedString.addAttribute(.foregroundColor, value: color, range: matchRange)
                    if bold {
                        attributedString.addAttribute(.font, value: Self.boldFont, range: matchRange)
                    }
                }
            }
        }

        apply(Self.curlRegex, color: CodeText.nameColor, bold: true)
        apply(Self.shortOptionRegex, color: CodeText.nameColor)
        apply(Self.longOptionRegex, color: CodeText.nameColor)
        apply(Self.singleQuoteRegex, color: CodeText.stringColor)
        apply(Self.doubleQuoteRegex, color: CodeText.stringColor)
        apply(Self.urlRegex, color: CodeText.urlColor)
        apply(Self.backslashRegex, color: ThemeColor.secondaryLabelColor)

        return attributedString
    }
}
