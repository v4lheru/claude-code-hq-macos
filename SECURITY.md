# Security notes

## Before connecting approvals

Only enable approvals on a Mac and macOS account you trust. HQ communicates with its hook via a local Unix socket in `~/.claude/hq/`. Processes running as your user share this trust boundary. Review the session, working folder, command and arguments before accepting a request. If the details are unexpected or incomplete, return to Claude to verify them.

The approval hook can delegate to an existing HUD under `~/.claude/hud/` or to the bundled fallback. Review an existing HUD before enabling this integration. The bundled fallback can write request details to its local log when `HUD_DEBUG=1`. Leave debug logging off during normal use.

Once approvals are connected, HQ replaces its own copy of the hook in `~/.claude/hq/` when a new version starts. It leaves files it does not recognize alone. **Discard** never approves, denies or answers a request.

HQ notices that a mouse click happened so it can step behind menu-bar panels. It does not record where you clicked or on what, and it does not read typing in other apps.

Use the two **Disconnect** actions in HQ before uninstalling if you connected approvals or usage limits. Check your Claude settings if you have since edited those hooks manually. Accessibility and login are independent settings.

## Reporting a concern

Use [GitHub’s private vulnerability report form](https://github.com/v4lheru/claude-code-hq-macos/security/advisories/new) to reach the maintainer. Include the HQ version, macOS version, session source and a minimal example with fictional data. Keep real commands, transcripts, account identifiers, settings files, device IDs and debug logs out of public issues and screenshots.

For a UI reproduction, adapt the examples in [tests/Render.swift](tests/Render.swift) and run `bash scripts/screenshots.sh`. Review the rendered images before sharing them.
