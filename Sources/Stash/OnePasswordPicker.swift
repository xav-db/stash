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
            defer { isRefreshing = false }
            do {
                state = .loaded(try await client.listItems())
                message = nil
            } catch {
                let description = error.localizedDescription
                if case .loaded = state { message = description } else { state = .failed(description) }
            }
            refilter(keepingSelection: true)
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

    private func refilter(keepingSelection: Bool = false) {
        let query = SearchQuery(query)
        filtered =
            if case .loaded(let items) = state { items.filter { $0.matches(query) } } else { [] }
        keepingSelection ? cursor.resize(count: filtered.count) : cursor.reset(count: filtered.count)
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
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "key.fill").foregroundStyle(.blue)
                TextField("Search 1Password", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($searchFocused)
                if model.isRefreshing || model.fetching != nil {
                    ProgressView().controlSize(.small)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            Divider()
            content
            if let status {
                Divider()
                Text(status)
                    .font(.caption)
                    .foregroundStyle(model.fetching == nil ? .red : .secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
            }
            Divider()
            Text("⏎ password   ⌘U username   ⌘O one-time code   ⇧ copy only   ⌘R refresh")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
        }
        .onChange(of: model.focusRequest) { searchFocused = true }
        .onAppear { searchFocused = true }
    }

    private var status: String? {
        model.fetching.map { "Fetching \($0.displayName.lowercased()) from 1Password…" } ?? model.message
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .loading:
            ProgressView("Loading items…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let error):
            VStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle").font(.title).foregroundStyle(.orange)
                Text(error).multilineTextAlignment(.center).textSelection(.enabled)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .loaded where model.filtered.isEmpty:
            Text("No matches").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        case .loaded:
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(model.filtered.enumerated()), id: \.element.id) { row, item in
                            ItemRow(item: item, isSelected: row == model.cursor.index)
                                .id(item.id)
                                .contentShape(Rectangle())
                                .onTapGesture(count: 2) { model.choose(row: row) }
                                .onTapGesture { model.select(row: row) }
                        }
                    }
                    .padding(6)
                }
                .onChange(of: model.cursor.index) { _, index in
                    guard let index, model.filtered.indices.contains(index) else { return }
                    proxy.scrollTo(model.filtered[index].id)
                }
            }
        }
    }
}

private struct ItemRow: View {
    let item: OPItem
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).lineLimit(1)
                Text(
                    [item.subtitle, item.vault.name].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(
                        separator: " · ")
                )
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6).fill(isSelected ? Color.accentColor.opacity(0.28) : .clear))
    }

    private var symbol: String {
        switch item.category {
        case "LOGIN": "person.badge.key"
        case "PASSWORD": "key"
        case "CREDIT_CARD": "creditcard"
        case "SECURE_NOTE": "note.text"
        case "API_CREDENTIAL": "terminal"
        case "SSH_KEY": "lock.shield"
        default: "doc"
        }
    }
}
