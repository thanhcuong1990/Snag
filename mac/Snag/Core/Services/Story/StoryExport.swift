import Foundation

/// A story as files to share.
extension FlowStory {

    struct File: Sendable {
        let path: String
        let data: Data
    }

    /// `story.html` for people, `story.md` for text, and the pictures both show.
    var files: [File] {
        [File(path: "story.html", data: Data(html(inlinesPictures: false).utf8)), File(path: "story.md", data: Data(markdown.utf8))]
            + scenes.map { File(path: Self.picture($0), data: $0.frame.image) }
    }

    static func picture(_ scene: Scene) -> String { String(format: "screens/%03d.jpg", scene.id) }

    /// Such as `3 screens, 1 request`.
    var summary: String {
        let parts = [(scenes.count, "screen"), (requests, "request"), (events, "event"), (failures, "failure")]
        return parts.filter { $0.0 > 0 || $0.1 == "screen" }.map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }.joined(separator: ", ")
    }

    private static func clock(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: Locale(identifier: "en_GB")).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))
    }

    private var day: String { startedAt.formatted(Date.FormatStyle(locale: Locale(identifier: "en_GB")).day().month(.wide).year()) }

    var markdown: String {
        var lines = ["# \(app) on \(device)", "", "\(day), \(Self.clock(startedAt)). \(summary)."]
        for scene in scenes {
            let lasted = scene.duration.map { ", \(String(format: "%.1f", $0)) s" } ?? ""
            lines += ["", "## \(scene.id). \(Self.clock(scene.frame.takenAt))\(lasted)", "", "![Screen \(scene.id)](\(Self.picture(scene)))"]
            if !scene.items.isEmpty { lines.append("") }
            for item in scene.items {
                let title = item.title.replacing("`", with: "'")
                lines.append("- \(item.failed ? "**Failed** " : "")\(item.kind == .event ? "Event " : "")`\(title)` \(item.detail)")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// One page that needs nothing else when the pictures are in it.
    func html(inlinesPictures: Bool) -> String {
        var page = """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(Self.escaped(app))</title>
        <style>
        :root { color-scheme: light dark; --line: #8883; --soft: #8889; --bad: #d22; }
        body { font: 14px/1.5 -apple-system, system-ui, sans-serif; max-width: 860px; margin: 32px auto; padding: 0 16px; }
        h1 { font-size: 20px; margin: 0; }
        p { color: GrayText; margin: 4px 0 24px; }
        section { display: flex; gap: 24px; padding: 20px 0; border-top: 1px solid var(--line); }
        img { width: 220px; height: auto; align-self: flex-start; border: 1px solid var(--line); border-radius: 12px; }
        h2 { font-size: 13px; font-weight: 600; margin: 0 0 8px; font-variant-numeric: tabular-nums; }
        section > div { min-width: 0; flex: 1; }
        ul { list-style: none; margin: 0; padding: 0; }
        li { display: flex; gap: 12px; justify-content: space-between; padding: 4px 0; border-top: 1px solid var(--line); }
        code { font: 12px/1.6 ui-monospace, monospace; overflow-wrap: anywhere; }
        li span { color: GrayText; white-space: nowrap; font-variant-numeric: tabular-nums; }
        .event code::before { content: "event "; color: GrayText; }
        .failed code, .failed span { color: var(--bad); }
        @media (max-width: 600px) { section { flex-direction: column; } }
        </style>
        </head>
        <body>
        <h1>\(Self.escaped(app)) on \(Self.escaped(device))</h1>
        <p>\(day), \(Self.clock(startedAt)). \(summary).</p>

        """
        for scene in scenes {
            let source = inlinesPictures ? "data:image/jpeg;base64," + scene.frame.image.base64EncodedString() : Self.picture(scene)
            let lasted = scene.duration.map { ", \(String(format: "%.1f", $0)) s" } ?? ""
            page += "<section><img src=\"\(source)\" alt=\"Screen \(scene.id)\"><div><h2>\(scene.id). \(Self.clock(scene.frame.takenAt))\(lasted)</h2><ul>\n"
            for item in scene.items {
                let kind = item.kind.rawValue + (item.failed ? " failed" : "")
                page += "<li class=\"\(kind)\"><code>\(Self.escaped(item.title))</code><span>\(Self.escaped(item.detail))</span></li>\n"
            }
            page += "</ul></div></section>\n"
        }
        return page + "</body>\n</html>\n"
    }

    private static func escaped(_ text: String) -> String {
        text.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;").replacing("\"", with: "&quot;")
    }
}
