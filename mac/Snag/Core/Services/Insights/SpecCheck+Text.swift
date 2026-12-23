import Foundation

extension SpecCheck.Mismatch {

    /// One sentence. `localize` translates its English formats.
    func message(_ localize: (String) -> String) -> String {
        func text(_ format: String, _ values: any CVarArg...) -> String { String(format: localize(format), arguments: values) }
        let (expected, actual) = (expected ?? "", actual ?? "")
        switch kind {
        case .type where expected == "oneOf" || expected == "anyOf": return localize("Fits none of the spec's options")
        case .type: return text("Is %1$@, spec says %2$@", actual, expected)
        case .null: return localize("Is null, spec does not allow null")
        case .missing: return localize("Missing, spec requires it")
        case .value: return text("“%1$@” is not one of: %2$@", actual, expected)
        case .status: return text("Answered %1$@, spec lists %2$@", actual, expected)
        case .endpoint: return localize("Not in the spec")
        case .extra: return text("Not in the spec (%@)", actual)
        }
    }

    /// The field, or what stands for it when the whole response is meant.
    func place(_ localize: (String) -> String) -> String {
        switch kind {
        case .status: localize("Status")
        case .endpoint: localize("Endpoint")
        default: path
        }
    }
}

extension SpecCheck.Finding {

    func matches(_ text: String) -> Bool {
        text.isEmpty || endpoint.name.localizedCaseInsensitiveContains(text) || mismatch.path.localizedCaseInsensitiveContains(text)
            || mismatch.schema?.localizedCaseInsensitiveContains(text) == true
    }
}

extension SpecCheck {

    /// The spec chosen in the Insights window.
    static var chosenFile: URL? {
        UserDefaults.standard.string(forKey: SnagConstants.apiSpecPathKey).map { URL(fileURLWithPath: $0) }
    }

    /// The findings as Markdown to paste into a chat or a ticket.
    func markdown(_ findings: [Finding], source: String, spec: String) -> String {
        var lines = ["## API spec check", "", "- \(source), \(requests) \(requests == 1 ? "request" : "requests"), \(checked) checked", "- Spec: \(spec)"]
        if findings.isEmpty { lines += ["", "No differences were found."] }
        var endpoint: RunComparison.Endpoint?
        for finding in findings {
            if finding.endpoint != endpoint { lines += ["", "### \(finding.endpoint.name)", ""] }
            endpoint = finding.endpoint
            let mismatch = finding.mismatch
            let schema = mismatch.schema.map { ", schema `\($0)`" } ?? ""
            let link = finding.ids.first.map { " (\(RequestLink.url(for: $0).absoluteString))" } ?? ""
            lines.append("- `\(mismatch.place { $0 })`: \(mismatch.message { $0 })\(schema), \(finding.count)×\(link)")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// Checks the requests of a run as they arrive, each response once.
actor SpecChecker {

    private var file: OpenAPISpecFile.Loaded?
    private var known: [String: SpecCheck.Result?] = [:]

    func check(_ calls: [RunComparison.Call], with url: URL) throws -> SpecCheck {
        let loaded = try OpenAPISpecFile.shared.load(url)
        if file?.url != loaded.url || file?.modified != loaded.modified { known = [:] }
        file = loaded
        var results: [String: SpecCheck.Result?] = [:]
        for call in calls where call.info.endDate != nil {
            results[call.id] = known[call.id] ?? SpecCheck.result(call.info, spec: loaded.spec)
        }
        known = results
        return SpecCheck(calls.compactMap { call in (results[call.id] ?? nil).map { (call.id, $0) } })
    }
}
