import Foundation

public struct AntigravityProvider: ProviderFetcher {
    public let providerID: ProviderID = .antigravity

    private let httpClient: any HTTPClient
    private let cliRunner: any CLIRunner
    private let cliBinaryURL: URL?
    private let homeDirectory: URL
    private let appSupportDirectory: URL?
    private let environment: [String: String]

    public init(
        httpClient: any HTTPClient = URLSessionHTTPClient(),
        cliRunner: any CLIRunner = ProcessCLIRunner(),
        cliBinaryURL: URL? = nil,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        appSupportDirectory: URL? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.httpClient = httpClient
        self.cliRunner = cliRunner
        self.cliBinaryURL = cliBinaryURL
        self.homeDirectory = homeDirectory
        self.appSupportDirectory = appSupportDirectory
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

        // 1. Explicit Keychain OAuth token -> direct HTTP retrieveUserQuota
        if let stored = secrets.loadSecret(account: account.primaryKeychainAccount) {
            return await requestQuotaHTTP(token: stored, source: .apiKey, account: account, now: now)
        }
        if account.authMode == .manualKey {
            return ProviderHelpers.needsSetupOrManualFallback(for: account, now: now)
        }

        // 2. Explicit oauth_creds.json file path -> direct HTTP retrieveUserQuota
        if let customPath = account.credentialFilePath,
           account.hasCustomCredentialPath,
           customPath.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasSuffix(".json") {
            let credsURL = ProviderHelpers.expandPath(customPath, homeDirectory: homeDirectory)
            switch ProviderHelpers.readGoogleOAuthToken(at: credsURL, now: now) {
            case .missing:
                return ProviderHelpers.needsSetupOrManualFallback(
                    for: account,
                    now: now,
                    message: "No access_token found in \(customPath)."
                )
            case .expired:
                if account.hasManualData {
                    return ProviderHelpers.manualSnapshot(for: account, now: now)
                }
                return ProviderSnapshot(
                    accountID: account.id,
                    provider: .antigravity,
                    status: .authExpired,
                    source: .localCLI,
                    planName: account.planName,
                    windows: [],
                    fetchedAt: now,
                    statusMessage: "AGY token expired — sign in again or update oauth_creds.json."
                )
            case .valid(let token):
                return await requestQuotaHTTP(token: token, source: .localCLI, account: account, now: now)
            }
        }

        // 3. Primary path: official `agy usage --json` CLI (isolated HOME per account when enabled)
        return await fetchViaAgyCLI(account: account, now: now)
    }

    private func fetchViaAgyCLI(account: SubscriptionAccount, now: Date) async -> ProviderSnapshot {
        guard let agyURL = cliBinaryURL ?? AgyCLIResolver.findBinary(homeDirectory: homeDirectory, environment: environment) else {
            return ProviderHelpers.needsSetupOrManualFallback(
                for: account,
                now: now,
                message: "'agy' CLI not found (~/.local/bin/agy). Install Antigravity CLI or use a manual timer."
            )
        }

        var env: [String: String] = [:]
        for key in ["PATH", "LANG", "LC_ALL", "USER", "LOGNAME", "TMPDIR", "XDG_CONFIG_HOME"] {
            if let value = environment[key] {
                env[key] = value
            }
        }
        if env["PATH"] == nil {
            env["PATH"] = "/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:\(homeDirectory.path)/.local/bin"
        }
        env["TERM"] = "dumb"

        if let customPath = account.credentialFilePath, account.hasCustomCredentialPath {
            let profileDir = ProviderHelpers.expandPath(customPath, homeDirectory: homeDirectory)
            try? FileManager.default.createDirectory(at: profileDir, withIntermediateDirectories: true)
            env["HOME"] = profileDir.path
            env["AGY_CLI_FORCE_FILE_TOKEN_STORAGE"] = "1"
        } else if account.useIsolatedCLIProfile {
            let profileDir = AgyCLIResolver.defaultProfileDirectory(
                for: account.id,
                appSupportBase: appSupportDirectory
            )
            try? FileManager.default.createDirectory(at: profileDir, withIntermediateDirectories: true)
            env["HOME"] = profileDir.path
            env["AGY_CLI_FORCE_FILE_TOKEN_STORAGE"] = "1"
        } else {
            env["HOME"] = homeDirectory.path
        }

        do {
            let result = try await cliRunner.run(
                executableURL: agyURL,
                arguments: ["usage", "--json"],
                environment: env,
                timeout: 20
            )

            let stdoutText = String(data: result.stdout, encoding: .utf8) ?? ""
            let stderrText = String(data: result.stderr, encoding: .utf8) ?? ""
            let combined = (stderrText.isEmpty ? stdoutText : stderrText + "\n" + stdoutText)
                .trimmingCharacters(in: .whitespacesAndNewlines)

            guard result.exitCode == 0 else {
                let lower = combined.lowercased()
                if lower.contains("sign in") || lower.contains("not authenticated") || lower.contains("please login") {
                    return ProviderHelpers.needsSetupOrManualFallback(
                        for: account,
                        now: now,
                        message: "Not signed in to this AGY profile — click 'Sign in AGY' to sign in via Terminal."
                    )
                }
                return ProviderSnapshot(
                    accountID: account.id,
                    provider: .antigravity,
                    status: .error,
                    source: .localCLI,
                    planName: account.planName,
                    windows: [],
                    fetchedAt: now,
                    statusMessage: combined.isEmpty ? "agy exited with code \(result.exitCode)" : String(combined.prefix(180))
                )
            }

            let windows = try Self.parseAgyCLIUsage(from: result.stdout, now: now)
            return ProviderSnapshot(
                accountID: account.id,
                provider: .antigravity,
                status: .live,
                source: .localCLI,
                planName: account.planName,
                windows: windows,
                fetchedAt: now
            )
        } catch let err as ProviderFetchError {
            return ProviderSnapshot(
                accountID: account.id,
                provider: .antigravity,
                status: .error,
                source: .localCLI,
                planName: account.planName,
                windows: [],
                fetchedAt: now,
                statusMessage: err.localizedDescription
            )
        } catch {
            return ProviderSnapshot(
                accountID: account.id,
                provider: .antigravity,
                status: .error,
                source: .localCLI,
                planName: account.planName,
                windows: [],
                fetchedAt: now,
                statusMessage: error.localizedDescription
            )
        }
    }

    private func requestQuotaHTTP(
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
                    provider: .antigravity,
                    status: .live,
                    source: source,
                    planName: account.planName,
                    windows: windows,
                    fetchedAt: now
                )
            case 401, 403:
                return ProviderSnapshot(
                    accountID: account.id,
                    provider: .antigravity,
                    status: .authExpired,
                    source: source,
                    planName: account.planName,
                    windows: [],
                    fetchedAt: now,
                    statusMessage: "AGY token expired or unauthorized — check your OAuth token."
                )
            case 429:
                let retryAfter = ProviderHelpers.parseRetryAfter(headers: response.headers, now: now)
                    ?? now.addingTimeInterval(300)
                return ProviderSnapshot(
                    accountID: account.id,
                    provider: .antigravity,
                    status: .rateLimited,
                    source: source,
                    planName: account.planName,
                    windows: [],
                    fetchedAt: now,
                    statusMessage: "AGY temporarily rate limited quota checks (429).",
                    retryAfter: retryAfter
                )
            default:
                return ProviderSnapshot(
                    accountID: account.id,
                    provider: .antigravity,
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
                provider: .antigravity,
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
                provider: .antigravity,
                status: .error,
                source: source,
                planName: account.planName,
                windows: [],
                fetchedAt: now,
                statusMessage: error.localizedDescription
            )
        }
    }

    public static func parseAgyCLIUsage(from data: Data, now: Date = Date()) throws -> [QuotaWindow] {
        struct CLIBucket: Decodable {
            let id: String?
            let name: String?
            let window: String?
            let remaining_fraction: Double?
            let reset_time: String?
            let remainingFraction: Double?
            let resetTime: String?
        }
        struct CLIGroup: Decodable {
            let id: String?
            let name: String?
            let description: String?
            let buckets: [CLIBucket]?
        }
        struct CLIData: Decodable {
            let groups: [CLIGroup]?
        }
        struct CLICommand: Decodable {
            let data: CLIData?
        }
        struct CLIEnvelope: Decodable {
            let command: CLICommand?
            let data: CLIData?
            let groups: [CLIGroup]?
        }

        let jsonData = extractJSONObjectData(from: data) ?? data
        let decoded: CLIEnvelope
        do {
            decoded = try JSONDecoder().decode(CLIEnvelope.self, from: jsonData)
        } catch {
            if let fallback = try? parseQuotaResponse(from: jsonData) {
                return fallback
            }
            throw ProviderFetchError.decodingError(error.localizedDescription)
        }

        guard let groups = decoded.command?.data?.groups ?? decoded.data?.groups ?? decoded.groups,
              !groups.isEmpty else {
            if let fallback = try? parseQuotaResponse(from: jsonData) {
                return fallback
            }
            throw ProviderFetchError.decodingError("No quota groups found in 'agy usage --json' output")
        }

        var windows: [QuotaWindow] = []
        for group in groups {
            let groupLabel = cleanGroupLabel(id: group.id, name: group.name, description: group.description)
            let rawBuckets = group.buckets ?? []
            let multiBucket = rawBuckets.count > 1

            // Order 5h bucket before weekly/7d bucket for crisp scanning
            let sortedBuckets = rawBuckets.enumerated().sorted { lhs, rhs in
                bucketSortOrder(lhs.element.window ?? lhs.element.id ?? lhs.element.name)
                    < bucketSortOrder(rhs.element.window ?? rhs.element.id ?? rhs.element.name)
            }

            for (idx, bucket) in sortedBuckets {
                guard let remaining = bucket.remaining_fraction ?? bucket.remainingFraction else { continue }
                let used = max(0, min(100, (1.0 - remaining) * 100.0))

                let rawReset = bucket.reset_time ?? bucket.resetTime
                let parsedReset = rawReset.flatMap { TimeFormatting.parseISO8601($0) }
                let validReset: Date? = parsedReset.flatMap { date in
                    if date.timeIntervalSince1970 <= 86_400 { return nil }
                    if remaining >= 0.999 && date <= now { return nil }
                    return date
                }

                let bucketSuffix = bucketWindowTag(bucket.window ?? bucket.id ?? bucket.name)
                let label: String
                if multiBucket, let bucketSuffix {
                    label = "\(groupLabel) · \(bucketSuffix)"
                } else if multiBucket, let bid = bucket.id, !bid.isEmpty {
                    label = "\(groupLabel) · \(bid)"
                } else {
                    label = groupLabel
                }

                let windowID = "\(group.id ?? group.name ?? groupLabel)-\(bucket.id ?? String(idx))"
                windows.append(QuotaWindow(
                    id: windowID,
                    label: label,
                    usedPercent: used,
                    resetsAt: validReset,
                    windowDurationSeconds: nil
                ))
            }
        }

        guard !windows.isEmpty else {
            throw ProviderFetchError.decodingError("No valid quota buckets in 'agy usage --json'")
        }
        return windows
    }

    private static func bucketSortOrder(_ hint: String?) -> Int {
        guard let lower = hint?.lowercased() else { return 5 }
        if lower.contains("5h") || lower.contains("five") || lower.contains("hour") || lower.contains("session") {
            return 0
        }
        if lower.contains("day") || lower.contains("24h") || lower.contains("daily") {
            return 1
        }
        if lower.contains("week") || lower.contains("7d") || lower.contains("seven") {
            return 2
        }
        return 3
    }

    private static func extractJSONObjectData(from data: Data) -> Data? {
        guard let text = String(data: data, encoding: .utf8),
              let firstBrace = text.firstIndex(of: "{"),
              let lastBrace = text.lastIndex(of: "}"),
              firstBrace <= lastBrace else {
            return nil
        }
        return String(text[firstBrace...lastBrace]).data(using: .utf8)
    }

    private static func cleanGroupLabel(id: String?, name: String?, description: String?) -> String {
        let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedName, !trimmedName.isEmpty {
            let lower = trimmedName.lowercased()
            if lower.contains("claude") && lower.contains("gpt") { return "Claude / GPT" }
            if lower.contains("gemini") { return "Gemini" }
            return trimmedName
        }

        let source = (description?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? id
            ?? "AGY"
        let lower = source.lowercased()
        if lower.contains("neon") { return "Neon" }
        if lower.contains("carbon") { return "Carbon" }
        if lower.contains("hydrogen") { return "Hydrogen" }
        if lower.contains("pro") { return "Gemini Pro" }
        if lower.contains("flash") { return "Gemini Flash" }
        if lower.contains("claude") { return "Claude" }
        if lower.contains("gpt") { return "GPT" }
        return source
    }

    private static func bucketWindowTag(_ hint: String?) -> String? {
        guard let lower = hint?.lowercased() else { return nil }
        if lower.contains("5h") || lower.contains("five") || lower.contains("hour") || lower.contains("session") {
            return "5h"
        }
        if lower.contains("week") || lower.contains("7d") || lower.contains("seven") {
            return "7d"
        }
        if lower.contains("day") || lower.contains("24h") || lower.contains("daily") {
            return "24h"
        }
        return nil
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
            throw ProviderFetchError.decodingError("No quota buckets found in AGY response")
        }

        var bestByLabel: [String: (id: String, used: Double, reset: Date?, tokenType: String?)] = [:]
        for bucket in buckets {
            guard let remaining = bucket.remainingFraction else { continue }
            let rawModel = bucket.modelId ?? "default"
            let label = Self.friendlyModelName(rawModel)
            let used = max(0, min(100, (1.0 - remaining) * 100.0))
            let resetDate = bucket.resetTime.flatMap { TimeFormatting.parseISO8601($0) }

            if let existing = bestByLabel[label] {
                if used > existing.used {
                    bestByLabel[label] = (rawModel, used, resetDate ?? existing.reset, bucket.tokenType)
                }
            } else {
                bestByLabel[label] = (rawModel, used, resetDate, bucket.tokenType)
            }
        }

        let priorityOrder = ["Neon", "Carbon", "Gemini Pro", "Hydrogen", "Gemini Flash"]
        let sorted = bestByLabel.sorted { lhs, rhs in
            let lIdx = priorityOrder.firstIndex(of: lhs.key) ?? 99
            let rIdx = priorityOrder.firstIndex(of: rhs.key) ?? 99
            if lIdx != rIdx { return lIdx < rIdx }
            return lhs.value.used > rhs.value.used
        }

        let windows = sorted.prefix(3).map { label, info in
            QuotaWindow(
                id: info.id,
                label: label,
                usedPercent: info.used,
                resetsAt: info.reset,
                windowDurationSeconds: nil,
                detail: info.tokenType
            )
        }

        guard !windows.isEmpty else {
            throw ProviderFetchError.decodingError("No valid remainingFraction in AGY response")
        }
        return windows
    }

    private static func friendlyModelName(_ modelID: String) -> String {
        let lower = modelID.lowercased()
        if lower.contains("neon") { return "Neon" }
        if lower.contains("carbon") { return "Carbon" }
        if lower.contains("hydrogen") { return "Hydrogen" }
        if lower.contains("pro") { return "Gemini Pro" }
        if lower.contains("flash") { return "Gemini Flash" }
        return modelID
    }
}
