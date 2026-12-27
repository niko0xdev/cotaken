import Foundation

public enum ProviderID: String, CaseIterable, Codable, Identifiable, Sendable {
    case antigravity
    case claude
    case chatgpt
    case gemini
    case opencodeGo
    case minimax

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .antigravity: return "Antigravity (AGY)"
        case .claude: return "Claude"
        case .chatgpt: return "ChatGPT"
        case .gemini: return "Gemini"
        case .opencodeGo: return "OpenCode Go"
        case .minimax: return "MiniMax"
        }
    }

    public var shortName: String {
        switch self {
        case .antigravity: return "AGY"
        case .claude: return "Claude"
        case .chatgpt: return "Codex"
        case .gemini: return "Gemini"
        case .opencodeGo: return "OC Go"
        case .minimax: return "MiniMax"
        }
    }

    public var menuBarCode: String {
        switch self {
        case .antigravity: return "AGY"
        case .claude: return "CLD"
        case .chatgpt: return "CDX"
        case .gemini: return "GEM"
        case .opencodeGo: return "OCG"
        case .minimax: return "MMX"
        }
    }

    public var defaultPlanName: String {
        switch self {
        case .antigravity: return "Google AI Pro"
        case .claude: return "Pro"
        case .chatgpt: return "Codex Plus"
        case .gemini: return "AI Pro"
        case .opencodeGo: return "Go"
        case .minimax: return "M Plan"
        }
    }

    public var defaultMonthlyCostUSD: Double {
        switch self {
        case .antigravity: return 20
        case .claude: return 20
        case .chatgpt: return 20
        case .gemini: return 20
        case .opencodeGo: return 10
        case .minimax: return 15
        }
    }

    public var accentHex: String {
        switch self {
        case .antigravity: return "#0EA5E9"
        case .claude: return "#D97757"
        case .chatgpt: return "#10A37F"
        case .gemini: return "#4285F4"
        case .opencodeGo: return "#8B5CF6"
        case .minimax: return "#EC4899"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .antigravity: return "bolt.circle.fill"
        case .claude: return "sparkles"
        case .chatgpt: return "bubble.left.and.bubble.right.fill"
        case .gemini: return "diamond.fill"
        case .opencodeGo: return "terminal.fill"
        case .minimax: return "waveform.circle.fill"
        }
    }

    public var defaultCredentialPathHint: String? {
        switch self {
        case .antigravity: return "~/.gemini/oauth_creds.json"
        case .claude: return "~/.claude/.credentials.json"
        case .chatgpt: return "~/.codex/auth.json"
        case .gemini: return "~/.gemini/oauth_creds.json"
        case .opencodeGo: return "~/.local/share/opencode/auth.json"
        case .minimax: return "~/.local/share/opencode/auth.json"
        }
    }

    public var supportsOpenCodeProfileKey: Bool {
        self == .opencodeGo || self == .minimax
    }

    public var legacyKeychainAccount: String {
        switch self {
        case .antigravity: return "antigravity.token"
        case .claude: return "claude.token"
        case .chatgpt: return "chatgpt.token"
        case .gemini: return "gemini.token"
        case .opencodeGo: return "opencodeGo.apiKey"
        case .minimax: return "minimax.apiKey"
        }
    }

    public var legacySecondaryKeychainAccount: String? {
        switch self {
        case .chatgpt: return "chatgpt.accountId"
        default: return nil
        }
    }

    public var secretFieldLabel: String {
        switch self {
        case .antigravity: return "AGY / Google OAuth Access Token"
        case .claude: return "Claude OAuth Token"
        case .chatgpt: return "ChatGPT Access Token"
        case .gemini: return "Gemini OAuth Access Token"
        case .opencodeGo: return "OpenCode Go API Key"
        case .minimax: return "MiniMax API Key"
        }
    }

    public var setupHint: String {
        switch self {
        case .antigravity:
            return "Sign in via agy CLI or start a 5h/7d timer."
        case .claude:
            return "Sign in via Claude CLI, pick .credentials.json, or paste token."
        case .chatgpt:
            return "Sign in via Codex CLI, pick auth.json, or paste token."
        case .gemini:
            return "Sign in via Gemini CLI, pick oauth_creds.json, or paste token."
        case .opencodeGo:
            return "Add OpenCode Go API key or select auth.json profile."
        case .minimax:
            return "Add MiniMax API key or select auth.json profile."
        }
    }
}
