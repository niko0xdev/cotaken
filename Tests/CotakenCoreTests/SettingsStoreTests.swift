import Foundation
import Testing
@testable import CotakenCore

@Suite("SettingsStore")
struct SettingsStoreTests {

    @Test("Round-trip save and load preserves multiple accounts across all providers")
    func roundTripMultiAccountPersistence() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cotaken-settings-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileURL = dir.appendingPathComponent("settings.json")
        let store = SettingsStore(fileURL: fileURL)

        var agy1 = SubscriptionAccount.defaultAccount(for: .antigravity, index: 1)
        agy1.label = "AGY #1"
        agy1.emailOrNote = "one@gmail.com"
        var agy2 = SubscriptionAccount.defaultAccount(for: .antigravity, index: 2)
        agy2.label = "AGY #2"
        agy2.credentialFilePath = "~/.agy-2/oauth_creds.json"
        var agy3 = SubscriptionAccount.defaultAccount(for: .antigravity, index: 3)
        agy3.authMode = .manualTimerOnly
        agy3.manualUsedPercent = 50
        let agy4 = SubscriptionAccount.defaultAccount(for: .antigravity, index: 4)

        let codex1 = SubscriptionAccount.defaultAccount(for: .chatgpt, index: 1)
        let codex2 = SubscriptionAccount.defaultAccount(for: .chatgpt, index: 2)

        let oc1 = SubscriptionAccount.defaultAccount(for: .opencodeGo, index: 1)
        var oc2 = SubscriptionAccount.defaultAccount(for: .opencodeGo, index: 2)
        oc2.openCodeAuthProfileKey = "opencode-go-2"

        let mm1 = SubscriptionAccount.defaultAccount(for: .minimax, index: 1)
        var mm2 = SubscriptionAccount.defaultAccount(for: .minimax, index: 2)
        mm2.minimaxRegion = .china
        mm2.monthlyCost = 390000
        mm2.currency = .vnd
        mm2.billingDay = 25

        let settings = AppSettings(
            schemaVersion: 2,
            refreshIntervalSeconds: 600,
            menuBarDisplayMode: .bestAvailable,
            pinnedAccountID: agy2.id,
            percentageStyle: .used,
            notificationsEnabled: true,
            warningThresholdPercent: 90,
            notifyOnReset: true,
            accounts: [agy1, agy2, agy3, agy4, codex1, codex2, oc1, oc2, mm1, mm2],
            collapsedProviders: [.minimax]
        )

        try store.save(settings)
        let loaded = store.load()

        #expect(loaded == settings)
        #expect(loaded.accounts(for: .antigravity).count == 4)
        #expect(loaded.accounts(for: .chatgpt).count == 2)
        #expect(loaded.accounts(for: .opencodeGo).count == 2)
        #expect(loaded.accounts(for: .minimax).count == 2)
        #expect(loaded.menuBarDisplayMode == .bestAvailable)
        #expect(loaded.pinnedAccountID == agy2.id)
    }

    @Test("Migrates v1 single-provider settings into v2 multi-account schema")
    func migratesV1Schema() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cotaken-migrate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileURL = dir.appendingPathComponent("settings.json")
        let legacyJSON = """
        {
          "refreshIntervalSeconds": 600,
          "menuBarDisplayMode": "pinned",
          "pinnedProvider": "chatgpt",
          "percentageStyle": "used",
          "notificationsEnabled": true,
          "warningThresholdPercent": 80,
          "notifyOnReset": false,
          "subscriptions": {
            "claude": { "provider": "claude", "isEnabled": true, "authMode": "auto", "planName": "Max", "monthlyCost": 100, "currency": "USD" },
            "chatgpt": { "provider": "chatgpt", "isEnabled": true, "authMode": "auto", "planName": "Plus", "monthlyCost": 20, "currency": "USD", "billingDay": 15 },
            "gemini": { "provider": "gemini", "isEnabled": false, "authMode": "manualTimerOnly", "planName": "AI Pro", "monthlyCost": 20, "currency": "USD" },
            "opencodeGo": { "provider": "opencodeGo", "isEnabled": true, "authMode": "manualKey", "planName": "Go", "monthlyCost": 10, "currency": "USD" },
            "minimax": { "provider": "minimax", "isEnabled": true, "authMode": "manualKey", "planName": "M Plan", "monthlyCost": 15, "currency": "USD", "minimaxRegion": "china" }
          }
        }
        """
        try Data(legacyJSON.utf8).write(to: fileURL)

        let loaded = SettingsStore(fileURL: fileURL).load()
        #expect(loaded.schemaVersion == 2)
        #expect(loaded.refreshIntervalSeconds == 600)
        #expect(loaded.percentageStyle == .used)
        #expect(loaded.accounts.count == ProviderID.allCases.count)
        #expect(loaded.accounts(for: .antigravity).count == 1)

        let claude = try #require(loaded.accounts(for: .claude).first)
        #expect(claude.planName == "Max")
        #expect(claude.monthlyCost == 100)

        let chatgpt = try #require(loaded.accounts(for: .chatgpt).first)
        #expect(chatgpt.billingDay == 15)
        #expect(loaded.pinnedAccountID == chatgpt.id)

        let minimax = try #require(loaded.accounts(for: .minimax).first)
        #expect(minimax.minimaxRegion == .china)
    }

    @Test("Missing file falls back to default settings with all 6 providers")
    func defaultsWhenMissing() {
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("cotaken-missing-\(UUID().uuidString)/settings.json")
        let loaded = SettingsStore(fileURL: fileURL).load()

        #expect(loaded.schemaVersion == 2)
        #expect(loaded.refreshIntervalSeconds == 300)
        #expect(loaded.menuBarDisplayMode == .rotate)
        #expect(loaded.menuBarRotateIntervalSeconds == 5)
        for provider in ProviderID.allCases {
            #expect(loaded.accounts(for: provider).count == 1)
        }
    }

    @Test("Rotate mode and interval round-trip and decode with backward compatibility")
    func rotateModeRoundTripAndBackwardCompat() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cotaken-rotate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileURL = dir.appendingPathComponent("settings.json")
        let store = SettingsStore(fileURL: fileURL)

        let settings = AppSettings(
            menuBarDisplayMode: .rotate,
            menuBarRotateIntervalSeconds: 10
        )
        try store.save(settings)
        let loaded = store.load()
        #expect(loaded.menuBarDisplayMode == .rotate)
        #expect(loaded.menuBarRotateIntervalSeconds == 10)

        // Omitting menuBarRotateIntervalSeconds falls back to 5
        let legacyV2JSON = """
        {
          "schemaVersion": 2,
          "menuBarDisplayMode": "rotate",
          "accounts": []
        }
        """
        let legacyURL = dir.appendingPathComponent("legacy-v2.json")
        try Data(legacyV2JSON.utf8).write(to: legacyURL)
        let loadedLegacy = SettingsStore(fileURL: legacyURL).load()
        #expect(loadedLegacy.menuBarDisplayMode == .rotate)
        #expect(loadedLegacy.menuBarRotateIntervalSeconds == 5)
    }
}
