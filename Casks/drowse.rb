cask "drowse" do
  version "0.3.2"
  sha256 "9f3ba4f1868d0ada837dc3c7ff17a9c145fd57da20ebd1c19b288d95a426cded"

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
