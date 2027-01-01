<p align="center">
  <img src="docs/icon.svg" width="128" alt="Psiu icon">
</p>

<h1 align="center">Psiu</h1>

<p align="center">
  <a href="https://github.com/jaimebrolesi/psiu/actions/workflows/build.yml"><img src="https://github.com/jaimebrolesi/psiu/actions/workflows/build.yml/badge.svg" alt="Build"></a>
</p>

<p align="center">
  A tiny robot in your Mac's notch that tells you when Claude Code needs you.<br>
  <a href="https://jaimebrolesi.github.io/psiu/">Website</a> · <a href="README.pt-BR.md">Leia em português</a>
</p>

<p align="center">
  <img src="docs/hero.svg" width="820" alt="Psiu in the notch changing between working, needs you, done and sleeping">
</p>

*"Psiu!"* is how Brazilians say *"psst!"*: the little sound you make to get someone's attention. That is all Psiu does.

## Why

You give Claude Code a long task, switch to the browser or a meeting, and forget to come back. Twenty minutes later you find it has been waiting for a permission since minute two. Psiu sits in the notch, shows at a glance what every session is doing, and calls you, with a color and a sound, when a session finishes or needs you.

<p align="center">
  <img src="docs/demo-en.gif" width="820" alt="Psiu running: a session works, asks for permission, finishes, and the notch opens into the panel">
</p>

## What the robot shows

<p align="center">
  <img src="docs/gestures.svg" width="900" alt="The ten robot states">
</p>

| | State | What it means | Sound |
|---|---|---|---|
| 1 | **Blue, eyes scanning** | Claude is working | none |
| 2 | **Blue, peeking from the notch** | The turn ended, but shells, monitors or subagents are still running in the background: Psiu hides in the notch and peeks out now and then | none |
| 3 | **Purple, tired eyes** | A working session is above 80% of its context, close to being compacted | none |
| 4 | **Yellow, eyes and "!" alternating** | Claude needs you: a permission or a question. When you answer, Psiu breathes out with relief | right away, then every 2 minutes; after 10 minutes Psiu panics |
| 5 | **Red, eyes on fire** | Waiting for you for over 10 minutes | Sosumi every minute |
| 6 | **Burnt, X eyes and smoke** | Waiting for over 30 minutes | none (it shakes off the soot in a cloud of smoke when you finally answer) |
| 7 | **Green, smiling** | Finished | after 3 seconds, plus one reminder after 3 minutes if you have not looked |
| 8 | **Green with a purple headband** | Finished, but the session was compacted along the way: time to clear it | same as done |
| 9 | **Dim green, half-closed eyes** | Idle, and you have already seen it | none |
| 10 | **Gray, "Z z" eyes** | No Claude Code session open | none |

With several sessions open, the robot shows the most urgent one: yellow beats blue, blue beats green.

You have seen a finished session once you open the panel or bring its terminal tab to the front.

The number next to the robot is how much of your 5-hour plan window you have used.

## One little dot

<p align="center">
  <img src="docs/dots.svg" width="300" alt="Green dot on the robot's head">
</p>

**Green dot**: another session finished and you have not seen it, while the robot is busy showing something more urgent. It only appears when it tells you something the robot is not already showing. It sits on the corner of the robot's head, like a notification badge, so the notch never has to grow for it.

## The panel

Hover over the notch and it swells a little, with Psiu. Click it and it stretches into a wide panel, with your limits, your sessions and your day side by side. Click it again, or anywhere else, to close it.

<p align="center">
  <img src="docs/panel-en.svg" width="760" alt="The notch stretching into the wide panel">
</p>

- **5-hour window and week**, with when they reset. Based on the last hour, Psiu tells you if your current pace runs out the 5-hour window before it resets.
- **Every session**, those waiting for you on top and then the newest, with its state, a one-line summary of what it finished or what it is asking for, and its context usage (purple above 80%, even for a session that is idle). Click a session to bring its terminal window to the front (Terminal and iTerm jump to the exact tab; VS Code, Cursor and others bring the app forward). Clicking a session that waits for you also tells Psiu you went to answer it: Claude Code doesn't say when you approve a permission, only when the tool ends, so the click turns it blue, with a sigh of relief, until the next event.
- **Compacted sessions** get a "compacted Nx" tag, and once they finish, a tip to clear the session (`/clear`) before your next prompt.
- **Today**: how long agents worked, how long they waited for you, and your average response time, plus the last 7 days, and how many Psius burnt out waiting for you. A small, honest mirror.

Past four sessions, the list scrolls, and a fade at its bottom shows there is more.

The installed version shows at the bottom of the panel; click it to open that version's release page.

Right-click the robot for: **Show on** (pick which displays), **Mute sounds**, **Test sounds**, **Quit Psiu** and **Uninstall Psiu…**.

On displays without a notch, like an external monitor, Psiu draws a notch of the same size at the top of the screen.

## Install

1. Download `Psiu.dmg` from the [latest release](https://github.com/jaimebrolesi/psiu/releases/latest). To check the download, compare `shasum -a 256 Psiu.dmg` with `Psiu.dmg.sha256` from the same release.
2. Open it and drag Psiu into Applications.

<p align="center">
  <img src="docs/dmg.svg" width="560" alt="Psiu installer window">
</p>

3. Open Psiu from Applications. Psiu is not notarized by Apple, so the first time macOS will block it. Go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.
4. Psiu asks to connect to Claude Code. Click **Connect**: it adds its hooks and status line to `~/.claude/settings.json` (keeping a backup of your original file) and registers itself to open at login.
5. Restart any Claude Code sessions that were already open.

Requirements: macOS 14 (Sonoma) or later, on Apple silicon or Intel, and Claude Code. The plan usage numbers need a Claude Pro or Max subscription.

> Psiu speaks English, or Brazilian Portuguese when that is your Mac's language.

## Build from source

```bash
xcode-select --install   # once, for the Swift compiler
bash build-dmg.sh         # builds build/Psiu.app and Psiu.dmg in this folder
```

It is a Swift package with no dependencies: `Sources/PsiuCore` has the logic (hooks, status line, installer and the rules behind the robot) and `Sources/Psiu` the app on screen. `bash test.sh` runs the unit tests and checks the built app.

## How it works

Psiu builds on the official Claude Code extension points, plus one small note of its own:

- **Hooks** tell it when a session starts, receives a prompt, uses a tool, asks for permission, is compacted, is interrupted, finishes or ends. Psiu writes each session's state to `~/.psiu/sessions`.
- The **status line** gives it each session's context usage and your plan limits.
- The app reads those files twice a second and draws the robot.
- When you move a conversation to the background (`←` or `/background`), Claude Code continues it in a new session, outside your terminal. To show it once, and to know which terminal to bring forward, Psiu reads the small note Claude Code keeps about each of its processes in `~/.claude/sessions`. It isn't a documented file: if it changes, both sessions show.

Your previous status line keeps working: Psiu runs it and shows its output.

**Privacy.** Psiu never connects to the internet, never reads passwords or tokens, and keeps everything in `~/.psiu` on your Mac. The only setting it changes is `~/.claude/settings.json`, with a backup.

## Uninstall

Right-click the robot → **Uninstall Psiu…**. It removes its hooks and status line (your previous status line comes back) and removes itself from login items. Then drag Psiu from Applications to the Trash.

## Limitations

- Only **Claude Code**. The Claude apps and claude.ai do not expose session state.
- The plan numbers update whenever a Claude Code session gets a response. Claude Code does not expose per-model limits.
- A background session that no terminal is showing has no window of its own: clicking it brings forward the terminal where Claude Code is open. If there is none, nothing opens.
- If you stop a background task while Claude is idle, no event fires, and the robot stays in "background" until the session's next event.

## License

The code is under the [MIT License](LICENSE): use it, change it, ship it. The **Psiu name, the robot character and the icon** are not part of the MIT license and remain mine; if you publish a fork, please give it your own name and character. See [LICENSE-ASSETS.md](LICENSE-ASSETS.md).

Made by [Jaime Brolesi](https://www.linkedin.com/in/jaimebrolesi), with Claude.
