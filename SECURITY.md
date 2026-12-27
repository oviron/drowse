# Security

Please report vulnerabilities privately with
[GitHub's form](https://github.com/oviron/drowse/security/advisories/new), not in an issue. The latest release gets fixes.

Of interest: reaching the MCP servers or `/api` from a web page or another user, reading the config or the token as
another user, ending a process that is not an idle Claude Code session, damage to a client's settings.

Not a vulnerability: programs that run as you can call the shared MCP servers. They could start the same servers.
