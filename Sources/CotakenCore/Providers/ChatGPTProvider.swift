import Foundation

public struct ChatGPTProvider: ProviderFetcher {
    public let providerID: ProviderID = .chatgpt

    private let httpClient: any HTTPClient
    private let homeDirectory: URL

    public init(
        httpClient: any HTTPClient = URLSessionHTTPClient(),
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        self.httpClient = httpClient
        self.homeDirectory = homeDirectory
    }

    public func fetch(
        account: SubscriptionAccount,
        secrets: any SecretStore,
        now: Date
    ) async -> ProviderSnapshot {
        if account.authMode == .manualTimerOnly {
            return ProviderHelpers.manualSnapshot(for: account, now: now)
        }

        guard let creds = resolveCredentials(account: account, secrets: secrets) else {
            return ProviderHelpers.needsSetupOrManualFallback(for: account, now: now)
        }

        let endpointURL = account.customEndpoint.flatMap { URL(string: $0) }
            ?? URL(string: "https://chatgpt.com/backend-api/wham/usage")!

        var request = URLRequest(url: endpointURL)
        request.httpMethod = "GET"
        request.setValue("Bearer \(creds.accessToken)", forHTTPHeaderField: "Authorization")
        if let accountID = creds.accountID, !accountID.isEmpty {
            request.setValue(accountID, forHTTPHeaderField: "ChatGPT-Account-Id")
        }
        request.setValue("codex-cli/0.169.0", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let response = try await httpClient.send(request)
            switch response.statusCode {
            case 200...299:
                let (planType, windows) = try Self.parseUsageResponse(from: response.data, now: now)
                return ProviderSnapshot(
                    accountID: account.id,
                    provider: .chatgpt,
                    status: .live,
                    source: creds.source,
                    planName: planType ?? account.planName,
                    windows: windows,
                    fetchedAt: now
                )
            case 401, 403:
                return ProviderSnapshot(
                    accountID: account.id,
                    provider: .chatgpt,
                    status: .authExpired,
                    source: creds.source,
                    planName: account.planName,
                    windows: [],
                    fetchedAt: now,
                    statusMessage: "ChatGPT/Codex token expired — run 'codex login' to sign in again."
                )
            case 429:
                let retryAfter = ProviderHelpers.parseRetryAfter(headers: response.headers, now: now)
                    ?? now.addingTimeInterval(300)
                return ProviderSnapshot(
                    accountID: account.id,
                    provider: .chatgpt,
                    status: .rateLimited,
                    source: creds.source,
                    planName: account.planName,
                    windows: [],
                    fetchedAt: now,
                    statusMessage: "ChatGPT temporarily rate limited quota checks (429).",
                    retryAfter: retryAfter
                )
            default:
                return ProviderSnapshot(
                    accountID: account.id,
                    provider: .chatgpt,
                    status: .error,
                    source: creds.source,
                    planName: account.planName,
                    windows: [],
                    fetchedAt: now,
                    statusMessage: "HTTP \(response.statusCode): \(ProviderHelpers.truncatedBody(response.data))"
                )
            }
        } catch let err as ProviderFetchError {
            return ProviderSnapshot(
                accountID: account.id,
                provider: .chatgpt,
                status: .error,
                source: creds.source,
                planName: account.planName,
                windows: [],
                fetchedAt: now,
                statusMessage: err.localizedDescription
            )
        } catch {
            return ProviderSnapshot(
                accountID: account.id,
                provider: .chatgpt,
                status: .error,
                source: creds.source,
                planName: account.planName,
                windows: [],
                fetchedAt: now,
                statusMessage: error.localizedDescription
            )
        }
    }

    private struct Credentials {
        let accessToken: String
        let accountID: String?
        let source: DataSourceKind
    }

    private func resolveCredentials(account: SubscriptionAccount, secrets: any SecretStore) -> Credentials? {
        if let stored = secrets.loadSecret(account: account.primaryKeychainAccount) {
            let accountID = account.secondaryKeychainAccount.flatMap { secrets.loadSecret(account: $0) }
            return Credentials(accessToken: stored, accountID: accountID, source: .apiKey)
        }
        if !account.hasCustomCredentialPath,
           let legacy = secrets.loadSecret(account: ProviderID.chatgpt.legacyKeychainAccount) {
            let accountID = ProviderID.chatgpt.legacySecondaryKeychainAccount.flatMap { secrets.loadSecret(account: $0) }
            return Credentials(accessToken: legacy, accountID: accountID, source: .apiKey)
        }

        if account.authMode == .manualKey {
            return nil
        }

        let authURL: URL
        if let customPath = account.credentialFilePath, account.hasCustomCredentialPath {
            authURL = ProviderHelpers.expandPath(customPath, homeDirectory: homeDirectory)
        } else {
            authURL = homeDirectory.appendingPathComponent(".codex/auth.json")
        }

        guard let json = ProviderHelpers.readJSONObject(at: authURL),
              let tokens = json["tokens"] as? [String: Any],
              let accessToken = tokens["access_token"] as? String else {
            return nil
        }
        let trimmed = accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let accountID = (tokens["account_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return Credentials(accessToken: trimmed, accountID: accountID, source: .localCLI)
    }

    public static func parseUsageResponse(from data: Data, now: Date) throws -> (String?, [QuotaWindow]) {
        struct WindowPayload: Decodable {
            let used_percent: Double?
            let limit_window_seconds: Double?
            let reset_after_seconds: Double?
            let reset_at: Double?
        }
        struct RateLimitPayload: Decodable {
            let primary_window: WindowPayload?
            let secondary_window: WindowPayload?
        }
        struct WhamUsageResponse: Decodable {
            let plan_type: String?
            let rate_limit: RateLimitPayload?
        }

        let decoded: WhamUsageResponse
        do {
            decoded = try JSONDecoder().decode(WhamUsageResponse.self, from: data)
        } catch {
            throw ProviderFetchError.decodingError(error.localizedDescription)
        }

        func makeWindow(id: String, payload: WindowPayload, defaultDuration: Double) -> QuotaWindow? {
            guard let used = payload.used_percent else { return nil }
            let duration = payload.limit_window_seconds ?? defaultDuration
            let label = TimeFormatting.formatDurationLabel(seconds: duration)
            let resetAt: Date?
            if let rawReset = payload.reset_at {
                resetAt = TimeFormatting.normalizeEpoch(rawReset)
            } else if let after = payload.reset_after_seconds {
                resetAt = now.addingTimeInterval(after)
            } else {
                resetAt = nil
            }
            return QuotaWindow(
                id: id,
                label: label,
                usedPercent: used,
                resetsAt: resetAt,
                windowDurationSeconds: duration
            )
        }

        var windows: [QuotaWindow] = []
        if let primary = decoded.rate_limit?.primary_window,
           let window = makeWindow(id: "primary", payload: primary, defaultDuration: 5 * 3600) {
            windows.append(window)
        }
        if let secondary = decoded.rate_limit?.secondary_window,
           let window = makeWindow(id: "secondary", payload: secondary, defaultDuration: 7 * 24 * 3600) {
            windows.append(window)
        }

        guard !windows.isEmpty else {
            throw ProviderFetchError.decodingError("No rate_limit window in ChatGPT response")
        }

        let formattedPlan = decoded.plan_type.map { $0.capitalized }
        return (formattedPlan, windows)
    }
}
