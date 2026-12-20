import SwiftUI

struct EditableKeyValueListView: View {
    @ObservedObject var draft: RequestDraft
    let keyPath: WritableKeyPath<RequestDraftData, [DraftKeyValue]>
    let onURLRebuildNeeded: Bool   // when true, edits trigger URL rebuild (Params tab)

    /// Stable id for the trailing empty row. The first keystroke keeps this id for the new
    /// row, so SwiftUI keeps the same text field and focus stays where the user is typing.
    @State private var trailingId: String = UUID().uuidString
    @State private var isBulk: Bool = false
    @State private var bulkText: String = ""

    private var isHeaders: Bool { keyPath == \RequestDraftData.headers }

    var body: some View {
        VStack(spacing: 0) {
            if isBulk {
                EditableCodeTextView(text: bulkBinding)
                bulkHint
            } else {
                columnHeader
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(displayRows) { row in
                            EditableKeyValueRow(
                                row: row,
                                isSynthetic: row.id == trailingId,
                                change: isHeaders ? draft.data.headerChange(for: row) : nil,
                                isTransportManaged: isHeaders && RequestDraftData.isTransportManaged(row.key),
                                update: { change in update(rowId: row.id, change) },
                                remove: { remove(rowId: row.id) }
                            )
                            Divider()
                        }
                        if isHeaders {
                            removedOriginRows
                        }
                    }
                }
            }

            footer
        }
    }

    // MARK: - Pieces

    private var columnHeader: some View {
        HStack(spacing: 6) {
            Toggle("", isOn: allEnabledBinding)
                .labelsHidden()
                .disabled(rows.isEmpty)
                .help("Enable or disable every row".localized)
            Color.clear.frame(width: 8)
            Text("Key".localized)
                .frame(width: KeyValueLayout.keyWidth, alignment: .leading)
            Text("Value".localized)
                .padding(.leading, 9)
            Spacer()
        }
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(Color.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var removedOriginRows: some View {
        let removed = draft.data.removedOriginHeaders
        if !removed.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("Removed from the captured request".localized)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.secondary)
                    .padding(.horizontal, 10)
                    .padding(.top, 10)
                    .padding(.bottom, 4)
                ForEach(removed) { row in
                    HStack(spacing: 6) {
                        Image(systemName: "minus")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Color.statusRed)
                            .frame(width: 26)
                        Text(row.key)
                            .strikethrough()
                            .frame(width: KeyValueLayout.keyWidth, alignment: .leading)
                        Text(row.value)
                            .strikethrough()
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .padding(.leading, 9)
                        Spacer()
                        Button("Restore".localized) { restore(row) }
                            .buttonStyle(.borderless)
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private var bulkHint: some View {
        Text("One per line as Key: Value. Start a line with // to disable it.".localized)
            .font(.system(size: 10))
            .foregroundStyle(Color.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if !isBulk {
                Button(action: addRow) {
                    Label("Add Row".localized, systemImage: "plus")
                }
                .buttonStyle(.borderless)
            }
            Text(countLabel)
                .foregroundStyle(Color.secondary)
            Spacer()
            Button(action: toggleBulk) {
                Label(isBulk ? "Table Edit".localized : "Bulk Edit".localized,
                      systemImage: isBulk ? "tablecells" : "text.alignleft")
            }
            .buttonStyle(.borderless)
            .help("Edit all rows as plain text".localized)
        }
        .font(.system(size: 11))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(nsColor: ThemeColor.contentBarColor))
    }

    private var countLabel: String {
        let sent = rows.filter { $0.enabled && !$0.key.isEmpty && !(isHeaders && RequestDraftData.isTransportManaged($0.key)) }.count
        return String(format: "%d sent".localized, sent)
    }

    // MARK: - Rows

    private var rows: [DraftKeyValue] { draft.data[keyPath: keyPath] }

    /// Persisted rows + a trailing empty row that lets users start typing immediately.
    /// The trailing row is only persisted on first edit.
    private var displayRows: [DraftKeyValue] {
        let real = rows
        if let last = real.last, last.key.isEmpty && last.value.isEmpty {
            return real
        }
        return real + [DraftKeyValue(id: trailingId)]
    }

    private var allEnabledBinding: Binding<Bool> {
        Binding(
            get: { !rows.isEmpty && rows.allSatisfy { $0.enabled } },
            set: { on in
                write(rows.map { var r = $0; r.enabled = on; return r })
            }
        )
    }

    private func addRow() {
        var arr = rows
        arr.append(DraftKeyValue())
        write(arr)
    }

    private func remove(rowId: String) {
        var arr = rows
        arr.removeAll { $0.id == rowId }
        write(arr)
    }

    private func restore(_ captured: DraftKeyValue) {
        var arr = rows
        var row = captured
        row.id = UUID().uuidString
        row.enabled = !RequestDraftData.isTransportManaged(row.key)
        arr.append(row)
        write(arr)
    }

    /// Applies one field's change to the row as it is now. Writing back a whole row
    /// captured at render time would let a quick Tab from Key to Value restore a stale key.
    private func update(rowId: String, _ change: (inout DraftKeyValue) -> Void) {
        var arr = rows
        if rowId == trailingId, !arr.contains(where: { $0.id == rowId }) {
            var row = DraftKeyValue(id: rowId)
            change(&row)
            arr.append(row)
            trailingId = UUID().uuidString
            write(arr)
            return
        }

        guard let idx = arr.firstIndex(where: { $0.id == rowId }) else { return }
        var row = arr[idx]
        change(&row)
        guard row != arr[idx] else { return }
        arr[idx] = row
        write(arr)
    }

    private func write(_ arr: [DraftKeyValue]) {
        draft.data[keyPath: keyPath] = arr
        if onURLRebuildNeeded {
            draft.data.url = draft.data.rebuildURL()
        }
        RequestDraftStore.shared.scheduleSave(draft)
    }

    // MARK: - Bulk edit

    private func toggleBulk() {
        if !isBulk {
            bulkText = Self.bulkString(from: rows)
        }
        isBulk.toggle()
    }

    private var bulkBinding: Binding<String> {
        Binding(
            get: { bulkText },
            set: { text in
                bulkText = text
                write(Self.rows(fromBulk: text, previous: rows))
            }
        )
    }

    static func bulkString(from rows: [DraftKeyValue]) -> String {
        rows.filter { !$0.key.isEmpty || !$0.value.isEmpty }
            .map { ($0.enabled ? "" : "//") + "\($0.key): \($0.value)" }
            .joined(separator: "\n")
    }

    /// Reuses the ids of rows whose key is unchanged so change markers stay stable.
    static func rows(fromBulk text: String, previous: [DraftKeyValue]) -> [DraftKeyValue] {
        var pool = previous
        return text.split(separator: "\n", omittingEmptySubsequences: true).compactMap { rawLine in
            var line = String(rawLine).trimmingCharacters(in: .whitespaces)
            var enabled = true
            if line.hasPrefix("//") {
                enabled = false
                line = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            }
            guard !line.isEmpty else { return nil }
            let key: String
            let value: String
            if let colon = line.firstIndex(of: ":") {
                key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
                value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            } else {
                key = line
                value = ""
            }
            var id = UUID().uuidString
            if let idx = pool.firstIndex(where: { $0.key == key }) {
                id = pool.remove(at: idx).id
            }
            return DraftKeyValue(id: id, key: key, value: value, enabled: enabled)
        }
    }
}

enum KeyValueLayout {
    static let keyWidth: CGFloat = 200
}

private struct EditableKeyValueRow: View {
    let row: DraftKeyValue
    let isSynthetic: Bool
    let change: RequestDraftData.RowChange?
    let isTransportManaged: Bool
    let update: ((inout DraftKeyValue) -> Void) -> Void
    let remove: () -> Void

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 6) {
            Toggle("", isOn: Binding(
                get: { row.enabled },
                set: { on in update { $0.enabled = on } }
            ))
            .labelsHidden()
            .opacity(isSynthetic ? 0 : 1)
            .disabled(isSynthetic)

            changeMarker
                .frame(width: 8)

            TextField(isSynthetic ? "Add key".localized : "Key".localized, text: Binding(
                get: { row.key },
                set: { text in update { $0.key = text } }
            ))
            .textFieldStyle(.plain)
            .font(.system(size: 11, weight: .medium).monospaced())
            .frame(width: KeyValueLayout.keyWidth - 6, alignment: .leading)

            Divider().frame(height: 14)

            TextField("Value".localized, text: Binding(
                get: { row.value },
                set: { text in update { $0.value = text } }
            ))
            .textFieldStyle(.plain)
            .font(.system(size: 11).monospaced())
            .help(row.value)

            if isTransportManaged {
                Text("auto".localized)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.secondary)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.secondary.opacity(0.5), lineWidth: 0.5))
                    .help("Set by the network stack from the edited request, so this value is never sent.".localized)
            }

            if isSynthetic {
                Color.clear.frame(width: 16, height: 16)
            } else {
                Button(action: remove) {
                    Image(systemName: "minus.circle")
                        .foregroundStyle(Color.secondary)
                }
                .buttonStyle(.borderless)
                .opacity(isHovering ? 1 : 0.35)
                .help("Remove row".localized)
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 10)
        .opacity(row.enabled || isSynthetic ? 1.0 : 0.5)
        .background(isHovering ? Color.primary.opacity(0.04) : Color.clear)
        .onHover { isHovering = $0 }
    }

    @ViewBuilder
    private var changeMarker: some View {
        switch change {
        case .modified:
            Circle().fill(Color.statusOrange).frame(width: 6, height: 6)
                .help("Changed from the captured request".localized)
        case .added:
            Circle().fill(Color.statusGreen).frame(width: 6, height: 6)
                .help("Not in the captured request".localized)
        case .unchanged, .none:
            Color.clear.frame(width: 6, height: 6)
        }
    }
}
