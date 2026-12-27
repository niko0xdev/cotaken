import Foundation

public final class ClaudeProvider: ProviderFetcher, @unchecked Sendable {
    public let providerID: ProviderID = .claude

    private let httpClient: any HTTPClient
    private let homeDirectory: URL
    private let lock = NSLock()
    private var cachedKeychainToken: String?
    private var didLookupKeychain = false

    public init(
        httpClient: any HTTPClient = URLSessionHTTPClient(),
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        self.httpClient = httpClient
        self.homeDirectory = homeDirectory
    }

    public func invalidateKeychainCache() {
        lock.withLock {
            cachedKeychainToken = nil
            didLookupKeychain = false
        }
    }

    public func fetch(
        account: SubscriptionAccount,
        secrets: any SecretStore,
        now: Date
    ) async -> ProviderSnapshot {
        if account.authMode == .manualTimerOnly {
            return ProviderHelpers.manualSnapshot(for: account, now: now)
        }

        guard let (token, source, fromExternalKeychain) = resolveToken(account: account, secrets: secrets) else {
            return ProviderHelpers.needsSetupOrManualFallback(for: account, now: now)
        }

        let endpointURL = account.customEndpoint.flatMap { URL(string: $0) }
            ?? URL(string: "https://api.anthropic.com/api/oauth/usage")!

        var request = URLRequest(url: endpointURL)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("claude-code/2.1.358", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let response = try await httpClient.send(request)
            switch response.statusCode {
            case 200...299:
                let windows = try Self.parseUsageWindows(from: response.data)
                return ProviderSnapshot(
                    accountID: account.id,
                    provider: .claude,
                    status: .live,
                    source: source,
                    planName: account.planName,
                    windows: windows,
                    fetchedAt: now
                )
            case 401, 403:
                if fromExternalKeychain {
                    invalidateKeychainCache()
                }
                return ProviderSnapshot(
                    accountID: account.id,
                    provider: .claude,
                    status: .authExpired,
                    source: source,
                    planName: account.planName,
                    windows: [],
                    fetchedAt: now,
                    statusMessage: "Claude token expired or invalid — run 'claude' to sign in again."
                )
            case 429:
                let retryAfter = ProviderHelpers.parseRetryAfter(headers: response.headers, now: now)
                    ?? now.addingTimeInterval(300)
                return ProviderSnapshot(
                    accountID: account.id,
                    provider: .claude,
                    status: .rateLimited,
                    source: source,
                    planName: account.planName,
                    windows: [],
                    fetchedAt: now,
                    statusMessage: "Claude temporarily rate limited quota checks (429).",
                    retryAfter: retryAfter
                )
            default:
                return ProviderSnapshot(
                    accountID: account.id,
                    provider: .claude,
                    status: .error,
                    source: source,
                    planName: account.planName,
                    windows: [],
                    fetchedAt: now,
                    statusMessage: "HTTP \(response.statusCode): \(ProviderHelpers.truncatedBody(response.data))"
                )
            }
        } catch let err as ProviderFetchError {
            return ProviderSnapshot(
                accountID: account.id,
                provider: .claude,
                status: .error,
                source: source,
                planName: account.planName,
                windows: [],
                fetchedAt: now,
                statusMessage: err.localizedDescription
            )
        } catch {
            return ProviderSnapshot(
                accountID: account.id,
                provider: .claude,
                status: .error,
                source: source,
                planName: account.planName,
                windows: [],
                fetchedAt: now,
                statusMessage: error.localizedDescription
            )
        }
    }

    private func resolveToken(
        account: SubscriptionAccount,
        secrets: any SecretStore
    ) -> (String, DataSourceKind, Bool)? {
        if let stored = secrets.loadSecret(account: account.primaryKeychainAccount) {
            return (stored, .apiKey, false)
        }
        if !account.hasCustomCredentialPath,
           let legacy = secrets.loadSecret(account: ProviderID.claude.legacyKeychainAccount) {
            return (legacy, .apiKey, false)
        }

        if account.authMode == .manualKey {
            return nil
        }

        // Custom per-account credentials file
        if let customPath = account.credentialFilePath, account.hasCustomCredentialPath {
            let credURL = ProviderHelpers.expandPath(customPath, homeDirectory: homeDirectory)
            if let token = Self.readAccessToken(at: credURL) {
                return (token, .localCLI, false)
            }
            return nil
        }

        // Default ~/.claude/.credentials.json
        let credURL = homeDirectory.appendingPathComponent(".claude/.credentials.json")
        if let token = Self.readAccessToken(at: credURL) {
            return (token, .localCLI, false)
        }

        // macOS Keychain "Claude Code-credentials" (cached to prevent repeated prompts)
        let cached: (Bool, String?) = lock.withLock { (didLookupKeychain, cachedKeychainToken) }
        if cached.0 {
            if let token = cached.1 {
                return (token, .localCLI, true)
            }
            return nil
        }

        let raw = secrets.readExternalGenericPassword(service: "Claude Code-credentials")
        let parsed = Self.extractAccessToken(fromKeychainPayload: raw)
        lock.withLock {
            didLookupKeychain = true
            cachedKeychainToken = parsed
        }
        if let parsed {
            return (parsed, .localCLI, true)
        }
        return nil
    }

    static func readAccessToken(at url: URL) -> String? {
        guard let json = ProviderHelpers.readJSONObject(at: url) else { return nil }
        if let oauth = json["claudeAiOauth"] as? [String: Any],
           let accessToken = oauth["accessToken"] as? String {
            let trimmed = accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        if let accessToken = json["accessToken"] as? String {
            let trimmed = accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return nil
    }

    static func extractAccessToken(fromKeychainPayload raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("{"),
           let data = trimmed.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let oauth = json["claudeAiOauth"] as? [String: Any],
               let accessToken = oauth["accessToken"] as? String,
               !accessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let accessToken = json["accessToken"] as? String,
               !accessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return nil
        }
        return trimmed
    }

    public static func parseUsageWindows(from data: Data) throws -> [QuotaWindow] {
        struct WindowPayload: Decodable {
            let utilization: Double?
            let resets_at: String?
        }
        struct ExtraUsagePayload: Decodable {
            let is_enabled: Bool?
            let utilization: Double?
            let monthly_limit: Double?
            let used_credits: Double?
        }
        struct UsageResponse: Decodable {
            let five_hour: WindowPayload?
            let seven_day: WindowPayload?
            let seven_day_opus: WindowPayload?
            let seven_day_sonnet: WindowPayload?
            let extra_usage: ExtraUsagePayload?
        }

        let decoded: UsageResponse
        do {
            decoded = try JSONDecoder().decode(UsageResponse.self, from: data)
        } catch {
            throw ProviderFetchError.decodingError(error.localizedDescription)
        }

        var windows: [QuotaWindow] = []

        if let fiveHour = decoded.five_hour, let util = fiveHour.utilization {
            windows.append(QuotaWindow(
                id: "five_hour",
                label: "5h Session",
                usedPercent: util,
                resetsAt: fiveHour.resets_at.flatMap { TimeFormatting.parseISO8601($0) },
                windowDurationSeconds: 5 * 3600
            ))
        }

        if let sevenDay = decoded.seven_day, let util = sevenDay.utilization {
            windows.append(QuotaWindow(
                id: "seven_day",
                label: "7d Weekly",
                usedPercent: util,
                resetsAt: sevenDay.resets_at.flatMap { TimeFormatting.parseISO8601($0) },
                windowDurationSeconds: 7 * 24 * 3600
            ))
        }

        if let sonnet = decoded.seven_day_sonnet, let util = sonnet.utilization {
            windows.append(QuotaWindow(
                id: "seven_day_sonnet",
                label: "7d Sonnet",
                usedPercent: util,
                resetsAt: sonnet.resets_at.flatMap { TimeFormatting.parseISO8601($0) },
                windowDurationSeconds: 7 * 24 * 3600
            ))
        }

        if let opus = decoded.seven_day_opus, let util = opus.utilization {
            windows.append(QuotaWindow(
                id: "seven_day_opus",
                label: "7d Opus",
                usedPercent: util,
                resetsAt: opus.resets_at.flatMap { TimeFormatting.parseISO8601($0) },
                windowDurationSeconds: 7 * 24 * 3600
            ))
        }

        if let extra = decoded.extra_usage, extra.is_enabled == true, let util = extra.utilization {
            var detail: String?
            if let used = extra.used_credits, let limit = extra.monthly_limit {
                detail = String(format: "$%.2f / $%.2f", used / 100.0, limit / 100.0)
            }
            windows.append(QuotaWindow(
                id: "extra_usage",
                label: "Extra Usage",
                usedPercent: util,
                resetsAt: nil,
                windowDurationSeconds: nil,
                detail: detail
            ))
        }

        guard !windows.isEmpty else {
            throw ProviderFetchError.decodingError("No valid quota fields in Claude response")
        }
        return windows
    }
}
