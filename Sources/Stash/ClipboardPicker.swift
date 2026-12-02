import AppKit
import Observation
import StashCore
import SwiftUI

@MainActor @Observable
final class ClipboardPickerModel: PickerModel {
    enum Mode: Equatable {
        case browsing
        /// `createdPin` is true when renaming started on a history item, so cancelling
        /// undoes the pin that was created for it.
        case renaming(pinID: UUID, draft: String, createdPin: Bool)
    }

    var query = "" {
        didSet { reload(keepingSelection: false) }
    }
    var mode = Mode.browsing
    private(set) var entries: [Entry] = []
    private(set) var cursor = ListCursor(count: 0)
    /// Bumped whenever the search field should take focus.
    private(set) var focusRequest = 0
    /// The secret whose value is shown in the detail pane (after ⌘I and authentication).
    private(set) var revealedID: UUID?
    /// While the Touch ID prompt is up; it takes focus, and the panel must stay open under it.
    private(set) var isAuthenticating = false

    @ObservationIgnored let clipboard: ClipboardController
    @ObservationIgnored private let gate: SecretGate
    @ObservationIgnored var dismiss: (Dismissal) -> Void = { _ in }
    @ObservationIgnored var settled: () -> Void = {}

    init(clipboard: ClipboardController, gate: SecretGate) {
        self.clipboard = clipboard
        self.gate = gate
    }

    var selected: Entry? { cursor.index.map { entries[$0] } }
    var keepsOpenWhenInactive: Bool { isAuthenticating }

    func willShow() {
        mode = .browsing
        query = ""
        revealedID = nil
        reload(keepingSelection: false)
        focusRequest += 1
    }

    func didDismiss() {
        // Closing mid-rename by any route (click away, hotkey, switch picker) cancels it.
        undoCreatedPin()
        mode = .browsing
        revealedID = nil
    }

    func reload(keepingSelection: Bool) {
        entries = clipboard.store.entries(matching: query)
        keepingSelection ? cursor.resize(count: entries.count) : cursor.reset(count: entries.count)
    }

    func choose(row: Int, paste: Bool) {
        guard cursor.select(row), let entry = selected else { return }
        guard let kind = entry.secretKind else {
            clipboard.copy(entry.text)
            return dismiss(paste ? .paste : .copyOnly)
        }
        // Secrets are written flagged and cleared later, like 1Password values.
        authorize("\(paste ? "paste" : "copy") \(kind.article) \(kind.displayName)") { [self] in
            clipboard.copySecret(entry.text, clearAfter: Preferences.secretClearDelay)
            dismiss(paste ? .paste : .copyOnly)
        }
    }

    /// Runs `action` once the user has authenticated. Ignored while a prompt is already up.
    private func authorize(_ reason: String, then action: @escaping @MainActor () -> Void) {
        guard !isAuthenticating else { return }
        isAuthenticating = true
        Task {
            let allowed = await gate.authorize(reason)
            isAuthenticating = false
            if allowed { action() }
            // Brings the panel back after the prompt (no-op if the action closed it).
            settled()
        }
    }

    /// ⌘L: marks the selected entry secret, or (after authenticating) shows it in the clear.
    private func toggleSecret() {
        guard let entry = selected else { return }
        let reselect = { [self] (id: UUID?) in
            reload(keepingSelection: true)
            if let row = entries.firstIndex(where: { $0.id == id }) { cursor.select(row) }
        }
        guard let kind = entry.secretKind else {
            return reselect(clipboard.setProtection(of: entry, to: .secret))
        }
        authorize("show \(kind.article) \(kind.displayName) in the clear") { [self] in
            revealedID = nil
            reselect(clipboard.setProtection(of: entry, to: .plain))
        }
    }

    /// ⌘I: shows or hides the selected secret's value in the detail pane.
    private func toggleReveal() {
        guard let entry = selected, let kind = entry.secretKind else { return }
        guard revealedID != entry.id else { revealedID = nil; return }
        authorize("reveal \(kind.article) \(kind.displayName)") { [self] in
            revealedID = entry.id
        }
    }

    func select(row: Int) {
        cursor.select(row)
    }

    func handleKey(_ event: NSEvent) -> Bool {
        if case .renaming(let pinID, let draft, _) = mode {
            switch event.keyCode {
            case _ where event.isReturn:
                clipboard.rename(pin: pinID, to: draft)
                endRenaming()
                return true
            case KeyCode.escape:
                undoCreatedPin()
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
            if let row = entries.firstIndex(where: { $0.id == pin.id }) {
                cursor.select(row)
            }
        case (_, [.command], "p"):
            guard let entry = selected else { return true }
            clipboard.togglePin(entry)
            reload(keepingSelection: true)
        case (_, [.command], "r"):
            startRenaming()
        case (_, [.command], "l"):
            toggleSecret()
        case (_, [.command], "i"):
            toggleReveal()
        case (let keyCode, [.command], _) where KeyCode.digitRow[keyCode] != nil:
            choose(row: KeyCode.digitRow[keyCode]! - 1, paste: paste)
        default:
            return false
        }
        return true
    }

    /// Renames the selected pin, pinning a history item first if needed.
    private func startRenaming() {
        let target: (pin: Pin, created: Bool)? =
            switch selected {
            case .pin(let pin): (pin, false)
            case .history(let item):
                clipboard.togglePin(.history(item))
                    ? clipboard.store.pins.first { $0.text == item.text }.map { ($0, true) } : nil
            case nil: nil
            }
        guard let (pin, created) = target else { return }
        reload(keepingSelection: false)
        if let row = entries.firstIndex(where: { $0.id == pin.id }) {
            cursor.select(row)
        }
        mode = .renaming(pinID: pin.id, draft: pin.label ?? "", createdPin: created)
    }

    /// If a rename that pinned a history item is being abandoned, unpin it again.
    private func undoCreatedPin() {
        guard case .renaming(let pinID, _, true) = mode,
            let pin = clipboard.store.pins.first(where: { $0.id == pinID })
        else { return }
        clipboard.togglePin(.pin(pin))
    }

    private func endRenaming() {
        mode = .browsing
        reload(keepingSelection: true)
        focusRequest += 1
    }
}

struct ClipboardPickerView: View {
    @Bindable var model: ClipboardPickerModel
    @FocusState private var searchFocused: Bool

    var body: some View {
        PickerScaffold(hints: hints) {
            searchField
        } results: {
            results
        } detail: {
            if let entry = model.selected {
                EntryDetail(entry: entry, revealed: model.revealedID == entry.id)
            } else {
                Color.clear
            }
        }
        .onChange(of: model.focusRequest) { searchFocused = true }
        .onAppear { searchFocused = true }
    }

    /// One text field for both searching and naming a pin. Swapping in a second field would
    /// drop keyboard focus (the new field doesn't exist yet when focus is requested), so while
    /// renaming the same field just edits the pin's name instead of the query.
    @ViewBuilder private var searchField: some View {
        let isRenaming = if case .renaming = model.mode { true } else { false }
        Image(systemName: isRenaming ? "pin.fill" : "magnifyingglass")
            .foregroundStyle(isRenaming ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
        TextField(
            isRenaming ? "Name this pin (leave blank to clear)" : "Search clipboard",
            text: isRenaming ? labelDraft : $model.query
        )
        .textFieldStyle(.plain)
        .focused($searchFocused)
        if model.clipboard.isPaused && !isRenaming {
            Badge(text: "Paused", symbol: "pause.fill", tint: .orange)
        }
    }

    @ViewBuilder private var results: some View {
        if model.entries.isEmpty {
            if model.query.isEmpty {
                ContentUnavailableView(
                    "Nothing copied yet", systemImage: "doc.on.clipboard",
                    description: Text("Copy something and it shows up here."))
            } else {
                ContentUnavailableView.search(text: model.query)
            }
        } else {
            ResultList(
                items: model.entries, selectedIndex: model.cursor.index,
                onSelect: { model.select(row: $0) }, onChoose: { model.choose(row: $0, paste: true) }
            ) { entry, row, _ in
                let presentation = EntryPresentation(entry)
                ResultRow(
                    symbol: presentation.symbol, tint: presentation.tint, title: presentation.title,
                    subtitle: presentation.subtitle, accessory: row < 9 ? "⌘\(row + 1)" : nil)
            }
        }
    }

    private var hints: [KeyHint] {
        if case .renaming = model.mode {
            return [KeyHint(keys: "⏎", label: "save name"), KeyHint(keys: "esc", label: "cancel")]
        }
        let base = [
            KeyHint(keys: "⏎", label: "paste"), KeyHint(keys: "⇧⏎", label: "copy"),
            KeyHint(keys: "⌘P", label: "pin"), KeyHint(keys: "⌘R", label: "name"),
        ]
        guard model.selected?.secretKind != nil else {
            return base + [
                KeyHint(keys: "⌘L", label: "mark secret"), KeyHint(keys: "⌥⌘↑↓", label: "reorder"),
                KeyHint(keys: "⌘⌫", label: "delete"),
            ]
        }
        return base + [
            KeyHint(keys: "⌘I", label: model.revealedID == model.selected?.id ? "hide" : "reveal"),
            KeyHint(keys: "⌘L", label: "unmark"), KeyHint(keys: "⌘⌫", label: "delete"),
        ]
    }

    private var labelDraft: Binding<String> {
        Binding {
            guard case .renaming(_, let draft, _) = model.mode else { return "" }
            return draft
        } set: { draft in
            guard case .renaming(let id, _, let created) = model.mode else { return }
            model.mode = .renaming(pinID: id, draft: draft, createdPin: created)
        }
    }
}

/// How an entry is labelled in the list and detail pane.
private struct EntryPresentation {
    let symbol: String
    let tint: Color
    let title: String
    let subtitle: String?
    let url: URL?

    init(_ entry: Entry) {
        if let kind = entry.secretKind {
            url = nil
            symbol = "lock.fill"
            let masked = SecretKind.maskedPreview(of: entry.text)
            switch entry {
            case .pin(let pin):
                tint = .orange
                title = pin.label ?? kind.displayName
                subtitle = pin.label == nil ? masked : "\(kind.displayName) · \(masked)"
            case .history(let item):
                tint = .purple
                title = kind.displayName
                subtitle = "\(masked) · \(item.copiedAt.formatted(.relative(presentation: .named)))"
            }
            return
        }
        let head = entry.text.prefix(4000)
        let trimmed = head.trimmingCharacters(in: .whitespacesAndNewlines)
        url =
            (trimmed.hasPrefix("https://") || trimmed.hasPrefix("http://")) && !trimmed.contains(where: \.isWhitespace)
            ? URL(string: trimmed) : nil
        let firstLine =
            head.split(whereSeparator: \.isNewline).first { !$0.allSatisfy(\.isWhitespace) }
            .map { String($0.trimmingCharacters(in: .whitespaces).prefix(300)) } ?? ""
        let urlTitle = url.flatMap(\.host)
        switch entry {
        case .pin(let pin):
            symbol = "pin.fill"
            tint = .orange
            title = pin.label ?? urlTitle ?? firstLine
            subtitle = firstLine
        case .history(let item):
            symbol = url == nil ? "text.alignleft" : "link"
            tint = url == nil ? .gray : .blue
            title = urlTitle ?? firstLine
            subtitle =
                url == nil
                ? item.copiedAt.formatted(.relative(presentation: .named))
                : firstLine
        }
    }
}

private struct EntryDetail: View {
    let entry: Entry
    let revealed: Bool

    var body: some View {
        if let kind = entry.secretKind, !revealed {
            SecretDetail(entry: entry, kind: kind)
        } else {
            details
        }
    }

    private var details: some View {
        let presentation = EntryPresentation(entry)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                if let kind = entry.secretKind {
                    Badge(text: kind.displayName, symbol: "lock.open.fill", tint: .purple)
                }
                switch entry {
                case .pin: Badge(text: "Pinned", symbol: "pin.fill", tint: .orange)
                case .history(let item):
                    if entry.secretKind == nil {
                        Badge(
                            text: presentation.url == nil ? "Text" : "Link", symbol: presentation.symbol,
                            tint: presentation.tint)
                    }
                    Text(item.copiedAt.formatted(.relative(presentation: .named)))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            if case .pin(let pin) = entry, let label = pin.label {
                Text(label).font(.system(size: 18, weight: .semibold))
            }
            ScrollView {
                Text(entry.text.prefix(20_000))
                    .font(.system(size: 12.5, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .scrollIndicators(.automatic)
            Text(stats)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .padding(20)
    }

    private var stats: String {
        let characters = entry.text.count
        let lines = entry.text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count
        return "\(characters.formatted()) characters · \(lines.formatted()) \(lines == 1 ? "line" : "lines")"
    }
}

/// The detail pane for a hidden secret: what it is, never what it says.
private struct SecretDetail: View {
    let entry: Entry
    let kind: SecretKind

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Badge(text: kind.displayName, symbol: "lock.fill", tint: .purple)
                if case .pin = entry { Badge(text: "Pinned", symbol: "pin.fill", tint: .orange) }
                Spacer()
            }
            if case .pin(let pin) = entry, let label = pin.label {
                Text(label).font(.system(size: 18, weight: .semibold))
            }
            Text(SecretKind.maskedPreview(of: entry.text))
                .font(.system(size: 15, design: .monospaced))
                .foregroundStyle(.secondary)
            Spacer()
            Text(footnote)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .padding(20)
    }

    private var footnote: String {
        let expiry = if case .history = entry { " Leaves history 10 minutes after copying." } else { "" }
        return "Hidden. Pasting or revealing asks for Touch ID.\(expiry)"
    }
}

extension SecretKind {
    /// "a" or "an", for prompts like "paste an OpenAI key".
    var article: String {
        displayName.first.map { "AEIOU".contains($0.uppercased()) } == true ? "an" : "a"
    }
}
