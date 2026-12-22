import AppKit
import SwiftUI

/// The Mocks window: one window, with the rule being edited.
@MainActor
final class MocksWindowController: NSObject, ObservableObject {

    static let shared = MocksWindowController()

    /// The rule as edited, before it is saved.
    @Published var draft: MockRuleDraft?

    private var window: NSWindow?

    @objc func show(_ sender: Any?) {
        if draft == nil, let first = MockStore.shared.rules.first { draft = MockRuleDraft(first) }
        let window = window ?? makeWindow()
        self.window = window
        window.makeKeyAndOrderFront(nil)
    }

    /// Opens the rule that already answers this request, or a new one that repeats its response.
    func mock(_ packet: SnagPacket) {
        if let mockId = packet.requestInfo?.mockId, let rule = MockStore.shared.rules.first(where: { $0.id == mockId }) {
            draft = MockRuleDraft(rule)
            show(nil)
            return
        }
        do {
            var rule = try MockRule.copying(packet)
            rule.url = String(rule.url.prefix { $0 != "?" })
            if let existing = MockStore.shared.rules.first(where: { $0.hasSameMatch(as: rule) }) { rule = existing }
            draft = MockRuleDraft(rule, isBodyCut: packet.requestInfo?.isResponseBodyIncomplete == true)
            show(nil)
        } catch {
            let alert = NSAlert()
            alert.messageText = "This request cannot be mocked".localized
            alert.informativeText = error.message
            alert.runModal()
        }
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: MocksView()))
        window.title = "Mocks".localized
        window.setContentSize(NSSize(width: 960, height: 620))
        window.contentMinSize = NSSize(width: 760, height: 420)
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName("MocksWindow")
        return window
    }
}

/// A rule as text the user can edit.
struct MockRuleDraft: Equatable {

    private let original: MockRule
    var method: String?
    var url: String
    var status: String
    var delay: String
    var headers: String
    var body: String
    /// Nil once the user replaces a body that is not text.
    var binaryBody: Data?
    /// Whether the captured response this came from was cut short.
    let isBodyCut: Bool

    init(_ rule: MockRule, isBodyCut: Bool = false) {
        original = rule
        self.isBodyCut = isBodyCut
        method = rule.method
        url = rule.url
        status = String(rule.statusCode)
        delay = String(rule.delayMs)
        headers = rule.headers.keys.sorted { $0.lowercased() < $1.lowercased() }
            .map { "\($0): \(rule.headers[$0] ?? "")" }.joined(separator: "\n")
        if let text = String(data: rule.body, encoding: .utf8) {
            body = Self.pretty(text)
        } else {
            body = ""
            binaryBody = rule.body
        }
    }

    var id: String { original.id }
    var target: MockRule.Target { original.target }

    func makeRule() throws(MockRule.Problem) -> MockRule {
        var rule = original
        rule.method = method
        rule.url = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let code = Int(status.trimmingCharacters(in: .whitespaces)) else {
            throw MockRule.Problem(message: "The status must be a number, such as 500.")
        }
        guard let milliseconds = Int(delay.trimmingCharacters(in: .whitespaces)) else {
            throw MockRule.Problem(message: "The delay must be a number of milliseconds.")
        }
        rule.statusCode = code
        rule.delayMs = milliseconds
        rule.headers = [:]
        for line in headers.split(whereSeparator: \.isNewline) where !line.allSatisfy(\.isWhitespace) {
            guard let colon = line.firstIndex(of: ":") else {
                throw MockRule.Problem(message: "Write each header as Name: value. “\(line)” has no colon.")
            }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces)
            rule.headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        rule.body = binaryBody ?? Data(body.utf8)
        rule.fillContentType()
        try rule.validate()
        return rule
    }

    /// Indents JSON and keeps the order of its keys. Other text is returned as it is.
    private static func pretty(_ text: String) -> String {
        guard let first = text.first(where: { !$0.isWhitespace }), first == "{" || first == "[",
              (try? JSONSerialization.jsonObject(with: Data(text.utf8))) != nil else { return text }
        var result = ""
        var depth = 0
        var inString = false, escaped = false
        var characters = Array(text)[...]
        func newline() { result += "\n" + String(repeating: "  ", count: depth) }
        while let character = characters.popFirst() {
            if inString {
                result.append(character)
                if escaped { escaped = false } else if character == "\\" { escaped = true } else if character == "\"" { inString = false }
                continue
            }
            switch character {
            case "\"":
                inString = true
                result.append(character)
            case "{", "[":
                result.append(character)
                characters = characters.drop(while: \.isWhitespace)
                if let next = characters.first, next == "}" || next == "]" {
                    result.append(characters.removeFirst())
                } else {
                    depth += 1
                    newline()
                }
            case "}", "]":
                depth -= 1
                newline()
                result.append(character)
            case ",":
                result.append(character)
                newline()
            case ":":
                result += ": "
            default:
                if !character.isWhitespace { result.append(character) }
            }
        }
        return result
    }
}
