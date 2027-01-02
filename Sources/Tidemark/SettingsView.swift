//
//  SettingsView.swift
//  Tidemark
//
//  Created by OpenAI Codex on behalf of Samuel He on 2026/11/3.
//

import AppKit
import Carbon.HIToolbox
import Observation
import ServiceManagement
import SwiftUI
import TidemarkData

@Observable @MainActor
final class LoginItemSettings {
    private(set) var status = SMAppService.mainApp.status
    private(set) var error: LocalizedStringResource?

    var isRegistered: Bool { status == .enabled || status == .requiresApproval }

    func refresh() { status = SMAppService.mainApp.status }

    func setEnabled(_ enabled: Bool) {
        error = nil
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            self.error = "Couldn't change Launch at Login: \(error.localizedDescription)"
        }
        refresh()
    }
}

/// Standard macOS form styling, system colors and controls; independent of companion skins.
fileprivate struct SettingsPane<Content: View>: View {
    let height: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        Form { content }
            .formStyle(.grouped)
            .frame(width: 500, height: height)
    }
}

struct GeneralSettingsView: View {
    let shortcut: GlobalShortcut
    let login: LoginItemSettings

    var body: some View {
        SettingsPane(height: 250) {
            Section {
                Toggle("Launch at login", isOn: Binding(get: { login.isRegistered }, set: login.setEnabled))
                if login.status == .requiresApproval {
                    LabeledContent {
                        Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                    } label: {
                        Text("Approval needed in System Settings")
                            .foregroundStyle(.secondary)
                    }
                }
                if let error = login.error { Text(error).foregroundStyle(.red).font(.callout) }
            }
            Section {
                LabeledContent("Show or hide companion") {
                    HStack(spacing: 6) {
                        ShortcutRecorder(shortcut: shortcut)
                            .frame(width: 160, height: 24)
                        Button {
                            _ = shortcut.setShortcut(nil)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .disabled(shortcut.shortcut == nil && !shortcut.isRecording)
                        .help("Clear keyboard shortcut")
                        .accessibilityLabel("Clear keyboard shortcut")
                    }
                }
                if let error = shortcut.error { Text(error).foregroundStyle(.red).font(.callout) }
            } header: {
                Text("Keyboard Shortcut")
            } footer: {
                Text("Use Command, Control, or Option. Press Escape to cancel or Delete to clear.")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            login.refresh()
        }
    }
}

struct CompanionSettingsView: View {
    @Bindable var settings: SettingsStore
    let resetPosition: () -> Void

    var body: some View {
        SettingsPane(height: 300) {
            Section {
                Picker("Show dashboard on", selection: $settings.hoverToExpand) {
                    Text("Hover").tag(true)
                    Text("Click").tag(false)
                }
                .pickerStyle(.segmented)
                if settings.hoverToExpand {
                    delay("Expand after", value: $settings.expansionDelay)
                }
                delay("Retract after", value: $settings.retractionDelay)
            } footer: {
                Text(
                    "Hovering the screen edge always shows the orb. Option-click or right-click the orb to pin the dashboard open; do it again or press Escape to unpin."
                )
            }
            Section {
                LabeledContent("Position") {
                    Button("Reset", action: resetPosition)
                }
            } footer: {
                Text("Moves the companion back to its default edge on the main display.")
            }
        }
    }

    private func delay(_ title: LocalizedStringKey, value: Binding<Double>) -> some View {
        LabeledContent(title) {
            HStack(spacing: 8) {
                // Continuous, rounded to 0.1 s: a stepped slider draws a tick for every step.
                Slider(
                    value: Binding(
                        get: { value.wrappedValue },
                        set: { new in
                            let rounded = (new * 10).rounded() / 10
                            if rounded != value.wrappedValue { value.wrappedValue = rounded }
                        }),
                    in: 0...3
                ) {
                    Text(title)
                }
                .labelsHidden()
                .frame(width: 160)
                Text("\(value.wrappedValue, format: .number.precision(.fractionLength(1))) s")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 36, alignment: .trailing)
            }
        }
    }
}

struct UsageSettingsView: View {
    @Bindable var settings: SettingsStore

    var body: some View {
        SettingsPane(height: 480) {
            Section {
                Toggle("Live usage", isOn: $settings.liveUsageEnabled)
            } footer: {
                Text(
                    "Fetch current quotas using existing sign-ins and the Codex accounts you sign in to under Accounts. For Claude and Gemini, Tidemark runs Claude Code and agy in the background every few minutes. When off, Tidemark uses local readings."
                )
            }
            Section {
                ProxyAddressField(address: $settings.proxyAddress)
            } header: {
                Text("Network")
            } footer: {
                Text(
                    "Send live usage requests and dashboard uploads through this proxy: http://, https:// or socks5://, host and port. Claude Code cannot use SOCKS. Leave empty to use your shell's proxy variables, then the system proxy."
                )
            }
            Section("Display") {
                Picker("All-time chart", selection: $settings.historyChartStyle) {
                    Text("Heat map").tag(DashboardView.HistoryChartStyle.heatmap)
                    Text("Monthly bars").tag(DashboardView.HistoryChartStyle.bars)
                }
                .pickerStyle(.segmented)
                Picker("Show quota as", selection: $settings.display.percentageStyle) {
                    Text("Remaining").tag(QuotaPercentageStyle.remaining)
                    Text("Used").tag(QuotaPercentageStyle.used)
                }
                .pickerStyle(.segmented)
                Picker("Show resets as", selection: $settings.display.resetTimeStyle) {
                    Text("Countdown").tag(QuotaResetTimeStyle.countdown)
                    Text("Clock time").tag(QuotaResetTimeStyle.clock)
                }
                .pickerStyle(.segmented)
                Toggle(isOn: $settings.shortClaudeModelNames) {
                    Text("Short Claude model names")
                    Text("Remove the ‘Claude’ prefix from model display names in Usage and Request Logs.")
                }
            }
        }
    }
}

/// Keeps a draft while typing and saves valid edits on Return, focus loss, or closing Settings.
fileprivate struct ProxyAddressField: View {
    @Binding var address: String
    @State private var draft: String
    @FocusState private var focused: Bool

    init(address: Binding<String>) {
        _address = address
        _draft = State(initialValue: address.wrappedValue)
    }

    private var trimmed: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isInvalid: Bool { !trimmed.isEmpty && !ProxyOverride.isValid(trimmed) }

    var body: some View {
        LabeledContent("Proxy") {
            TextField("Proxy", text: $draft, prompt: Text(verbatim: "http://127.0.0.1:7890"))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .frame(width: 240)
                .focused($focused)
                .onSubmit(commit)
                .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
                .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { notification in
                    guard let window = notification.object as? NSWindow,
                        window.identifier == SettingsWindowController.windowIdentifier
                    else { return }
                    // A retained window can close without clearing SwiftUI focus.
                    commit()
                }
        }
        if isInvalid && !focused {
            Text(
                "Enter a proxy such as http://127.0.0.1:7890. Addresses with a user name or password are not supported."
            )
            .foregroundStyle(.red)
            .font(.callout)
        }
    }

    private func commit() {
        if trimmed.isEmpty || !isInvalid {
            draft = trimmed
            if address != trimmed { address = trimmed }
        }
    }
}

struct WebDashboardSettingsView: View {
    let dashboard: WebDashboardModel
    @State private var address: String
    @State private var key = ""
    @State private var isReplacingKey = false

    init(dashboard: WebDashboardModel) {
        self.dashboard = dashboard
        _address = State(initialValue: dashboard.server?.url.absoluteString ?? "")
    }

    private var origin: DashboardOrigin? { DashboardOrigin(address) }
    private var trimmedKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canReuseKey: Bool { origin != nil && origin == dashboard.server }
    /// A key that was refused or couldn't be read needs a new one, without asking to replace it first.
    private var showsKeyField: Bool { !canReuseKey || isReplacingKey || dashboard.error != nil }
    private var savedKey: some View {
        Label("Saved in Keychain", systemImage: "checkmark.circle.fill").foregroundStyle(.secondary).fixedSize()
    }

    var body: some View {
        SettingsPane(height: 410) {
            Section {
                Toggle("Upload usage", isOn: Binding(get: { dashboard.isEnabled }, set: setEnabled))
                    .disabled(dashboard.isSaving || (!dashboard.isEnabled && !canEnable))
                if let date = dashboard.lastUpload {
                    LabeledContent("Last upload") { Text(date, format: .dateTime.month().day().hour().minute()) }
                } else if dashboard.isEnabled {
                    Text("Waiting for the first upload…").foregroundStyle(.secondary)
                }
                if let error = dashboard.error { Text(error).foregroundStyle(.red).font(.callout) }
            } header: {
                Text("Web Dashboard")
            } footer: {
                Text(
                    "Every 5 minutes, Tidemark sends plan usage for visible accounts, and all-time token, cost and request totals by app and model for all accounts, even hidden ones. Request logs, email addresses and account IDs stay on this Mac."
                )
            }
            Section {
                if dashboard.isEnabled, let server = dashboard.server {
                    LabeledContent("Server") { Text(verbatim: server.url.absoluteString).textSelection(.enabled) }
                    LabeledContent("Upload key") { savedKey }
                } else {
                    LabeledContent("Server") {
                        TextField("Server", text: $address, prompt: Text(verbatim: "https://usage.example.com"))
                            .labelsHidden()
                            .frame(width: 270)
                            .autocorrectionDisabled()
                            .onChange(of: address) { _, _ in resetKey() }
                    }
                    LabeledContent("Upload key") {
                        HStack {
                            if showsKeyField {
                                SecureField("Upload key", text: $key, prompt: Text("Paste the upload key"))
                                    .labelsHidden()
                                    .frame(width: isReplacingKey ? 200 : 270)
                                if isReplacingKey { Button("Cancel", action: resetKey) }
                            } else {
                                savedKey
                                Button("Replace…") { isReplacingKey = true }
                            }
                        }
                    }
                    if !address.isEmpty && origin == nil {
                        Text("Enter an HTTPS address without a path, user name or password.").foregroundStyle(.red)
                    } else if !key.isEmpty && !WebPublisher.isValidKey(trimmedKey) {
                        Text("Use an upload key without spaces or line breaks.").foregroundStyle(.red)
                    }
                }
            } footer: {
                if dashboard.isEnabled {
                    Text("Turn off uploads to edit the server or key. The last upload stays on the server.")
                } else if showsKeyField {
                    Text(
                        "Enter the server and upload key, then turn on uploads. Tidemark saves the key in Keychain for this server."
                    )
                } else {
                    Text("Turn on uploads to use the saved key. A different server needs its own key.")
                }
            }
            .textFieldStyle(.roundedBorder)
            .disabled(dashboard.isSaving)
            if let server = dashboard.server {
                Link("Open Dashboard", destination: server.url)
            }
        }
        .onDisappear(perform: resetKey)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { notification in
            if (notification.object as? NSWindow)?.identifier == SettingsWindowController.windowIdentifier {
                resetKey()
            }
        }
    }

    private var canEnable: Bool {
        origin != nil && (key.isEmpty ? canReuseKey && !isReplacingKey : WebPublisher.isValidKey(trimmedKey))
    }

    private func resetKey() {
        key = ""
        isReplacingKey = false
    }

    private func setEnabled(_ enabled: Bool) {
        if !enabled {
            dashboard.disable()
        } else if let origin {
            let newKey = trimmedKey
            resetKey()
            Task { await dashboard.enable(origin, key: newKey) }
        }
    }
}

struct RequestLogSettingsView: View {
    @Bindable var settings: SettingsStore
    @State private var dropTargetID: String?

    var body: some View {
        SettingsPane(height: 540) {
            Section {
                Text("Time is always first. Drag to reorder the other columns.")
                    .foregroundStyle(.secondary)
                ForEach(settings.requestLogColumns.order, id: \.self) { column in
                    Toggle(
                        RequestLogText.title(column),
                        isOn: Binding(
                            get: { !settings.requestLogColumns.hidden.contains(column) },
                            set: { settings.requestLogColumns.setVisible($0, column) })
                    )
                    .draggable(column.rawValue)
                    .dropDestination(for: String.self) { ids, _ in
                        guard let id = ids.first, let moving = RequestLogColumn(rawValue: id),
                            let source = settings.requestLogColumns.order.firstIndex(of: moving),
                            let index = settings.requestLogColumns.order.firstIndex(of: column), source != index
                        else { return false }
                        settings.requestLogColumns.move(moving, to: source < index ? index + 1 : index)
                        return true
                    } isTargeted: { targeted in
                        if targeted {
                            dropTargetID = column.rawValue
                        } else if dropTargetID == column.rawValue {
                            dropTargetID = nil
                        }
                    }
                    .listRowBackground(dropTargetID == column.rawValue ? Color.accentColor.opacity(0.15) : nil)
                    .contextMenu {
                        Button("Move Up") { move(column, delta: -1) }
                        Button("Move Down") { move(column, delta: 1) }
                    }
                }
                Button("Reset to Default") { settings.requestLogColumns.reset() }
            } header: {
                Text("Request Log Columns")
            }
        }
    }

    private func move(_ column: RequestLogColumn, delta: Int) {
        guard let index = settings.requestLogColumns.order.firstIndex(of: column) else { return }
        let target = min(max(0, index + delta), settings.requestLogColumns.order.count - 1)
        settings.requestLogColumns.move(column, to: target > index ? target + 1 : target)
    }
}

struct AccountsSettingsView: View {
    @Bindable var settings: SettingsStore
    let codex: CodexSignInModel
    @State private var dropTargetID: String?

    private var summaryServices: [QuotaService] {
        QuotaService.allCases.filter { service in settings.accounts.contains { $0.service == service } }
    }

    var body: some View {
        SettingsPane(height: 560) {
            CodexSignInSection(codex: codex)
            Section {
                if summaryServices.isEmpty {
                    Text("Accounts appear after usage has been read.").foregroundStyle(.secondary)
                }
                ForEach(summaryServices, id: \.self) { service in
                    summaryPicker(service)
                }
            } header: {
                Text("Compact Summary")
            } footer: {
                Text(
                    "Automatic shows the account currently in use. Off leaves the service out of the summary. Choose which quota window appears for each service."
                )
            }
            Section {
                if settings.accounts.isEmpty {
                    Text("Accounts appear after usage has been read.").foregroundStyle(.secondary)
                }
                ForEach(settings.orderedAccounts) { account in
                    row(account)
                }
            } header: {
                Text("Dashboard Accounts")
            } footer: {
                Text("Drag to reorder. Unchecked accounts are hidden from the dashboard.")
            }
        }
        .task { await codex.reload() }
    }

    private func summaryPicker(_ service: QuotaService) -> some View {
        let choice = Binding(
            get: { settings.display.summaryChoice(for: service) },
            set: { settings.display.summaryChoices[service] = $0 == .automatic ? nil : $0 }
        )
        let window = Binding(
            get: { settings.display.summaryWindow(for: service) },
            set: { settings.display.summaryWindows[service] = $0 == .weekly ? nil : $0 }
        )
        let accounts = settings.orderedAccounts.filter {
            $0.service == service && !settings.display.hiddenAccountIDs.contains($0.id)
        }
        return LabeledContent(QuotaText.serviceName(service)) {
            HStack(spacing: 8) {
                Picker("Account", selection: choice) {
                    Text("Automatic").tag(QuotaSummaryChoice.automatic)
                    ForEach(accounts) { account in
                        Text(QuotaText.accountName(account)).tag(
                            QuotaSummaryChoice.account(account.id))
                    }
                    if case .account(let id) = choice.wrappedValue, !accounts.contains(where: { $0.id == id }) {
                        Text("Selected account unavailable").tag(QuotaSummaryChoice.account(id))
                    }
                    Divider()
                    Text("Off").tag(QuotaSummaryChoice.off)
                }
                .labelsHidden()
                Picker("Window", selection: window) {
                    ForEach(QuotaSummaryWindow.allCases, id: \.self) { option in
                        Text(QuotaText.summaryWindowName(option)).tag(option)
                    }
                }
                .labelsHidden()
                .disabled(choice.wrappedValue == .off)
            }
        }
    }

    private func row(_ account: AccountUsage) -> some View {
        let ids = settings.orderedAccounts.map(\.id)
        let index = ids.firstIndex(of: account.id) ?? 0
        let name = QuotaText.accountName(account)
        return HStack(spacing: 10) {
            // A bare checkbox: on macOS a checkbox label toggles on click, which would swallow drags.
            Toggle(
                name,
                isOn: Binding(
                    get: { !settings.display.hiddenAccountIDs.contains(account.id) },
                    set: { settings.setVisible($0, accountID: account.id) }
                )
            )
            .toggleStyle(.checkbox)
            .labelsHidden()
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .lineLimit(1).truncationMode(.middle)
                Text(QuotaText.serviceName(account.service))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .draggable(account.id) {
            Text(name).padding(6).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
        }
        .dropDestination(for: String.self) { items, _ in
            guard let dragged = items.first, let source = ids.firstIndex(of: dragged), source != index else {
                return false
            }
            // Dropping onto a row takes that row's position, from either direction.
            move(account: dragged, to: source < index ? index + 1 : index)
            return true
        } isTargeted: { targeted in
            if targeted {
                dropTargetID = account.id
            } else if dropTargetID == account.id {
                dropTargetID = nil
            }
        }
        .listRowBackground(dropTargetID == account.id ? Color.accentColor.opacity(0.15) : nil)
        .contextMenu {
            Button("Move to Top") { move(account: account.id, to: 0) }.disabled(index == 0)
            Button("Move Up") { move(account: account.id, to: index - 1) }.disabled(index == 0)
            Button("Move Down") { move(account: account.id, to: index + 2) }.disabled(index == ids.count - 1)
            Button("Move to Bottom") { move(account: account.id, to: ids.count) }.disabled(index == ids.count - 1)
        }
        .accessibilityActions {
            if index > 0 { Button("Move Up") { move(account: account.id, to: index - 1) } }
            if index < ids.count - 1 { Button("Move Down") { move(account: account.id, to: index + 2) } }
        }
    }

    /// `offset` follows `onMove` semantics: the destination index before removal.
    private func move(account id: String, to offset: Int) {
        guard let index = settings.orderedAccounts.firstIndex(where: { $0.id == id }) else { return }
        settings.moveAccounts(fromOffsets: IndexSet(integer: index), toOffset: offset)
    }
}

fileprivate struct CodexSignInSection: View {
    let codex: CodexSignInModel

    var body: some View {
        Section {
            ForEach(codex.accounts) { account in
                LabeledContent {
                    Button("Sign Out") { codex.signOut(account) }
                } label: {
                    if let email = account.email { Text(verbatim: email) } else { Text("Signed-in account") }
                    if account.isExpired { Text("Sign-in expired. Sign in again.") }
                }
            }
            switch codex.phase {
            case .idle:
                Button("Sign In to a Codex Account…") { codex.signIn() }
            case .requestingCode:
                LabeledContent("Requesting a code…") { Button("Cancel") { codex.cancel() } }
            case .waiting(let code):
                LabeledContent {
                    Text(verbatim: code.userCode)
                        .font(.title3.monospaced().bold())
                        .textSelection(.enabled)
                } label: {
                    Text("Enter this code on OpenAI's page")
                    Text("Check that your browser is signed in to the account you want to add.")
                }
                HStack {
                    Button("Copy Code and Open Page") { codex.copyCodeAndOpenPage(code) }
                    Spacer()
                    ProgressView().controlSize(.small)
                    Button("Cancel") { codex.cancel() }
                }
            }
            if let error = codex.error { Text(error).foregroundStyle(.red).font(.callout) }
        } header: {
            Text("Codex Sign-ins")
        } footer: {
            Text(
                "Tidemark keeps these sign-ins in your Keychain and renews them itself, separately from Codex and CC Switch. Without one, an account stays current for about 10 days after you last switch to it. Requires Live usage."
            )
        }
    }
}

struct ShortcutRecorder: NSViewRepresentable {
    let shortcut: GlobalShortcut

    func makeNSView(context: Context) -> ShortcutRecorderButton {
        ShortcutRecorderButton(shortcut: shortcut)
    }

    static func dismantleNSView(_ view: ShortcutRecorderButton, coordinator: ()) { view.cancelRecording() }

    func updateNSView(_ view: ShortcutRecorderButton, context: Context) {
        view.title =
            shortcut.isRecording
            ? String(localized: "Type shortcut…")
            : shortcut.shortcut?.label ?? String(localized: "Record Shortcut")
    }
}

final class ShortcutRecorderButton: NSButton {
    private let shortcut: GlobalShortcut

    init(shortcut: GlobalShortcut) {
        self.shortcut = shortcut
        super.init(frame: .zero)
        bezelStyle = .rounded
        target = self
        action = #selector(record)
        setAccessibilityLabel(String(localized: "Show or hide companion keyboard shortcut"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
    override var acceptsFirstResponder: Bool { true }

    @objc private func record() {
        window?.makeFirstResponder(self)
        shortcut.beginRecording()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard shortcut.isRecording, window?.firstResponder === self else {
            return super.performKeyEquivalent(with: event)
        }
        capture(event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard shortcut.isRecording else {
            super.keyDown(with: event)
            return
        }
        capture(event)
    }

    func cancelRecording() { shortcut.cancelRecording() }

    override func resignFirstResponder() -> Bool {
        shortcut.cancelRecording()
        return super.resignFirstResponder()
    }

    private func capture(_ event: NSEvent) {
        if Int(event.keyCode) == kVK_Escape {
            shortcut.cancelRecording()
            return
        }
        if [kVK_Delete, kVK_ForwardDelete].contains(Int(event.keyCode)),
            event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
        {
            _ = shortcut.setShortcut(nil)
        } else if let value = KeyboardShortcut(event: event) {
            _ = shortcut.setShortcut(value)
        } else {
            NSSound.beep()
        }
    }
}

final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    fileprivate static let windowIdentifier = NSUserInterfaceItemIdentifier("SettingsWindow")

    private let shortcut: GlobalShortcut
    private let login: LoginItemSettings

    init(
        settings: SettingsStore, shortcut: GlobalShortcut, codexSignIns: CodexSignInModel,
        webDashboard: WebDashboardModel, resetPosition: @escaping () -> Void
    ) {
        self.shortcut = shortcut
        let login = LoginItemSettings()
        self.login = login
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        for (label, symbol, view) in [
            (
                String(localized: "General"), "gearshape",
                AnyView(GeneralSettingsView(shortcut: shortcut, login: login))
            ),
            (
                String(localized: "Companion"), "water.waves",
                AnyView(CompanionSettingsView(settings: settings, resetPosition: resetPosition))
            ),
            (String(localized: "Usage"), "chart.pie", AnyView(UsageSettingsView(settings: settings))),
            (String(localized: "Request Logs"), "tablecells", AnyView(RequestLogSettingsView(settings: settings))),
            (
                String(localized: "Accounts"), "person.crop.circle",
                AnyView(AccountsSettingsView(settings: settings, codex: codexSignIns))
            ),
            (String(localized: "Web"), "globe", AnyView(WebDashboardSettingsView(dashboard: webDashboard)))
        ] {
            let host = NSHostingController(rootView: view)
            host.sizingOptions = .preferredContentSize
            host.title = label
            let item = NSTabViewItem(viewController: host)
            item.label = label
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
            tabs.addTabViewItem(item)
        }
        let window = NSWindow(contentViewController: tabs)
        window.identifier = Self.windowIdentifier
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName("SettingsWindow")
        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func show() {
        login.refresh()
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { shortcut.cancelRecording() }
    func windowDidResignKey(_ notification: Notification) { shortcut.cancelRecording() }
}
