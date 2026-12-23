cask "aistatsbar" do
  version "1.0.2"
  sha256 "eb0290fbed26b53905bd2063c613612a7b4f98aa0283b48b71818d2be01e0be8"

  url "https://github.com/umikabu/AIStatsBar/releases/download/v#{version}/AIStatsBar-#{version}-arm64.dmg"
  name "AIStatsBar"
  desc "Native macOS menu bar monitor for AI provider quotas, session context, costs, and MCP tools"
  homepage "https://github.com/umikabu/AIStatsBar"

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
