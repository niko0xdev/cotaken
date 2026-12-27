import Foundation

public struct SettingsStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            self.fileURL = appSupport
                .appendingPathComponent("Cotaken", isDirectory: true)
                .appendingPathComponent("settings.json")
        }
    }

    public func load() -> AppSettings {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return .default
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601

            // Attempt v2 decode only when the file actually contains v2 `accounts`
            if let raw = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               raw["accounts"] != nil,
               let v2 = try? decoder.decode(AppSettings.self, from: data) {
                return v2
            }

            // Fallback: migrate v1 settings (subscriptions dict + pinnedProvider)
            if let migrated = migrateV1(data: data, decoder: decoder) {
                return migrated
            }
            return .default
        } catch {
            return .default
        }
    }

    public func save(_ settings: AppSettings) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(settings)
        try data.write(to: fileURL, options: .atomic)
    }

    private func migrateV1(data: Data, decoder: JSONDecoder) -> AppSettings? {
        struct LegacySubscriptionConfig: Decodable {
            let provider: ProviderID
            let isEnabled: Bool?
            let authMode: AuthMode?
            let planName: String?
            let monthlyCost: Double?
            let currency: CurrencyCode?
            let billingDay: Int?
            let minimaxRegion: MiniMaxRegion?
            let manualWindowHours: Double?
            let manualResetAt: Date?
            let customEndpoint: String?
        }

        struct LegacyAppSettings: Decodable {
            let refreshIntervalSeconds: Int?
            let menuBarDisplayMode: MenuBarDisplayMode?
            let pinnedProvider: ProviderID?
            let percentageStyle: PercentageStyle?
            let notificationsEnabled: Bool?
            let warningThresholdPercent: Double?
            let notifyOnReset: Bool?
            let subscriptions: [String: LegacySubscriptionConfig]?
        }

        guard let legacy = try? decoder.decode(LegacyAppSettings.self, from: data),
              let legacySubs = legacy.subscriptions else {
            return nil
        }

        var migratedAccounts: [SubscriptionAccount] = []
        var pinnedAccountID: UUID?

        for provider in ProviderID.allCases {
            if let cfg = legacySubs[provider.rawValue] {
                let account = SubscriptionAccount(
                    id: UUID(),
                    provider: provider,
                    label: provider.displayName,
                    emailOrNote: "",
                    isEnabled: cfg.isEnabled ?? true,
                    isActiveForRotation: true,
                    authMode: cfg.authMode ?? .auto,
                    planName: cfg.planName ?? provider.defaultPlanName,
                    monthlyCost: cfg.monthlyCost ?? provider.defaultMonthlyCostUSD,
                    currency: cfg.currency ?? .usd,
                    billingDay: cfg.billingDay,
                    minimaxRegion: cfg.minimaxRegion ?? .international,
                    manualWindowHours: cfg.manualWindowHours ?? 5.0,
                    manualResetAt: cfg.manualResetAt,
                    customEndpoint: cfg.customEndpoint
                )
                migratedAccounts.append(account)
                if legacy.pinnedProvider == provider {
                    pinnedAccountID = account.id
                }
            } else {
                // Add newly introduced providers such as Antigravity (AGY)
                migratedAccounts.append(SubscriptionAccount.defaultAccount(for: provider, index: 1))
            }
        }

        return AppSettings(
            schemaVersion: 2,
            refreshIntervalSeconds: legacy.refreshIntervalSeconds ?? 300,
            menuBarDisplayMode: legacy.menuBarDisplayMode ?? .autoUrgent,
            pinnedAccountID: pinnedAccountID,
            percentageStyle: legacy.percentageStyle ?? .remaining,
            notificationsEnabled: legacy.notificationsEnabled ?? true,
            warningThresholdPercent: legacy.warningThresholdPercent ?? 85,
            notifyOnReset: legacy.notifyOnReset ?? true,
            accounts: migratedAccounts,
            collapsedProviders: []
        )
    }
}
