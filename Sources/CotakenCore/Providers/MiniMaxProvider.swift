import Foundation

public struct MiniMaxProvider: ProviderFetcher {
    public let providerID: ProviderID = .minimax

    private let httpClient: any HTTPClient
    private let homeDirectory: URL
    private let environment: [String: String]

    public init(
        httpClient: any HTTPClient = URLSessionHTTPClient(),
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.httpClient = httpClient
        self.homeDirectory = homeDirectory
        self.environment = environment
    }

    public func fetch(
        account: SubscriptionAccount,
        secrets: any SecretStore,
        now: Date
    ) async -> ProviderSnapshot {
        if account.authMode == .manualTimerOnly {
            return ProviderHelpers.manualSnapshot(for: account, now: now)
        }

        guard let (apiKey, source) = resolveAPIKey(account: account, secrets: secrets) else {
            return ProviderHelpers.needsSetupOrManualFallback(for: account, now: now)
        }

        let host = account.minimaxRegion.host
        let endpoints: [URL]
        if let custom = account.customEndpoint.flatMap({ URL(string: $0) }) {
            endpoints = [custom]
        } else {
            endpoints = [
                URL(string: "https://\(host)/v1/api/openplatform/coding_plan/remains")!,
                URL(string: "https://\(host)/backend/account")!,
                URL(string: "https://\(host)/v1/token_plan/remains")!
            ]
        }

        var lastSnapshot: ProviderSnapshot?

        for (index, url) in endpoints.enumerated() {
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Accept")

            do {
                let response = try await httpClient.send(request)
                if response.statusCode == 401 || response.statusCode == 403 {
                    return ProviderSnapshot(
                        accountID: account.id,
                        provider: .minimax,
                        status: .authExpired,
                        source: source,
                        planName: account.planName,
                        windows: [],
                        fetchedAt: now,
                        statusMessage: "MiniMax API key is invalid or expired."
                    )
                }
                if response.statusCode == 429 {
                    let retryAfter = ProviderHelpers.parseRetryAfter(headers: response.headers, now: now)
                        ?? now.addingTimeInterval(300)
                    return ProviderSnapshot(
                        accountID: account.id,
                        provider: .minimax,
                        status: .rateLimited,
                        source: source,
                        planName: account.planName,
                        windows: [],
                        fetchedAt: now,
                        statusMessage: "MiniMax temporarily rate limited quota checks (429).",
                        retryAfter: retryAfter
                    )
                }

                let hasNextFallback = index < endpoints.count - 1
                if response.statusCode == 404 && hasNextFallback {
                    continue
                }

                guard (200...299).contains(response.statusCode) else {
                    lastSnapshot = ProviderSnapshot(
                        accountID: account.id,
                        provider: .minimax,
                        status: .error,
                        source: source,
                        planName: account.planName,
                        windows: [],
                        fetchedAt: now,
                        statusMessage: "HTTP \(response.statusCode): \(ProviderHelpers.truncatedBody(response.data))"
                    )
                    if hasNextFallback { continue }
                    return lastSnapshot!
                }

                if Self.isAuthCookieFallbackCode(response.data) && hasNextFallback {
                    lastSnapshot = ProviderSnapshot(
                        accountID: account.id,
                        provider: .minimax,
                        status: .error,
                        source: source,
                        planName: account.planName,
                        windows: [],
                        fetchedAt: now,
                        statusMessage: "MiniMax endpoint requires a session cookie (code 1004)."
                    )
                    continue
                }

                let windows = try Self.parseRemainsResponse(from: response.data, now: now)
                return ProviderSnapshot(
                    accountID: account.id,
                    provider: .minimax,
                    status: .live,
                    source: source,
                    planName: account.planName,
                    windows: windows,
                    fetchedAt: now
                )
            } catch let err as ProviderFetchError {
                lastSnapshot = ProviderSnapshot(
                    accountID: account.id,
                    provider: .minimax,
                    status: .error,
                    source: source,
                    planName: account.planName,
                    windows: [],
                    fetchedAt: now,
                    statusMessage: err.localizedDescription
                )
                if index < endpoints.count - 1 { continue }
            } catch {
                return ProviderSnapshot(
                    accountID: account.id,
                    provider: .minimax,
                    status: .error,
                    source: source,
                    planName: account.planName,
                    windows: [],
                    fetchedAt: now,
                    statusMessage: error.localizedDescription
                )
            }
        }

        return lastSnapshot ?? ProviderSnapshot(
            accountID: account.id,
            provider: .minimax,
            status: .error,
            source: source,
            planName: account.planName,
            windows: [],
            fetchedAt: now,
            statusMessage: "Could not fetch MiniMax quota from available endpoints."
        )
    }

    private func resolveAPIKey(
        account: SubscriptionAccount,
        secrets: any SecretStore
    ) -> (String, DataSourceKind)? {
        if let stored = secrets.loadSecret(account: account.primaryKeychainAccount) {
            return (stored, .apiKey)
        }
        if !account.hasCustomCredentialPath,
           !account.hasCustomProfileKey,
           let legacy = secrets.loadSecret(account: ProviderID.minimax.legacyKeychainAccount) {
            return (legacy, .apiKey)
        }

        if account.authMode == .manualKey {
            return nil
        }

        let customURL = account.hasCustomCredentialPath
            ? account.credentialFilePath.map { ProviderHelpers.expandPath($0, homeDirectory: homeDirectory) }
            : nil

        let keys: [String]
        if let profileKey = account.openCodeAuthProfileKey, account.hasCustomProfileKey {
            keys = [profileKey]
        } else {
            keys = ["minimax", "minimax-coding-plan", "minimax-cn"]
        }

        if let fromAuth = ProviderHelpers.readOpenCodeAuthKey(
            providerKeys: keys,
            customFileURL: customURL,
            homeDirectory: homeDirectory
        ) {
            return (fromAuth, .localCLI)
        }

        if !account.hasCustomCredentialPath,
           !account.hasCustomProfileKey,
           let envKey = environment["MINIMAX_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !envKey.isEmpty {
            return (envKey, .apiKey)
        }
        return nil
    }

    static func isAuthCookieFallbackCode(_ data: Data) -> Bool {
        struct BaseResp: Decodable {
            let status_code: Int?
        }
        struct Envelope: Decodable {
            let base_resp: BaseResp?
        }
        guard let decoded = try? JSONDecoder().decode(Envelope.self, from: data) else {
            return false
        }
        return decoded.base_resp?.status_code == 1004
    }

    public static func parseRemainsResponse(from data: Data, now: Date) throws -> [QuotaWindow] {
        struct BaseResp: Decodable {
            let status_code: Int?
            let status_msg: String?
        }
        struct ModelRemain: Decodable {
            let model_name: String?
            let start_time: Double?
            let end_time: Double?
            let remains_time: Double?
            let current_interval_usage_count: Double?
            let current_interval_total_count: Double?
            let current_interval_remaining_percent: Double?
            let current_weekly_usage_count: Double?
            let current_weekly_total_count: Double?
            let current_weekly_remaining_percent: Double?
        }
        struct RemainsResponse: Decodable {
            let model_remains: [ModelRemain]?
            let base_resp: BaseResp?
        }

        let decoded: RemainsResponse
        do {
            decoded = try JSONDecoder().decode(RemainsResponse.self, from: data)
        } catch {
            throw ProviderFetchError.decodingError(error.localizedDescription)
        }

        if let code = decoded.base_resp?.status_code, code != 0 {
            let msg = decoded.base_resp?.status_msg ?? "Unknown error"
            throw ProviderFetchError.httpError(code, msg)
        }

        guard let remains = decoded.model_remains, !remains.isEmpty else {
            throw ProviderFetchError.decodingError("No model_remains found in MiniMax response")
        }

        let target = remains.first { $0.model_name?.lowercased() == "general" } ?? remains[0]
        var windows: [QuotaWindow] = []

        let intervalReset: Date?
        if let endTime = target.end_time, endTime > 0 {
            intervalReset = TimeFormatting.normalizeEpoch(endTime)
        } else if let remainsMs = target.remains_time, remainsMs > 0 {
            intervalReset = now.addingTimeInterval(remainsMs / 1000.0)
        } else {
            intervalReset = nil
        }

        if let remainingPct = target.current_interval_remaining_percent {
            windows.append(QuotaWindow(
                id: "interval_5h",
                label: "5h Rolling",
                usedPercent: 100.0 - remainingPct,
                resetsAt: intervalReset,
                windowDurationSeconds: 5 * 3600
            ))
        } else if let total = target.current_interval_total_count, total > 0,
                  let usageCount = target.current_interval_usage_count {
            let remainingPct = max(0, min(100, (usageCount / total) * 100.0))
            windows.append(QuotaWindow(
                id: "interval_5h",
                label: "5h Rolling",
                usedPercent: 100.0 - remainingPct,
                resetsAt: intervalReset,
                windowDurationSeconds: 5 * 3600
            ))
        }

        if let weeklyRemainingPct = target.current_weekly_remaining_percent {
            windows.append(QuotaWindow(
                id: "weekly_7d",
                label: "7d Weekly",
                usedPercent: 100.0 - weeklyRemainingPct,
                resetsAt: nil,
                windowDurationSeconds: 7 * 24 * 3600
            ))
        } else if let total = target.current_weekly_total_count, total > 0,
                  let usageCount = target.current_weekly_usage_count {
            let remainingPct = max(0, min(100, (usageCount / total) * 100.0))
            windows.append(QuotaWindow(
                id: "weekly_7d",
                label: "7d Weekly",
                usedPercent: 100.0 - remainingPct,
                resetsAt: nil,
                windowDurationSeconds: 7 * 24 * 3600
            ))
        }

        guard !windows.isEmpty else {
            throw ProviderFetchError.decodingError("No quota percentage found in MiniMax model_remains")
        }
        return windows
    }
}
