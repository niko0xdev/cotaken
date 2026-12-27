import Foundation

public protocol ProviderFetcher: Sendable {
    var providerID: ProviderID { get }
    func fetch(account: SubscriptionAccount, secrets: any SecretStore, now: Date) async -> ProviderSnapshot
}

public extension ProviderFetcher {
    func fetch(account: SubscriptionAccount, secrets: any SecretStore) async -> ProviderSnapshot {
        await fetch(account: account, secrets: secrets, now: Date())
    }
}

public enum ProviderHelpers {
    public static func expandPath(_ rawPath: String, homeDirectory: URL) -> URL {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "~" {
            return homeDirectory
        }
        if trimmed.hasPrefix("~/") {
            let relative = String(trimmed.dropFirst(2))
            return homeDirectory.appendingPathComponent(relative)
        }
        return URL(fileURLWithPath: trimmed)
    }

    public static func manualSnapshot(
        for account: SubscriptionAccount,
        now: Date
    ) -> ProviderSnapshot {
        let durationSeconds = max(60, account.manualWindowHours * 3600)
        var windows: [QuotaWindow] = []
        var statusNote: String?

        if account.manualResetAt != nil || account.manualUsedPercent != nil {
            let label = TimeFormatting.formatDurationLabel(seconds: durationSeconds)
            let usedPercent: Double
            if let explicit = account.manualUsedPercent {
                if let resetAt = account.manualResetAt, resetAt <= now {
                    usedPercent = 0
                    statusNote = "Reset complete"
                } else {
                    usedPercent = min(100, max(0, explicit))
                }
            } else if let resetAt = account.manualResetAt {
                let remaining = resetAt.timeIntervalSince(now)
                if remaining <= 0 {
                    usedPercent = 0
                    statusNote = "Reset complete"
                } else {
                    let elapsedFraction = 1.0 - min(1.0, max(0.0, remaining / durationSeconds))
                    usedPercent = elapsedFraction * 100.0
                }
            } else {
                usedPercent = 0
            }

            windows.append(QuotaWindow(
                id: "manual_session",
                label: label,
                usedPercent: usedPercent,
                resetsAt: account.manualResetAt,
                windowDurationSeconds: durationSeconds,
                detail: account.manualUsedPercent != nil ? "Quick sync" : "Manual timer"
            ))
        }

        if account.manualWeeklyResetAt != nil || account.manualWeeklyUsedPercent != nil {
            let weeklyDuration: TimeInterval = 7 * 24 * 3600
            let usedPercent: Double
            if let explicit = account.manualWeeklyUsedPercent {
                if let resetAt = account.manualWeeklyResetAt, resetAt <= now {
                    usedPercent = 0
                } else {
                    usedPercent = min(100, max(0, explicit))
                }
            } else if let resetAt = account.manualWeeklyResetAt {
                let remaining = resetAt.timeIntervalSince(now)
                if remaining <= 0 {
                    usedPercent = 0
                } else {
                    let elapsedFraction = 1.0 - min(1.0, max(0.0, remaining / weeklyDuration))
                    usedPercent = elapsedFraction * 100.0
                }
            } else {
                usedPercent = 0
            }

            windows.append(QuotaWindow(
                id: "manual_weekly",
                label: "7d Weekly",
                usedPercent: usedPercent,
                resetsAt: account.manualWeeklyResetAt,
                windowDurationSeconds: weeklyDuration,
                detail: account.manualWeeklyUsedPercent != nil ? "Quick sync" : "Weekly timer"
            ))
        }

        guard !windows.isEmpty else {
            return ProviderSnapshot(
                accountID: account.id,
                provider: account.provider,
                status: .needsSetup,
                source: .manualTimer,
                planName: account.planName,
                windows: [],
                fetchedAt: now,
                statusMessage: "Timer mode — click '5h' / '7d' or pick % used to start."
            )
        }

        return ProviderSnapshot(
            accountID: account.id,
            provider: account.provider,
            status: .manual,
            source: .manualTimer,
            planName: account.planName,
            windows: windows,
            fetchedAt: now,
            statusMessage: statusNote
        )
    }

    public static func needsSetupOrManualFallback(
        for account: SubscriptionAccount,
        now: Date,
        message: String? = nil
    ) -> ProviderSnapshot {
        if account.hasManualData {
            return manualSnapshot(for: account, now: now)
        }
        return ProviderSnapshot(
            accountID: account.id,
            provider: account.provider,
            status: .needsSetup,
            source: .none,
            planName: account.planName,
            windows: [],
            fetchedAt: now,
            statusMessage: message ?? account.provider.setupHint
        )
    }

    public static func parseRetryAfter(headers: [String: String], now: Date) -> Date? {
        guard let raw = headers["retry-after"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        if let seconds = Double(raw), seconds >= 0 {
            return now.addingTimeInterval(seconds)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: raw)
    }

    public static func readJSONObject(at url: URL) -> [String: Any]? {
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return obj
    }

    public static func readOpenCodeAuthKey(
        providerKeys: [String],
        customFileURL: URL? = nil,
        homeDirectory: URL
    ) -> String? {
        let authURL = customFileURL ?? homeDirectory.appendingPathComponent(".local/share/opencode/auth.json")
        guard let json = readJSONObject(at: authURL) else { return nil }
        for key in providerKeys {
            let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedKey.isEmpty else { continue }
            if let entry = json[trimmedKey] as? [String: Any],
               let apiKey = entry["key"] as? String {
                let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
            if let raw = json[trimmedKey] as? String {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }
        return nil
    }

    public static func truncatedBody(_ data: Data, maxLength: Int = 180) -> String {
        let text = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if text.isEmpty { return "Empty response" }
        if text.count <= maxLength { return text }
        return String(text.prefix(maxLength)) + "…"
    }

    public static func readGoogleOAuthToken(
        at url: URL,
        now: Date
    ) -> GoogleOAuthLookup {
        guard let json = readJSONObject(at: url),
              let accessToken = json["access_token"] as? String else {
            return .missing
        }
        let trimmed = accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .missing }

        if let expiry = json["expiry_date"] as? Double {
            if TimeFormatting.normalizeEpoch(expiry) <= now {
                return .expired
            }
        } else if let expiryStr = json["expiry_date"] as? String,
                  let expiryVal = Double(expiryStr),
                  TimeFormatting.normalizeEpoch(expiryVal) <= now {
            return .expired
        }
        return .valid(trimmed)
    }

    public enum GoogleOAuthLookup: Sendable {
        case missing
        case expired
        case valid(String)
    }
}
