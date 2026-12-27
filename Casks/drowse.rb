cask "drowse" do
  version "0.1.0"
  sha256 "6ed3d496d13283c65033ae3be9064f335c50ab9ad15fc4b9d5433f3fe55200e6"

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
