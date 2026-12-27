<p align="center"><img src="assets/banner.png" alt="Drowse: idle Claude Code sessions go to sleep, MCP servers are shared and start on demand"></p>

<p align="center">
  <a href="https://github.com/oviron/drowse/actions/workflows/check.yml"><img src="https://github.com/oviron/drowse/actions/workflows/check.yml/badge.svg" alt="Checks"></a>
  <a href="https://github.com/oviron/drowse/releases/latest"><img src="https://img.shields.io/github/v/release/oviron/drowse?color=7A4274" alt="Release"></a>
  <img src="https://img.shields.io/badge/macOS-15%2B-1E1B4B" alt="macOS 15 or later">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-7A4274" alt="MIT license"></a>
</p>

<p align="center"><b>English</b> · <a href="README.ru.md">Русский</a></p>

A browser unloads the tabs you are not using and loads them again when you come back. Drowse does the same for
[Claude Code](https://code.claude.com) sessions in the Claude desktop app:

- **Idle sessions sleep.** Their process ends and its memory is free. The session stays in the sidebar, and
  continues from where it was when you open it.
- **MCP servers are shared.** Instead of a copy of every server in every session, one copy serves Claude Code,
  Codex, Cursor and Antigravity. It starts with the first call and stops when nobody needs it.

<p align="center">
  <img src="docs/sessions.png" width="380" alt="Sessions: 2.11 GB freed, three asleep, one open row with its buttons">
  <img src="docs/servers.png" width="380" alt="MCP servers: two shared, one of them running, and four with a copy in every session">
</p>

An open session with the MCP servers it started takes 100–900 MB, whether you use it or not. On the author's Mac,
eleven open sessions held 6 GB, and almost half of it belonged to idle ones.

## Install

1. Download `Drowse-<version>.zip` from [Releases](https://github.com/oviron/drowse/releases/latest), unpack it and
   move Drowse to Applications.
2. Open it. Drowse has no Apple certificate, so macOS refuses the first time: go to **System Settings → Privacy &
   Security**, find Drowse at the bottom and choose **Open Anyway**.
3. Click **Start Drowse**, then turn on **Sleep automatically**. Nothing sleeps before that.

The panel looks and speaks like your Mac. **More** at the bottom has a light and a dark theme, English and Russian.

With Homebrew:

```bash
brew tap oviron/drowse https://github.com/oviron/drowse
brew trust --cask oviron/drowse/drowse
brew install --cask oviron/drowse/drowse
```

Or build it yourself, which also avoids the warning. You need Xcode 26 or its command-line tools:

```bash
git clone https://github.com/oviron/drowse && cd drowse
ARCHS=$(uname -m) Scripts/bundle.sh
cp -R dist/Drowse.app /Applications && open /Applications/Drowse.app
```

## Which sessions sleep

A session goes to sleep when it has been idle for the time you chose, 30 minutes by default. It stays awake if it

- is working, or waits for your answer or permission;
- runs a command in the background, or has set itself an alarm with `/loop` or a schedule;
- is the one you looked at last;
- is marked **Never put to sleep automatically**;
- was started from your phone, from claude.ai or on a schedule: the Claude app needs its process and would show an error;
- runs in a terminal: closing it there would close your window;
- is in a state that Drowse does not recognise.

Click a session to see why it is awake, put it to sleep, open it in Claude or mark it. **Put to sleep** works for a
marked session too.

Just before it ends a process, Drowse stops it for an instant and checks all of that again, so a message you send at
that moment is not lost. It asks the process to finish and never kills it.

**Remote Control.** A sleeping session cannot be reached from your phone. If you need that, turn
off **Sessions with Remote Control too**, or mark single sessions **Never put to sleep automatically**.

The Claude app can also do this by itself, after 15 minutes, but only for sessions without Remote Control. If you
never use Remote Control, turn it off for new sessions in Claude's settings; you may not need Drowse for this part.

For sessions in terminals and editors, look at [Hibernaut](https://github.com/abdulhaseeb7603/hibernaut).

## Shared MCP servers

Open **MCP servers** in the panel. It lists the local servers in your user settings of Claude Code, Codex, Cursor
and Antigravity.
**Share** tries a server, and only then changes its entry in the app's settings to a local address like
`http://127.0.0.1:8770/github/mcp`. The original entry is saved, and **Undo sharing** restores it.

- Connecting starts nothing: the list of tools comes from a cache. The first call starts the server.
- If a server crashes or hangs, the call fails and the next one gets a new process.
- When you update a server's program, its process and its list of tools are replaced.
- A server that works for one session or folder, such as a browser or a file system, is not offered by default.
- Drowse shares tools only. It skips servers that also have prompts or resources, unless you insist.

Servers that a plugin brings along stay as they are.

Servers can also be added by hand in [the config file](docs/config.md).

## Codex and Antigravity

Drowse shares the MCP servers of these apps, but does not put their conversations to sleep. It cannot: each app keeps
all its conversations in one process, and ending it would interrupt every one of them.

| App | An idle conversation | Its MCP servers without Drowse |
|---|---|---|
| Claude Code in the Claude app | has a process of its own, 100–900 MB: **Drowse puts it to sleep** | a copy per session |
| Codex | about 10 MB in a common process; the desktop app unloads it after three hours, or sooner if more than ten are idle | a copy per loaded conversation, for most servers |
| Antigravity | part of one common process | one copy for the app and one for each `agy` in a terminal, running all the time |

So for Codex and Antigravity the servers are the part worth sharing.

## Command line

Everything works without the menu bar too. The program is inside the app:

```bash
ln -s /Applications/Drowse.app/Contents/MacOS/drowse /usr/local/bin/drowse
```

```text
drowse status            sessions, servers and their memory
drowse sleep --all       put idle sessions to sleep now
drowse auto on --after 60
drowse share --all       share the MCP servers of your apps
drowse unshare --all     and give them back
```

`drowse help` lists the rest.

## Privacy and safety

- Drowse sends nothing anywhere. It listens on `127.0.0.1` only, refuses requests that come from web pages, and its
  own controls need a token that only your user can read.
- Any program that runs as you can call the shared MCP servers, just as it could start them.
- Conversations are never changed. Drowse looks into them only for alarms that a session has set.
- The session state comes from files that Claude Code keeps for itself, and is confirmed with the documented
  `claude agents --json`. If a new version of Claude changes them, sessions stay awake.

How it works in detail: [docs/architecture.md](docs/architecture.md). Report a vulnerability: [SECURITY.md](SECURITY.md).

## Remove

Choose **Remove Drowse** under **More** in the panel, or run `drowse uninstall`. Both give all MCP servers back to their apps.
Do this before you move Drowse to the Trash.

If the app is already gone, the original entries are in
`~/Library/Application Support/Drowse/moved-servers.json`.

---

[MIT](LICENSE). Drowse is an independent project and is not affiliated with Anthropic.
