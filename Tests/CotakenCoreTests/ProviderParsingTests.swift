import Foundation
import Testing
@testable import CotakenCore

final class MockHTTPClient: HTTPClient, @unchecked Sendable {
    private let lock = NSLock()
    private let handler: (URLRequest) throws -> HTTPResponse
    private(set) var recordedRequests: [URLRequest] = []

    init(handler: @escaping (URLRequest) throws -> HTTPResponse) {
        self.handler = handler
    }

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        lock.withLock {
            recordedRequests.append(request)
        }
        return try handler(request)
    }

    func requests() -> [URLRequest] {
        lock.withLock { recordedRequests }
    }
}

final class MockCLIRunner: CLIRunner, @unchecked Sendable {
    struct Call: Sendable {
        let executableURL: URL
        let arguments: [String]
        let environment: [String: String]
    }

    private let lock = NSLock()
    private let handler: (Call) throws -> CLIResult
    private var recordedCalls: [Call] = []

    init(handler: @escaping (Call) throws -> CLIResult) {
        self.handler = handler
    }

    func run(
        executableURL: URL,
        arguments: [String],
        environment: [String: String],
        timeout: TimeInterval
    ) async throws -> CLIResult {
        let call = Call(executableURL: executableURL, arguments: arguments, environment: environment)
        lock.withLock {
            recordedCalls.append(call)
        }
        return try handler(call)
    }

    func calls() -> [Call] {
        lock.withLock { recordedCalls }
    }
}

private func makeTempHome() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("cotaken-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func writeJSON(_ object: [String: Any], to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let data = try JSONSerialization.data(withJSONObject: object)
    try data.write(to: url)
}

@Suite("Provider Parsing & Multi-Account Fetching")
struct ProviderParsingTests {

    @Test("Antigravity parses real agy v1.5.25 groups with window ordering and stale 100% reset suppression")
    func antigravityRealV1525Schema() throws {
        let now = TimeFormatting.parseISO8601("2026-12-27T10:00:00Z")!
        let realJSON = """
        {
          "status": "SUCCESS",
          "command": {
            "name": "usage",
            "data": {
              "groups": [
                {
                  "name": "Gemini Models",
                  "description": "Models within this group: Gemini Neon, Gemini Carbon...",
                  "buckets": [
                    { "id": "gemini-weekly", "name": "Weekly Limit Remaining", "window": "weekly", "remaining_fraction": 0.60, "reset_time": "2026-12-27T12:35:05Z" },
                    { "id": "gemini-5h", "name": "Five Hour Limit Remaining", "window": "5h", "remaining_fraction": 1.0, "reset_time": "2026-12-27T08:54:31Z" }
                  ]
                },
                {
                  "name": "Claude and GPT models",
                  "buckets": [
                    { "id": "cp-weekly", "name": "Weekly Limit Remaining", "window": "weekly", "remaining_fraction": 1.0 },
                    { "id": "cp-5h", "name": "Five Hour Limit Remaining", "window": "5h", "remaining_fraction": 1.0 }
                  ]
                }
              ]
            }
          }
        }
        """
        let windows = try AntigravityProvider.parseAgyCLIUsage(from: Data(realJSON.utf8), now: now)
        #expect(windows.count == 4)
        #expect(windows[0].label == "Gemini · 5h")
        #expect(windows[0].resetsAt == nil) // stale past timestamp on 100% bucket suppressed
        #expect(windows[1].label == "Gemini · 7d")
        #expect(abs(windows[1].usedPercent - 40.0) < 0.01)
        #expect(windows[1].resetsAt != nil)
        #expect(windows[2].label == "Claude / GPT · 5h")
        #expect(windows[3].label == "Claude / GPT · 7d")
    }

    @Test("Antigravity runs agy usage --json with isolated HOME and parses 1970 reset times")
    func antigravityCLIIsolatedProfiles() async throws {
        let home = try makeTempHome()
        let appSupport = try makeTempHome()
        defer {
            try? FileManager.default.removeItem(at: home)
            try? FileManager.default.removeItem(at: appSupport)
        }

        let cliJSON = """
        {
          "command": {
            "data": {
              "groups": [
                {
                  "id": "gemini-4-neon",
                  "description": "Gemini 4 Neon",
                  "buckets": [
                    { "id": "five_hour", "remaining_fraction": 0.65, "reset_time": "2026-12-27T14:00:00Z" },
                    { "id": "weekly", "remaining_fraction": 1.0, "reset_time": "1970-01-01T00:00:00Z" }
                  ]
                },
                {
                  "id": "gemini-4-carbon",
                  "description": "Gemini 4 Carbon",
                  "buckets": [
                    { "id": "five_hour", "remaining_fraction": 0.80, "reset_time": "2026-12-27T15:30:00Z" }
                  ]
                }
              ]
            }
          }
        }
        """

        let cli = MockCLIRunner { _ in
            CLIResult(exitCode: 0, stdout: Data(cliJSON.utf8), stderr: Data())
        }
        let fakeAgy = URL(fileURLWithPath: "/Users/test/.local/bin/agy")

        var acc1 = SubscriptionAccount.defaultAccount(for: .antigravity, index: 1)
        acc1.useIsolatedCLIProfile = true
        var acc2 = SubscriptionAccount.defaultAccount(for: .antigravity, index: 2)
        acc2.useIsolatedCLIProfile = true

        let provider = AntigravityProvider(
            httpClient: MockHTTPClient { _ in HTTPResponse(statusCode: 500, data: Data()) },
            cliRunner: cli,
            cliBinaryURL: fakeAgy,
            homeDirectory: home,
            appSupportDirectory: appSupport,
            environment: [:]
        )

        let snap1 = await provider.fetch(account: acc1, secrets: InMemorySecretStore(), now: Date())
        let snap2 = await provider.fetch(account: acc2, secrets: InMemorySecretStore(), now: Date())

        let calls = cli.calls()
        #expect(calls.count == 2)
        #expect(calls[0].arguments == ["usage", "--json"])
        #expect(calls[0].environment["AGY_CLI_FORCE_FILE_TOKEN_STORAGE"] == "1")
        #expect(calls[1].environment["AGY_CLI_FORCE_FILE_TOKEN_STORAGE"] == "1")
        #expect(calls[0].environment["HOME"] != calls[1].environment["HOME"])

        #expect(snap1.status == .live)
        #expect(snap1.windows.count == 3)
        #expect(snap1.windows[0].label == "Neon · 5h")
        #expect(abs(snap1.windows[0].usedPercent - 35.0) < 0.01)
        #expect(snap1.windows[0].resetsAt != nil)
        #expect(snap1.windows[1].label == "Neon · 7d")
        #expect(snap1.windows[1].resetsAt == nil) // 1970-01-01 treated as unused
        #expect(snap1.windows[2].label == "Carbon")
        #expect(snap2.status == .live)
    }

    @Test("Antigravity CLI sign-in error returns needsSetup or falls back to manual timer")
    func antigravityCLINeedsSignIn() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let home = try makeTempHome()
        let appSupport = try makeTempHome()
        defer {
            try? FileManager.default.removeItem(at: home)
            try? FileManager.default.removeItem(at: appSupport)
        }

        let cli = MockCLIRunner { _ in
            CLIResult(
                exitCode: 1,
                stdout: Data(),
                stderr: Data("Error: Please sign in to view account usage. Launch the CLI without arguments to sign in.".utf8)
            )
        }
        let provider = AntigravityProvider(
            httpClient: MockHTTPClient { _ in HTTPResponse(statusCode: 500, data: Data()) },
            cliRunner: cli,
            cliBinaryURL: URL(fileURLWithPath: "/usr/local/bin/agy"),
            homeDirectory: home,
            appSupportDirectory: appSupport,
            environment: [:]
        )

        var unconfigured = SubscriptionAccount.defaultAccount(for: .antigravity, index: 1)
        unconfigured.useIsolatedCLIProfile = false
        let snap1 = await provider.fetch(account: unconfigured, secrets: InMemorySecretStore(), now: now)
        #expect(snap1.status == .needsSetup)
        #expect(cli.calls()[0].environment["HOME"] == home.path)
        #expect(cli.calls()[0].environment["AGY_CLI_FORCE_FILE_TOKEN_STORAGE"] == nil)

        var withManual = SubscriptionAccount.defaultAccount(for: .antigravity, index: 2)
        withManual.manualResetAt = now.addingTimeInterval(3 * 3600)
        withManual.manualUsedPercent = 40
        let snap2 = await provider.fetch(account: withManual, secrets: InMemorySecretStore(), now: now)
        #expect(snap2.status == .manual)
        #expect(snap2.windows[0].usedPercent == 40)
    }

    @Test("Antigravity reads custom oauth_creds.json path and prioritizes Neon/Carbon/Hydrogen")
    func antigravityCustomCredentialFile() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let customRelPath = "~/.agy-acc2/oauth_creds.json"
        try writeJSON(
            [
                "access_token": "agy-tok-2",
                "expiry_date": (now.timeIntervalSince1970 + 3600) * 1000
            ],
            to: home.appendingPathComponent(".agy-acc2/oauth_creds.json")
        )

        let payload = """
        {
          "buckets": [
            { "modelId": "gemini-4-hydrogen", "tokenType": "REQUESTS", "remainingFraction": 0.90, "resetTime": "2026-12-27T18:00:00Z" },
            { "modelId": "gemini-4-neon", "tokenType": "REQUESTS", "remainingFraction": 0.60, "resetTime": "2026-12-27T14:00:00Z" },
            { "modelId": "gemini-4-carbon", "tokenType": "REQUESTS", "remainingFraction": 0.80, "resetTime": "2026-12-27T16:00:00Z" }
          ]
        }
        """
        let client = MockHTTPClient { req in
            #expect(req.httpMethod == "POST")
            #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer agy-tok-2")
            return HTTPResponse(statusCode: 200, data: Data(payload.utf8))
        }

        var acc = SubscriptionAccount.defaultAccount(for: .antigravity, index: 2)
        acc.credentialFilePath = customRelPath

        let provider = AntigravityProvider(httpClient: client, homeDirectory: home)
        let snap = await provider.fetch(account: acc, secrets: InMemorySecretStore(), now: now)

        #expect(snap.accountID == acc.id)
        #expect(snap.status == .live)
        #expect(snap.windows.count == 3)
        #expect(snap.windows[0].label == "Neon")
        #expect(abs(snap.windows[0].usedPercent - 40.0) < 0.01)
        #expect(snap.windows[1].label == "Carbon")
        #expect(snap.windows[2].label == "Hydrogen")
    }

    @Test("Antigravity dual manual fallback tracks 5h explicit percent and 7d weekly timer")
    func antigravityManualDualWindows() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var acc = SubscriptionAccount.defaultAccount(for: .antigravity, index: 1)
        acc.authMode = .manualTimerOnly
        acc.manualWindowHours = 5.0
        acc.manualResetAt = now.addingTimeInterval(3 * 3600)
        acc.manualUsedPercent = 75
        acc.manualWeeklyResetAt = now.addingTimeInterval(3.5 * 24 * 3600)

        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let client = MockHTTPClient { _ in HTTPResponse(statusCode: 500, data: Data()) }
        let snap = await AntigravityProvider(httpClient: client, homeDirectory: home)
            .fetch(account: acc, secrets: InMemorySecretStore(), now: now)

        #expect(snap.status == .manual)
        #expect(snap.windows.count == 2)
        #expect(snap.windows[0].label == "5h Session")
        #expect(snap.windows[0].usedPercent == 75)
        #expect(snap.windows[1].label == "7d Weekly")
        #expect(abs(snap.windows[1].usedPercent - 50.0) < 0.01)
        #expect(client.requests().isEmpty)
    }

    @Test("Claude parses 5h, 7d, and sonnet windows with microsecond timestamps")
    func claudeLivePayload() async throws {
        let payload = """
        {
          "five_hour": { "utilization": 33.5, "resets_at": "2026-12-27T07:00:00.528743+00:00" },
          "seven_day": { "utilization": 13.0, "resets_at": "2027-01-02T00:59:59.951713+00:00" },
          "seven_day_sonnet": { "utilization": 1.0, "resets_at": "2027-01-01T03:00:00.951719+00:00" },
          "seven_day_opus": null
        }
        """
        let client = MockHTTPClient { req in
            #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer test-claude-token")
            #expect(req.value(forHTTPHeaderField: "anthropic-beta") == "oauth-2025-04-20")
            #expect(req.value(forHTTPHeaderField: "User-Agent")?.hasPrefix("claude-code/") == true)
            return HTTPResponse(statusCode: 200, data: Data(payload.utf8))
        }
        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let secrets = InMemorySecretStore(
            externalPasswords: ["Claude Code-credentials": #"{"claudeAiOauth":{"accessToken":"test-claude-token"}}"#]
        )
        let acc = SubscriptionAccount.defaultAccount(for: .claude)
        let snap = await ClaudeProvider(httpClient: client, homeDirectory: home)
            .fetch(account: acc, secrets: secrets, now: Date())

        #expect(snap.status == .live)
        #expect(snap.source == .localCLI)
        #expect(snap.windows.count == 3)
        #expect(snap.windows[0].id == "five_hour")
        #expect(snap.windows[0].usedPercent == 33.5)
        #expect(snap.windows[0].resetsAt != nil)
    }

    @Test("Claude returns rateLimited with Retry-After header")
    func claudeRateLimited() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let client = MockHTTPClient { _ in
            HTTPResponse(statusCode: 429, data: Data(), headers: ["Retry-After": "120"])
        }
        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let acc = SubscriptionAccount.defaultAccount(for: .claude)
        let secrets = InMemorySecretStore(secrets: [acc.primaryKeychainAccount: "tok"])
        let snap = await ClaudeProvider(httpClient: client, homeDirectory: home)
            .fetch(account: acc, secrets: secrets, now: now)

        #expect(snap.status == .rateLimited)
        #expect(snap.retryAfter == now.addingTimeInterval(120))
    }

    @Test("Claude returns needsSetup when no credentials exist")
    func claudeNeedsSetup() async throws {
        let client = MockHTTPClient { _ in HTTPResponse(statusCode: 200, data: Data()) }
        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let acc = SubscriptionAccount.defaultAccount(for: .claude)
        let snap = await ClaudeProvider(httpClient: client, homeDirectory: home)
            .fetch(account: acc, secrets: InMemorySecretStore(), now: Date())

        #expect(snap.status == .needsSetup)
        #expect(client.requests().isEmpty)
    }

    @Test("Multi-account ChatGPT reads distinct auth.json files per account")
    func chatgptMultiAccount() async throws {
        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }

        try writeJSON(
            ["tokens": ["access_token": "tok-1", "account_id": "acc-1"]],
            to: home.appendingPathComponent(".codex-1/auth.json")
        )
        try writeJSON(
            ["tokens": ["access_token": "tok-2", "account_id": "acc-2"]],
            to: home.appendingPathComponent(".codex-2/auth.json")
        )

        let payload = """
        {
          "plan_type": "plus",
          "rate_limit": {
            "primary_window": { "used_percent": 22, "limit_window_seconds": 18000, "reset_at": 1800010000 },
            "secondary_window": { "used_percent": 45, "limit_window_seconds": 604800, "reset_at": 1800350000 }
          }
        }
        """
        let client = MockHTTPClient { _ in
            HTTPResponse(statusCode: 200, data: Data(payload.utf8))
        }

        var acc1 = SubscriptionAccount.defaultAccount(for: .chatgpt, index: 1)
        acc1.credentialFilePath = "~/.codex-1/auth.json"
        var acc2 = SubscriptionAccount.defaultAccount(for: .chatgpt, index: 2)
        acc2.credentialFilePath = "~/.codex-2/auth.json"

        let provider = ChatGPTProvider(httpClient: client, homeDirectory: home)
        let snap1 = await provider.fetch(account: acc1, secrets: InMemorySecretStore(), now: Date())
        let snap2 = await provider.fetch(account: acc2, secrets: InMemorySecretStore(), now: Date())

        #expect(snap1.status == .live && snap1.accountID == acc1.id)
        #expect(snap2.status == .live && snap2.accountID == acc2.id)
        #expect(client.requests().count == 2)
        #expect(client.requests()[0].value(forHTTPHeaderField: "Authorization") == "Bearer tok-1")
        #expect(client.requests()[0].value(forHTTPHeaderField: "ChatGPT-Account-Id") == "acc-1")
        #expect(client.requests()[1].value(forHTTPHeaderField: "Authorization") == "Bearer tok-2")
        #expect(client.requests()[1].value(forHTTPHeaderField: "ChatGPT-Account-Id") == "acc-2")
    }

    @Test("ChatGPT maps HTTP 401 to authExpired")
    func chatgptAuthExpired() async throws {
        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }

        try writeJSON(
            ["tokens": ["access_token": "expired-tok"]],
            to: home.appendingPathComponent(".codex/auth.json")
        )
        let client = MockHTTPClient { _ in HTTPResponse(statusCode: 401, data: Data()) }
        let acc = SubscriptionAccount.defaultAccount(for: .chatgpt)
        let snap = await ChatGPTProvider(httpClient: client, homeDirectory: home)
            .fetch(account: acc, secrets: InMemorySecretStore(), now: Date())

        #expect(snap.status == .authExpired)
    }

    @Test("Gemini reads ~/.gemini/oauth_creds.json and converts remainingFraction")
    func geminiLivePayload() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }

        try writeJSON(
            [
                "access_token": "gem-tok",
                "expiry_date": (now.timeIntervalSince1970 + 3600) * 1000
            ],
            to: home.appendingPathComponent(".gemini/oauth_creds.json")
        )

        let payload = """
        {
          "buckets": [
            { "modelId": "gemini-3-pro-preview", "tokenType": "REQUESTS", "remainingFraction": 0.75, "resetTime": "2026-12-27T22:19:52Z" },
            { "modelId": "gemini-3-flash-preview", "tokenType": "REQUESTS", "remainingFraction": 0.90, "resetTime": "2026-12-27T18:00:00Z" }
          ]
        }
        """
        let client = MockHTTPClient { req in
            #expect(req.httpMethod == "POST")
            #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer gem-tok")
            return HTTPResponse(statusCode: 200, data: Data(payload.utf8))
        }

        let acc = SubscriptionAccount.defaultAccount(for: .gemini)
        let snap = await GeminiProvider(httpClient: client, homeDirectory: home)
            .fetch(account: acc, secrets: InMemorySecretStore(), now: now)

        #expect(snap.status == .live)
        #expect(snap.windows.count == 2)
        #expect(snap.windows[0].label == "Gemini Pro")
        #expect(abs(snap.windows[0].usedPercent - 25.0) < 0.01)
    }

    @Test("Gemini detects expired oauth_creds.json before making HTTP request")
    func geminiExpiredLocalToken() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }

        try writeJSON(
            [
                "access_token": "old-tok",
                "expiry_date": (now.timeIntervalSince1970 - 60) * 1000
            ],
            to: home.appendingPathComponent(".gemini/oauth_creds.json")
        )

        let client = MockHTTPClient { _ in HTTPResponse(statusCode: 200, data: Data()) }
        let acc = SubscriptionAccount.defaultAccount(for: .gemini)
        let snap = await GeminiProvider(httpClient: client, homeDirectory: home)
            .fetch(account: acc, secrets: InMemorySecretStore(), now: now)

        #expect(snap.status == .authExpired)
        #expect(client.requests().isEmpty)
    }

    @Test("Multi-account OpenCode Go isolates profile keys inside shared auth.json")
    func opencodeMultiAccountProfileKeys() async throws {
        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }

        try writeJSON(
            [
                "opencode-go-1": ["type": "api", "key": "oc-key-1"],
                "opencode-go-2": ["type": "api", "key": "oc-key-2"]
            ],
            to: home.appendingPathComponent(".local/share/opencode/auth.json")
        )

        let payload = """
        {
          "usage": {
            "rolling": { "status": "active", "percent": 45.0, "resetsAt": "2026-12-27T19:20:00Z" },
            "weekly": { "status": "active", "percent": 20.0, "resetsAt": "2026-12-28T00:00:00Z" },
            "monthly": { "status": "active", "percent": 50.0, "resetsAt": "2027-01-15T00:00:00Z" }
          }
        }
        """
        let client = MockHTTPClient { _ in
            HTTPResponse(statusCode: 200, data: Data(payload.utf8))
        }

        var acc1 = SubscriptionAccount.defaultAccount(for: .opencodeGo, index: 1)
        acc1.openCodeAuthProfileKey = "opencode-go-1"
        var acc2 = SubscriptionAccount.defaultAccount(for: .opencodeGo, index: 2)
        acc2.openCodeAuthProfileKey = "opencode-go-2"
        var accMissing = SubscriptionAccount.defaultAccount(for: .opencodeGo, index: 3)
        accMissing.openCodeAuthProfileKey = "opencode-go-missing"

        let provider = OpenCodeGoProvider(httpClient: client, homeDirectory: home, environment: ["OPENCODE_API_KEY": "should-not-leak"])
        let snap1 = await provider.fetch(account: acc1, secrets: InMemorySecretStore(), now: Date())
        let snap2 = await provider.fetch(account: acc2, secrets: InMemorySecretStore(), now: Date())
        let snap3 = await provider.fetch(account: accMissing, secrets: InMemorySecretStore(), now: Date())

        #expect(snap1.status == .live)
        #expect(snap2.status == .live)
        #expect(snap3.status == .needsSetup)
        #expect(client.requests().count == 2)
        #expect(client.requests()[0].value(forHTTPHeaderField: "Authorization") == "Bearer oc-key-1")
        #expect(client.requests()[1].value(forHTTPHeaderField: "Authorization") == "Bearer oc-key-2")
    }

    @Test("OpenCode Go parses flat payload")
    func opencodeFlatPayload() throws {
        let payload = """
        {
          "rolling": { "status": "active", "percent": 12.5, "resetsAt": "2026-12-27T19:20:00Z" },
          "monthly": { "status": "active", "percent": 30.0, "resetsAt": "2027-01-15T00:00:00Z" }
        }
        """
        let windows = try OpenCodeGoProvider.parseUsageResponse(from: Data(payload.utf8))
        #expect(windows.count == 2)
        #expect(windows[0].usedPercent == 12.5)
        #expect(windows[1].usedPercent == 30.0)
    }

    @Test("Multi-account MiniMax routes different regions and keys and falls back on code 1004")
    func minimaxMultiAccountAndFallback() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let cookieError = """
        { "base_resp": { "status_code": 1004, "status_msg": "cookie is missing, log in again" } }
        """
        let validRemains = """
        {
          "model_remains": [
            {
              "model_name": "general",
              "end_time": 1800018000000,
              "current_interval_remaining_percent": 78,
              "current_weekly_remaining_percent": 56
            }
          ],
          "base_resp": { "status_code": 0, "status_msg": "success" }
        }
        """

        let client = MockHTTPClient { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("coding_plan/remains") && url.contains("api.minimaxi.com") {
                return HTTPResponse(statusCode: 200, data: Data(cookieError.utf8))
            }
            return HTTPResponse(statusCode: 200, data: Data(validRemains.utf8))
        }

        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }

        var acc1 = SubscriptionAccount.defaultAccount(for: .minimax, index: 1)
        acc1.minimaxRegion = .international
        var acc2 = SubscriptionAccount.defaultAccount(for: .minimax, index: 2)
        acc2.minimaxRegion = .china

        let secrets = InMemorySecretStore(secrets: [
            acc1.primaryKeychainAccount: "mm-key-intl",
            acc2.primaryKeychainAccount: "mm-key-cn"
        ])

        let provider = MiniMaxProvider(httpClient: client, homeDirectory: home, environment: [:])
        let snap1 = await provider.fetch(account: acc1, secrets: secrets, now: now)
        let snap2 = await provider.fetch(account: acc2, secrets: secrets, now: now)

        #expect(snap1.status == .live && snap1.accountID == acc1.id)
        #expect(snap2.status == .live && snap2.accountID == acc2.id)
        #expect(client.requests().count == 3)
        #expect(client.requests()[0].url?.host == "api.minimax.io")
        #expect(client.requests()[0].value(forHTTPHeaderField: "Authorization") == "Bearer mm-key-intl")
        #expect(client.requests()[1].url?.host == "api.minimaxi.com")
        #expect(client.requests()[2].url?.host == "api.minimaxi.com")
        #expect(client.requests()[2].value(forHTTPHeaderField: "Authorization") == "Bearer mm-key-cn")
    }
}
