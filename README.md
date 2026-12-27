<div align="center">

# Cotaken

**Minimalist native macOS menu bar monitor for multi-account AI subscriptions.**

Track live quotas, reset countdowns, rotation state, and monthly renewals across **Antigravity (AGY)**, **Claude**, **ChatGPT (Codex Plus)**, **Gemini**, **OpenCode Go**, and **MiniMax** — all from a single lightweight menu bar app.

<p>
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-0EA5E9?style=flat-square&logo=apple&logoColor=white" />
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" />
  <img alt="Architectures" src="https://img.shields.io/badge/Arch-arm64%20%7C%20amd64-22C55E?style=flat-square" />
  <img alt="License" src="https://img.shields.io/badge/License-Apache--2.0-64748B?style=flat-square" />
</p>

<br />

<img src="docs/images/popover-dark-light.png" alt="Cotaken Dark and Light Popover with Rotating Menu Bar" width="820" />

</div>

---

## Features

- **Rotating Menu Bar (`Icon + Short %`)** — Auto-cycles through active accounts every 5s (`AGY#1 96%` → `CLD 82%` → `CDX 12%` → `OCG#1 100%` → `MMX 72%`). Switch between *Rotate Accounts*, *Most Critical*, *Best Available*, *Pinned Account*, or *Icon Only*. Hover for a full multi-account summary; right-click for quick actions (*Refresh All*, *Next Account*, *Settings*).
- **True Multi-Account Support** — Add unlimited accounts per provider via the `+` button directly on every card and sidebar section (great for rotating multiple Google AI Pro AGY profiles, Codex Plus accounts, OpenCode Go profiles, or MiniMax plans).
- **Minimalist Quota Cards & Tinted Provider Islands** — Borderless pastel-tinted cards give each provider instant visual separation on a pure white / charcoal canvas (zero nested borders), paired with color-coded `22×22` icon chips, color-dotted filter pills, two-line quota bars in 3 semantic status colors (green `<75%`, amber `75–89%`, red `≥90%`), reset countdowns, and collapsible `+N more (100%)` disclosures. Click any account title to jump straight to its settings.
- **Billing & Renewal Tracker** — Dedicated *Billing* tab summarizes total monthly spend (USD / VND) and sorts upcoming renewals chronologically with flat hairline rows.
- **Minimalist Light & Dark Themes** — Pure white (`#FFFFFF`) ChatGPT-inspired Light canvas and neutral charcoal (`#1C1C1C`) Dark mode with an editorial italic serif wordmark, hairline section dividers, and a one-click theme toggle.
- **Local-First & Privacy-First** — Zero backend, zero telemetry, zero cloud sync. API keys and OAuth tokens are stored exclusively in your **macOS Keychain** (`com.cotaken.app.secrets`), and isolated AGY CLI profiles live locally under `~/Library/Application Support/Cotaken/`.

<p align="center">
  <table>
    <tr>
      <td align="center" width="38%">
        <img src="docs/images/billing-dark.png" alt="Cotaken Billing and Renewal Summary" width="300" /><br />
        <sub><b>Billing &amp; Renewals</b> — monthly spend &amp; countdowns</sub>
      </td>
      <td align="center" width="62%">
        <img src="docs/images/settings-dark.png" alt="Cotaken Multi-Account Settings" width="520" /><br />
        <sub><b>Multi-Account Settings</b> — isolated AGY CLI profiles &amp; Keychain</sub>
      </td>
    </tr>
  </table>
</p>

---

## Installation

### Download Prebuilt DMG (Recommended)

Grab the signed installer matching your Mac from the [Releases](../../releases) page:

- **Apple Silicon (M1 / M2 / M3 / M4):** `Cotaken-1.1.0-arm64.dmg`
- **Intel Mac:** `Cotaken-1.1.0-amd64.dmg`

Open the `.dmg`, drag **Cotaken.app** into **Applications**, and launch it.

> Verify checksums against `SHA256SUMS.txt` attached to each release.

### Build from Source

Requires **macOS 14+** and **Swift 6.0+**.

```bash
# Run unit tests
swift test

# Build & bundle build/Cotaken.app
./scripts/bundle-app.sh

# Or build & install straight to /Applications/Cotaken.app
./scripts/bundle-app.sh --install

open /Applications/Cotaken.app
```

---

## Supported Providers & Multi-Account Setup

| Provider | Default Source | Multi-Account Strategy |
|---|---|---|
| **Antigravity (AGY)** | `agy usage --json` (isolated `HOME` + `AGY_CLI_FORCE_FILE_TOKEN_STORAGE=1`) | Click **Sign in AGY (Terminal)** to authenticate each Google account into its own isolated profile without overwriting Keychain, or use 5h/7d timers |
| **Claude** | Keychain / `~/.claude/.credentials.json` | Point each account to its own `.credentials.json` or paste an OAuth token into Keychain |
| **ChatGPT / Codex Plus** | `~/.codex/auth.json` | Point each account to a separate `auth.json` or paste a token (+ optional Account ID) |
| **Gemini** | `~/.gemini/oauth_creds.json` | Point each account to a separate `oauth_creds.json` or paste an OAuth token |
| **OpenCode Go** | `~/.local/share/opencode/auth.json` | Set a custom **Profile key** inside `auth.json`, pick a separate file, or paste an API key |
| **MiniMax** | `~/.local/share/opencode/auth.json` | Set a custom **Profile key**, choose region (`api.minimax.io` / `api.minimaxi.com`), or paste an API key |

Every account also supports **manual 5h / 7d timers** and quick usage `%` sync (`0%` – `100%`) as a fallback.

---

## Packaging Signed Dual-Arch DMGs

`scripts/release-dmg.sh` builds separate release binaries for **Apple Silicon (`arm64`)** and **Intel (`x86_64` / `amd64`)**, signs each `.app` with Hardened Runtime + timestamp using your `Developer ID Application` certificate, creates compressed `.dmg` installers with an `/Applications` shortcut, signs both DMGs, and writes `dist/SHA256SUMS.txt`:

```bash
# Auto-detect Developer ID Application identity and build both DMGs
./scripts/release-dmg.sh

# Optionally notarize & staple via an existing notarytool keychain profile
./scripts/release-dmg.sh --notarize <keychain-profile>

# Or build ad-hoc signed DMGs without a Developer ID certificate
./scripts/release-dmg.sh --adhoc
```

---

## Privacy & Security

- All credentials stay local in macOS Keychain or your existing CLI config files.
- Cotaken only queries provider quota endpoints (or local CLI commands) directly from your Mac.
- All screenshots in this README use synthetic placeholder accounts (`@acme.dev`, `@studio.io`).

---

## License

Licensed under the [Apache License 2.0](LICENSE).
