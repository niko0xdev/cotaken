import Foundation

public enum AuthMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto
    case manualKey
    case manualTimerOnly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: return "Auto (CLI / File)"
        case .manualKey: return "Manual Key / Token"
        case .manualTimerOnly: return "Timer Only"
        }
    }
}

public enum MiniMaxRegion: String, Codable, CaseIterable, Identifiable, Sendable {
    case international
    case china

    public var id: String { rawValue }

    public var host: String {
        switch self {
        case .international: return "api.minimax.io"
        case .china: return "api.minimaxi.com"
        }
    }

    public var displayName: String {
        switch self {
        case .international: return "International (api.minimax.io)"
        case .china: return "China (api.minimaxi.com)"
        }
    }
}

public enum CurrencyCode: String, Codable, CaseIterable, Identifiable, Sendable {
    case usd = "USD"
    case vnd = "VND"

    public var id: String { rawValue }
}

public struct SubscriptionAccount: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var provider: ProviderID
    public var label: String
    public var emailOrNote: String
    public var isEnabled: Bool
    public var isActiveForRotation: Bool
    public var authMode: AuthMode
    public var useIsolatedCLIProfile: Bool
    public var credentialFilePath: String?
    public var openCodeAuthProfileKey: String?
    public var planName: String
    public var monthlyCost: Double
    public var currency: CurrencyCode
    public var billingDay: Int?
    public var minimaxRegion: MiniMaxRegion
    public var manualWindowHours: Double
    public var manualResetAt: Date?
    public var manualUsedPercent: Double?
    public var manualWeeklyResetAt: Date?
    public var manualWeeklyUsedPercent: Double?
    public var customEndpoint: String?

    public init(
        id: UUID = UUID(),
        provider: ProviderID,
        label: String,
        emailOrNote: String = "",
        isEnabled: Bool = true,
        isActiveForRotation: Bool = false,
        authMode: AuthMode = .auto,
        useIsolatedCLIProfile: Bool = true,
        credentialFilePath: String? = nil,
        openCodeAuthProfileKey: String? = nil,
        planName: String? = nil,
        monthlyCost: Double? = nil,
        currency: CurrencyCode = .usd,
        billingDay: Int? = nil,
        minimaxRegion: MiniMaxRegion = .international,
        manualWindowHours: Double = 5.0,
        manualResetAt: Date? = nil,
        manualUsedPercent: Double? = nil,
        manualWeeklyResetAt: Date? = nil,
        manualWeeklyUsedPercent: Double? = nil,
        customEndpoint: String? = nil
    ) {
        self.id = id
        self.provider = provider
        self.label = label
        self.emailOrNote = emailOrNote
        self.isEnabled = isEnabled
        self.isActiveForRotation = isActiveForRotation
        self.authMode = authMode
        self.useIsolatedCLIProfile = useIsolatedCLIProfile
        self.credentialFilePath = credentialFilePath
        self.openCodeAuthProfileKey = openCodeAuthProfileKey
        self.planName = planName ?? provider.defaultPlanName
        self.monthlyCost = monthlyCost ?? provider.defaultMonthlyCostUSD
        self.currency = currency
        self.billingDay = billingDay
        self.minimaxRegion = minimaxRegion
        self.manualWindowHours = manualWindowHours
        self.manualResetAt = manualResetAt
        self.manualUsedPercent = manualUsedPercent
        self.manualWeeklyResetAt = manualWeeklyResetAt
        self.manualWeeklyUsedPercent = manualWeeklyUsedPercent
        self.customEndpoint = customEndpoint
    }

    private enum CodingKeys: String, CodingKey {
        case id, provider, label, emailOrNote, isEnabled, isActiveForRotation
        case authMode, useIsolatedCLIProfile, credentialFilePath, openCodeAuthProfileKey
        case planName, monthlyCost, currency, billingDay, minimaxRegion
        case manualWindowHours, manualResetAt, manualUsedPercent
        case manualWeeklyResetAt, manualWeeklyUsedPercent, customEndpoint
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.provider = try c.decode(ProviderID.self, forKey: .provider)
        self.label = try c.decode(String.self, forKey: .label)
        self.emailOrNote = try c.decodeIfPresent(String.self, forKey: .emailOrNote) ?? ""
        self.isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        self.isActiveForRotation = try c.decodeIfPresent(Bool.self, forKey: .isActiveForRotation) ?? false
        self.authMode = try c.decodeIfPresent(AuthMode.self, forKey: .authMode) ?? .auto
        self.useIsolatedCLIProfile = try c.decodeIfPresent(Bool.self, forKey: .useIsolatedCLIProfile) ?? true
        self.credentialFilePath = try c.decodeIfPresent(String.self, forKey: .credentialFilePath)
        self.openCodeAuthProfileKey = try c.decodeIfPresent(String.self, forKey: .openCodeAuthProfileKey)
        self.planName = try c.decodeIfPresent(String.self, forKey: .planName) ?? provider.defaultPlanName
        self.monthlyCost = try c.decodeIfPresent(Double.self, forKey: .monthlyCost) ?? provider.defaultMonthlyCostUSD
        self.currency = try c.decodeIfPresent(CurrencyCode.self, forKey: .currency) ?? .usd
        self.billingDay = try c.decodeIfPresent(Int.self, forKey: .billingDay)
        self.minimaxRegion = try c.decodeIfPresent(MiniMaxRegion.self, forKey: .minimaxRegion) ?? .international
        self.manualWindowHours = try c.decodeIfPresent(Double.self, forKey: .manualWindowHours) ?? 5.0
        self.manualResetAt = try c.decodeIfPresent(Date.self, forKey: .manualResetAt)
        self.manualUsedPercent = try c.decodeIfPresent(Double.self, forKey: .manualUsedPercent)
        self.manualWeeklyResetAt = try c.decodeIfPresent(Date.self, forKey: .manualWeeklyResetAt)
        self.manualWeeklyUsedPercent = try c.decodeIfPresent(Double.self, forKey: .manualWeeklyUsedPercent)
        self.customEndpoint = try c.decodeIfPresent(String.self, forKey: .customEndpoint)
    }

    public var primaryKeychainAccount: String {
        "account.\(id.uuidString).token"
    }

    public var secondaryKeychainAccount: String? {
        provider == .chatgpt ? "account.\(id.uuidString).accountId" : nil
    }

    public var displayTitle: String {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? provider.displayName : trimmed
    }

    public var hasCustomCredentialPath: Bool {
        guard let path = credentialFilePath?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return false
        }
        return !path.isEmpty
    }

    public var hasCustomProfileKey: Bool {
        guard let key = openCodeAuthProfileKey?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return false
        }
        return !key.isEmpty
    }

    public var hasManualData: Bool {
        manualResetAt != nil ||
        manualWeeklyResetAt != nil ||
        manualUsedPercent != nil ||
        manualWeeklyUsedPercent != nil
    }

    public static func defaultAccount(for provider: ProviderID, index: Int = 1) -> SubscriptionAccount {
        let label = index <= 1 ? provider.displayName : "\(provider.shortName) #\(index)"
        return SubscriptionAccount(
            id: UUID(),
            provider: provider,
            label: label,
            emailOrNote: "",
            isEnabled: true,
            isActiveForRotation: index == 1,
            authMode: .auto,
            planName: provider.defaultPlanName,
            monthlyCost: provider.defaultMonthlyCostUSD,
            currency: .usd,
            billingDay: nil,
            minimaxRegion: .international,
            manualWindowHours: 5.0
        )
    }
}
