import Foundation

public enum QuotaSeverity: String, Codable, Sendable {
    case normal
    case warning
    case critical
}

public struct QuotaWindow: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let label: String
    public let usedPercent: Double
    public let resetsAt: Date?
    public let windowDurationSeconds: TimeInterval?
    public let detail: String?

    public init(
        id: String,
        label: String,
        usedPercent: Double,
        resetsAt: Date? = nil,
        windowDurationSeconds: TimeInterval? = nil,
        detail: String? = nil
    ) {
        self.id = id
        self.label = label
        self.usedPercent = min(100, max(0, usedPercent))
        self.resetsAt = resetsAt
        self.windowDurationSeconds = windowDurationSeconds
        self.detail = detail
    }

    public var remainingPercent: Double {
        max(0, min(100, 100 - usedPercent))
    }

    public var severity: QuotaSeverity {
        if usedPercent >= 90 {
            return .critical
        } else if usedPercent >= 75 {
            return .warning
        } else {
            return .normal
        }
    }

    public func displayedPercent(style: PercentageStyle) -> Double {
        switch style {
        case .remaining: return remainingPercent
        case .used: return usedPercent
        }
    }
}
