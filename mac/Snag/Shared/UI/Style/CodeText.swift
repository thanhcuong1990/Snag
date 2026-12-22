import AppKit

/// How bodies, raw headers and commands look. The JSON tree uses the same sizes and colors.
@MainActor
enum CodeText {
    static let font = NSFont.monospacedSystemFont(ofSize: TextSize.body.rawValue, weight: .regular)
    static let nameColor = NSColor.dynamic(light: NSColor(hex: "#0451A5"), dark: NSColor(hex: "#9CDCFE"))
    static let stringColor = NSColor.dynamic(light: NSColor(hex: "#C41A16"), dark: NSColor(hex: "#CE9178"))
    static let urlColor = NSColor.dynamic(light: NSColor(hex: "#1A7F37"), dark: NSColor(hex: "#B5CEA8"))

    /// Wrapped lines start at `hangingIndent`, so they read as part of the line above.
    static func paragraph(hangingIndent: CGFloat = 0) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        style.tabStops = []
        style.defaultTabInterval = 20
        style.headIndent = hangingIndent
        return style
    }

    /// Selectable text whose edge lines up with the tabs above it.
    static func makeScrollView() -> (NSScrollView, NSTextView) {
        let scrollView = NSTextView.scrollableTextView()
        guard let textView = scrollView.documentView as? NSTextView else {
            preconditionFailure("scrollableTextView() has no text view")
        }
        textView.isEditable = false
        textView.isSelectable = true
        textView.font = font
        textView.textColor = ThemeColor.textColor
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 12, height: 10)
        textView.textContainer?.lineFragmentPadding = 0
        textView.defaultParagraphStyle = paragraph()
        textView.typingAttributes[.paragraphStyle] = paragraph()
        scrollView.drawsBackground = true
        scrollView.backgroundColor = DetailsTheme.jsonViewerBackgroundNSColor()
        return (scrollView, textView)
    }
}
