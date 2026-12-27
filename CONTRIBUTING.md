# Contributing

You need macOS 15 and Xcode 26.

```bash
swift test
```

```bash
ARCHS=arm64 Scripts/bundle.sh
```

The tests start real processes: `Tests/FakeServer` is an MCP server that can crash and hang, `Tests/FakeClaude` stands
in for Claude Code. They use a temporary folder instead of your files; `DROWSE_HOME` does the same for a service you run
by hand.

- A change in behaviour comes with a test that fails without it.
- When it is not clear whether a session may sleep, it stays awake.
- Texts of the app are in `Localization`. English is the key itself.
- Format with `swift format -i -r Sources Tests Package.swift`.
- Screenshots: `DrowseApp --render session dark file.png` in a debug build. Icon and banner: `swift Scripts/artwork.swift`.
