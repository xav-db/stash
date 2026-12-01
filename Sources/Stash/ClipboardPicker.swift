import AppKit
import Observation
import StashCore
import SwiftUI

@MainActor @Observable
final class ClipboardPickerModel: PickerModel {
    enum Mode: Equatable {
        case browsing
        case renaming(pinID: UUID, draft: String)
    }

    var query = "" {
        didSet { reload(keepingSelection: false) }
    }
    var mode = Mode.browsing
    private(set) var entries: [Entry] = []
    private(set) var cursor = ListCursor(count: 0)
    /// Bumped whenever the search field should take focus.
    private(set) var focusRequest = 0

    @ObservationIgnored let clipboard: ClipboardController
    @ObservationIgnored var dismiss: (Dismissal) -> Void = { _ in }

    init(clipboard: ClipboardController) {
        self.clipboard = clipboard
    }

    var selected: Entry? { cursor.index.map { entries[$0] } }
    var keepsOpenWhenInactive: Bool { false }

    func willShow() {
        mode = .browsing
        query = ""
        reload(keepingSelection: false)
        focusRequest += 1
    }

    func didDismiss() {
        mode = .browsing
    }

    func reload(keepingSelection: Bool) {
        entries = clipboard.store.entries(matching: query)
        keepingSelection ? cursor.resize(count: entries.count) : cursor.reset(count: entries.count)
    }

    func choose(row: Int, paste: Bool) {
        guard cursor.select(row), let entry = selected else { return }
        clipboard.copy(entry.text)
        dismiss(paste ? .paste : .copyOnly)
    }

    func select(row: Int) {
        cursor.select(row)
    }

    func handleKey(_ event: NSEvent) -> Bool {
        if case .renaming(let pinID, let draft) = mode {
            switch event.keyCode {
            case _ where event.isReturn:
                clipboard.rename(pin: pinID, to: draft)
                endRenaming()
                return true
            case KeyCode.escape:
                endRenaming()
                return true
            default:
                return false
            }
        }

        if let step = event.verticalStep {
            cursor.move(by: step)
            return true
        }
        let modifiers = event.shortcutModifiers
        let paste = !modifiers.contains(.shift)
        if event.isReturn, modifiers.subtracting(.shift).isEmpty {
            cursor.index.map { choose(row: $0, paste: paste) }
            return true
        }
        guard modifiers.contains(.command) else { return false }

        switch (event.keyCode, modifiers.subtracting(.shift), event.baseCharacter) {
        case (KeyCode.delete, [.command], _):
            guard let entry = selected else { return true }
            clipboard.remove(entry)
            reload(keepingSelection: true)
        case (KeyCode.upArrow, [.command, .option], _), (KeyCode.downArrow, [.command, .option], _):
            guard case .pin(let pin) = selected else { return true }
            let offset = event.keyCode == KeyCode.upArrow ? -1 : 1
            clipboard.movePin(pin.id, by: offset)
            reload(keepingSelection: true)
            cursor.move(by: offset)
        case (_, [.command], "p"):
            guard let entry = selected else { return true }
            clipboard.togglePin(entry)
            reload(keepingSelection: true)
        case (_, [.command], "r"):
            startRenaming()
        case (_, [.command], let digit?) where Int(digit).map((1...9).contains) == true:
            choose(row: Int(digit)! - 1, paste: paste)
        default:
            return false
        }
        return true
    }

    /// Renames the selected pin, pinning a history item first if needed.
    private func startRenaming() {
        let pin: Pin? =
            switch selected {
            case .pin(let pin): pin
            case .history(let item):
                clipboard.togglePin(.history(item))
                    ? clipboard.store.pins.first { $0.text == item.text } : nil
            case nil: nil
            }
        guard let pin else { return }
        reload(keepingSelection: false)
        if let row = entries.firstIndex(where: { $0.id == pin.id }) {
            cursor.select(row)
        }
        mode = .renaming(pinID: pin.id, draft: pin.label ?? "")
    }

    private func endRenaming() {
        mode = .browsing
        reload(keepingSelection: true)
        focusRequest += 1
    }
}

struct ClipboardPickerView: View {
    @Bindable var model: ClipboardPickerModel
    @FocusState private var focus: Field?

    private enum Field { case search, label }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            Divider()
            list
            if let entry = model.selected {
                Divider()
                Text(entry.text.prefix(600))
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
            }
            Divider()
            footer
        }
        .onChange(of: model.focusRequest) { focus = .search }
        .onChange(of: model.mode) { _, mode in
            if case .renaming = mode { focus = .label } else { focus = .search }
        }
        .onAppear { focus = .search }
    }

    @ViewBuilder private var header: some View {
        if case .renaming = model.mode {
            HStack {
                Image(systemName: "pin.fill").foregroundStyle(.orange)
                TextField("Label for this pin (blank to clear)", text: labelDraft)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focus, equals: .label)
            }
        } else {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search clipboard", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focus, equals: .search)
                if model.clipboard.isPaused {
                    Text("Paused").font(.caption).foregroundStyle(.orange)
                }
            }
        }
    }

    @ViewBuilder private var list: some View {
        if model.entries.isEmpty {
            Text(model.query.isEmpty ? "Nothing copied yet" : "No matches")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(model.entries.enumerated()), id: \.element.id) { row, entry in
                            EntryRow(entry: entry, row: row, isSelected: row == model.cursor.index)
                                .id(entry.id)
                                .contentShape(Rectangle())
                                .onTapGesture(count: 2) { model.choose(row: row, paste: true) }
                                .onTapGesture { model.select(row: row) }
                        }
                    }
                    .padding(6)
                }
                .onChange(of: model.cursor.index) { _, index in
                    guard let index, model.entries.indices.contains(index) else { return }
                    proxy.scrollTo(model.entries[index].id)
                }
            }
        }
    }

    private var footer: some View {
        let hints =
            if case .renaming = model.mode {
                "⏎ save label   esc cancel"
            } else {
                "⏎ paste   ⇧⏎ copy   ⌘P pin/unpin   ⌘R label   ⌥⌘↑↓ reorder   ⌘⌫ delete"
            }
        return Text(hints)
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
    }

    private var labelDraft: Binding<String> {
        Binding {
            guard case .renaming(_, let draft) = model.mode else { return "" }
            return draft
        } set: { draft in
            guard case .renaming(let id, _) = model.mode else { return }
            model.mode = .renaming(pinID: id, draft: draft)
        }
    }
}

private struct EntryRow: View {
    let entry: Entry
    let row: Int
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            icon.frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).lineLimit(1).truncationMode(.middle)
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            if row < 9 {
                Text("⌘\(row + 1)").font(.caption.monospacedDigit()).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6).fill(isSelected ? Color.accentColor.opacity(0.28) : .clear))
    }

    private var icon: some View {
        let trimmed = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let isURL = trimmed.hasPrefix("https://") || trimmed.hasPrefix("http://")
        let (symbol, color): (String, Color) =
            switch entry {
            case .pin: ("pin.fill", .orange)
            case .history: (isURL ? "link" : "doc.plaintext", .secondary)
            }
        return Image(systemName: symbol).foregroundStyle(color)
    }

    private var title: String {
        switch entry {
        case .pin(let pin): pin.label ?? Self.firstLine(pin.text)
        case .history(let item): Self.firstLine(item.text)
        }
    }

    private var subtitle: String? {
        switch entry {
        case .pin(let pin): pin.label.map { _ in Self.firstLine(pin.text) }
        case .history(let item): item.copiedAt.formatted(.relative(presentation: .named))
        }
    }

    /// First non-empty line, capped so huge single-line values stay cheap to lay out.
    private static func firstLine(_ text: String) -> String {
        let line = text.prefix(4000).split(whereSeparator: \.isNewline).first { !$0.allSatisfy(\.isWhitespace) } ?? ""
        return String(line.trimmingCharacters(in: .whitespaces).prefix(300))
    }
}
