import Foundation

public enum MenuBarDisplayMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case rotate
    case autoUrgent
    case bestAvailable
    case pinned
    case iconOnly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .rotate: return "Rotate Accounts"
        case .autoUrgent: return "Most Critical"
        case .bestAvailable: return "Best Available"
        case .pinned: return "Pinned Account"
        case .iconOnly: return "Icon Only"
        }
    }
}

public enum PercentageStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case remaining
    case used

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .remaining: return "% Remaining"
        case .used: return "% Used"
        }
    }
}

public enum AppTheme: String, Codable, CaseIterable, Identifiable, Sendable {
    case dark
    case light
    case system

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .dark: return "Dark (Obsidian)"
        case .light: return "Light"
        case .system: return "System"
        }
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var theme: AppTheme
    public var refreshIntervalSeconds: Int
    public var menuBarDisplayMode: MenuBarDisplayMode
    public var menuBarRotateIntervalSeconds: Int
    public var pinnedAccountID: UUID?
    public var percentageStyle: PercentageStyle
    public var notificationsEnabled: Bool
    public var warningThresholdPercent: Double
    public var notifyOnReset: Bool
    public var accounts: [SubscriptionAccount]
    public var collapsedProviders: [ProviderID]

    public init(
        schemaVersion: Int = 2,
        theme: AppTheme = .dark,
        refreshIntervalSeconds: Int = 300,
        menuBarDisplayMode: MenuBarDisplayMode = .rotate,
        menuBarRotateIntervalSeconds: Int = 5,
        pinnedAccountID: UUID? = nil,
        percentageStyle: PercentageStyle = .remaining,
        notificationsEnabled: Bool = true,
        warningThresholdPercent: Double = 85,
        notifyOnReset: Bool = true,
        accounts: [SubscriptionAccount] = AppSettings.defaultAccounts(),
        collapsedProviders: [ProviderID] = []
    ) {
        self.schemaVersion = schemaVersion
        self.theme = theme
        self.refreshIntervalSeconds = refreshIntervalSeconds
        self.menuBarDisplayMode = menuBarDisplayMode
        self.menuBarRotateIntervalSeconds = menuBarRotateIntervalSeconds
        self.pinnedAccountID = pinnedAccountID
        self.percentageStyle = percentageStyle
        self.notificationsEnabled = notificationsEnabled
        self.warningThresholdPercent = warningThresholdPercent
        self.notifyOnReset = notifyOnReset
        self.accounts = accounts
        self.collapsedProviders = collapsedProviders
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, theme, refreshIntervalSeconds, menuBarDisplayMode
        case menuBarRotateIntervalSeconds
        case pinnedAccountID, percentageStyle, notificationsEnabled
        case warningThresholdPercent, notifyOnReset, accounts, collapsedProviders
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 2
        self.theme = try c.decodeIfPresent(AppTheme.self, forKey: .theme) ?? .dark
        self.refreshIntervalSeconds = try c.decodeIfPresent(Int.self, forKey: .refreshIntervalSeconds) ?? 300
        self.menuBarDisplayMode = try c.decodeIfPresent(MenuBarDisplayMode.self, forKey: .menuBarDisplayMode) ?? .rotate
        self.menuBarRotateIntervalSeconds = try c.decodeIfPresent(Int.self, forKey: .menuBarRotateIntervalSeconds) ?? 5
        self.pinnedAccountID = try c.decodeIfPresent(UUID.self, forKey: .pinnedAccountID)
        self.percentageStyle = try c.decodeIfPresent(PercentageStyle.self, forKey: .percentageStyle) ?? .remaining
        self.notificationsEnabled = try c.decodeIfPresent(Bool.self, forKey: .notificationsEnabled) ?? true
        self.warningThresholdPercent = try c.decodeIfPresent(Double.self, forKey: .warningThresholdPercent) ?? 85
        self.notifyOnReset = try c.decodeIfPresent(Bool.self, forKey: .notifyOnReset) ?? true
        self.accounts = try c.decodeIfPresent([SubscriptionAccount].self, forKey: .accounts) ?? AppSettings.defaultAccounts()
        self.collapsedProviders = try c.decodeIfPresent([ProviderID].self, forKey: .collapsedProviders) ?? []
    }

    public static func defaultAccounts() -> [SubscriptionAccount] {
        ProviderID.allCases.map { SubscriptionAccount.defaultAccount(for: $0, index: 1) }
    }

    public func account(id: UUID) -> SubscriptionAccount? {
        accounts.first { $0.id == id }
    }

    public func accounts(for provider: ProviderID) -> [SubscriptionAccount] {
        accounts.filter { $0.provider == provider }
    }

    public func nextAccountIndex(for provider: ProviderID) -> Int {
        accounts(for: provider).count + 1
    }

    public mutating func updateAccount(_ updated: SubscriptionAccount) {
        if let idx = accounts.firstIndex(where: { $0.id == updated.id }) {
            accounts[idx] = updated
        }
    }

    public static var `default`: AppSettings { AppSettings() }
}
