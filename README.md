<p align="center">
  <img src="docs/images/hq.png" width="92" alt="">
</p>

<h1 align="center">Claude Code HQ</h1>

<p align="center"><strong>One place to see which Claude Code session needs you.</strong><br>
A native Mac app for Claude Desktop, VS Code and the terminal.</p>

<p align="center">
  <a href="https://v4lheru.github.io/claude-code-hq-macos/#demo"><strong>Try the interactive demo</strong></a> ·
  <a href="https://v4lheru.github.io/claude-code-hq-macos/#video">Watch 30s</a> ·
  <a href="#install">Install</a> ·
  <a href="#work-from-the-sidebar">Sidebar tour</a> ·
  <a href="#privacy-and-permissions">Privacy</a> ·
  <a href="#build-from-source">Build</a> ·
  <a href="https://github.com/v4lheru/claude-code-hq-macos/releases">Releases</a> ·
  <a href="LICENSE">MIT License</a>
</p>

[![Session wall with three running sessions, two ready for review and one hidden idle session](docs/images/wall.png)](docs/images/wall.png)

You start a test run in VS Code, ask Claude Desktop to check a design and go back to your editor. Ten minutes later, one session has a question. HQ puts it at the top of the screen with the project name, the request and the controls to answer it.

## Work from the sidebar

<table>
<tr>
<th width="59%">Answer without leaving your editor</th>
<th width="41%">Follow a team of agents</th>
</tr>
<tr>
<td valign="top"><a href="docs/images/slim-answer.png"><img src="docs/images/slim-answer.png" width="100%" alt="A 204-point sidebar with two requests and a full-size theme question open beside it"></a></td>
<td valign="top"><a href="docs/images/agents.png"><img src="docs/images/agents.png" width="100%" alt="Four subagents, their latest tools, activity and output token counts"></a></td>
</tr>
</table>

<p align="center"><em>All screenshots use fictional projects, prompts, agents and usage data. Click any screenshot for the full-size view.</em></p>

- **Find the blocker.** A red outline pulses around pending Slim cards. Choose **Review request** or **Answer** to see the full prompt. With Reduce Motion on, the outline stays bright. A reminder that says **Run in Claude** needs action in the original app.
- **Check on an agent.** Click the purple badge to see who is active. Expand a worker for recent tools and token usage. Click the totals for a breakdown by source. Context remaining and API costs are estimates. Your plan usage appears separately when available.
- **Reclaim your screen.** Choose **Fold to side**, then **Slim** to halve the default width from 408 to 204 points. **Widen** restores your last width. Press <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>S</kbd> while HQ has focus to switch. Use **⋯ → Expand to session wall** for the full dashboard.
- **Make room for your windows.** Click **Fit Apps** after changing widths. HQ fits supported windows beside the locked sidebar. Native full-screen spaces, dialogs and some fixed-size windows have their own layout.

## Install

**macOS 14 or later · Apple silicon or Intel · Apple Command Line Tools**<br>
HQ uses the SwiftUI and AppKit frameworks and Apple's `/usr/bin/python3`. It observes Claude Code sessions on this Mac. It runs independently on each machine.

1. [Build from source](#build-from-source) or unpack the Mac ZIP from [Releases](https://github.com/v4lheru/claude-code-hq-macos/releases/latest). The ZIP is ad hoc signed and unnotarized. If macOS blocks the download, build locally.
2. Move **Claude Code HQ.app** into **Applications** or **~/Applications** and open it. Look for the orange **HQ** icon in the menu bar. Start a local Claude Code session to populate the wall.
3. For interactive prompts, choose **⋯ → Connect Claude approvals…**. For plan windows, choose **Connect usage limits…** separately. Start a fresh Claude Code session if it still uses the previous settings.

<details>
<summary><strong>Common questions</strong></summary>

**Why does a card open a folder?** HQ uses session links for recognized Desktop and VS Code extension sessions. For Claude Code running in VS Code’s integrated terminal, HQ can open the workspace folder. You choose the terminal tab.

**Why is usage missing?** The plan meter needs a compatible status line and a new response from Claude Code. Some clients, including Desktop, may omit these numbers. Session activity is inferred from local records and can lag.

**Why does Fit Apps keep asking?** Check **System Settings → Privacy & Security → Accessibility**. If HQ is already listed and the app still prompts, choose **⋯ → Repair Fit apps…** and grant access to the installed copy again. Ad hoc builds can need a fresh grant after an update.

**I already answered in VS Code. Why is the card still in HQ?** Answers given elsewhere clear by themselves within a few seconds, and an approved command clears when it finishes. **Discard** takes any card off HQ straight away. It sends nothing to Claude, so a request you have not answered keeps waiting there.

**How do I update or remove HQ?** For removal, disconnect approvals and usage limits in **⋯** first. For both updates and removal, turn off **Start at login and keep running**, then quit HQ. Replace or remove the app. After an update, reopen HQ and turn login back on if desired. Disconnecting leaves local helper files in `~/.claude/hq/`.

</details>

## Privacy and permissions

HQ reads local session records, including transcript excerpts, tool activity and usage fields. The dashboard and approval bridge work locally without an HQ account or analytics service. Treat the window like a terminal when sharing your screen. Filtering can miss sensitive content.

| Feature | What changes on your Mac |
| --- | --- |
| Session wall | Reads local Claude records. Monitoring works without connecting the approval hook. |
| Approvals | Updates `PermissionRequest` in `~/.claude/settings.json`. Requests travel through a local Unix socket. The existing or bundled HUD can handle requests when HQ is unavailable. |
| Usage limits | Adds or wraps a supported `statusLine` entry. The helper forwards plan numbers and a session identifier. |
| Fit Apps | Uses macOS Accessibility to move and resize other windows. You can disable automatic fitting in **⋯**. |
| Login | On first launch from Applications, HQ sets up a per-user LaunchAgent to start at login and reopen after exit. Use **⋯** to turn it off. |

Read the [security notes](SECURITY.md) before connecting approvals on a shared or managed Mac.

## Build from source

Install the Apple Command Line Tools with `xcode-select --install` if needed. Then run the following in Terminal.

```bash
git clone https://github.com/v4lheru/claude-code-hq-macos.git
cd claude-code-hq-macos
bash build.sh
open -R ".build/Claude Code HQ.app"
```

Finder selects the universal app. Move it into Applications before launching. If you have an Apple Development certificate, use `HQ_SIGN="Apple Development" bash build.sh` for a consistent signing identity across local builds.

### Test and refresh the screenshots

```bash
/usr/bin/python3 -I -B tests/test_bridge.py
/usr/bin/python3 -I -B tests/test_discard.py
bash scripts/screenshots.sh
```

The last command needs a graphical Mac session. It exercises the native views offscreen with [synthetic fixtures](tests/Render.swift) and replaces the images in `docs/images/`. It never captures your desktop.

The [Swift app](Source/) owns the windows, controls and menu bar. The [Python bridge](Resources/bridge.py) discovers sessions and routes requests. [Usage accounting](Resources/telemetry.py) and [hook configuration](Resources/configure.py) live alongside it.

## Contributing

Bug reports and pull requests are welcome. For a session detection bug, include the client, the state you expected and a small fictional example. For UI changes, include a screenshot from the fixture renderer. Run the checks above before submitting a change. Please report security issues [privately](SECURITY.md).

## License

[MIT](LICENSE) © 2026 v4lheru. This is an independent project, unaffiliated with Anthropic.
