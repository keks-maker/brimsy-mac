# Brimsy for Mac

The community version of [Brimsy](https://github.com/LucasDelcloo/brimsy) for the Mac. Brimsy is the living notch for Windows by LucasDelcloo, with music, timers, tasks and mascots, and is itself based on [Notchi](https://github.com/NiAlCa/notchi) by NiAlCa.

It is agreed with Lucas that the Mac version lives in a repository of its own, and this is it. It is maintained here, not by him: **please report anything wrong with the Mac version [in this repository](https://github.com/keks-maker/brimsy-mac/issues), not to Lucas.**

![Closed with three sessions, open with their cards, and grown into the terminal of one](images/terminal-steps.png)

The notch shows what your AI sessions are doing. Point at it to see them as cards, click one, and its Rex terminal opens right there, ready to type in. The pictures here show sample data.

> **Early version (0.1), based on Brimsy 0.9.2.** There is no download yet, you build it yourself. Not everything from Windows is there, see [Differences from Windows](#differences-from-windows), and some of it has hardly been used on a real Mac, see [Known problems](#known-problems).

## Wanted: testers with a real notch

Nobody has run Brimsy on a MacBook with a notch yet. If you have one, [build it](#build), walk through the list in a [Notch test](https://github.com/keks-maker/brimsy-mac/issues/new?template=notch-test.yml) and tell us what you see. A report that everything works helps just as much.

## What it does

### Sessions with their own mascots

![Sessions in the notch, one of them asleep, a notice, and the cards on the Agents page](images/sessions.png)

- Claude Code, Codex and other AI helpers connect through the same hooks as on Windows.
- With "A different mascot for each session" on, each session gets a mascot of its own, up to four side by side, and keeps it in the notch, in notices and on the Agents page.
- A finished session stays on the Agents page until you quit its helper, so you can go back to it later, and it is still there after Brimsy restarts. With "Keep showing finished sessions" on, it also sleeps in the closed notch. Those that need you come first, then the working ones.
- Both switches are in Settings under AI helpers > Connections and are off in a new installation. The pictures show them on.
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

- `upstream/` is Brimsy 0.9.2 as a git submodule, unmodified. Its `core` crate has no Windows calls, so its logic is used as it is, and so are its page and drawing files.
- `bridge/` is a Rust library that gives Swift access to them.
- `app/` is the Mac app in Swift and AppKit: windows, drawing and the macOS services.
- A workflow checks each new Brimsy release against this code and opens an issue with the result.

## Build

You need an Apple silicon Mac with macOS 26, Xcode, [Rust](https://rustup.rs) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
git clone --recurse-submodules https://github.com/keks-maker/brimsy-mac
cd brimsy-mac/app
xcodegen generate
xcodebuild -project Brimsy.xcodeproj -scheme Brimsy -configuration Release \
  -derivedDataPath ../build/DerivedData build
open ../build/DerivedData/Build/Products/Release/Brimsy.app
```

The app is signed ad hoc. To keep permissions such as Accessibility between builds, set your own team and signing identity in `app/project.yml`.

In a clone made without `--recurse-submodules`, run `git submodule update --init` first.

There is no Dock icon: Settings and Quit are in the menu bar icon.

## Differences from Windows

Compared with Brimsy 0.9.2. If you find a difference that is not listed here, please open an issue.

### Left out on purpose

| What | Why |
| --- | --- |
| Notifications of other apps in the notch, and with them "Don't say it twice" for AI helpers | macOS has no interface for it. The way around it needs access to the whole disk, which does not fit Brimsy's privacy. |
| The taskbar row, also as a bar across the screen, and its panels (Start, search, More, network, sound, battery, notifications), except the calendar | They replace the Windows taskbar. The Mac has its menu bar and Control Centre for this. |
| Hiding the system's own volume and brightness bar | macOS has no interface for it, so its bar shows next to the one in the notch. |
| Name of the Wi-Fi network in the network notice | macOS would ask for your location. |
| A dot while a program uses the microphone or camera | macOS already shows one in the menu bar. |

### Only on the Mac

The switches are off in a new installation. If you used an earlier build, it keeps what it did before.

| What | When you install it | Why |
| --- | --- | --- |
| Terminals from the Rex terminal app in the notch | Off | Answer an AI helper without leaving the notch. |
| A mascot for each session instead of each helper | Off | Several sessions of the same helper can be told apart. |
| Finished sessions also stay, asleep, in the closed notch | Off | You see that there is something to go back to. |
| The Agents page has a card for each session, with its folder, instead of one for each helper | Always, on the Agents page | You can tell which project a session works on. |

### Works differently

| What | On the Mac | Why |
| --- | --- | --- |
| A session that stays quiet | Stays on the Agents page while its program runs. For Cursor, Antigravity, Hermes, Copilot and your own tools, whose program is not known, it goes after 20 minutes. | So that you can still go back to it. |
| Width of the closed notch | Limited by the menu bar items next to it, without Accessibility access to 250 points | It must not cover menus and icons. |
| Right-click on the notch | Opens a menu with Settings and Quit, instead of minimal mode or the next screen | There is no tray icon next to it as on Windows, and no Dock icon. |
| Settings window | A native macOS window, in English and German only; the notch itself also speaks Spanish, Dutch and French | The Windows window is Windows code, so it was built anew. |
| Calendar | Shows the events of the macOS calendars, after you allow it | There is no Rusty Files dock calendar to read. |
| Music | Read through [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter), or from Music and Spotify with Automation | macOS has no public interface for what is playing. |
| Frosted and Liquid styles | Made with the glass of macOS | The Windows effects do not exist on the Mac. |
| Keep out of captures | Some recording apps still show the notch | macOS does not let an app rule this out. |
| Rusty Files | Its look can be followed, chosen under Style; there is no add-on mode | The add-on belongs to the Windows app. |
| Caps Lock notice, and Esc outside a text field | Need Accessibility access | macOS only reports these keys with it. |
| Brightness notice | Only for built-in and Apple displays | macOS does not report it for others. |

### Not there yet

| What | Since Windows version |
| --- | --- |
| Following the system setting for less animation ("Reduce motion" on the Mac) | 0.3.0 |
| Ready-made Pomodoro presets | 0.3.0 |
| Finer adjustment of the styles; the Mac has light or dark and see-through for the two glass styles | 0.3.0, more in 0.9.0 |
| Buttons in About for the data folder, the log and reporting a problem | 0.3.0 |
| Looking for new versions and updating with one click | 0.3.0 and 0.4.0 |
| What's new, in About and after an update | 0.4.0 |
| Batteries of devices with their own receiver, and each earbud and the case on its own | 0.5.0 |
| Connecting and disconnecting a Bluetooth audio device from the Devices page, its list view, and bringing back a single hidden device (Reset on Device batteries brings all back) | 0.5.0 |
| Downloads on the shelf | 0.8.0 |
| A click on an AI helper's notice brings its window to the front | 0.8.0 |
| Choosing how long notices stay (AI helpers' notices stay 6 seconds) | 0.8.0 |
| Remember your place | 0.8.0 |
| Connection notices for mice, keyboards and controllers (headphones only) | 0.9.0 |
| Ready-made looks for each style | 0.9.0 |
| Click an alert sound again to hear its other tunes | 0.9.1 |
| Separate play and pause commands (the Mac sends one toggle) | 0.9.1 |

## Privacy

Brimsy has no account, no analytics and no update check. This is everything Brimsy sends off your Mac:

| When | What goes where |
| --- | --- |
| You show lyrics on the Music page (the switch for fetching them is on) | Title, artist, album and length of the song, and the name "Brimsy" with its version, to [LRCLIB](https://lrclib.net). |
| "Ask Claude Code for its limits" is on (off until you turn it on) | While the Agents page or a terminal in the notch is open, every five minutes at most (every minute while it fails), Brimsy runs `claude -p /usage`. Claude Code then contacts Anthropic with your sign-in. It uses no tokens. |
| You click a link | Your browser opens it. |

Everything else stays on the Mac. AI helpers report to Brimsy locally, through hooks that are added to their settings file after a backup; turning a helper off removes them, so do that before you delete the app. Rex is reached over its local socket, only while a terminal is open, and what you see and type there is never logged or saved. Calendar, automation and accessibility access are asked only when you turn on something that needs them. The clipboard page is off until you turn it on, and copies marked as confidential are never kept.

## Known problems

- While music plays, the closed notch makes macOS itself (WindowServer) work noticeably more, because of the moving equaliser.
- A selection in a Rex terminal can get lost when you change the font size, for example if the same text appears twice.
- Pictures that a Rex terminal showed before you opened it are missing in the notch. Sessions in tmux or screen, or on another Rex server, show only their details.
- Hardly or not tried on a real Mac yet: one with a real notch, full-screen apps, pressing the shortcuts, Bluetooth batteries, calendar and automation access, sharing a terminal with the Rex app or a phone.

## Licence

[MIT](LICENSE), like Brimsy and Notchi. The licences of the parts it uses are in [upstream/THIRD-PARTY-LICENSES.txt](upstream/THIRD-PARTY-LICENSES.txt); [mediaremote-adapter](app/Vendor/mediaremote-adapter/VERSION.md) is BSD-3-Clause, with one small change so that it ends with the app; [SwiftTerm](app/Vendor/SwiftTerm/VERSION.md) is MIT.
