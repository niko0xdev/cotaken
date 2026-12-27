import Foundation

public struct OpenCodeGoProvider: ProviderFetcher {
    public let providerID: ProviderID = .opencodeGo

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

        let endpointURL = account.customEndpoint.flatMap { URL(string: $0) }
            ?? URL(string: "https://opencode.ai/zen/go/v1/usage")!

        var request = URLRequest(url: endpointURL)
        request.httpMethod = "GET"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let response = try await httpClient.send(request)
            switch response.statusCode {
            case 200...299:
                let windows = try Self.parseUsageResponse(from: response.data)
                return ProviderSnapshot(
                    accountID: account.id,
                    provider: .opencodeGo,
                    status: .live,
                    source: source,
                    planName: account.planName,
                    windows: windows,
                    fetchedAt: now
                )
            case 401, 403:
                return ProviderSnapshot(
                    accountID: account.id,
                    provider: .opencodeGo,
                    status: .authExpired,
                    source: source,
                    planName: account.planName,
                    windows: [],
                    fetchedAt: now,
                    statusMessage: "OpenCode Go API key is invalid or expired."
                )
            case 429:
                let retryAfter = ProviderHelpers.parseRetryAfter(headers: response.headers, now: now)
                    ?? now.addingTimeInterval(300)
                return ProviderSnapshot(
                    accountID: account.id,
                    provider: .opencodeGo,
                    status: .rateLimited,
                    source: source,
                    planName: account.planName,
                    windows: [],
                    fetchedAt: now,
                    statusMessage: "OpenCode Go temporarily rate limited quota checks (429).",
                    retryAfter: retryAfter
                )
            default:
                return ProviderSnapshot(
                    accountID: account.id,
                    provider: .opencodeGo,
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
                provider: .opencodeGo,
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
                provider: .opencodeGo,
                status: .error,
                source: source,
                planName: account.planName,
                windows: [],
                fetchedAt: now,
                statusMessage: error.localizedDescription
            )
        }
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
           let legacy = secrets.loadSecret(account: ProviderID.opencodeGo.legacyKeychainAccount) {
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
            // Only look up the explicit profile key when user specified one, so accounts stay isolated
            keys = [profileKey]
        } else {
            keys = ["opencode", "opencode-go", "opencode-zen"]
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
           let envKey = environment["OPENCODE_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !envKey.isEmpty {
            return (envKey, .apiKey)
        }
        return nil
    }

    public static func parseUsageResponse(from data: Data) throws -> [QuotaWindow] {
        struct WindowPayload: Decodable {
            let status: String?
            let percent: Double?
            let resetsAt: String?
        }
        struct UsageContainer: Decodable {
            let rolling: WindowPayload?
            let weekly: WindowPayload?
            let monthly: WindowPayload?
        }
        struct WrappedResponse: Decodable {
            let usage: UsageContainer?
            let rolling: WindowPayload?
            let weekly: WindowPayload?
            let monthly: WindowPayload?
        }

        let decoded: WrappedResponse
        do {
            decoded = try JSONDecoder().decode(WrappedResponse.self, from: data)
        } catch {
            throw ProviderFetchError.decodingError(error.localizedDescription)
        }

        let rolling = decoded.usage?.rolling ?? decoded.rolling
        let weekly = decoded.usage?.weekly ?? decoded.weekly
        let monthly = decoded.usage?.monthly ?? decoded.monthly

        var windows: [QuotaWindow] = []
        if let rolling, let percent = rolling.percent {
            windows.append(QuotaWindow(
                id: "rolling",
                label: "5h Rolling",
                usedPercent: percent,
                resetsAt: rolling.resetsAt.flatMap { TimeFormatting.parseISO8601($0) },
                windowDurationSeconds: 5 * 3600,
                detail: rolling.status
            ))
        }
        if let weekly, let percent = weekly.percent {
            windows.append(QuotaWindow(
                id: "weekly",
                label: "Weekly",
                usedPercent: percent,
                resetsAt: weekly.resetsAt.flatMap { TimeFormatting.parseISO8601($0) },
                windowDurationSeconds: 7 * 24 * 3600,
                detail: weekly.status
            ))
        }
        if let monthly, let percent = monthly.percent {
            windows.append(QuotaWindow(
                id: "monthly",
                label: "Monthly",
                usedPercent: percent,
                resetsAt: monthly.resetsAt.flatMap { TimeFormatting.parseISO8601($0) },
                windowDurationSeconds: 30 * 24 * 3600,
                detail: monthly.status
            ))
        }

        guard !windows.isEmpty else {
            throw ProviderFetchError.decodingError("No rolling/weekly/monthly data in OpenCode Go response")
        }
        return windows
    }
}
