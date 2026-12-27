# Drowse

Menu-bar app, command line and background service for macOS 15+: idle Claude Code sessions of the Claude desktop app
sleep, MCP servers are shared and run on demand. Swift 6, one package.

- `Sources/DrowseCore`: everything that matters. `Daemon` ties it together; `Sessions` and `SleepRule` put sessions to
  sleep; `Backend` runs one MCP server; `Clients` edits the settings of other apps; `HTTPListener` serves HTTP.
- `Sources/drowse`: command line and `drowse serve`. `Sources/DrowseApp`: the panel, a thin client of the service.
- How it works and why: [docs/architecture.md](docs/architecture.md). Config: [docs/config.md](docs/config.md).
- Checks and formatting: [CONTRIBUTING.md](CONTRIBUTING.md).

Rules:

- A session that may be doing something stays awake. Never SIGKILL a session, never write to its files.
- The limits in `SleepRule` (ten minutes, three times) come from the desktop app, not from taste.
- Try things with `DROWSE_HOME` set to a temporary folder, not on the sessions of the person you work for.
- The README describes the product in English and Russian; change both.
- A release: version in `Support.swift`, `CHANGELOG.md`, tag `v<version>`; the workflow publishes the archive, then put
  its checksum into `Casks/drowse.rb`.
