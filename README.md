# Brimsy for macOS

An unofficial, native macOS port of [Brimsy](https://github.com/LucasDelcloo/brimsy) by LucasDelcloo, the living notch for Windows with music, timers, tasks and mascots. Brimsy itself is based on [Notchi](https://github.com/NiAlCa/notchi) by NiAlCa. This project is not affiliated with either of them.

![The notch open, with three sessions, with a notice and closed](images/notch.png)

> **Early version (0.1).** All parts are there, but some have hardly been used on a real Mac yet; see [Known problems](#known-problems). There is no download yet, you build it yourself.

## What works

- The four mascots Bolitas, Michi, Pixel and Boo, with their poses and colours.
- AI helpers: Claude Code, Codex and the others connect through the same hooks as on Windows. Each session gets a mascot of its own, up to four side by side, and the Agents page shows what every session is doing, its context, its tokens and the limits of your plan.
- Terminals from Rex: click a session's card and the notch grows into its live terminal, in colour, with scrollback, and you can type in it. Off until you turn it on in Settings under AI helpers; see [Terminals from Rex](#terminals-from-rex).
- Pages: music with lyrics, Pomodoro, water, shelf, tasks and planner, clipboard, device batteries and a calendar.
- The notch sits at the top centre of one display. Closed, it keeps clear of the menu bar items; open, it grows out of the top edge.
- A Settings window with search, five styles including Liquid Glass, sizes from 80 to 160 %, alert sounds and keyboard shortcuts.
- The look of [Rusty Files](https://github.com/gelenmedya/rustyfiles) for Mac, followed live, and files dragged both ways.
- German and English.

![Sessions with their own mascots, in the notch, in a notice and on the Agents page](images/sessions.png)

![A session's Rex terminal in the notch, with sample data](images/terminal.png)

![All pages, with sample data](images/pages.png)

![Five styles and the look of Rusty Files](images/styles.png)

![The Settings window](images/settings.png)

![The four mascots, idle, working and asleep](images/mascots.png)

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

## Terminals from Rex

For sessions that run in the Rex terminal on the same Mac. After you turn it on, a session is matched to its terminal at its next step.

- The notch wraps the terminal to its own width, as the Rex phone app does, in the font size used in Rex. While it is open, the terminal has that size in Rex too; afterwards it gets its old size back.
- Typing starts with a click into the terminal and goes only to the one you see. If the session ends or the connection drops, input is locked at once.
- Cmd+Plus and Cmd+Minus change the font size in the notch, Cmd+0 goes back to the size from Rex.
- Click beside the notch to close it. If Rex or a phone takes the terminal over, the notch follows and says so.
- It uses Rex's local server API, made with Rex 1.0.1. The format of the live data is not documented, so a Rex update may break it.

## Privacy

Brimsy asks for calendar, automation and accessibility access only when you turn on something that needs it. The clipboard page is off until you turn it on, and copies marked as confidential are never kept. Lyrics come from [LRCLIB](https://lrclib.net), only while they are open. The content of Rex terminals and what you type there is never logged or saved, and Brimsy is connected to one only while it is open. Connecting an AI helper adds hooks to its settings file, after a backup; turning it off removes them. Turn the helpers off before you delete the app.

## Known problems

- While music plays, the closed notch makes macOS itself (WindowServer) work noticeably more, because of the moving equaliser.
- Pictures that a Rex terminal showed before you opened it are missing in the notch. Sessions in tmux or screen, or on another Rex server, show only their details.
- Brightness is only shown for built-in and Apple displays, and the Wi-Fi name is not shown, since macOS would ask for your location.
- Caps Lock, and Esc outside a text field, need Accessibility access.
- The replacement for the Windows taskbar is left out, except for the calendar.
- Hardly or not tried on a real Mac yet: one with a real notch, full-screen apps, pressing the shortcuts, Bluetooth batteries, calendar and automation access, sharing a terminal with the Rex app or a phone.
- It does not update itself.

## Licence

[MIT](LICENSE), like Brimsy and Notchi. The licences of the parts it uses are in [upstream/THIRD-PARTY-LICENSES.txt](upstream/THIRD-PARTY-LICENSES.txt); [mediaremote-adapter](app/Vendor/mediaremote-adapter/VERSION.md) is BSD-3-Clause, with one small change so that it ends with the app; [SwiftTerm](app/Vendor/SwiftTerm/VERSION.md) is MIT.
