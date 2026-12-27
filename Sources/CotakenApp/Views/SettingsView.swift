import SwiftUI
import AppKit
import CotakenCore

private enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "General"
    case accounts = "Accounts & Keys"
    var id: String { rawValue }
}

struct SettingsView: View {
    @Environment(\.cotakenPalette) private var palette
    @Bindable var store: MonitorStore
    @State private var selectedTab: SettingsTab = .accounts

    var body: some View {
        VStack(spacing: 0) {
            // Figma 05 · Settings header bar (left 76pt clears real macOS traffic lights)
            HStack(spacing: 12) {
                HStack(spacing: 7) {
                    Image(systemName: "gauge.with.dots.needle.50percent")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.accentSky)
                    Text("Cotaken Settings")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                }

                Spacer()

                CotakenSegmentedControl(
                    options: SettingsTab.allCases,
                    selection: $selectedTab,
                    title: { $0.rawValue },
                    equalWidth: false
                )
                .fixedSize()
            }
            .padding(.leading, 76)
            .padding(.trailing, 16)
            .frame(height: 46)
            .background(palette.bgTitleBar)

            Rectangle()
                .fill(palette.borderSubtle)
                .frame(height: 1)

            Group {
                switch selectedTab {
                case .general:
                    GeneralSettingsTab(store: store)
                case .accounts:
                    AccountsSettingsTab(store: store)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.bgPopover)
        }
        .frame(width: 780, height: 610)
        .background(palette.bgPopover.ignoresSafeArea())
        .foregroundStyle(palette.textPrimary)
    }
}

private struct SettingsCard<Content: View>: View {
    @Environment(\.cotakenPalette) private var palette
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(palette.textTertiary)
                .tracking(0.5)
            content
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(palette.bgCard)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(palette.borderSubtle, lineWidth: 1)
        )
    }
}

private struct SettingsToggleRow: View {
    @Environment(\.cotakenPalette) private var palette
    let title: String
    @Binding var isOn: Bool
    var tint: Color? = nil
    var disabled: Bool = false

    var body: some View {
        HStack {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(disabled ? palette.textTertiary : palette.textSecondary)
            Spacer()
            Button {
                guard !disabled else { return }
                withAnimation(.easeInOut(duration: 0.16)) {
                    isOn.toggle()
                }
            } label: {
                ZStack(alignment: isOn ? .trailing : .leading) {
                    Capsule()
                        .fill(isOn ? (tint ?? palette.accentSky) : (palette.isDark ? Color(hex: "#334155") : Color(hex: "#CBD5E1")))
                        .frame(width: 34, height: 20)
                    Circle()
                        .fill(Color.white)
                        .frame(width: 16, height: 16)
                        .padding(2)
                        .shadow(color: Color.black.opacity(0.18), radius: 1.5, x: 0, y: 1)
                }
                .opacity(disabled ? 0.45 : 1.0)
            }
            .buttonStyle(.plain)
            .disabled(disabled)
        }
    }
}

private struct GeneralSettingsTab: View {
    @Environment(\.cotakenPalette) private var palette
    @Bindable var store: MonitorStore
    @State private var launchAtLogin: Bool = false
    @State private var loginError: String?

    private let intervals: [(Int, String)] = [
        (120, "2 min"),
        (300, "5 min (Recommended)"),
        (600, "10 min"),
        (900, "15 min")
    ]

    private let rotateIntervals: [(Int, String)] = [
        (3, "3s"),
        (5, "5s"),
        (10, "10s"),
        (15, "15s")
    ]

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 11) {
                SettingsCard(title: "Appearance") {
                    settingsRow("Theme") {
                        Picker("", selection: Binding(
                            get: { store.settings.theme },
                            set: {
                                store.settings.theme = $0
                                store.applyAppAppearance()
                                store.persistSettings()
                            }
                        )) {
                            ForEach(AppTheme.allCases) { theme in
                                Text(theme.displayName).tag(theme)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 260)
                    }
                }

                SettingsCard(title: "Menu Bar") {
                    settingsRow("Display Mode") {
                        Picker("", selection: Binding(
                            get: { store.settings.menuBarDisplayMode },
                            set: {
                                store.settings.menuBarDisplayMode = $0
                                store.persistSettings()
                            }
                        )) {
                            ForEach(MenuBarDisplayMode.allCases) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 260)
                    }

                    if store.settings.menuBarDisplayMode == .rotate {
                        settingsRow("Rotate Every") {
                            Picker("", selection: Binding(
                                get: { store.settings.menuBarRotateIntervalSeconds },
                                set: {
                                    store.settings.menuBarRotateIntervalSeconds = $0
                                    store.persistSettings()
                                }
                            )) {
                                ForEach(rotateIntervals, id: \.0) { seconds, label in
                                    Text(label).tag(seconds)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 260)
                        }
                    }

                    if store.settings.menuBarDisplayMode == .pinned {
                        settingsRow("Pinned Account") {
                            Picker("", selection: Binding(
                                get: { store.settings.pinnedAccountID ?? store.settings.accounts.first?.id },
                                set: {
                                    store.settings.pinnedAccountID = $0
                                    store.persistSettings()
                                }
                            )) {
                                ForEach(store.settings.accounts) { account in
                                    Text("\(account.provider.shortName) — \(account.displayTitle)")
                                        .tag(Optional(account.id))
                                }
                            }
                            .labelsHidden()
                            .frame(width: 260)
                        }
                    }

                    settingsRow("Percentage Style") {
                        Picker("", selection: Binding(
                            get: { store.settings.percentageStyle },
                            set: {
                                store.settings.percentageStyle = $0
                                store.persistSettings()
                            }
                        )) {
                            ForEach(PercentageStyle.allCases) { style in
                                Text(style.displayName).tag(style)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 260)
                    }
                }

                SettingsCard(title: "Refresh") {
                    settingsRow("Polling Interval") {
                        Picker("", selection: Binding(
                            get: { store.settings.refreshIntervalSeconds },
                            set: {
                                store.settings.refreshIntervalSeconds = $0
                                store.persistSettings()
                            }
                        )) {
                            ForEach(intervals, id: \.0) { seconds, label in
                                Text(label).tag(seconds)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 260)
                    }
                }

                SettingsCard(title: "Notifications") {
                    SettingsToggleRow(
                        title: "Enable macOS notifications",
                        isOn: Binding(
                            get: { store.settings.notificationsEnabled },
                            set: {
                                store.settings.notificationsEnabled = $0
                                store.persistSettings()
                                if $0 { NotificationManager.shared.requestPermissionIfNeeded() }
                            }
                        )
                    )

                    if store.settings.notificationsEnabled {
                        HStack {
                            Text("Warn when used reaches")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(palette.textSecondary)
                            Spacer()
                            Slider(
                                value: Binding(
                                    get: { store.settings.warningThresholdPercent },
                                    set: {
                                        store.settings.warningThresholdPercent = $0
                                        store.persistSettings()
                                    }
                                ),
                                in: 50...95,
                                step: 5
                            )
                            .frame(width: 200)
                            Text("\(Int(store.settings.warningThresholdPercent))%")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(palette.textPrimary)
                                .frame(width: 40, alignment: .trailing)
                        }

                        SettingsToggleRow(
                            title: "Notify when quota resets",
                            isOn: Binding(
                                get: { store.settings.notifyOnReset },
                                set: {
                                    store.settings.notifyOnReset = $0
                                    store.persistSettings()
                                }
                            )
                        )
                    }
                }

                SettingsCard(title: "System") {
                    SettingsToggleRow(
                        title: "Launch Cotaken at login",
                        isOn: Binding(
                            get: { launchAtLogin },
                            set: { newValue in
                                do {
                                    try store.setLaunchAtLogin(newValue)
                                    launchAtLogin = store.launchAtLoginEnabled
                                    loginError = nil
                                } catch {
                                    loginError = error.localizedDescription
                                }
                            }
                        ),
                        disabled: !store.isBundledApp
                    )

                    if let loginError {
                        Text(loginError)
                            .font(.system(size: 10.5))
                            .foregroundStyle(palette.statusCritical)
                    }
                }

                Text("Cotaken v\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0") · Apache-2.0 · Open Source")
                    .font(.system(size: 10))
                    .foregroundStyle(palette.textTertiary)
                    .padding(.top, 4)
            }
            .padding(18)
        }
        .onAppear {
            launchAtLogin = store.launchAtLoginEnabled
        }
    }

    private func settingsRow<Control: View>(_ label: String, @ViewBuilder control: () -> Control) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(palette.textSecondary)
            Spacer()
            control()
        }
    }
}

private struct AccountsSettingsTab: View {
    @Environment(\.cotakenPalette) private var palette
    @Bindable var store: MonitorStore

    private var selectedAccount: SubscriptionAccount? {
        if let id = store.selectedSettingsAccountID,
           let match = store.settings.account(id: id) {
            return match
        }
        return store.settings.accounts.first
    }

    var body: some View {
        HStack(spacing: 0) {
            // Left Sidebar (220pt)
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(ProviderID.allCases) { provider in
                            let accounts = store.allAccounts(for: provider)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 4) {
                                    Text(provider.displayName.uppercased())
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(palette.textTertiary)
                                    Spacer()
                                    HoverIconButton(
                                        systemName: "plus",
                                        fontSize: 10,
                                        weight: .semibold,
                                        color: palette.textSecondary,
                                        boxSize: 18,
                                        cornerRadius: 4,
                                        helpText: "Add \(provider.displayName) account"
                                    ) {
                                        store.addAccount(for: provider)
                                    }
                                }
                                .padding(.leading, 8)
                                .padding(.trailing, 4)

                                ForEach(accounts) { account in
                                    sidebarRow(account: account, accent: Color(hex: provider.accentHex))
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 12)
                }

                Rectangle()
                    .fill(palette.borderSubtle)
                    .frame(height: 1)

                HStack(spacing: 6) {
                    Menu {
                        ForEach(ProviderID.allCases) { provider in
                            Button {
                                store.addAccount(for: provider)
                            } label: {
                                Label(provider.displayName, systemImage: provider.sfSymbol)
                            }
                        }
                    } label: {
                        Label("Add", systemImage: "plus")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()

                    Spacer()

                    if let current = selectedAccount {
                        HoverIconButton(
                            systemName: "plus.square.on.square",
                            fontSize: 11.5,
                            color: palette.textSecondary,
                            boxSize: 22,
                            cornerRadius: 5,
                            helpText: "Duplicate account"
                        ) {
                            store.duplicateAccount(current.id)
                        }

                        HoverIconButton(
                            systemName: "trash",
                            fontSize: 11.5,
                            color: palette.textSecondary,
                            boxSize: 22,
                            cornerRadius: 5,
                            helpText: "Delete account"
                        ) {
                            store.deleteAccount(current.id)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
            }
            .frame(width: 220)
            .background(palette.bgSidebar)

            Rectangle()
                .fill(palette.borderSubtle)
                .frame(width: 1)

            if let account = selectedAccount {
                AccountDetailSettingsView(store: store, accountID: account.id)
                    .id(account.id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 8) {
                    Text("Select or add an account to configure")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func sidebarRow(account: SubscriptionAccount, accent: Color) -> some View {
        let isSelected = (store.selectedSettingsAccountID ?? store.settings.accounts.first?.id) == account.id
        return Button {
            store.selectedSettingsAccountID = account.id
        } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(accent)
                    .frame(width: 7, height: 7)

                VStack(alignment: .leading, spacing: 1) {
                    Text(account.displayTitle)
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if !account.emailOrNote.isEmpty {
                        Text(account.emailOrNote)
                            .font(.system(size: 9))
                            .foregroundStyle(palette.textTertiary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                if !account.isEnabled {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 9))
                        .foregroundStyle(palette.textTertiary)
                } else if account.isActiveForRotation {
                    Circle()
                        .fill(palette.statusReadyDot)
                        .frame(width: 5, height: 5)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? accent.opacity(0.20) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct AccountDetailSettingsView: View {
    @Environment(\.cotakenPalette) private var palette
    @Bindable var store: MonitorStore
    let accountID: UUID

    @State private var secretInput = ""
    @State private var secondaryInput = ""
    @State private var statusBanner: (String, Bool)?
    @State private var isTesting = false
    @State private var costText = ""
    @State private var billingDayEnabled = false
    @State private var billingDayValue = 1
    @State private var credentialPathText = ""
    @State private var profileKeyText = ""

    private var account: SubscriptionAccount {
        store.settings.account(id: accountID) ?? SubscriptionAccount.defaultAccount(for: .antigravity)
    }

    private var accent: Color {
        Color(hex: account.provider.accentHex)
    }

    private var isAgyAutoMode: Bool {
        account.provider == .antigravity && account.authMode == .auto
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 11) {
                // Card 1: Account
                SettingsCard(title: "Account") {
                    labeledField("Display Name") {
                        styledTextField("e.g. AGY #1, Codex Work", text: binding(\.label))
                    }
                    labeledField("Email / Note") {
                        styledTextField("optional", text: binding(\.emailOrNote))
                    }

                    SettingsToggleRow(
                        title: "Track this account",
                        isOn: binding(\.isEnabled),
                        tint: accent
                    )

                    SettingsToggleRow(
                        title: "Active for rotation",
                        isOn: Binding(
                            get: { account.isActiveForRotation },
                            set: { newValue in
                                if newValue {
                                    store.setActiveRotationAccount(account.id)
                                } else {
                                    var updated = account
                                    updated.isActiveForRotation = false
                                    store.updateAccount(updated)
                                }
                            }
                        ),
                        tint: accent
                    )
                }

                // Card 2: Data Source & AGY CLI / Auth
                SettingsCard(title: account.provider == .antigravity ? "Data Source & AGY CLI" : "Data Source & Auth") {
                    labeledField("Quota Source") {
                        Picker("", selection: binding(\.authMode)) {
                            ForEach(AuthMode.allCases) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 280)
                    }

                    if account.provider == .minimax {
                        labeledField("MiniMax Region") {
                            Picker("", selection: binding(\.minimaxRegion)) {
                                ForEach(MiniMaxRegion.allCases) { region in
                                    Text(region.displayName).tag(region)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 280)
                        }
                    }

                    if isAgyAutoMode {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(store.detectedAgyBinaryPath != nil ? palette.statusReadyDot : palette.statusWarningBar)
                                .frame(width: 7, height: 7)
                            if let agyPath = store.detectedAgyBinaryPath {
                                Text("agy CLI found: \(shortenHome(agyPath))")
                                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(palette.statusReady)
                                    .lineLimit(1)
                            } else {
                                Text("agy CLI not found")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(palette.statusWarning)
                            }
                        }

                        SettingsToggleRow(
                            title: "Isolated AGY profile",
                            isOn: binding(\.useIsolatedCLIProfile),
                            tint: palette.accentSky
                        )

                        if let profileDir = store.agyProfileDirectory(for: account) {
                            Text(shortenHome(profileDir.path))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(palette.textSecondary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(palette.bgInput)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(palette.borderSubtle, lineWidth: 1)
                                )
                        }

                        HStack(spacing: 8) {
                            Button {
                                store.launchAgyLoginInTerminal(for: account)
                                statusBanner = ("Opened Terminal for AGY sign-in.", true)
                            } label: {
                                Label("Sign in AGY (Terminal)", systemImage: "terminal")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .fill(palette.accentSky)
                                    )
                            }
                            .buttonStyle(.plain)
                            .disabled(store.detectedAgyBinaryPath == nil)

                            secondaryActionButton("Copy Cmd", icon: "doc.on.doc") {
                                store.copyAgyLoginCommand(for: account)
                                statusBanner = ("Copied command.", true)
                            }

                            secondaryActionButton(isTesting ? "Testing…" : "Test Connection") {
                                testConnection()
                            }
                            .disabled(isTesting)
                        }
                    } else if account.authMode == .auto {
                        credentialPathField

                        if account.provider.supportsOpenCodeProfileKey {
                            labeledField("Profile key in auth.json") {
                                styledTextField("e.g. minimax-2", text: $profileKeyText, monospaced: true)
                                    .onChange(of: profileKeyText) { _, newValue in
                                        var updated = account
                                        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                                        updated.openCodeAuthProfileKey = trimmed.isEmpty ? nil : trimmed
                                        store.updateAccount(updated)
                                    }
                            }
                        }

                        keychainFields
                    } else if account.authMode == .manualKey {
                        keychainFields
                    }

                    if let (msg, isSuccess) = statusBanner {
                        Text(msg)
                            .font(.system(size: 10.5))
                            .foregroundStyle(isSuccess ? palette.statusReady : palette.statusWarning)
                    }
                }

                // Card 3: Plan, Billing & Timers
                SettingsCard(title: "Plan, Billing & Timers") {
                    HStack(spacing: 8) {
                        styledTextField("Plan name", text: binding(\.planName))
                            .frame(maxWidth: .infinity)

                        styledTextField("Cost", text: $costText, monospaced: true)
                            .frame(width: 78)
                            .onChange(of: costText) { _, newValue in
                                let cleaned = newValue
                                    .trimmingCharacters(in: .whitespacesAndNewlines)
                                    .replacingOccurrences(of: ",", with: ".")
                                if cleaned.isEmpty {
                                    var updated = account
                                    updated.monthlyCost = 0
                                    store.updateAccount(updated)
                                } else if let parsed = Double(cleaned), parsed >= 0 {
                                    var updated = account
                                    updated.monthlyCost = parsed
                                    store.updateAccount(updated)
                                }
                            }

                        Picker("", selection: binding(\.currency)) {
                            ForEach(CurrencyCode.allCases) { code in
                                Text(code.rawValue).tag(code)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 72)

                        HStack(spacing: 5) {
                            Toggle("Day \(billingDayValue)", isOn: $billingDayEnabled)
                                .toggleStyle(.checkbox)
                                .font(.system(size: 11))
                                .foregroundStyle(palette.textSecondary)
                                .onChange(of: billingDayEnabled) { _, enabled in
                                    var updated = account
                                    updated.billingDay = enabled ? billingDayValue : nil
                                    store.updateAccount(updated)
                                }

                            if billingDayEnabled {
                                Stepper("", value: $billingDayValue, in: 1...31)
                                    .labelsHidden()
                                    .onChange(of: billingDayValue) { _, newDay in
                                        var updated = account
                                        updated.billingDay = newDay
                                        store.updateAccount(updated)
                                    }
                            }
                        }
                    }

                    HStack(spacing: 6) {
                        Text("5h used:")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(palette.textSecondary)

                        ForEach([0, 25, 50, 75, 100], id: \.self) { pct in
                            let active = account.manualUsedPercent == Double(pct)
                            Button("\(pct)%") {
                                store.setManualUsedPercent(for: account.id, percent: Double(pct))
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(active ? .white : palette.textPrimary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(active ? accent.opacity(0.85) : palette.bgPillInactive)
                            )
                        }

                        Spacer()

                        secondaryActionButton("Start 5h") {
                            store.startManualTimer(for: account.id, hours: account.manualWindowHours)
                            statusBanner = ("Started \(String(format: "%.1f", account.manualWindowHours))h timer.", true)
                        }
                        secondaryActionButton("Start 7d") {
                            store.startManualWeeklyTimer(for: account.id)
                            statusBanner = ("Started 7-day timer.", true)
                        }
                    }

                    if account.hasManualData {
                        HStack {
                            Spacer()
                            Button("Clear timers", role: .destructive) {
                                store.clearManualTimers(for: account.id)
                                statusBanner = ("Cleared timers.", true)
                            }
                            .font(.system(size: 10.5))
                        }
                    }
                }
            }
            .padding(18)
        }
        .onAppear {
            let a = account
            costText = a.monthlyCost == 0 ? "" : (a.monthlyCost.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(a.monthlyCost)) : String(a.monthlyCost))
            credentialPathText = a.credentialFilePath ?? ""
            profileKeyText = a.openCodeAuthProfileKey ?? ""
            if let day = a.billingDay {
                billingDayEnabled = true
                billingDayValue = day
            } else {
                billingDayEnabled = false
                billingDayValue = 1
            }
        }
    }

    private func shortenHome(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    private var credentialPathField: some View {
        HStack(spacing: 6) {
            TextField(
                account.provider.defaultCredentialPathHint ?? "Credential file path",
                text: $credentialPathText
            )
            .textFieldStyle(.plain)
            .font(.system(size: 10.5, design: .monospaced))
            .foregroundStyle(palette.textPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(palette.bgInput)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(palette.borderSubtle, lineWidth: 1)
            )
            .onChange(of: credentialPathText) { _, newValue in
                var updated = account
                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                updated.credentialFilePath = trimmed.isEmpty ? nil : trimmed
                store.updateAccount(updated)
            }

            secondaryActionButton("Browse…") {
                chooseCredentialFile()
            }

            if !credentialPathText.isEmpty {
                secondaryActionButton("Clear") {
                    credentialPathText = ""
                }
            }
        }
    }

    private var keychainFields: some View {
        VStack(alignment: .leading, spacing: 8) {
            SecureField(
                store.hasStoredSecret(for: account)
                    ? "Key saved in Keychain (enter to replace)"
                    : account.provider.secretFieldLabel,
                text: $secretInput
            )
            .textFieldStyle(.plain)
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(palette.textPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(palette.bgInput)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(palette.borderSubtle, lineWidth: 1)
            )

            if account.provider == .chatgpt {
                styledTextField(
                    store.hasStoredSecondarySecret(for: account)
                        ? "Account ID saved (enter to replace)"
                        : "ChatGPT Account ID (optional)",
                    text: $secondaryInput,
                    monospaced: true
                )
            }

            HStack(spacing: 8) {
                secondaryActionButton("Save to Keychain") {
                    saveSecrets()
                }
                .disabled(secretInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                          secondaryInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                if store.hasStoredSecret(for: account) {
                    Button("Remove Key", role: .destructive) {
                        deleteSecrets()
                    }
                    .font(.system(size: 11))
                }

                Spacer()

                if !isAgyAutoMode {
                    secondaryActionButton(isTesting ? "Testing…" : "Test Connection") {
                        testConnection()
                    }
                    .disabled(isTesting)
                }
            }
        }
    }

    private func labeledField<Field: View>(_ label: String, @ViewBuilder field: () -> Field) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(palette.textSecondary)
            Spacer()
            field()
                .frame(width: 280)
        }
    }

    private func styledTextField(_ placeholder: String, text: Binding<String>, monospaced: Bool = false) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .font(.system(size: monospaced ? 10.5 : 11.5, design: monospaced ? .monospaced : .default))
            .foregroundStyle(palette.textPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(palette.bgInput)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(palette.borderSubtle, lineWidth: 1)
            )
    }

    private func secondaryActionButton(_ title: String, icon: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 10.5))
                }
                Text(title)
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(palette.textPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(palette.bgPillInactive)
            )
        }
        .buttonStyle(.plain)
    }

    private func binding<T>(_ keyPath: WritableKeyPath<SubscriptionAccount, T>) -> Binding<T> {
        Binding(
            get: { account[keyPath: keyPath] },
            set: { newValue in
                var updated = account
                updated[keyPath: keyPath] = newValue
                store.updateAccount(updated)
            }
        )
    }

    private func chooseCredentialFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = (account.provider == .antigravity)
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.message = account.provider == .antigravity
            ? "Select an AGY profile folder or oauth_creds.json for \(account.displayTitle)"
            : "Select a JSON credential file for \(account.displayTitle)"
        if panel.runModal() == .OK, let url = panel.url {
            credentialPathText = url.path
        }
    }

    private func saveSecrets() {
        do {
            if !secretInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try store.saveSecret(for: account, value: secretInput)
            }
            if !secondaryInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try store.saveSecondarySecret(for: account, value: secondaryInput)
            }
            secretInput = ""
            secondaryInput = ""
            statusBanner = ("Saved securely to macOS Keychain.", true)
        } catch {
            statusBanner = ("Keychain error: \(error.localizedDescription)", false)
        }
    }

    private func deleteSecrets() {
        do {
            try store.clearSecret(for: account)
            statusBanner = ("Removed key from Keychain.", true)
        } catch {
            statusBanner = ("Keychain error: \(error.localizedDescription)", false)
        }
    }

    private func testConnection() {
        isTesting = true
        statusBanner = nil
        Task {
            let snap = await store.testConnection(for: account.id)
            isTesting = false
            switch snap.status {
            case .live:
                statusBanner = ("Connected! Loaded \(snap.windows.count) quota windows.", true)
            case .manual:
                statusBanner = ("Using timer / quick sync.", true)
            default:
                statusBanner = (snap.statusMessage ?? snap.status.label, false)
            }
        }
    }
}
