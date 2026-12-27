import AppKit
import Foundation
import Observation
import ServiceManagement
import SwiftUI
import CotakenCore

@MainActor
@Observable
final class MonitorStore {
    var settings: AppSettings
    var snapshots: [UUID: ProviderSnapshot] = [:]
    var now: Date = Date()
    var isRefreshing: Bool = false
    var lastFullRefresh: Date?
    var selectedSettingsAccountID: UUID?
    var selectedProviderFilter: ProviderID? = nil
    var lastErrorMessage: String?
    var menuBarRotationIndex: Int = 0
    private var rotationSecondsElapsed: Int = 0
    var onThemeChanged: (() -> Void)?
    var onMenuBarChanged: (() -> Void)?

    let isBundledApp: Bool = Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil

    private let settingsStore: SettingsStore
    private let secrets: any SecretStore
    private let fetchers: [ProviderID: any ProviderFetcher]
    private var notifiedKeys: Set<String> = []
    private var lastKnownWindowUsed: [String: Double] = [:]
    private var tickTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?

    init(
        settingsStore: SettingsStore = SettingsStore(),
        secrets: any SecretStore = KeychainStore()
    ) {
        self.settingsStore = settingsStore
        self.secrets = secrets
        let loadedSettings = settingsStore.load()
        self.settings = loadedSettings
        self.selectedSettingsAccountID = loadedSettings.accounts.first?.id

        let httpClient = URLSessionHTTPClient(timeout: 15)
        self.fetchers = [
            .antigravity: AntigravityProvider(httpClient: httpClient),
            .claude: ClaudeProvider(httpClient: httpClient),
            .chatgpt: ChatGPTProvider(httpClient: httpClient),
            .gemini: GeminiProvider(httpClient: httpClient),
            .opencodeGo: OpenCodeGoProvider(httpClient: httpClient),
            .minimax: MiniMaxProvider(httpClient: httpClient)
        ]

        // Seed initial snapshots so UI renders instantly
        for account in loadedSettings.accounts {
            seedSnapshot(for: account)
        }

        applyAppAppearance()
        startLoops()
    }

    private func seedSnapshot(for account: SubscriptionAccount) {
        if account.authMode == .manualTimerOnly || account.hasManualData {
            snapshots[account.id] = ProviderHelpers.manualSnapshot(for: account, now: Date())
        } else {
            snapshots[account.id] = ProviderSnapshot(
                accountID: account.id,
                provider: account.provider,
                status: .needsSetup,
                source: .none,
                planName: account.planName,
                windows: [],
                fetchedAt: Date(),
                statusMessage: "Checking status..."
            )
        }
    }

    private func startLoops() {
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { break }
                let current = Date()
                self.now = current
                self.checkManualTimerResets(now: current)
                self.advanceMenuBarRotationIfNeeded()
            }
        }

        pollTask = Task { [weak self] in
            guard let self else { return }
            if self.settings.notificationsEnabled {
                NotificationManager.shared.requestPermissionIfNeeded()
            }
            await self.refreshAll(force: false)

            while !Task.isCancelled {
                let interval = max(60, self.settings.refreshIntervalSeconds)
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled else { break }
                await self.refreshAll(force: false)
            }
        }
    }

    func stopLoops() {
        tickTask?.cancel()
        pollTask?.cancel()
        tickTask = nil
        pollTask = nil
    }

    func persistSettings() {
        do {
            try settingsStore.save(settings)
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = "Failed to save settings: \(error.localizedDescription)"
        }
        onMenuBarChanged?()
    }

    // MARK: - Appearance Theme

    var preferredColorScheme: ColorScheme? {
        switch settings.theme {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }

    var activePalette: CotakenPalette {
        switch settings.theme {
        case .dark:
            return .dark
        case .light:
            return .light
        case .system:
            if let appearance = NSApp?.effectiveAppearance {
                let best = appearance.bestMatch(from: [.darkAqua, .aqua])
                return best == .darkAqua ? .dark : .light
            }
            return .dark
        }
    }

    func applyAppAppearance() {
        guard let app = NSApp else { return }
        switch settings.theme {
        case .dark:
            app.appearance = NSAppearance(named: .darkAqua)
        case .light:
            app.appearance = NSAppearance(named: .aqua)
        case .system:
            app.appearance = nil
        }
        onThemeChanged?()
    }

    func toggleTheme() {
        switch settings.theme {
        case .dark: settings.theme = .light
        case .light: settings.theme = .dark
        case .system: settings.theme = .dark
        }
        applyAppAppearance()
        persistSettings()
    }

    // MARK: - Queries

    var enabledAccounts: [SubscriptionAccount] {
        settings.accounts.filter(\.isEnabled)
    }

    func enabledAccounts(for provider: ProviderID) -> [SubscriptionAccount] {
        settings.accounts.filter { $0.provider == provider && $0.isEnabled }
    }

    func allAccounts(for provider: ProviderID) -> [SubscriptionAccount] {
        settings.accounts.filter { $0.provider == provider }
    }

    var activeProvidersInOrder: [ProviderID] {
        ProviderID.allCases.filter { !enabledAccounts(for: $0).isEmpty }
    }

    var liveCount: Int {
        enabledAccounts.filter { account in
            let status = snapshots[account.id]?.status
            return status == .live || status == .manual
        }.count
    }

    func snapshot(for account: SubscriptionAccount) -> ProviderSnapshot {
        snapshots[account.id] ?? ProviderSnapshot(
            accountID: account.id,
            provider: account.provider,
            status: .needsSetup,
            source: .none,
            planName: account.planName,
            fetchedAt: now
        )
    }

    func availabilitySummary(for provider: ProviderID) -> (ready: Int, total: Int) {
        let accounts = enabledAccounts(for: provider)
        let ready = accounts.filter { account in
            guard let snap = snapshots[account.id] else { return false }
            if snap.status == .live || snap.status == .manual {
                if let maxUsed = snap.maxUsedPercent {
                    if let reset = snap.soonestReset, reset <= now {
                        return true
                    }
                    return maxUsed < 95
                }
                return true
            }
            return false
        }.count
        return (ready, accounts.count)
    }

    func isProviderCollapsed(_ provider: ProviderID) -> Bool {
        settings.collapsedProviders.contains(provider)
    }

    func toggleProviderCollapsed(_ provider: ProviderID) {
        if let idx = settings.collapsedProviders.firstIndex(of: provider) {
            settings.collapsedProviders.remove(at: idx)
        } else {
            settings.collapsedProviders.append(provider)
        }
        persistSettings()
    }

    // MARK: - Menu Bar Summary & Rotation

    var rotatableMenuBarAccounts: [SubscriptionAccount] {
        let withWindows = enabledAccounts.filter { account in
            guard let snap = snapshots[account.id] else { return false }
            return (snap.status == .live || snap.status == .manual) && !snap.windows.isEmpty
        }
        return withWindows.isEmpty ? enabledAccounts : withWindows
    }

    private func advanceMenuBarRotationIfNeeded() {
        guard settings.menuBarDisplayMode == .rotate else {
            rotationSecondsElapsed = 0
            return
        }
        let interval = max(2, settings.menuBarRotateIntervalSeconds)
        rotationSecondsElapsed += 1
        if rotationSecondsElapsed >= interval {
            rotationSecondsElapsed = 0
            let pool = rotatableMenuBarAccounts
            if pool.count > 1 {
                menuBarRotationIndex = (menuBarRotationIndex + 1) % pool.count
                onMenuBarChanged?()
            }
        }
    }

    func advanceMenuBarRotationManually() {
        let pool = rotatableMenuBarAccounts
        guard pool.count > 1 else { return }
        rotationSecondsElapsed = 0
        menuBarRotationIndex = (menuBarRotationIndex + 1) % pool.count
        onMenuBarChanged?()
    }

    func menuBarShortTag(for account: SubscriptionAccount) -> String {
        let siblings = enabledAccounts(for: account.provider)
        guard siblings.count > 1,
              let idx = siblings.firstIndex(where: { $0.id == account.id }) else {
            return account.provider.menuBarCode
        }
        return "\(account.provider.menuBarCode)#\(idx + 1)"
    }

    var activeMenuBarAccount: SubscriptionAccount? {
        let enabled = enabledAccounts
        guard !enabled.isEmpty else { return nil }

        switch settings.menuBarDisplayMode {
        case .rotate:
            let pool = rotatableMenuBarAccounts
            guard !pool.isEmpty else { return nil }
            return pool[menuBarRotationIndex % pool.count]
        case .iconOnly:
            return nil
        case .pinned:
            if let pinnedID = settings.pinnedAccountID,
               let pinned = enabled.first(where: { $0.id == pinnedID }) {
                return pinned
            }
            return enabled.first
        case .autoUrgent:
            let candidates = enabled.compactMap { account -> (SubscriptionAccount, Double, Date)? in
                guard let snap = snapshots[account.id],
                      let window = snap.mostConstrainedWindow else {
                    return nil
                }
                return (account, window.usedPercent, window.resetsAt ?? .distantFuture)
            }
            if let urgent = candidates.max(by: { lhs, rhs in
                if lhs.1 != rhs.1 { return lhs.1 < rhs.1 }
                return lhs.2 > rhs.2
            }) {
                return urgent.0
            }
            return enabled.first(where: \.isActiveForRotation) ?? enabled.first
        case .bestAvailable:
            let candidates = enabled.compactMap { account -> (SubscriptionAccount, Double, Bool, Date)? in
                guard let snap = snapshots[account.id],
                      let window = snap.mostConstrainedWindow else {
                    return nil
                }
                let effectiveUsed: Double
                if let reset = window.resetsAt, reset <= now {
                    effectiveUsed = 0
                } else {
                    effectiveUsed = window.usedPercent
                }
                return (account, effectiveUsed, account.isActiveForRotation, window.resetsAt ?? .distantFuture)
            }
            if let best = candidates.min(by: { lhs, rhs in
                if lhs.1 != rhs.1 { return lhs.1 < rhs.1 }
                if lhs.2 != rhs.2 { return lhs.2 && !rhs.2 }
                return lhs.3 < rhs.3
            }) {
                return best.0
            }
            return enabled.first(where: \.isActiveForRotation) ?? enabled.first
        }
    }

    var menuBarSymbol: String {
        guard let account = activeMenuBarAccount,
              let snap = snapshots[account.id],
              let window = snap.mostConstrainedWindow else {
            return "gauge.with.dots.needle.50percent"
        }
        switch window.severity {
        case .critical: return "exclamationmark.triangle.fill"
        case .warning: return "gauge.with.dots.needle.67percent"
        case .normal: return "gauge.with.dots.needle.33percent"
        }
    }

    var menuBarText: String? {
        guard settings.menuBarDisplayMode != .iconOnly else { return nil }
        guard let account = activeMenuBarAccount,
              let snap = snapshots[account.id],
              let window = (snap.status == .manual ? snap.primaryWindow : snap.mostConstrainedWindow) else {
            return nil
        }

        let tag = menuBarShortTag(for: account)
        let pctValue = Int(round(window.displayedPercent(style: settings.percentageStyle)))
        return "\(tag) \(pctValue)%"
    }

    var menuBarTooltip: String {
        let withWindows = enabledAccounts.compactMap { account -> (SubscriptionAccount, QuotaWindow)? in
            guard let snap = snapshots[account.id],
                  let window = (snap.status == .manual ? snap.primaryWindow : snap.mostConstrainedWindow) else {
                return nil
            }
            return (account, window)
        }

        guard !withWindows.isEmpty else {
            return "Cotaken · \(liveCount)/\(enabledAccounts.count) live"
        }

        let activeID = activeMenuBarAccount?.id
        let ordered = withWindows.sorted { lhs, rhs in
            if lhs.0.id == activeID { return true }
            if rhs.0.id == activeID { return false }
            return false
        }

        let suffix = settings.percentageStyle == .remaining ? "left" : "used"
        let lines = ordered.prefix(8).map { account, window in
            let tag = menuBarShortTag(for: account)
            let pct = Int(round(window.displayedPercent(style: settings.percentageStyle)))
            let titlePart = account.displayTitle == account.provider.displayName ? tag : "\(tag) (\(account.displayTitle))"
            if let resetAt = window.resetsAt {
                let cd = TimeFormatting.countdownShort(to: resetAt, from: now)
                return "\(titlePart) · \(pct)% \(suffix) · \(cd)"
            }
            if settings.percentageStyle == .remaining && window.remainingPercent >= 99.5 {
                return "\(titlePart) · 100% ready"
            }
            return "\(titlePart) · \(pct)% \(suffix)"
        }
        return lines.joined(separator: "\n")
    }

    func collapsedGroupSummary(for provider: ProviderID) -> String {
        let accounts = enabledAccounts(for: provider)
        let suffix = settings.percentageStyle == .remaining ? "%" : "% used"
        let parts = accounts.prefix(3).map { account -> String in
            let snap = snapshot(for: account)
            if let window = snap.mostConstrainedWindow {
                let pct = Int(round(window.displayedPercent(style: settings.percentageStyle)))
                return "\(account.displayTitle): \(pct)\(suffix)"
            }
            return "\(account.displayTitle): \(snap.status.label)"
        }
        if accounts.count > 3 {
            return parts.joined(separator: "  ·  ") + "  ·  +\(accounts.count - 3)"
        }
        return parts.joined(separator: "  ·  ")
    }

    // MARK: - Refreshing

    func refreshAll(force: Bool) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let currentTime = Date()
        let accountsToFetch = enabledAccounts

        let results = await withTaskGroup(of: (UUID, ProviderSnapshot).self) { group in
            for account in accountsToFetch {
                let existing = snapshots[account.id]
                if !force, let retryAfter = existing?.retryAfter, retryAfter > currentTime {
                    continue
                }
                guard let fetcher = fetchers[account.provider] else { continue }
                let secretsRef = self.secrets

                group.addTask {
                    if force, let claude = fetcher as? ClaudeProvider {
                        claude.invalidateKeychainCache()
                    }
                    let snap = await fetcher.fetch(account: account, secrets: secretsRef, now: currentTime)
                    return (account.id, snap)
                }
            }

            var collected: [(UUID, ProviderSnapshot)] = []
            for await item in group {
                collected.append(item)
            }
            return collected
        }

        for (accountID, fresh) in results {
            applySnapshot(fresh, for: accountID, now: currentTime)
        }
        lastFullRefresh = currentTime
    }

    func refresh(accountID: UUID, force: Bool = true) async {
        guard let account = settings.account(id: accountID),
              let fetcher = fetchers[account.provider] else { return }
        if force, let claude = fetcher as? ClaudeProvider {
            claude.invalidateKeychainCache()
        }
        let currentTime = Date()
        let fresh = await fetcher.fetch(account: account, secrets: secrets, now: currentTime)
        applySnapshot(fresh, for: account.id, now: currentTime)
    }

    func testConnection(for accountID: UUID) async -> ProviderSnapshot {
        await refresh(accountID: accountID, force: true)
        return snapshots[accountID] ?? ProviderSnapshot(
            accountID: accountID,
            provider: settings.account(id: accountID)?.provider ?? .claude,
            status: .error,
            source: .none,
            fetchedAt: Date(),
            statusMessage: "Account not found"
        )
    }

    private func applySnapshot(_ fresh: ProviderSnapshot, for accountID: UUID, now: Date) {
        let existing = snapshots[accountID]
        let finalSnapshot: ProviderSnapshot
        if (fresh.status == .rateLimited || fresh.status == .error),
           let existing, !existing.windows.isEmpty {
            finalSnapshot = existing.preservingWindows(
                status: fresh.status,
                statusMessage: fresh.statusMessage,
                retryAfter: fresh.retryAfter,
                fetchedAt: now
            )
        } else {
            finalSnapshot = fresh
        }

        snapshots[accountID] = finalSnapshot
        if let account = settings.account(id: accountID) {
            evaluateNotifications(for: finalSnapshot, account: account)
        }
        onMenuBarChanged?()
    }

    private func checkManualTimerResets(now: Date) {
        guard settings.notificationsEnabled, settings.notifyOnReset else { return }
        for account in enabledAccounts {
            if let resetAt = account.manualResetAt, resetAt <= now {
                let key = "reset-manual-\(account.id.uuidString)-\(Int(resetAt.timeIntervalSince1970))"
                if !notifiedKeys.contains(key) {
                    notifiedKeys.insert(key)
                    NotificationManager.shared.send(
                        title: "\(account.displayTitle) quota reset",
                        body: "Your \(formatHours(account.manualWindowHours)) window has reset and is ready.",
                        identifier: key
                    )
                }
            }
            if let weeklyResetAt = account.manualWeeklyResetAt, weeklyResetAt <= now {
                let key = "reset-weekly-\(account.id.uuidString)-\(Int(weeklyResetAt.timeIntervalSince1970))"
                if !notifiedKeys.contains(key) {
                    notifiedKeys.insert(key)
                    NotificationManager.shared.send(
                        title: "\(account.displayTitle) weekly quota reset",
                        body: "Your 7-day cycle has reset and is ready.",
                        identifier: key
                    )
                }
            }
        }
    }

    private func evaluateNotifications(for snapshot: ProviderSnapshot, account: SubscriptionAccount) {
        guard settings.notificationsEnabled, snapshot.status == .live else { return }

        for window in snapshot.windows {
            let resetTag = window.resetsAt.map { String(Int($0.timeIntervalSince1970)) } ?? "none"
            let stateKey = "\(account.id.uuidString)-\(window.id)"

            if let previousUsed = lastKnownWindowUsed[stateKey],
               settings.notifyOnReset,
               previousUsed >= settings.warningThresholdPercent,
               window.usedPercent < 20 {
                let resetNotifKey = "reset-\(stateKey)-\(resetTag)"
                if !notifiedKeys.contains(resetNotifKey) {
                    notifiedKeys.insert(resetNotifKey)
                    NotificationManager.shared.send(
                        title: "\(account.displayTitle) quota reset",
                        body: "\(window.label) is back to \(Int(round(window.remainingPercent)))% left.",
                        identifier: resetNotifKey
                    )
                }
            }
            lastKnownWindowUsed[stateKey] = window.usedPercent

            if window.usedPercent >= settings.warningThresholdPercent {
                let warnKey = "warn-\(stateKey)-\(resetTag)"
                if !notifiedKeys.contains(warnKey) {
                    notifiedKeys.insert(warnKey)
                    let remainingPct = Int(round(window.remainingPercent))
                    let resetHint = window.resetsAt.map {
                        " Resets in \(TimeFormatting.countdownShort(to: $0, from: now))."
                    } ?? ""
                    NotificationManager.shared.send(
                        title: "\(account.displayTitle) nearing limit",
                        body: "\(window.label) has \(remainingPct)% left.\(resetHint)",
                        identifier: warnKey
                    )
                }
            }
        }
    }

    // MARK: - Account CRUD & Rotation

    @discardableResult
    func addAccount(for provider: ProviderID, label: String? = nil) -> SubscriptionAccount {
        let index = settings.nextAccountIndex(for: provider)
        var account = SubscriptionAccount.defaultAccount(for: provider, index: index)
        if let label, !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            account.label = label
        } else {
            account.label = "\(provider.shortName) #\(index)"
        }
        account.isActiveForRotation = allAccounts(for: provider).isEmpty
        if provider == .antigravity {
            account.planName = "Google AI Pro"
        }
        settings.accounts.append(account)
        settings.collapsedProviders.removeAll { $0 == provider }
        selectedSettingsAccountID = account.id
        seedSnapshot(for: account)
        persistSettings()
        return account
    }

    @discardableResult
    func duplicateAccount(_ id: UUID) -> SubscriptionAccount? {
        guard let original = settings.account(id: id) else { return nil }
        let index = settings.nextAccountIndex(for: original.provider)
        var copy = original
        copy.id = UUID()
        copy.label = "\(original.provider.shortName) #\(index)"
        copy.emailOrNote = ""
        copy.isActiveForRotation = false
        copy.credentialFilePath = nil
        copy.openCodeAuthProfileKey = nil
        copy.manualResetAt = nil
        copy.manualUsedPercent = nil
        copy.manualWeeklyResetAt = nil
        copy.manualWeeklyUsedPercent = nil
        settings.accounts.append(copy)
        selectedSettingsAccountID = copy.id
        seedSnapshot(for: copy)
        persistSettings()
        return copy
    }

    func deleteAccount(_ id: UUID) {
        guard let account = settings.account(id: id) else { return }
        try? clearSecret(for: account)
        settings.accounts.removeAll { $0.id == id }
        snapshots.removeValue(forKey: id)
        if settings.pinnedAccountID == id {
            settings.pinnedAccountID = nil
            if settings.menuBarDisplayMode == .pinned {
                settings.menuBarDisplayMode = .rotate
            }
        }
        if selectedSettingsAccountID == id {
            selectedSettingsAccountID = settings.accounts.first?.id
        }
        persistSettings()
    }

    func updateAccount(_ account: SubscriptionAccount) {
        settings.updateAccount(account)
        persistSettings()
        if account.authMode == .manualTimerOnly {
            snapshots[account.id] = ProviderHelpers.manualSnapshot(for: account, now: Date())
        }
    }

    func setActiveRotationAccount(_ id: UUID) {
        guard let target = settings.account(id: id) else { return }
        for idx in settings.accounts.indices where settings.accounts[idx].provider == target.provider {
            settings.accounts[idx].isActiveForRotation = (settings.accounts[idx].id == id)
        }
        persistSettings()
    }

    // MARK: - Pin & Manual Sync

    func togglePin(accountID: UUID) {
        if settings.menuBarDisplayMode == .pinned && settings.pinnedAccountID == accountID {
            settings.menuBarDisplayMode = .rotate
            settings.pinnedAccountID = nil
        } else {
            settings.menuBarDisplayMode = .pinned
            settings.pinnedAccountID = accountID
        }
        persistSettings()
        onMenuBarChanged?()
    }

    func isPinned(_ accountID: UUID) -> Bool {
        settings.menuBarDisplayMode == .pinned && settings.pinnedAccountID == accountID
    }

    func startManualTimer(for accountID: UUID, hours: Double? = nil) {
        guard var account = settings.account(id: accountID) else { return }
        let duration = max(0.25, hours ?? account.manualWindowHours)
        account.manualWindowHours = duration
        account.manualResetAt = Date().addingTimeInterval(duration * 3600)
        if account.manualUsedPercent == 100 {
            account.manualUsedPercent = 0
        }
        settings.updateAccount(account)
        persistSettings()
        snapshots[account.id] = ProviderHelpers.manualSnapshot(for: account, now: Date())
    }

    func startManualWeeklyTimer(for accountID: UUID) {
        guard var account = settings.account(id: accountID) else { return }
        account.manualWeeklyResetAt = Date().addingTimeInterval(7 * 24 * 3600)
        settings.updateAccount(account)
        persistSettings()
        snapshots[account.id] = ProviderHelpers.manualSnapshot(for: account, now: Date())
    }

    func setManualUsedPercent(
        for accountID: UUID,
        percent: Double?,
        weeklyPercent: Double? = nil
    ) {
        guard var account = settings.account(id: accountID) else { return }
        account.manualUsedPercent = percent
        if let pct = percent, pct > 0, account.manualResetAt == nil {
            account.manualResetAt = Date().addingTimeInterval(max(0.25, account.manualWindowHours) * 3600)
        }
        if let weeklyPercent {
            account.manualWeeklyUsedPercent = weeklyPercent
            if weeklyPercent > 0, account.manualWeeklyResetAt == nil {
                account.manualWeeklyResetAt = Date().addingTimeInterval(7 * 24 * 3600)
            }
        }
        settings.updateAccount(account)
        persistSettings()
        snapshots[account.id] = ProviderHelpers.manualSnapshot(for: account, now: Date())
    }

    func setManualWeeklyUsedPercent(for accountID: UUID, percent: Double?) {
        guard var account = settings.account(id: accountID) else { return }
        account.manualWeeklyUsedPercent = percent
        if let pct = percent, pct > 0, account.manualWeeklyResetAt == nil {
            account.manualWeeklyResetAt = Date().addingTimeInterval(7 * 24 * 3600)
        }
        settings.updateAccount(account)
        persistSettings()
        snapshots[account.id] = ProviderHelpers.manualSnapshot(for: account, now: Date())
    }

    func clearManualTimers(for accountID: UUID) {
        guard var account = settings.account(id: accountID) else { return }
        account.manualResetAt = nil
        account.manualUsedPercent = nil
        account.manualWeeklyResetAt = nil
        account.manualWeeklyUsedPercent = nil
        settings.updateAccount(account)
        persistSettings()
        Task { await refresh(accountID: accountID, force: false) }
    }

    // MARK: - Antigravity (AGY) CLI Profile & Login

    var detectedAgyBinaryPath: String? {
        AgyCLIResolver.findBinary()?.path
    }

    func agyProfileDirectory(for account: SubscriptionAccount) -> URL? {
        guard account.provider == .antigravity else { return nil }
        if let customPath = account.credentialFilePath, account.hasCustomCredentialPath {
            let trimmed = customPath.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.lowercased().hasSuffix(".json") {
                return nil
            }
            return ProviderHelpers.expandPath(trimmed, homeDirectory: FileManager.default.homeDirectoryForCurrentUser)
        }
        guard account.useIsolatedCLIProfile else { return nil }
        return AgyCLIResolver.defaultProfileDirectory(for: account.id)
    }

    func agyLoginCommand(for account: SubscriptionAccount) -> String {
        let agyPath = detectedAgyBinaryPath ?? "agy"
        let escapedBinary = shellSingleQuote(agyPath)
        if let profileDir = agyProfileDirectory(for: account) {
            let escapedDir = shellSingleQuote(profileDir.path)
            return "mkdir -p \(escapedDir) && HOME=\(escapedDir) AGY_CLI_FORCE_FILE_TOKEN_STORAGE=1 \(escapedBinary)"
        }
        return escapedBinary
    }

    func launchAgyLoginInTerminal(for account: SubscriptionAccount) {
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let scriptsDir = appSupport
            .appendingPathComponent("Cotaken", isDirectory: true)
            .appendingPathComponent("scripts", isDirectory: true)
        try? fm.createDirectory(at: scriptsDir, withIntermediateDirectories: true)

        let shortID = String(account.id.uuidString.prefix(8)).lowercased()
        let scriptURL = scriptsDir.appendingPathComponent("login-agy-\(shortID).command")
        let loginCmd = agyLoginCommand(for: account)
        let title = shellSingleQuote(account.displayTitle)

        let script = """
        #!/usr/bin/env bash
        echo "=== Cotaken: Sign in to Antigravity (AGY) for \(account.displayTitle) ==="
        echo "Profile: \(agyProfileDirectory(for: account)?.path ?? "default (~/.gemini/antigravity-cli)")"
        echo ""
        echo "Complete Google sign-in in your browser, then type /exit to close agy."
        echo ""
        \(loginCmd)
        echo ""
        echo "Done for \(title). You can close this Terminal window and refresh Cotaken."
        """

        do {
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
            NSWorkspace.shared.open(scriptURL)
        } catch {
            lastErrorMessage = "Failed to open Terminal: \(error.localizedDescription)"
        }
    }

    func copyAgyLoginCommand(for account: SubscriptionAccount) {
        let cmd = agyLoginCommand(for: account)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(cmd, forType: .string)
    }

    private func shellSingleQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    // MARK: - Keychain Secrets

    func hasStoredSecret(for account: SubscriptionAccount) -> Bool {
        secrets.loadSecret(account: account.primaryKeychainAccount) != nil
    }

    func hasStoredSecondarySecret(for account: SubscriptionAccount) -> Bool {
        guard let key = account.secondaryKeychainAccount else { return false }
        return secrets.loadSecret(account: key) != nil
    }

    func saveSecret(for account: SubscriptionAccount, value: String) throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try secrets.saveSecret(trimmed, account: account.primaryKeychainAccount)
    }

    func saveSecondarySecret(for account: SubscriptionAccount, value: String) throws {
        guard let key = account.secondaryKeychainAccount else { return }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try secrets.deleteSecret(account: key)
        } else {
            try secrets.saveSecret(trimmed, account: key)
        }
    }

    func clearSecret(for account: SubscriptionAccount) throws {
        try secrets.deleteSecret(account: account.primaryKeychainAccount)
        if let secondary = account.secondaryKeychainAccount {
            try secrets.deleteSecret(account: secondary)
        }
    }

    // MARK: - Launch at Login

    var launchAtLoginEnabled: Bool {
        guard isBundledApp else { return false }
        return SMAppService.mainApp.status == .enabled
    }

    func setLaunchAtLogin(_ enabled: Bool) throws {
        guard isBundledApp else { return }
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    // MARK: - Billing Totals

    func monthlyTotals() -> (usd: Double, vnd: Double) {
        var usd: Double = 0
        var vnd: Double = 0
        for account in enabledAccounts {
            switch account.currency {
            case .usd: usd += account.monthlyCost
            case .vnd: vnd += account.monthlyCost
            }
        }
        return (usd, vnd)
    }

    private func formatHours(_ hours: Double) -> String {
        if hours.truncatingRemainder(dividingBy: 1) == 0 {
            return "\(Int(hours))h"
        }
        return String(format: "%.1fh", hours)
    }
}
