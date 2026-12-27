import Foundation

public enum ProviderStatus: String, Codable, Sendable {
    case live
    case manual
    case needsSetup
    case authExpired
    case rateLimited
    case error

    public var label: String {
        switch self {
        case .live: return "Live"
        case .manual: return "Timer"
        case .needsSetup: return "Setup"
        case .authExpired: return "Expired"
        case .rateLimited: return "Rate Limited"
        case .error: return "Error"
        }
    }
}

public enum DataSourceKind: String, Codable, Sendable {
    case localCLI
    case apiKey
    case manualTimer
    case none
}

public struct ProviderSnapshot: Codable, Equatable, Sendable {
    public let accountID: UUID
    public let provider: ProviderID
    public let status: ProviderStatus
    public let source: DataSourceKind
    public let planName: String?
    public let windows: [QuotaWindow]
    public let fetchedAt: Date
    public let statusMessage: String?
    public let retryAfter: Date?

    public init(
        accountID: UUID = UUID(),
        provider: ProviderID,
        status: ProviderStatus,
        source: DataSourceKind,
        planName: String? = nil,
        windows: [QuotaWindow] = [],
        fetchedAt: Date = Date(),
        statusMessage: String? = nil,
        retryAfter: Date? = nil
    ) {
        self.accountID = accountID
        self.provider = provider
        self.status = status
        self.source = source
        self.planName = planName
        self.windows = windows
        self.fetchedAt = fetchedAt
        self.statusMessage = statusMessage
        self.retryAfter = retryAfter
    }

    public var primaryWindow: QuotaWindow? {
        guard !windows.isEmpty else { return nil }
        return windows.first
    }

    public var mostConstrainedWindow: QuotaWindow? {
        windows.max { lhs, rhs in
            if lhs.usedPercent != rhs.usedPercent {
                return lhs.usedPercent < rhs.usedPercent
            }
            let lReset = lhs.resetsAt ?? .distantFuture
            let rReset = rhs.resetsAt ?? .distantFuture
            return lReset > rReset
        }
    }

    public var maxUsedPercent: Double? {
        windows.map(\.usedPercent).max()
    }

    public var soonestReset: Date? {
        windows.compactMap(\.resetsAt).min()
    }

    public func preservingWindows(
        status: ProviderStatus,
        statusMessage: String?,
        retryAfter: Date? = nil,
        fetchedAt: Date = Date()
    ) -> ProviderSnapshot {
        ProviderSnapshot(
            accountID: accountID,
            provider: provider,
            status: status,
            source: source,
            planName: planName,
            windows: windows,
            fetchedAt: fetchedAt,
            statusMessage: statusMessage,
            retryAfter: retryAfter
        )
    }
}
