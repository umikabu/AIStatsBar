#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 2 || $# -gt 3 ]]; then
    echo "Usage: $0 <version> <dmg_sha256> [github_repo]" >&2
    exit 1
fi

VERSION="$1"
DMG_SHA256="$2"
GITHUB_REPO="${3:-umikabu/AIStatsBar}"

if ! [[ "${DMG_SHA256}" =~ ^[a-fA-F0-9]{64}$ ]]; then
    echo "Error: dmg_sha256 must be a 64-character SHA-256 hex digest." >&2
    exit 1
fi

cat <<CASK
cask "aistatsbar" do
  version "${VERSION}"
  sha256 "${DMG_SHA256}"

  url "https://github.com/${GITHUB_REPO}/releases/download/v#{version}/AIStatsBar-#{version}-arm64.dmg"
  name "AIStatsBar"
  desc "Native macOS menu bar monitor for AI provider quotas, session context, costs, and MCP tools"
  homepage "https://github.com/${GITHUB_REPO}"

  depends_on macos: ">= :sonoma"
  depends_on arch: :arm64

  app "AIStatsBar.app"
  binary "#{appdir}/AIStatsBar.app/Contents/MacOS/aistatsbar-cli"

  zap trash: [
    "~/Library/Application Support/AIStatsBar",
    "~/Library/Caches/com.umikabu.aistatsbar",
    "~/Library/Preferences/com.umikabu.aistatsbar.plist",
  ]
end
CASK
