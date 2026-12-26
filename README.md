# Brimsy for macOS

An unofficial, native macOS port of [Brimsy](https://github.com/LucasDelcloo/brimsy) by LucasDelcloo, the living notch for Windows with music, timers, tasks and mascots. Brimsy itself is based on [Notchi](https://github.com/NiAlCa/notchi) by NiAlCa. This project is not affiliated with either of them.

![Closed with three sessions, open with their cards, and grown into the terminal of one](images/terminal-steps.png)

The notch shows what your AI sessions are doing. Point at it to see them as cards, click one, and its Rex terminal opens right there, ready to type in. The pictures here show sample data.

> **Early version (0.1).** All parts are there, but some have hardly been used on a real Mac yet; see [Known problems](#known-problems). There is no download yet, you build it yourself.

## What it does

### Sessions with their own mascots

![Sessions in the notch, one of them asleep, a notice, and the cards on the Agents page](images/sessions.png)

- Claude Code, Codex and other AI helpers connect through the same hooks as on Windows.
- Each session gets a mascot of its own, up to four side by side, and keeps it in the notch, in notices and on the Agents page.
- A finished session stays, asleep, until you quit its helper, so you can go back to it later, and it is still there after Brimsy restarts. Those that need you come first, then the working ones. You can turn this off for the closed notch.
- The Agents page shows each session's folder, what it is doing and its context. A click shows its tokens and the limits of your plan.

### Terminals from Rex

New in the Mac version, for sessions that run in the Rex terminal on the same Mac.

1. In Settings, under AI helpers > Connections, turn on the switch for terminals from Rex. It is off until you do.
2. Point at the notch and click a session's card. A session that was already running appears after its next step.
3. Click into the terminal and type. Every key goes there, Esc and Ctrl+C included.
4. Click beside the notch, or the back arrow, to close it.

![The switch for Rex terminals and the mascots of the AI helpers in Settings](images/helpers.png)

| Key, after a click into the terminal | What it does |
| --- | --- |
| Cmd+Plus, Cmd+Minus | Larger or smaller text, from 9 to 24 pt, remembered for all sessions |
| Cmd+0 | Back to the font size from Rex |
| Cmd+C, Cmd+V | Copy the selection, paste |

Drag to select text, double-click for a word, triple-click for a line, Shift-click to extend. Plain clicks still go to the program.

- **Live:** in colour and with scrollback, over a direct connection to Rex.
- **Size:** the notch wraps the terminal to its own width, as the Rex phone app does. While it is open, the terminal has that size in Rex too; afterwards it gets its old size back, even after a crash.
- **Safe typing:** what you type goes only to the terminal you see. If the session ends or the connection drops, input is locked at once.
- **Shared use:** if Rex or a phone takes the terminal over, the notch follows and says so. A click takes it back.
- **Limits:** it uses Rex's local server API, made with Rex 1.0.1. The format of the live data is not documented, so a Rex update may break it.

### Pages

Music with lyrics, Pomodoro, water, shelf, tasks and planner, clipboard, device batteries and a calendar.

![All pages, with sample data](images/pages.png)

### Looks

Five styles including Liquid Glass, sizes from 80 to 160 %, and the look of [Rusty Files](https://github.com/gelenmedya/rustyfiles) for Mac, followed live. Files can be dragged both ways between the two.

![Five styles and the look of Rusty Files](images/styles.png)

The four mascots Bolitas, Michi, Pixel and Boo come with their poses and colours.

![The four mascots, idle, working and asleep](images/mascots.png)

### Made for the Mac

- The notch sits at the top centre of one display. Closed, it keeps clear of the menu bar items; open, it grows out of the top edge.
- A Settings window with search, alert sounds, keyboard shortcuts and start at login.

![The Settings window](images/settings.png)

## How it is built

- `upstream/` is an unmodified copy of Brimsy 0.7.1. Its `core` crate has no Windows calls, so its logic is used as it is.
- `bridge/` is a small Rust library that gives Swift access to `core` and to the drawing code.
- `app/` is the Mac app in Swift and AppKit: windows, drawing and the macOS services.

## Build

You need an Apple silicon Mac with macOS 26, Xcode, [Rust](https://rustup.rs) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
cd app
xcodegen generate
xcodebuild -project Brimsy.xcodeproj -scheme Brimsy -configuration Release \
  -derivedDataPath ../build/DerivedData build
open ../build/DerivedData/Build/Products/Release/Brimsy.app
```

The app is signed ad hoc. To keep permissions such as Accessibility between builds, set your own team and signing identity in `app/project.yml`.

There is no Dock icon: Settings and Quit are in the menu bar icon.

## Privacy

Brimsy asks for calendar, automation and accessibility access only when you turn on something that needs it. The clipboard page is off until you turn it on, and copies marked as confidential are never kept. Lyrics come from [LRCLIB](https://lrclib.net), only while they are open. The content of Rex terminals and what you type there is never logged or saved, and Brimsy is connected to one only while it is open. Connecting an AI helper adds hooks to its settings file, after a backup; turning it off removes them. Turn the helpers off before you delete the app.

## Known problems

- While music plays, the closed notch makes macOS itself (WindowServer) work noticeably more, because of the moving equaliser.
- A selection in a Rex terminal can get lost when you change the font size, for example if the same text appears twice.
- Sessions of Cursor, Antigravity, Hermes, Copilot and your own tools still disappear after 20 minutes without news.
- Pictures that a Rex terminal showed before you opened it are missing in the notch. Sessions in tmux or screen, or on another Rex server, show only their details.
- Brightness is only shown for built-in and Apple displays, and the Wi-Fi name is not shown, since macOS would ask for your location.
- Caps Lock, and Esc outside a text field, need Accessibility access.
- The replacement for the Windows taskbar is left out, except for the calendar.
- Hardly or not tried on a real Mac yet: one with a real notch, full-screen apps, pressing the shortcuts, Bluetooth batteries, calendar and automation access, sharing a terminal with the Rex app or a phone.
- It does not update itself.

## Licence

[MIT](LICENSE), like Brimsy and Notchi. The licences of the parts it uses are in [upstream/THIRD-PARTY-LICENSES.txt](upstream/THIRD-PARTY-LICENSES.txt); [mediaremote-adapter](app/Vendor/mediaremote-adapter/VERSION.md) is BSD-3-Clause, with one small change so that it ends with the app; [SwiftTerm](app/Vendor/SwiftTerm/VERSION.md) is MIT.
