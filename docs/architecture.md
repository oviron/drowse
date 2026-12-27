# How Drowse works

```text
Claude Code, Codex, Cursor ──HTTP──▶ drowse serve ──stdio──▶ MCP servers, one process each
menu-bar app, command line ──HTTP──▶      │
                                          └── SIGTERM ──▶ idle Claude Code processes
```

`drowse serve` is a launchd agent and does all the work. The menu-bar app and the command line only talk to it, and ask
for its state only while they show it. Everything is Swift; MCP is handled by the
[official SDK](https://github.com/modelcontextprotocol/swift-sdk).

## Sleep

The Claude desktop app runs every session as a `claude` process. It ends the process of an idle session by itself after
15 minutes, but not while Remote Control is on. When an idle process ends for any other reason, the app writes "Claude
Code exited while idle; no error shown, it restarts when next shown" to its log and does what that says. Drowse uses
this path: it ends the process with SIGTERM.

The app takes such an end quietly only if the session was quiet and its process alive for ten minutes, and not more than
three times in a row without a message from the user. `SleepRule` keeps to those limits; otherwise the session would
show an error. It also never takes the end quietly for a session that was started remotely, by another session or on a
schedule; those are left alone. The app marks every such end in its record of the session. If its log
does not say that the end was quiet, the user saw an error, and Drowse does not put that session to sleep again.

If the session is on screen, the app starts it again at once. Drowse notices that and leaves it alone until
the user's next message.

What Drowse knows about a session:

| Question | Source |
|---|---|
| Which sessions run, idle or busy | `~/.claude/sessions/<pid>.json`, confirmed by `claude agents --json` |
| Is it the same process | start time in that file and in the kernel |
| When was it last used | the file above, the conversation file and those of its subagents, the desktop app's record |
| Does it run a command | child processes started from a shell snapshot, as Claude Code starts them |
| Has it set an alarm | `ScheduleWakeup` calls, and more `CronCreate` than `CronDelete` calls, since the process started |

The last check happens while the process is stopped with SIGSTOP: if any of its files changed, it is resumed and left
alone. A process that does not end after SIGTERM is not killed.

What cannot be seen from outside: a timer inside a session that leaves no trace in these places. Such a session would
miss it while it sleeps.

## Shared servers

Each server is a `Backend`: a cached list of tools and at most one process.

- `initialize` and `tools/list` are answered from the cache. The cache has a stamp made of the server's settings and the
  modification times of its files; if the stamp differs, the server is started to get a new list.
- `tools/call` starts the process if needed. Calls run in parallel unless the server is `serial`. A client that
  disconnects does not cancel its call, because a half-done change is worse than a finished one.
- A `serial` server gets a new process after a call that took too long, so that calls never overlap.
- After a failed call the process is pinged, unless other calls are using it. No answer means a new process next time.
- Servers run in their own process group and are stopped as MCP describes: end of input, SIGTERM, SIGKILL.

Clients that speak the 2026-07-28 revision of MCP and those that use the older handshake are both served, without
sessions on the HTTP side. So a restart of Drowse goes unnoticed by open clients.

Requests with a foreign `Origin` or `Host` are refused, which stops web pages and DNS rebinding. `/api` needs a bearer
token from a file with mode 0600.

## Moving servers

`Clients` replaces only the text of the one entry and leaves the rest of the file byte for byte. The original text is
written to `moved-servers.json` first. When a server is given back, an entry that no longer points at Drowse is left as it is.
