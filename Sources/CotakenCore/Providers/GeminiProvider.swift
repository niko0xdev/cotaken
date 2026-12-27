import Foundation

public struct GeminiProvider: ProviderFetcher {
    public let providerID: ProviderID = .gemini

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

        switch resolveToken(account: account, secrets: secrets, now: now) {
        case .missing:
            return ProviderHelpers.needsSetupOrManualFallback(for: account, now: now)
        case .expired(let source):
            return ProviderSnapshot(
                accountID: account.id,
                provider: .gemini,
                status: .authExpired,
                source: source,
                planName: account.planName,
                windows: [],
                fetchedAt: now,
                statusMessage: "Gemini token expired — run 'gemini' to sign in again."
            )
        case .valid(let token, let source):
            return await requestQuota(token: token, source: source, account: account, now: now)
        }
    }

    private func requestQuota(
        token: String,
        source: DataSourceKind,
        account: SubscriptionAccount,
        now: Date
    ) async -> ProviderSnapshot {
        let endpointURL = account.customEndpoint.flatMap { URL(string: $0) }
            ?? URL(string: "https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota")!

        var request = URLRequest(url: endpointURL)
        request.httpMethod = "POST"
        request.httpBody = Data("{}".utf8)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let response = try await httpClient.send(request)
            switch response.statusCode {
            case 200...299:
                let windows = try Self.parseQuotaResponse(from: response.data)
                return ProviderSnapshot(
                    accountID: account.id,
                    provider: .gemini,
                    status: .live,
                    source: source,
                    planName: account.planName,
                    windows: windows,
                    fetchedAt: now
                )
            case 401, 403:
                return ProviderSnapshot(
                    accountID: account.id,
                    provider: .gemini,
                    status: .authExpired,
                    source: source,
                    planName: account.planName,
                    windows: [],
                    fetchedAt: now,
                    statusMessage: "Gemini token expired — run 'gemini' to sign in again."
                )
            case 429:
                let retryAfter = ProviderHelpers.parseRetryAfter(headers: response.headers, now: now)
                    ?? now.addingTimeInterval(300)
                return ProviderSnapshot(
                    accountID: account.id,
                    provider: .gemini,
                    status: .rateLimited,
                    source: source,
                    planName: account.planName,
                    windows: [],
                    fetchedAt: now,
                    statusMessage: "Gemini temporarily rate limited quota checks (429).",
                    retryAfter: retryAfter
                )
            default:
                return ProviderSnapshot(
                    accountID: account.id,
                    provider: .gemini,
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
                provider: .gemini,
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
                provider: .gemini,
                status: .error,
                source: source,
                planName: account.planName,
                windows: [],
                fetchedAt: now,
                statusMessage: error.localizedDescription
            )
        }
    }

    private enum TokenLookup {
        case missing
        case expired(DataSourceKind)
        case valid(String, DataSourceKind)
    }

    private func resolveToken(
        account: SubscriptionAccount,
        secrets: any SecretStore,
        now: Date
    ) -> TokenLookup {
        if let stored = secrets.loadSecret(account: account.primaryKeychainAccount) {
            return .valid(stored, .apiKey)
        }
        if !account.hasCustomCredentialPath,
           let legacy = secrets.loadSecret(account: ProviderID.gemini.legacyKeychainAccount) {
            return .valid(legacy, .apiKey)
        }

        if account.authMode == .manualKey {
            return .missing
        }

        let credsURL: URL
        if let customPath = account.credentialFilePath, account.hasCustomCredentialPath {
            credsURL = ProviderHelpers.expandPath(customPath, homeDirectory: homeDirectory)
        } else {
            credsURL = homeDirectory.appendingPathComponent(".gemini/oauth_creds.json")
        }

        switch ProviderHelpers.readGoogleOAuthToken(at: credsURL, now: now) {
        case .missing: return .missing
        case .expired: return .expired(.localCLI)
        case .valid(let token): return .valid(token, .localCLI)
        }
    }

    public static func parseQuotaResponse(from data: Data) throws -> [QuotaWindow] {
        struct Bucket: Decodable {
            let modelId: String?
            let tokenType: String?
            let remainingFraction: Double?
            let resetTime: String?
        }
        struct QuotaResponse: Decodable {
            let buckets: [Bucket]?
        }

        let decoded: QuotaResponse
        do {
            decoded = try JSONDecoder().decode(QuotaResponse.self, from: data)
        } catch {
            throw ProviderFetchError.decodingError(error.localizedDescription)
        }

        guard let buckets = decoded.buckets, !buckets.isEmpty else {
            throw ProviderFetchError.decodingError("No quota buckets found in Gemini response")
        }

        var bestByModel: [String: (used: Double, reset: Date?, tokenType: String?)] = [:]
        for bucket in buckets {
            guard let remaining = bucket.remainingFraction else { continue }
            let modelID = bucket.modelId ?? "default"
            let used = max(0, min(100, (1.0 - remaining) * 100.0))
            let resetDate = bucket.resetTime.flatMap { TimeFormatting.parseISO8601($0) }

            if let existing = bestByModel[modelID] {
                if used > existing.used {
                    bestByModel[modelID] = (used, resetDate ?? existing.reset, bucket.tokenType)
                }
            } else {
                bestByModel[modelID] = (used, resetDate, bucket.tokenType)
            }
        }

        let sorted = bestByModel.sorted { lhs, rhs in
            let lIsPro = lhs.key.lowercased().contains("pro")
            let rIsPro = rhs.key.lowercased().contains("pro")
            if lIsPro != rIsPro { return lIsPro }
            if lhs.value.used != rhs.value.used { return lhs.value.used > rhs.value.used }
            return lhs.key < rhs.key
        }

        let windows = sorted.prefix(3).map { modelID, info in
            QuotaWindow(
                id: modelID,
                label: Self.friendlyModelName(modelID),
                usedPercent: info.used,
                resetsAt: info.reset,
                windowDurationSeconds: nil,
                detail: info.tokenType
            )
        }

        guard !windows.isEmpty else {
            throw ProviderFetchError.decodingError("No valid remainingFraction in Gemini response")
        }
        return windows
    }

    private static func friendlyModelName(_ modelID: String) -> String {
        let lower = modelID.lowercased()
        if lower.contains("pro") {
            return "Gemini Pro"
        } else if lower.contains("flash") {
            return "Gemini Flash"
        }
        return modelID
    }
}
