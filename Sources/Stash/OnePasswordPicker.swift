import AppKit
import Observation
import StashCore
import SwiftUI

@MainActor @Observable
final class OnePasswordPickerModel: PickerModel {
    enum ListState {
        case loading
        case loaded([OPItem])
        case failed(OnePasswordIssue)
    }

    enum FieldsState {
        case loading
        case loaded([OPItemField])
        case failed(String)
    }

    /// Which list the arrow keys and ⏎ act on.
    enum Pane {
        case items
        case fields
    }

    /// What ⏎ / a button asked for.
    enum Target {
        case quick(OPQuickField)
        case field(OPItemField)

        var label: String {
            switch self {
            case .quick(let quick): quick.displayName.lowercased()
            case .field(let field): field.displayLabel
            }
        }
    }

    /// The item list is reused for this long before opening the picker refreshes it.
    static let listMaxAge = Duration.seconds(300)

    private(set) var state = ListState.loading
    var query = "" {
        didSet {
            pane = .items
            refilter()
        }
    }
    private(set) var filtered: [OPItem] = []
    private(set) var cursor = ListCursor(count: 0)
    private(set) var pane = Pane.items
    private(set) var fieldCursor = ListCursor(count: 0)
    /// Field lists by item ID. Metadata only; secret values are never stored.
    private(set) var fieldsByItem: [String: FieldsState] = [:]
    /// Label of what is being fetched; non-nil while waiting on 1Password (e.g. Touch ID).
    private(set) var fetching: String?
    /// Last fetch or refresh error, shown above the buttons.
    private(set) var message: String?
    private(set) var isRefreshing = false
    private(set) var focusRequest = 0

    @ObservationIgnored let clipboard: ClipboardController
    /// The `op` binary (path and modification date) whose 1Password signature was last verified.
    @ObservationIgnored private var verifiedCLI: String?
    @ObservationIgnored var dismiss: (Dismissal) -> Void = { _ in }
    @ObservationIgnored var settled: () -> Void = {}
    @ObservationIgnored private var fetchTask: Task<Void, Never>?
    @ObservationIgnored private var fieldsTask: Task<Void, Never>?
    /// In-flight field loads by item ID, shared by the debounced preload and fetches.
    @ObservationIgnored private var fieldLoads: [String: Task<[OPItemField], any Error>] = [:]
    @ObservationIgnored private var lastRefresh: ContinuousClock.Instant?
    @ObservationIgnored private var lastSelectedID: String?
    /// Background work (refresh completion, preloads) only starts new `op` calls while shown.
    @ObservationIgnored private var isShown = false
    @ObservationIgnored private var recents = Preferences.onePasswordRecents
    /// Set when a password for an item with a one-time code is being pasted; the code is
    /// copied once the target app has actually read the password (see ``copyPendingCode()``).
    @ObservationIgnored private var pendingCode: (item: OPItem, field: OPItemField, changeCount: Int)?

    init(clipboard: ClipboardController) {
        self.clipboard = clipboard
    }

    var selected: OPItem? { cursor.index.map { filtered[$0] } }

    /// Listable fields of the selected item, or `nil` while unknown.
    var selectedFields: [OPItemField]? {
        guard let item = selected, case .loaded(let fields) = fieldsByItem[item.id] else { return nil }
        return fields.filter(\.isListable)
    }

    /// Quick actions the selected item supports, or `nil` while its fields are still unknown.
    var availableQuickFields: [OPQuickField]? {
        guard let item = selected, case .loaded(let fields) = fieldsByItem[item.id] else { return nil }
        return OPQuickField.available(in: fields)
    }

    /// ⏎ pastes the password, or opens the field list for items known to have none
    /// (Secure Notes, API credentials, …).
    var returnOpensFields: Bool {
        availableQuickFields.map { !$0.contains(.password) } ?? false
    }

    /// 1Password can't be used at all; the picker shows setup help instead of items.
    var isUnavailable: Bool {
        guard case .failed = state else { return false }
        return true
    }

    var selectedField: OPItemField? {
        guard pane == .fields, let fields = selectedFields else { return nil }
        return fieldCursor.index.map { fields[$0] }
    }

    /// 1Password may show an unlock prompt that takes focus; don't close underneath it.
    var keepsOpenWhenInactive: Bool {
        fetching != nil || isRefreshing || selected.flatMap { fieldsByItem[$0.id]?.isLoading } == true
    }

    func willShow() {
        isShown = true
        message = nil
        pane = .items
        query = ""
        focusRequest += 1
        let isStale = lastRefresh.map { ContinuousClock.now - $0 > Self.listMaxAge } ?? true
        if case .loaded = state, !isStale {
            selectionMayHaveChanged()
        } else {
            refresh()
        }
    }

    func didDismiss() {
        isShown = false
        // A secret that arrives after the user cancelled must not be copied or pasted.
        fetchTask?.cancel()
        fetchTask = nil
        fetching = nil
        fieldsTask?.cancel()
        fieldsTask = nil
        fieldLoads.values.forEach { $0.cancel() }
        fieldLoads = [:]
        // Keep only finished lists; half-loaded or failed entries are retried next time.
        fieldsByItem = fieldsByItem.filter {
            guard case .loaded = $0.value else { return false }
            return true
        }
    }

    /// Runs once the pasted password has been read by the target app: copies the item's
    /// one-time code so the 2FA prompt that usually follows is one ⌘V away. Skipped if
    /// anything else was copied in the meantime.
    private func copyPendingCode() {
        guard let pending = pendingCode, clipboard.changeCount == pending.changeCount,
            let client = try? makeClient()
        else { return }
        pendingCode = nil
        Task {
            guard let code = try? await client.value(of: pending.field, in: pending.item),
                clipboard.changeCount == pending.changeCount
            else { return }
            clipboard.copySecret(code, clearAfter: Preferences.secretClearDelay)
        }
    }

    // MARK: Loading

    /// Reloads item metadata. Cached items stay visible while refreshing.
    func refresh() {
        guard !isRefreshing else { return }
        let client: OnePasswordClient
        do {
            client = try makeClient()
        } catch {
            state = .failed(Self.issue(for: error))
            refilter()
            return
        }
        isRefreshing = true
        Task {
            do {
                let items = try await client.listItems()
                let ids = Set(items.map(\.id))
                state = .loaded(items)
                lastRefresh = .now
                fieldsByItem = fieldsByItem.filter { ids.contains($0.key) }
                recents.retain(ids)
                Preferences.onePasswordRecents = recents
                message = nil
            } catch {
                // Couldn't confirm access (e.g. 1Password locked and the prompt dismissed), so
                // stop showing anything cached from before.
                state = .failed(Self.issue(for: error))
                lastRefresh = nil
                fieldsByItem = [:]
                fieldLoads.values.forEach { $0.cancel() }
                fieldLoads = [:]
            }
            refilter(keepingSelection: true)
            isRefreshing = false
            settled()
        }
    }

    /// Loads the selected item's fields once the selection has rested briefly, so arrowing
    /// through the list doesn't start a 1Password call per row.
    private func selectionMayHaveChanged() {
        if selected?.id != lastSelectedID {
            lastSelectedID = selected?.id
            pane = .items
            fieldCursor.reset(count: selectedFields?.count ?? 0)
        }
        guard isShown, let item = selected, fieldsByItem[item.id] == nil, fieldLoads[item.id] == nil else { return }
        fieldsTask?.cancel()
        fieldsTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            _ = try? await fields(for: item)
        }
    }

    /// The item's fields, from cache, an in-flight load, or a new 1Password call.
    private func fields(for item: OPItem) async throws -> [OPItemField] {
        if case .loaded(let fields) = fieldsByItem[item.id] { return fields }
        if let inFlight = fieldLoads[item.id] { return try await inFlight.value }
        let client = try makeClient()
        fieldsByItem[item.id] = .loading
        let load = Task { try await client.fields(of: item) }
        fieldLoads[item.id] = load
        // Only the load that is still current may update shared state; a cancelled one that
        // finishes late must not clobber a newer load for the same item.
        let isCurrent = { [weak self] in self?.fieldLoads[item.id] == load }
        defer { if isCurrent() { fieldLoads[item.id] = nil } }
        do {
            let fields = try await load.value
            guard isCurrent() else { return fields }
            fieldsByItem[item.id] = .loaded(fields)
            // First load for this item, so there is no field selection to preserve.
            if item.id == selected?.id { fieldCursor.reset(count: selectedFields?.count ?? 0) }
            settled()
            return fields
        } catch {
            guard isCurrent() else { throw error }
            // A cancelled load (panel closed) is simply retried next time.
            fieldsByItem[item.id] = error is CancellationError ? nil : .failed(Self.describe(error))
            settled()
            throw error
        }
    }

    // MARK: Fetching

    func fetch(_ target: Target, paste: Bool) {
        guard fetching == nil, let item = selected else { return }
        let client: OnePasswordClient
        do {
            client = try makeClient()
        } catch {
            message = Self.describe(error)
            return
        }
        fetching = target.label
        message = nil
        pendingCode = nil
        fetchTask = Task {
            do {
                let fields = try await fields(for: item)
                let field: OPItemField
                switch target {
                case .field(let chosen): field = chosen
                case .quick(let quick):
                    guard let resolved = quick.resolve(in: fields) else { throw OnePasswordError.missingField(quick) }
                    field = resolved
                }
                let value = try await client.value(of: field, in: item)
                guard !Task.isCancelled else { return }
                fetching = nil
                recents.use(item.id)
                Preferences.onePasswordRecents = recents
                let code =
                    paste && Preferences.copyCodeAfterPassword && field == OPQuickField.password.resolve(in: fields)
                    ? OPQuickField.oneTimePassword.resolve(in: fields) : nil
                if let code {
                    clipboard.copySecret(value, clearAfter: Preferences.secretClearDelay) { [weak self] in
                        self?.copyPendingCode()
                    }
                    pendingCode = (item, code, clipboard.changeCount)
                } else if field.isSecret {
                    clipboard.copySecret(value, clearAfter: Preferences.secretClearDelay)
                } else {
                    clipboard.copy(value)
                }
                dismiss(paste ? .paste : .copyOnly)
            } catch {
                guard !Task.isCancelled else { return }
                fetching = nil
                message = Self.describe(error)
                settled()
            }
        }
    }

    // MARK: Selection

    func choose(row: Int) {
        guard cursor.select(row) else { return }
        selectionMayHaveChanged()
        returnOpensFields ? enterFields() : fetch(.quick(.password), paste: true)
    }

    /// Moves keyboard focus to the selected item's field list, loading it if needed.
    private func enterFields() {
        guard let item = selected else { return }
        pane = .fields
        guard fieldsByItem[item.id] == nil || fieldsByItem[item.id]?.isFailed == true else { return }
        fieldsByItem[item.id] = nil
        fieldsTask?.cancel()
        fieldsTask = Task { _ = try? await fields(for: item) }
    }

    func select(row: Int) {
        cursor.select(row)
        selectionMayHaveChanged()
    }

    func selectField(row: Int) {
        guard selectedFields != nil else { return }
        pane = .fields
        fieldCursor.select(row)
    }

    func chooseField(row: Int) {
        selectField(row: row)
        selectedField.map { fetch(.field($0), paste: true) }
    }

    func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.shortcutModifiers
        let paste = !modifiers.contains(.shift)
        let isTab = event.keyCode == KeyCode.tab

        switch pane {
        case .fields:
            if let step = event.verticalStep {
                fieldCursor.move(by: step)
                return true
            }
            if event.isReturn, modifiers.subtracting(.shift).isEmpty {
                selectedField.map { fetch(.field($0), paste: paste) }
                return true
            }
            let backToItems =
                event.keyCode == KeyCode.escape || event.keyCode == KeyCode.leftArrow && modifiers.isEmpty
                || isTab && modifiers.subtracting(.shift).isEmpty
            if backToItems {
                pane = .items
                return true
            }
        case .items:
            // When 1Password isn't usable, ⏎ retries (after the user fixed the setup).
            if case .failed = state, event.isReturn, modifiers.subtracting(.shift).isEmpty {
                refresh()
                return true
            }
            if let step = event.verticalStep {
                cursor.move(by: step)
                selectionMayHaveChanged()
                return true
            }
            if event.isReturn, modifiers.subtracting(.shift).isEmpty {
                returnOpensFields ? enterFields() : fetch(.quick(.password), paste: paste)
                return true
            }
            let intoFields =
                isTab && modifiers.isEmpty || event.keyCode == KeyCode.rightArrow && modifiers.isEmpty && query.isEmpty
            if intoFields {
                enterFields()
                return true
            }
        }

        switch (modifiers.subtracting(.shift), event.baseCharacter) {
        case ([.command], "u"): fetch(.quick(.username), paste: paste)
        case ([.command], "o"): fetch(.quick(.oneTimePassword), paste: paste)
        case ([.command], "r"): refresh()
        default: return false
        }
        return true
    }

    /// Re-applies the query and recency ranking. With `keepingSelection`, the selection
    /// follows the same item (by ID) when a background refresh reorders or changes the list.
    private func refilter(keepingSelection: Bool = false) {
        let keptID = selected?.id
        let query = SearchQuery(query)
        filtered =
            if case .loaded(let items) = state { recents.ranked(items.filter { $0.matches(query) }) } else { [] }
        if keepingSelection {
            cursor.resize(count: filtered.count)
            if let row = filtered.firstIndex(where: { $0.id == keptID }) {
                cursor.select(row)
            }
        } else {
            cursor.reset(count: filtered.count)
        }
        selectionMayHaveChanged()
    }

    static let appBundleID = "com.1password.1password"

    static var isAppInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: appBundleID) != nil
    }

    /// What the user can do about `error`.
    static func issue(for error: any Error) -> OnePasswordIssue {
        guard let error = error as? OnePasswordError else { return .other(error.localizedDescription) }
        return OnePasswordIssue(error: error, appInstalled: isAppInstalled)
    }

    /// One line for the status area: the problem and its first fix.
    static func describe(_ error: any Error) -> String {
        let issue = issue(for: error)
        guard case .other(let message) = issue else { return "\(issue.title). \(issue.steps[0])" }
        return message
    }

    private func makeClient() throws(OnePasswordError) -> OnePasswordClient {
        guard let executable = Preferences.opPath.map({ URL(filePath: $0) }) ?? OnePasswordClient.locate() else {
            throw .cliNotFound
        }
        // Checking a signature takes ~0.1 s, so remember the binary (path + modification date)
        // that passed; an upgrade or a swapped file is checked again.
        let resolved = executable.resolvingSymlinksInPath()
        let modified = try? resolved.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let stamp = "\(resolved.path)|\(modified?.timeIntervalSince1970 ?? 0)"
        if verifiedCLI != stamp {
            guard OnePasswordClient.isGenuine(executable) else { throw .untrustedCLI(executable.path) }
            verifiedCLI = stamp
        }
        // Generous timeout: the user may be reading a Touch ID / master password prompt.
        return OnePasswordClient(executable: executable, runner: ProcessRunner(timeout: .seconds(90)))
    }
}

extension OnePasswordPickerModel.FieldsState {
    var isLoading: Bool {
        guard case .loading = self else { return false }
        return true
    }

    var isFailed: Bool {
        guard case .failed = self else { return false }
        return true
    }
}

struct OnePasswordPickerView: View {
    @Bindable var model: OnePasswordPickerModel
    @FocusState private var searchFocused: Bool

    var body: some View {
        PickerScaffold(hints: hints, showsDetail: !model.isUnavailable) {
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
        if model.isUnavailable {
            return [KeyHint(keys: "⏎", label: "try again"), KeyHint(keys: "esc", label: "close")]
        }
        return switch model.pane {
        case .items:
            // Only advertise actions the selected item supports (all of them until known).
            (model.returnOpensFields ? [KeyHint(keys: "⏎", label: "fields")] : [])
                + (model.availableQuickFields ?? OPQuickField.allCases).map { KeyHint(keys: $0.keys, label: $0.hint) }
                + [
                    KeyHint(keys: "⇥", label: "all fields"), KeyHint(keys: "⇧", label: "copy only"),
                    KeyHint(keys: "⌘R", label: "refresh"),
                ]
        case .fields:
            [
                KeyHint(keys: "↑↓", label: "choose field"), KeyHint(keys: "⏎", label: "paste"),
                KeyHint(keys: "⇧⏎", label: "copy"), KeyHint(keys: "esc", label: "back to items"),
            ]
        }
    }

    @ViewBuilder private var results: some View {
        switch model.state {
        case .loading:
            ProgressView("Loading 1Password…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let issue):
            IssueView(issue: issue, model: model)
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
            .opacity(model.pane == .fields ? 0.55 : 1)
        }
    }
}

/// Full-card setup help for when 1Password can't be used, with a fix-it button per problem.
private struct IssueView: View {
    let issue: OnePasswordIssue
    let model: OnePasswordPickerModel
    @State private var copied = false

    var body: some View {
        VStack(spacing: 18) {
            SymbolTile(symbol: symbol, tint: .blue, size: 56)
            Text(issue.title)
                .font(.system(size: 20, weight: .semibold))
                .multilineTextAlignment(.center)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(issue.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        if issue.steps.count > 1 {
                            Text("\(index + 1)")
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .foregroundStyle(.blue)
                                .frame(width: 20, height: 20)
                                .background(.blue.opacity(0.15), in: .circle)
                        }
                        Text(step)
                            .font(.system(size: 13))
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
            }
            .frame(maxWidth: 440, alignment: .leading)
            HStack(spacing: 10) {
                actions
                Button("Try Again") { model.refresh() }
                    .buttonStyle(.glassProminent)
                    .disabled(model.isRefreshing)
            }
            .controlSize(.large)
        }
        .padding(28)
    }

    @ViewBuilder private var actions: some View {
        switch issue {
        case .appNotInstalled:
            Button("Get 1Password") { open("https://1password.com/downloads/mac") }.buttonStyle(.glass)
        case .cliNotInstalled:
            Button(copied ? "Copied" : "Copy Install Command") {
                model.clipboard.copy("brew install 1password-cli")
                copied = true
            }
            .buttonStyle(.glass)
            Button("Download…") { open("https://developer.1password.com/docs/cli/get-started/") }.buttonStyle(.glass)
        case .untrustedCLI:
            Button(copied ? "Copied" : "Copy Reinstall Command") {
                model.clipboard.copy("brew reinstall --cask 1password-cli")
                copied = true
            }
            .buttonStyle(.glass)
        case .integrationUnavailable, .notSignedIn:
            Button("Open 1Password") {
                guard
                    let app = NSWorkspace.shared.urlForApplication(
                        withBundleIdentifier: OnePasswordPickerModel.appBundleID)
                else { return }
                NSWorkspace.shared.openApplication(at: app, configuration: .init())
            }
            .buttonStyle(.glass)
        case .accessDenied, .timedOut, .other:
            EmptyView()
        }
    }

    private var symbol: String {
        switch issue {
        case .appNotInstalled, .cliNotInstalled: "arrow.down.app"
        case .integrationUnavailable: "link"
        case .accessDenied: "hand.raised"
        case .notSignedIn: "person.crop.circle.badge.exclamationmark"
        case .timedOut: "clock.badge.exclamationmark"
        case .untrustedCLI: "exclamationmark.shield"
        case .other: "exclamationmark.lock"
        }
    }

    private func open(_ link: String) {
        URL(string: link).map { _ = NSWorkspace.shared.open($0) }
    }
}

private struct ItemDetail: View {
    let item: OPItem
    let model: OnePasswordPickerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                SymbolTile(symbol: item.symbol, tint: .blue, size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).font(.system(size: 17, weight: .semibold)).lineLimit(2)
                    Label(item.vault.name, systemImage: "lock.rectangle.stack")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }

            fields
                .frame(maxHeight: .infinity, alignment: .top)

            if let status {
                Label(status.text, systemImage: status.symbol)
                    .font(.system(size: 12))
                    .foregroundStyle(status.isError ? .red : .secondary)
                    .lineLimit(3)
                    .textSelection(.enabled)
            }

            // Only the actions this item supports; none until its fields are known.
            if let available = model.availableQuickFields, let primary = available.first {
                HStack(spacing: 8) {
                    ForEach(available, id: \.self) { quick in
                        if quick == primary {
                            action(quick).buttonStyle(.glassProminent)
                        } else {
                            action(quick).buttonStyle(.glass)
                        }
                    }
                }
                .controlSize(.large)
                .disabled(model.fetching != nil)
                .transition(.opacity)
            }
        }
        .padding(20)
    }

    @ViewBuilder private var fields: some View {
        switch model.fieldsByItem[item.id] {
        case .loaded:
            let fields = model.selectedFields ?? []
            if fields.isEmpty {
                Text("No fields").font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                ResultList(
                    items: fields.enumerated().map { FieldRow(index: $0.offset, field: $0.element) },
                    selectedIndex: model.pane == .fields ? model.fieldCursor.index : nil,
                    onSelect: { model.selectField(row: $0) }, onChoose: { model.chooseField(row: $0) }
                ) { row, _, isSelected in
                    ResultRow(
                        symbol: row.field.symbol, tint: row.field.isSecret ? .orange : .teal,
                        title: row.field.displayLabel, subtitle: row.preview, accessory: isSelected ? "⏎" : nil)
                }
                .padding(-8)
            }
        case .failed(let error):
            Label(error, systemImage: "exclamationmark.triangle")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(3)
        case .loading, nil:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Loading fields…").font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
    }

    private func action(_ quick: OPQuickField) -> some View {
        Button {
            model.fetch(.quick(quick), paste: true)
        } label: {
            Label(quick == .oneTimePassword ? "Code" : quick.displayName, systemImage: quick.symbol)
        }
        .help("\(quick.displayName) (\(quick.keys))")
    }

    private var status: (text: String, symbol: String, isError: Bool)? {
        if let label = model.fetching {
            return ("Waiting for 1Password: \(label)…", "touchid", false)
        }
        return model.message.map { ($0, "exclamationmark.triangle.fill", true) }
    }
}

/// A field row; identified by position because field IDs are only unique per section.
private struct FieldRow: Identifiable {
    let index: Int
    let field: OPItemField
    var id: Int { index }

    /// Never shows secrets; plain values are shown on one line.
    var preview: String {
        if field.isOneTimePassword { return "One-time code" }
        if field.isSecret { return "••••••••" }
        let value = (field.value ?? "").split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let section = field.section?.label.flatMap { $0.isEmpty ? nil : $0 }
        return [section, String(value.prefix(120))].compactMap { $0 }.joined(separator: " · ")
    }
}

extension OPQuickField {
    var keys: String {
        switch self {
        case .password: "⏎"
        case .username: "⌘U"
        case .oneTimePassword: "⌘O"
        }
    }

    var hint: String {
        switch self {
        case .password: "password"
        case .username: "username"
        case .oneTimePassword: "code"
        }
    }

    var symbol: String {
        switch self {
        case .password: "key.fill"
        case .username: "person.fill"
        case .oneTimePassword: "clock.badge.checkmark"
        }
    }
}

extension OPItemField {
    var symbol: String {
        switch type {
        case "OTP": "clock.badge.checkmark"
        case "EMAIL": "envelope"
        case "URL": "globe"
        case "PHONE": "phone"
        case "CREDIT_CARD_NUMBER": "creditcard"
        case "SSHKEY": "lock.shield"
        case "ADDRESS": "house"
        case "DATE", "MONTH_YEAR": "calendar"
        default:
            if purpose == "USERNAME" {
                "person"
            } else if purpose == "NOTES" {
                "note.text"
            } else if isSecret {
                "key"
            } else {
                "text.alignleft"
            }
        }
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
        case "DATABASE": "cylinder.split.1x2.fill"
        case "SERVER": "server.rack"
        default: "doc.fill"
        }
    }
}
