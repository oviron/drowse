# Config file

`~/.config/drowse/config.json`. Drowse notices changes within seconds. If the file has an error, the old settings stay
in use, and `drowse status` and the panel say so. Drowse rewrites the file when you change a setting in the panel.

```json
{
  "port": 8770,
  "sleep": {
    "enabled": true,
    "minutes": 30,
    "remoteControl": true,
    "keepAwake": []
  },
  "servers": {
    "notes": {
      "command": "npx",
      "args": ["-y", "some-notes-server"],
      "env": { "NOTES_TOKEN": "…" },
      "idle": 600
    }
  }
}
```

The server above is at `http://127.0.0.1:8770/notes/mcp`. Add it to a client, for example:

```bash
claude mcp add --transport http --scope user notes http://127.0.0.1:8770/notes/mcp
```

```bash
codex mcp add notes --url http://127.0.0.1:8770/notes/mcp
```

| Server field | Meaning | Default |
|---|---|---|
| `command`, `args` | The program to start. It is looked up in the `PATH` of your login shell | required |
| `env` | Variables added to the environment of your login shell | none |
| `cwd` | Folder to start in | that of the service |
| `idle` | Seconds without calls after which the server stops | 600 |
| `timeout` | Seconds after which a call is given up | 900 |
| `grace` | Seconds a server that was told to stop has to finish its work, such as saving a session. The next process starts only after it | 4 |
| `serial` | `true` runs one call at a time, for servers that cannot do more | `false` |
| `watch` | Files or folders whose changes restart the server. The command and absolute paths in `args` are always watched | none |

`port` is read when the service starts. Shared servers have it in their address, so run `drowse unshare --all` before you
change it, and share them again after.

Other files:

| Place | Content |
|---|---|
| `~/Library/Application Support/Drowse` | lists of tools, sleeping sessions, the original entries of moved servers, the control token |
| `~/Library/Logs/Drowse` | the log of the service and of each server |
| `~/Library/LaunchAgents/io.github.oviron.drowse*.plist` | start at login |

The config may hold secrets of your servers, so it is readable only by you.
