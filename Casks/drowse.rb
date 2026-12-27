cask "drowse" do
  version "0.2.1"
  sha256 "5a1d9bd7cba79421b8d67306c7207ef78b4d3f2182a230c9b06fd19dc69035d2"

  url "https://github.com/oviron/drowse/releases/download/v#{version}/Drowse-#{version}.zip"
  name "Drowse"
  desc "Puts idle Claude Code sessions to sleep and shares MCP servers"
  homepage "https://github.com/oviron/drowse"

  depends_on macos: :sequoia

  app "Drowse.app"
  binary "#{appdir}/Drowse.app/Contents/MacOS/drowse"

  uninstall launchctl: ["io.github.oviron.drowse", "io.github.oviron.drowse.menu"],
            quit:      "io.github.oviron.drowse"

  zap trash: [
    "~/.config/drowse",
    "~/Library/Application Support/Drowse",
    "~/Library/Logs/Drowse",
  ]

  caveats <<~EOS
    Drowse has no Apple certificate. The first time, allow it in
    System Settings > Privacy & Security > Open Anyway.

    Before you uninstall it, give the MCP servers back to your apps:
      drowse uninstall
  EOS
end
