# Changelog

## 0.3.2

- A server that needs time to finish its work when it stops can have it: the new `grace` setting.
- Fixed: a call that came while a server was stopping started a second process next to the first. It now waits, because two processes may not share one account or one folder of data.

## 0.3.1

- Fixed: the panel could open away from its icon, or with its upper half above the top of the screen.
- Fixed: the panel could show for a moment that the service is not running when it was opened again.

## 0.3.0

- MCP servers of Antigravity can be shared too, for the app and `agy` in a terminal.
- Settings of a server such as `disabledTools` stay when it is shared, and so do changes to them when it is given back.
- Servers that are turned off in the app's settings are no longer offered for sharing.
- The README explains what Drowse can and cannot do for Codex and Antigravity.

## 0.2.1

- **More → Appearance**: light, dark or the same as macOS.
- **More → Language**: English, Russian or the same as macOS.

## 0.2.0

A new panel.

- Click a session to see why it is awake, put it to sleep, open it in Claude or keep it from sleeping automatically.
- The sleep settings, with the one for Remote Control, stand above the sessions instead of in a menu.
- Shared servers and servers that could be shared are on one page, which says what sharing does and undoes it.
- **Put to sleep** also works for a session that never sleeps automatically.
- Fixed: after a quiet sleep Drowse believed that Claude had shown an error, and never put that session to sleep again.

## 0.1.0

First release.

- Idle Claude Code sessions of the Claude desktop app sleep and continue when opened.
- MCP servers of Claude Code, Codex and Cursor are shared and run on demand.
- Menu-bar app in English and Russian, and a command line.
