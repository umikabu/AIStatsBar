<div align="center">
  <a href="https://umikabu.github.io/AIStatsBar">
    <img src="Assets/hero-banner.svg" alt="AIStatsBar — Native macOS AI Quota, Context, Spend & Tool Telemetry" width="100%" />
  </a>

  <br />
  <br />

  <a href="https://umikabu.github.io/AIStatsBar"><img src="https://img.shields.io/badge/Website-umikabu.github.io-06B6D4?style=for-the-badge&logo=safari&logoColor=white" alt="Website" /></a>
  <a href="https://github.com/umikabu/AIStatsBar/releases/latest"><img src="https://img.shields.io/github/v/release/umikabu/AIStatsBar?style=for-the-badge&color=22C55E&label=Release" alt="Latest Release" /></a>
  <a href="https://github.com/umikabu/AIStatsBar/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/umikabu/AIStatsBar/ci.yml?branch=main&style=for-the-badge&label=CI" alt="CI Status" /></a>
  <img src="https://img.shields.io/badge/macOS-14%2B%20Apple%20Silicon-18181B?style=for-the-badge&logo=apple&logoColor=white" alt="macOS 14+ Apple Silicon" />
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=for-the-badge&logo=swift&logoColor=white" alt="Swift 6" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-64748B?style=for-the-badge" alt="MIT License" /></a>

  <p>
    <strong>Native macOS 14+ menu bar monitor</strong> for AI coding quotas, live session context windows, full-history spend analytics, MCP &amp; built-in tool activity, Git branch DAGs, and live provider status — built by <a href="https://github.com/umikabu"><strong>umikabu</strong></a>.
  </p>

  <p>
    <a href="https://umikabu.github.io/AIStatsBar"><strong>Product Website</strong></a>
    &nbsp;·&nbsp;
    <a href="https://github.com/umikabu/AIStatsBar/releases/latest"><strong>Download DMG</strong></a>
    &nbsp;·&nbsp;
    <a href="CHANGELOG.md"><strong>Changelog</strong></a>
    &nbsp;·&nbsp;
    <a href="SECURITY.md"><strong>Security</strong></a>
    &nbsp;·&nbsp;
    <a href="PROJECT_SPECS.md"><strong>Architecture</strong></a>
  </p>
</div>

<br />

<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Assets/screenshots/popover-all-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="Assets/screenshots/popover-all-light.png" />
    <img src="Assets/screenshots/popover-all-dark.png" alt="AIStatsBar Menu Bar Popover" width="460" />
  </picture>
</div>

<br />

<table>
  <tr>
    <td align="center" width="33%">
      <img src="Assets/screenshots/cost-analytics-dark.png" alt="Hover Cost and Token Analytics" width="100%" />
      <br />
      <sub><strong>Hover Cost Analytics</strong><br />Session / Day / Week / Month charts, Avg $/day, $/1M, and conversation drilldowns.</sub>
    </td>
    <td align="center" width="33%">
      <img src="Assets/screenshots/mcp-hub-dark.png" alt="MCP and Built-in Tools Hub" width="100%" />
      <br />
      <sub><strong>MCP &amp; Built-in Tools Hub</strong><br />1-year local tool history with 4-layer server and tool descriptions.</sub>
    </td>
    <td align="center" width="33%">
      <img src="Assets/screenshots/source-control-dark.png" alt="Source Control Hub and Branch DAG" width="100%" />
      <br />
      <sub><strong>Source Control &amp; Branch DAG</strong><br />Canvas commit graph, linked worktrees, and 4-layer AI commit attribution.</sub>
    </td>
  </tr>
</table>

---

## Installation (macOS 14+, Apple Silicon)

### Option 1: GitHub Releases (Recommended)

Download `AIStatsBar-1.0.2-arm64.dmg` (or `.zip`) and verify against `SHA256SUMS.txt` on the [GitHub Releases](https://github.com/umikabu/AIStatsBar/releases/latest) page, then drag `AIStatsBar.app` into `/Applications`.

> **Gatekeeper Note (Ad-Hoc / Unsigned Releases):** Until a `Developer ID Application` certificate and Apple Notarization are configured, macOS may show a first-launch Gatekeeper prompt on downloaded `.dmg`/`.zip` builds. Allow the app via **System Settings → Privacy & Security → Open Anyway**, or build locally from source below.

### Option 2: Build from Source

```bash
git clone https://github.com/umikabu/AIStatsBar.git
cd AIStatsBar
./Scripts/build-app.sh
open ./dist/AIStatsBar.app
```

### Option 3: Homebrew Cask

A release-ready cask template lives at [Packaging/Homebrew/aistatsbar.rb](Packaging/Homebrew/aistatsbar.rb) (and updates automatically on tag releases when `HOMEBREW_TAP_TOKEN` is configured for `umikabu/homebrew-tap`):

```bash
brew install --cask aistatsbar
```

---

## Key Features

- **Concentric Double Rings & Sustainable Pace Ticks:** Outer cyan ring tracks Weekly / long-term remaining quota, inner green ring tracks 5-hour / Session quota; every progress bar overlays a vertical sustainable-pace tick (`RateWindow.paceProjection`) showing percentage reserve/deficit and linear depletion ETA.
- **Multi-Provider 5h Menu Bar Strip:** Track up to 6 selectable/reorderable providers side-by-side (`Logo + Ring`, `Provider Logo`, or `Concentric Ring`) rendered as one Retina `NSImage`, with optional reset countdowns (`(3h42m)`) and live active context percentage (`ctx 21.8%`).
- **Live Active Session Context & Subagent Tracking:** Polls local transcripts for Claude, Codex, Antigravity, Copilot, OpenCode, and Gemini CLI — tracking context window usage, calibrated auto-compact thresholds, and running child subagents.
- **Hover Cost Detail (`This Session | Day | Week | Month`) & Conversations:** Hover any provider card for a Liquid Glass side panel backed by full-history (`--period all`) cost logs with `Tokens | Cost` switching, model shares, `Avg $/day` & `$/1M`, project totals, and clickable per-conversation drilldowns.
- **MCP & Built-in Tools Activity Hub:** Scans up to 1 year of local Claude, Antigravity, and deduplicated Codex JSONL/SQLite history (`~/.codex/thread_history_1.sqlite`) for MCP server calls and semantic built-in tool categories (`Shell`, `Files`, `Web`, `Agents`, `Other`), pairing 4-layer metadata resolution (`LocalMCPMetadataResolver`) from Antigravity `instructions.md` & lazy schemas, plugin manifests, local `package.json`, and `catalog.json`.
- **Source Control Hub & Branch DAG:** Auto-discovers local Git repositories from AI sessions (merging linked worktrees into their canonical repo), renders a SwiftUI `Canvas` topological branch DAG, and attributes commits across 4 layers (Git trailers, author/committer signatures, local AI session SHA correlation, and local CLI).
- **Per-Provider Live Service Status:** Polls **incident.io**, **Atlassian Statuspage v2**, **Google Cloud / Workspace** feeds, and **HTTP liveness probes** for real-time component hierarchies and active incidents.
- **Hybrid Multi-Account & Easy Switch:** Connect 2+ accounts per provider via CodexBar `tokenAccounts`, isolated standalone CLI profiles (`CLAUDE_CONFIG_DIR` / `CODEX_HOME`), or multiple Keychain keys; switch inline via card pills and launch isolated terminals or update `active-profile.sh` defaults in one click.
- **Parametric Catalog & 15-Day OTA Sync:** Model context windows, auto-compact heuristics, API pricing (`$/1M`), presets, and status feed URLs live in [catalog.json](Sources/AIStatsBarCore/Resources/catalog.json) (`Catalog/catalog.schema.json`) with automatic 15-day HTTPS OTA updates (`0600`) and anti-downgrade guards.
- **Apple-Native Liquid Glass UI:** Shared `DesignSystem` layer (`DS` tokens & `GlassComponents`) using native macOS 26 `NSGlassEffectView` floating panels and `GlassEffectContainer` controls with macOS 14–15 translucent fallbacks.

---

## Supported Providers

| Category | Providers | Auth / Data Sources |
| --- | --- | --- |
| **Native & CLI Quotas** | **Antigravity** (`Gemini` + `Claude & GPT`), **Claude**, **Codex**, **Gemini CLI**, **OpenCode**, **Copilot** | Local CLIs (`agy`, `claude`, `codex`, `gemini`), local logs/SQLite, OAuth 2.0 PKCE |
| **Direct Keychain APIs** | **Z.AI / GLM**, **Kimi / Moonshot**, **OpenRouter**, **DeepSeek**, **OpenAI**, **Anthropic**, **Custom** | macOS Keychain (`ThisDeviceOnly`), HTTPS preset endpoints |
| **CodexBar Ecosystem** | **115+ Providers** (Cursor, Windsurf, Grok / xAI, Groq, Mistral, Perplexity, Bedrock, Vertex AI, Ollama, v0, Vercel, etc.) | Optional **Import from CodexBar** toggle in Settings |

---

## Developer Commands

```bash
# Run unit tests (156 tests)
swift test

# Build debug binaries
swift build

# Run diagnostic CLI against local sources
swift run aistatsbar-cli

# Validate parametric catalog JSON & live HTTPS URLs
python3 Scripts/validate-catalog.py --check-urls

# Package standalone macOS app bundle (dist/AIStatsBar.app + bundled aistatsbar-cli)
./Scripts/build-app.sh

# Package release DMG, ZIP, and SHA256SUMS.txt into dist/release/
./Scripts/package-release.sh

# Optional: Developer ID + Hardened Runtime signing & Apple Notarization
SIGN_IDENTITY="Developer ID Application: <Your Name> (<TEAM_ID>)" \
ENTITLEMENTS_FILE=Packaging/AIStatsBar.direct.entitlements \
NOTARIZE=1 \
NOTARY_PROFILE="AC_NOTARY_PROFILE" \
./Scripts/package-release.sh
```

---

## Security, Privacy & Distribution

- **Local-First & Zero Telemetry:** No analytics, no tracking, no background ad/crash SDKs, and no passwords stored.
- **Hardened Secrets & Transport:** Atomic `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` Keychain items, IPv4 `127.0.0.1` loopback OAuth 2.0 PKCE with constant-time `state` verification, ephemeral `URLSession` (`urlCache = nil`, no cookies), HTTPS-only status/catalog/update URLs with HTTPS→HTTP downgrade blocking, symlink-safe `0700`/`0600` profile writes, and bundled `PrivacyInfo.xcprivacy`.
- **Direct Distribution vs. Mac App Store:** Direct Developer ID + Hardened Runtime (`Packaging/AIStatsBar.direct.entitlements`) supports external CLIs (`agy`, `claude`, `codex`, `git`), Terminal Easy Switch, `~/.zshrc` hooks, and automatic dotfile scanning. Sandboxed MAS builds (`Packaging/AIStatsBar.mas.entitlements`) cover Direct HTTPS APIs, Browser OAuth, and Service Status natively.

---

## Periodic Catalog & Release Maintenance

- **OTA Catalog Sync:** Installed apps sync `Sources/AIStatsBarCore/Resources/catalog.json` over HTTPS every 15 days and check GitHub Releases for app updates.
- **Maintenance Automation:** See [Docs/MAINTENANCE_PROMPT.md](Docs/MAINTENANCE_PROMPT.md) and `./Scripts/publish-catalog-update.sh` (`--mode catalog-only` or `--mode release`).
- **Release Workflow Secrets (`.github/workflows/release.yml`):** Supports `DEVELOPER_ID_CERTIFICATE_P12`, `DEVELOPER_ID_CERTIFICATE_PASSWORD`, `DEVELOPER_ID_IDENTITY`, `APPLE_ID`, `APPLE_TEAM_ID`, `APPLE_APP_PASSWORD`, and `HOMEBREW_TAP_TOKEN`.

See [VERSION](VERSION) (`1.0.2`), [PROJECT_SPECS.md](PROJECT_SPECS.md), [CONTRIBUTING.md](CONTRIBUTING.md), and [LICENSE](LICENSE).

---

<div align="center">
  MIT License · © 2026 <a href="https://github.com/umikabu"><strong>umikabu</strong></a>
</div>
