# Brimsy for macOS

An unofficial, native macOS port of [Brimsy](https://github.com/LucasDelcloo/brimsy) by LucasDelcloo, the living notch for Windows with music, timers, tasks and mascots. Brimsy itself is based on [Notchi](https://github.com/NiAlCa/notchi) by NiAlCa. This project is not affiliated with either of them.

![The notch open, with three sessions, with a notice and closed](images/notch.png)

> **Early version (0.1).** It works, but it is not finished; see [Known problems](#known-problems). There is no download yet, you build it yourself.

## What works

- The four mascots Bolitas, Michi, Pixel and Boo, with their poses and colours.
- AI helpers: Claude Code, Codex and the others connect through the same hooks as on Windows. Several sessions line up side by side, and there is an Agents page with context, tokens and limits.
- Pages: music with lyrics, Pomodoro, water, shelf, tasks and planner, clipboard, device batteries and a calendar.
- The notch sits at the top centre of one display. Closed, it keeps clear of the menu bar items; open, it grows out of the top edge.
- German and English.

![All pages, with sample data](images/pages.png)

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

## Privacy

Brimsy asks for calendar, automation and accessibility access only when you turn on something that needs it. The clipboard page is off until you turn it on, and copies marked as confidential are never kept. Lyrics come from [LRCLIB](https://lrclib.net), only while they are open. Connecting an AI helper adds hooks to its settings file, after a backup; turning it off removes them. Turn the helpers off before you delete the app.

## Known problems

- Notices such as volume, headphones or charger often do not appear while the notch is idle.
- Calendar and automation access may be refused without a question.
- A damaged settings file can be overwritten.
- The styles, sounds, shortcuts and the full Settings window of the original are still missing.
- Macs with a real notch are untested.

## Licence

[MIT](LICENSE), like Brimsy and Notchi. The licences of the parts it uses are in [upstream/THIRD-PARTY-LICENSES.txt](upstream/THIRD-PARTY-LICENSES.txt); [mediaremote-adapter](app/Vendor/mediaremote-adapter/VERSION.md) is BSD-3-Clause.
