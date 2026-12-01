import AppKit
import Observation
import StashCore
import SwiftUI

@MainActor @Observable
final class OnePasswordPickerModel: PickerModel {
    enum ListState {
        case loading
        case loaded([OPItem])
        case failed(String)
    }

    private(set) var state = ListState.loading
    var query = "" {
        didSet { refilter() }
    }
    private(set) var filtered: [OPItem] = []
    private(set) var cursor = ListCursor(count: 0)
    /// The field being fetched; non-nil while waiting on 1Password (e.g. Touch ID).
    private(set) var fetching: OPField?
    /// Last fetch or refresh error, shown above the footer.
    private(set) var message: String?
    private(set) var isRefreshing = false
    private(set) var focusRequest = 0

    @ObservationIgnored let clipboard: ClipboardController
    @ObservationIgnored var dismiss: (Dismissal) -> Void = { _ in }
    @ObservationIgnored var settled: () -> Void = {}
    @ObservationIgnored private var fetchTask: Task<Void, Never>?

    init(clipboard: ClipboardController) {
        self.clipboard = clipboard
    }

    var selected: OPItem? { cursor.index.map { filtered[$0] } }

    /// 1Password may show an unlock prompt that takes focus; don't close underneath it.
    var keepsOpenWhenInactive: Bool { fetching != nil || isRefreshing }

    func willShow() {
        query = ""
        message = nil
        focusRequest += 1
        refresh()
    }

    func didDismiss() {
        // A secret that arrives after the user cancelled must not be copied or pasted.
        fetchTask?.cancel()
        fetchTask = nil
        fetching = nil
    }

    /// Reloads item metadata. Cached items stay visible while refreshing.
    func refresh() {
        guard !isRefreshing else { return }
        guard let client = makeClient() else {
            state = .failed(OnePasswordError.cliNotFound.localizedDescription)
            refilter()
            return
        }
        isRefreshing = true
        Task {
            do {
                state = .loaded(try await client.listItems())
                message = nil
            } catch {
                let description = error.localizedDescription
                if case .loaded = state { message = description } else { state = .failed(description) }
            }
            refilter(keepingSelection: true)
            isRefreshing = false
            settled()
        }
    }

    func fetch(_ field: OPField, paste: Bool) {
        guard fetching == nil, let item = selected else { return }
        guard let client = makeClient() else {
            message = OnePasswordError.cliNotFound.localizedDescription
            return
        }
        fetching = field
        message = nil
        fetchTask = Task {
            do {
                let value = try await client.value(of: field, for: item)
                guard !Task.isCancelled else { return }
                fetching = nil
                if field.isSecret {
                    clipboard.copySecret(value, clearAfter: Preferences.secretClearDelay)
                } else {
                    clipboard.copy(value)
                }
                dismiss(paste ? .paste : .copyOnly)
            } catch {
                guard !Task.isCancelled else { return }
                fetching = nil
                message = error.localizedDescription
                settled()
            }
        }
    }

    func choose(row: Int) {
        guard cursor.select(row) else { return }
        fetch(.password, paste: true)
    }

    func select(row: Int) {
        cursor.select(row)
    }

    func handleKey(_ event: NSEvent) -> Bool {
        if let step = event.verticalStep {
            cursor.move(by: step)
            return true
        }
        let modifiers = event.shortcutModifiers
        let paste = !modifiers.contains(.shift)
        if event.isReturn, modifiers.subtracting(.shift).isEmpty {
            fetch(.password, paste: paste)
            return true
        }
        switch (modifiers.subtracting(.shift), event.baseCharacter) {
        case ([.command], "u"): fetch(.username, paste: paste)
        case ([.command], "o"): fetch(.oneTimePassword, paste: paste)
        case ([.command], "r"): refresh()
        default: return false
        }
        return true
    }

    /// Re-applies the query. With `keepingSelection`, the selection follows the same item
    /// (by ID) when a background refresh reorders or changes the list.
    private func refilter(keepingSelection: Bool = false) {
        let keptID = selected?.id
        let query = SearchQuery(query)
        filtered =
            if case .loaded(let items) = state { items.filter { $0.matches(query) } } else { [] }
        guard keepingSelection else { return cursor.reset(count: filtered.count) }
        cursor.resize(count: filtered.count)
        if let row = filtered.firstIndex(where: { $0.id == keptID }) {
            cursor.select(row)
        }
    }

    private func makeClient() -> OnePasswordClient? {
        let executable = Preferences.opPath.map { URL(filePath: $0) } ?? OnePasswordClient.locate()
        // Generous timeout: the user may be reading a Touch ID / master password prompt.
        return executable.map { OnePasswordClient(executable: $0, runner: ProcessRunner(timeout: .seconds(90))) }
    }
}

struct OnePasswordPickerView: View {
    @Bindable var model: OnePasswordPickerModel
    @FocusState private var searchFocused: Bool

    var body: some View {
        PickerScaffold(hints: hints) {
            SymbolTile(symbol: "key.fill", tint: .blue, size: 28)
            TextField("Search 1Password", text: $model.query)
                .textFieldStyle(.plain)
                .focused($searchFocused)
            if model.isRefreshing || model.fetching != nil {
                ProgressView().controlSize(.small)
            }
        } results: {
            results
        } detail: {
            if let item = model.selected {
                ItemDetail(item: item, model: model)
            } else {
                Color.clear
            }
        }
        .onChange(of: model.focusRequest) { searchFocused = true }
        .onAppear { searchFocused = true }
    }

    private var hints: [KeyHint] {
        [
            KeyHint(keys: "⏎", label: "password"), KeyHint(keys: "⌘U", label: "username"),
            KeyHint(keys: "⌘O", label: "one-time code"), KeyHint(keys: "⇧", label: "copy only"),
            KeyHint(keys: "⌘R", label: "refresh"),
        ]
    }

    @ViewBuilder private var results: some View {
        switch model.state {
        case .loading:
            ProgressView("Loading 1Password…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let error):
            ContentUnavailableView {
                Label("1Password unavailable", systemImage: "exclamationmark.lock")
            } description: {
                Text(error).textSelection(.enabled)
            } actions: {
                Button("Try Again") { model.refresh() }.buttonStyle(.glass)
            }
        case .loaded where model.filtered.isEmpty:
            ContentUnavailableView.search(text: model.query)
        case .loaded:
            ResultList(
                items: model.filtered, selectedIndex: model.cursor.index,
                onSelect: { model.select(row: $0) }, onChoose: { model.choose(row: $0) }
            ) { item, _, _ in
                ResultRow(
                    symbol: item.symbol, tint: .blue, title: item.title,
                    subtitle: [item.subtitle, item.vault.name].compactMap { $0?.isEmpty == false ? $0 : nil }
                        .joined(separator: " · "),
                    accessory: nil)
            }
        }
    }
}

private struct ItemDetail: View {
    let item: OPItem
    let model: OnePasswordPickerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                SymbolTile(symbol: item.symbol, tint: .blue, size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).font(.system(size: 18, weight: .semibold)).lineLimit(2)
                    Label(item.vault.name, systemImage: "lock.rectangle.stack")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                if let subtitle = item.subtitle, !subtitle.isEmpty {
                    field("person", subtitle)
                }
                ForEach(item.urls.prefix(3), id: \.href) { link in
                    field("globe", URL(string: link.href)?.host ?? link.href)
                }
            }

            Spacer(minLength: 0)

            if let status {
                Label(status.text, systemImage: status.symbol)
                    .font(.system(size: 12))
                    .foregroundStyle(status.isError ? .red : .secondary)
                    .lineLimit(3)
                    .textSelection(.enabled)
            }

            HStack(spacing: 8) {
                action(.password, keys: "⏎", symbol: "key.fill").buttonStyle(.glassProminent)
                action(.username, keys: "⌘U", symbol: "person.fill").buttonStyle(.glass)
                action(.oneTimePassword, keys: "⌘O", symbol: "clock.badge.checkmark").buttonStyle(.glass)
            }
            .controlSize(.large)
            .disabled(model.fetching != nil)
        }
        .padding(20)
    }

    private func field(_ symbol: String, _ value: String) -> some View {
        Label(value, systemImage: symbol)
            .font(.system(size: 13))
            .lineLimit(1)
            .truncationMode(.middle)
            .textSelection(.enabled)
    }

    private func action(_ field: OPField, keys: String, symbol: String) -> some View {
        Button {
            model.fetch(field, paste: true)
        } label: {
            Label(field == .oneTimePassword ? "Code" : field.displayName, systemImage: symbol)
        }
        .help("\(field.displayName) (\(keys))")
    }

    private var status: (text: String, symbol: String, isError: Bool)? {
        if let field = model.fetching {
            return ("Waiting for 1Password to unlock \(field.displayName.lowercased())…", "touchid", false)
        }
        return model.message.map { ($0, "exclamationmark.triangle.fill", true) }
    }
}

extension OPItem {
    var symbol: String {
        switch category {
        case "LOGIN": "person.badge.key.fill"
        case "PASSWORD": "key.fill"
        case "CREDIT_CARD": "creditcard.fill"
        case "SECURE_NOTE": "note.text"
        case "API_CREDENTIAL": "terminal.fill"
        case "SSH_KEY": "lock.shield.fill"
        default: "doc.fill"
        }
    }
}
