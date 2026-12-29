# Brimsy for Mac

The community version of [Brimsy](https://github.com/LucasDelcloo/brimsy) for the Mac. Brimsy is the living notch for Windows by LucasDelcloo, with music, timers, tasks and mascots, and is itself based on [Notchi](https://github.com/NiAlCa/notchi) by NiAlCa.

It is agreed with Lucas that the Mac version lives in a repository of its own, and this is it. It is maintained here, not by him: **please report anything wrong with the Mac version [in this repository](https://github.com/keks-maker/brimsy-mac/issues), not to Lucas.**

![Closed with three sessions, open with their cards, and grown into the terminal of one](images/terminal-steps.png)

The notch shows what your AI sessions are doing. Point at it to see them as cards, click one, and its Rex terminal opens right there, ready to type in. The pictures here show sample data.

> **Early version (0.2.0), based on Brimsy 0.11.0.** It is a beta: not everything from Windows is there, see [Differences from Windows](#differences-from-windows), and some of it has hardly been used on a real Mac, see [Known problems](#known-problems).

## Download

You need a Mac with Apple silicon and macOS 26 or newer.

1. Download the zip of the [newest release](https://github.com/keks-maker/brimsy-mac/releases) and open it.
2. Move Brimsy to Applications and start it from there.

The app is signed and notarized by Apple. New versions come with one click, after Brimsy has told you about them.

## Wanted: testers with a real notch

Nobody has run Brimsy on a MacBook with a notch yet. If you have one, [download it](#download), walk through the list in a [Notch test](https://github.com/keks-maker/brimsy-mac/issues/new?template=notch-test.yml) and tell us what you see. A report that everything works helps just as much.

## What it does

### Sessions with their own mascots

![Sessions in the notch, one of them asleep, a notice, and the cards on the Agents page](images/sessions.png)

- Claude Code, Codex and other AI helpers connect through the same hooks as on Windows.
- As on Windows, each session of a helper gets a figure of its own, ten in all, always in the helper's colour. It keeps it in the notch, in notices and on the Agents page. Up to four show side by side (three on Windows).
- Sessions have names: the folder, or the first words of their title when two share a folder, or a number. Under "Session names" you choose Automatic, Always or Never.
- A finished session stays on the Agents page until you quit its helper, so you can go back to it later, and it is still there after Brimsy restarts. With "Keep showing finished sessions" on, it also sleeps in the closed notch. Those that need you come first, then the working ones.
- "Keep showing finished sessions" is in Settings under AI helpers > Connections and is off in a new installation. The pictures of the notch show it on. The choices for figures and names open there below each connected helper.
- The Agents page shows each session's name, what it is doing and its context. A click shows its tokens and the limits of your plan.
- Your own tools can show how far they are, with `--progress 45` and `--detail "Copying photos"`.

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

- **Live:** with scrollback, over a direct connection to Rex, in the colours Rex gives the terminal, light or dark.
- **Size:** the notch wraps the terminal to its own width, as the Rex phone app does. While it is open, the terminal has that size in Rex too; afterwards it gets its old size back, even after a crash.
- **Safe typing:** what you type goes only to the terminal you see. If the session ends or the connection drops, input is locked at once.
- **Shared use:** if Rex or a phone takes the terminal over, the notch follows and says so. A click takes it back.
- **Limits:** it uses Rex's local server API, made with Rex 1.0.1. The format of the live data is not documented, so a Rex update may break it.

### Pages

Music with lyrics, Pomodoro with a timer and a stopwatch, water, shelf, tasks and planner, clipboard with search, device batteries and a calendar. Files on the shelf can be packed into a zip, and text can be copied out of a copied picture. The batteries include Bluetooth mice, keyboards and trackpads, and each AirPod and the case; see [Device batteries](#device-batteries) for what shows when.

![All pages, with sample data](images/pages.png)

### Looks

Five styles including Liquid Glass, sizes from 80 to 160 %, and the look of [Rusty Files](https://github.com/gelenmedya/rustyfiles) for Mac, followed live. Files can be dragged both ways between the two.

![Five styles and the look of Rusty Files](images/styles.png)

All ten mascots come with their poses and colours. Under Mascot > Character in Settings you choose what yours does while you use the Mac. Since 0.11.0 it acts out many more notices, with a controller, an alarm clock, a sleep mask or a coffee.

![The ten mascots, idle, working and asleep](images/mascots.png)

### Made for the Mac

- The notch sits at the top centre of one display. Closed, it keeps clear of the menu bar items; open, it grows out of the top edge.
- A Settings window with search, alert sounds, keyboard shortcuts and start at login.

![The Settings window](images/settings.png)

## How it is built

- `upstream/` is Brimsy 0.11.0 as a git submodule, unmodified. Its `core` crate has no Windows calls, so its logic is used as it is, and so are its page and drawing files.
- `bridge/` is a Rust library that gives Swift access to them.
- `app/` is the Mac app in Swift and AppKit: windows, drawing and the macOS services.
- A workflow checks each new Brimsy release against this code and opens an issue with the result.

## Build

Only if you want to build it yourself. You need an Apple silicon Mac with macOS 26, Xcode, [Rust](https://rustup.rs) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
git clone --recurse-submodules https://github.com/keks-maker/brimsy-mac
cd brimsy-mac/app
xcodegen generate
xcodebuild -project Brimsy.xcodeproj -scheme Brimsy -configuration Release \
  -derivedDataPath ../build/DerivedData build
open ../build/DerivedData/Build/Products/Release/Brimsy.app
```

An app you build is signed ad hoc and does not update itself. To keep permissions such as Accessibility between builds, set your own team and signing identity in `app/project.yml`.

In a clone made without `--recurse-submodules`, run `git submodule update --init` first.

There is no Dock icon: Settings and Quit are in the menu bar icon.

What changed in the Mac version is in the [changelog](CHANGELOG.md).

## Differences from Windows

Compared with Brimsy 0.11.0. If you find a difference that is not listed here, please open an issue.

### Left out on purpose

| What | Why |
| --- | --- |
| Notifications of other apps in the notch, and with them "Don't say it twice" for AI helpers | macOS has no interface for it. The way around it needs access to the whole disk, which does not fit Brimsy's privacy. |
| The taskbar row, also as a bar across the screen, and its panels (Start, search, More, network, sound, battery, notifications), except the calendar; with Start also the sums in its search | They replace the Windows taskbar. The Mac has its menu bar and Control Centre for this. |
| "App notifications" among what Do not disturb keeps away | The Mac version shows no notifications of other apps. |
| Hiding the system's own volume and brightness bar | macOS has no interface for it, so its bar shows next to the one in the notch. |
| Name of the Wi-Fi network in the network notice | macOS would ask for your location. |
| A dot while a program uses the microphone or camera | macOS already shows one in the menu bar. The mascot still looks at a small light for a moment when a program starts using them. |
| The mascot holding a shield when the battery reaches its charge limit | macOS does not tell apps that a charge limit holds the battery. The shield appears when a full battery is plugged in. |
| The ready-made look "Prism" of Liquid Glass | macOS glass has no rainbow effect, so it looks like Standard. |

### Only on the Mac

The switches are off in a new installation. If you used an earlier build, it keeps what it did before.

| What | When you install it | Why |
| --- | --- | --- |
| Terminals from the Rex terminal app in the notch | Off | Answer an AI helper without leaving the notch. It shows the colours Rex gives the terminal; if Rex has given none, it is black with Rex's standard colours, because programs are then told the terminal is dark. |
| Finished sessions also stay, asleep, in the closed notch | Off | You see that there is something to go back to. |

### Works differently

| What | On the Mac | Why |
| --- | --- | --- |
| The Agents page | With two or more sessions, or with a terminal from Rex, every session has a card, and helpers without a session have none. A single session without a terminal from Rex keeps the Windows page while it is working, and also while its program is not known; once it is quiet and its program still runs, it has a card. More cards than fit are on further pages (Windows: six tiles at most, every connected helper has one, and a single one is shown close up). | So that each session and its terminal is one click away. |
| Reset on the mascot page of one AI helper | Brings only that helper back to the mascot for everything (Windows: resets the whole Mascot section) | So that the mascot you chose for everything is not lost. |
| Progress of your own tools (`--progress`, `--detail`) | The bar on a card of the Agents page does not glide to the new value, the line under the mascot does | The cards of the Mac are its own. |
| A session that stays quiet | Keeps its card on the Agents page for as long as its program runs, and still counts when the sessions are named (Windows: goes after 20 minutes). For Cursor, Antigravity, Hermes, Copilot and your own tools, whose program is not known, it goes after 20 minutes. | So that you can still go back to it. |
| Width of the closed notch | Limited by the menu bar items next to it, without Accessibility access to 250 points | It must not cover menus and icons. |
| New versions | Asked from a signed list in this repository and installed with [Sparkle](https://sparkle-project.org): the download has to carry our signature and the same Apple signature as the app in use (Windows: GitHub's release answer and a checksum). A copy you built yourself without a certificate does not update itself. If the app cannot be replaced without an administrator password (a standard account, or installed by another one), "Update" leads to the download page instead. | The Mac has no installer like the Windows one. As root, the app's Apple signature could not be checked before replacing it. |
| Started from Downloads, the Desktop or a disk image | Brimsy says at the start that it belongs in Applications and can open that folder; it moves nothing itself. | macOS runs a fresh download from a temporary place, where updates and the connection to AI helpers do not last. |
| Right-click on the notch | Opens a menu with Settings and Quit, instead of minimal mode or the next screen | It is the quickest way to Settings when the menu bar icon is hidden behind other icons, and there is no Dock icon. |
| Menu of the icon in the menu bar | Only Settings and Quit. Do not disturb, start at login, the mascot, the thin line and locking the notch aside are in Settings, most also as a shortcut (Windows: also in the menu of its tray icon). | The menu is kept short. |
| Several AI sessions at once in the closed notch | Up to four figures side by side (Windows: three), the others as a number | There is room for one more. |
| Removing Brimsy | Turn off the AI helpers and "Start at login" in Settings first, then move the app to the Trash (Windows: the uninstaller does this). | A Mac app has no uninstaller. |
| Settings window | A native macOS window | The Windows window is Windows code, so it was built anew. |
| What's new | Names only what there is on the Mac, from 0.9.3 to 0.11.0, with four tiles of its own choice. A click shows the part of Settings with the row marked; the search does not look into the page. | Much of the Windows page is about things the Mac does not have. |
| Calendar | Shows the events of the macOS calendars, after you allow it | There is no Rusty Files dock calendar to read. |
| Files you download | They land on the shelf only when you switch it on, also in a new installation (Windows: on from the start) | macOS would ask for the Downloads folder right after the first start. |
| Text out of a picture | Read by macOS, on your Mac. The button is on a copied image you select; there is no notice of a snip yet. | Windows' text recognition does not exist on the Mac. |
| Do not disturb | Its groups are switches on the Notifications page | The Settings window is built anew. |
| Music | Read through [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter), or from Music and Spotify with Automation | macOS has no public interface for what is playing. |
| Frosted and Liquid styles | Made with the glass of macOS. The fine controls are Transparency and Edge highlight only, so the ready-made looks differ only in these; Vivid has no stronger colours. The glass is cut to the shape of the notch, so the edge light macOS draws on Liquid Glass shows along the bottom only; sides and corners have the line of the look. | The Windows effects do not exist on the Mac. |
| Fine controls Blur, Edge lens, Edge rainbow, Color and Shadow of the glass styles | Not shown | macOS glass offers no setting for blur, lens, colour split or saturation, and the notch window has no room for a shadow of its own. |
| Glass performance (Smoothness, Blur quality, Freeze when idle) | Not shown | macOS draws the glass itself; Brimsy copies nothing from the screen. |
| Automatic light or dark of the glass styles | Follows the appearance of the Mac | Looking at what is behind would mean recording the screen. |
| Keep out of captures | Some recording apps still show the notch | macOS does not let an app rule this out. |
| An open notch while you take a screenshot | Stays open only with the screenshot tools of macOS; with other screenshot apps it closes as usual. | macOS does not say which window selects an area, so Brimsy looks for the ones of its own tools. |
| Rusty Files | Its look can be followed, chosen under Style; there is no add-on mode | The add-on belongs to the Windows app. |
| Caps Lock notice, and Esc outside a text field | Need Accessibility access | macOS only reports these keys with it. |
| A click on an AI helper's notice | Brings the app or terminal it runs in to the front. The exact window only with Accessibility access and if one title contains the folder; the tab only in Rex. Without such an app (tmux, screen, SSH) the Agents page opens. With Rex terminals in the notch switched on, a notice from a session in Rex opens its terminal in the notch. | Choosing a window or tab of another app needs a permission on the Mac. |
| Downloads on the shelf | macOS asks for the Downloads folder when you switch it on. Safari unpacks some archives by itself; what is left is a folder, which is not added. | macOS protects this folder. Folders are never added, as on Windows. |
| Links in a zip made from the shelf | A link (symbolic link) goes into the zip as a link, also one that lies on the shelf itself. What it points to is not packed. Windows programs may show it as a small file with the path. | A link on the Mac can point anywhere, so following it could pack files you did not choose. (Windows packs what a linked file holds and keeps a linked folder empty.) |
| The mascot noticing the camera and microphone | It watches only while its switch under Character is on, without asking for a permission. For the microphone only programs that use a microphone count, not sound that is played or captured from other apps, and not the listening of Siri and dictation. | macOS tells which programs record; its own listening would count all the time. |
| Coffee at a break, and the camera and microphone light | Missing when the space next to the notch is very narrow | There is only room for the mascot itself, which stays in view. (The closed bar on Windows is never that narrow.) |
| Brightness notice | Only for built-in and Apple displays | macOS does not report it for others. |
| Charging mark of Bluetooth devices | Shown whenever macOS reports it. For Logitech devices connected directly over Bluetooth, Brimsy can ask the device itself: switch on "Charging over Bluetooth" under Device batteries (off by default, the Windows app has no such switch) and allow Bluetooth. Which devices show what is in the table [Device batteries](#device-batteries). | macOS does not report charging for Logitech devices. The question uses Logitech's own protocol, so it does not work for other makers. The permission dialog should not appear unasked. |
| Device connection notices | Mice, keyboards, trackpads and controllers over Bluetooth, and headphones and speakers when the sound moves to them (also by hand, and wired headphones). Devices with their own receiver do not announce themselves. | Sound devices are noticed through the audio output; receivers look like plain USB devices to macOS. |

### Device batteries

| Devices | Battery level | Charging mark |
|---|---|---|
| Apple, for example Magic Trackpad and AirPods | Yes, from macOS | Yes, from macOS |
| Logitech, connected directly over Bluetooth | Yes, from macOS | Only with "Charging over Bluetooth" switched on. Measured with MX Keys and MX Master 3; other models with the same protocol should work but are untested |
| Other makers over Bluetooth | When macOS reports it | When macOS reports it |
| Devices with their own receiver, including Logi Bolt | Not yet | Not yet |

With "Charging over Bluetooth" on, Brimsy only reads the charging state from the Logitech device and changes nothing on it. It does not use Input Monitoring and cannot see what you type. As on Windows, a full device on its cable shows no charging mark. The case of AirPods shows its level only.

### Not there yet

| What | Since Windows version |
| --- | --- |
| Following the system setting for less animation ("Reduce motion" on the Mac) | 0.3.0 |
| Ready-made Pomodoro presets | 0.3.0 |
| Buttons in About for the data folder, the log and reporting a problem | 0.3.0 |
| Batteries of devices with their own receiver, and of a UPS on USB | 0.5.0 |
| Connecting and disconnecting a Bluetooth audio device from the Devices page, its list view, and bringing back a single hidden device (Reset on Device batteries brings all back) | 0.5.0 |
| One AI helper of your choice first in the closed notch when several work at once (there is "One mascot each" and "The last one asked") | 0.3.0 |
| Choosing how long notices stay (AI helpers' notices stay 6 seconds) | 0.8.0 |
| Click an alert sound again to hear its other tunes | 0.9.1 |
| Separate play and pause commands (the Mac sends one toggle) | 0.9.1 |
| A closed notch that is Hidden, with nothing on the screen | 0.9.3 |
| The photo of a snip: the mascot's camera, with edit, save and put on the shelf | 0.9.3 |
| Going to the window an AI helper works in from its card or its mascot (a click on its notice does) | 0.10.0 |
| The notice when an AI helper is nearly full | 0.10.0 |
| Muting the microphone, and its dot | 0.10.0 |
| Switching between players | 0.10.0 |
| Saving settings to a file and loading them | 0.10.0 |
| The tour for new users | 0.10.0 |
| Calendars by iCal address and the notice before an appointment | 0.10.0 |
| The notch following you to another display | 0.10.0 |
| A part of its own in Settings for Shelf, Clipboard and Agents, and a line of explanation for every choice | 0.10.0 |

## Privacy

Brimsy has no account and no analytics. This is everything Brimsy sends off your Mac:

| When | What goes where |
| --- | --- |
| You show lyrics on the Music page (the switch for fetching them is on) | Title, artist, album and length of the song, and the name "Brimsy" with its version, to [LRCLIB](https://lrclib.net). |
| "Ask Claude Code for its limits" is on (off until you turn it on) | While the Agents page or a terminal in the notch is open, every five minutes at most (every minute while it fails), Brimsy runs `claude -p /usage`. Claude Code then contacts Anthropic with your sign-in. It uses no tokens. |
| "Tell me about new versions" is on, under About (on from the start) | Brimsy fetches a small list from this repository at GitHub, soon after the start or waking up and then every 6 hours while it runs. Nothing about you is in the request; as with every request, GitHub sees your IP address, and the name "Brimsy" with its version. |
| You click *Update* | The new version is downloaded from the releases of this repository at GitHub. |
| You click a link | Your browser opens it. |

Everything else stays on the Mac. AI helpers report to Brimsy locally, through hooks that are added to their settings file after a backup; turning a helper off removes them, so do that, and turn off "Start at login", before you delete the app. Rex is reached over its local socket, only while a terminal is open and, with the switch for its terminals off, briefly when you click the notice of a session that runs in Rex. What you see and type there is never logged or saved. Calendar, automation, accessibility, Bluetooth and Downloads folder access are asked only when you turn on something that needs them. With "Charging over Bluetooth" on, Brimsy asks connected Logitech devices for their charging state and nothing else; it never uses Input Monitoring. The clipboard page is off until you turn it on, and copies marked as confidential are never kept.

## Known problems

- If the pointer rests right below the closed notch, it can still open when a notice such as the volume makes it grow.
- While music plays, the closed notch makes macOS itself (WindowServer) work noticeably more, because of the moving equaliser.
- A selection in a Rex terminal can get lost when you change the font size, for example if the same text appears twice.
- Pictures that a Rex terminal showed before you opened it are missing in the notch. Sessions in tmux or screen, or on another Rex server, show only their details.
- Hardly or not tried on a real Mac yet: one with a real notch, full-screen apps, pressing the shortcuts, batteries of devices other than Magic Trackpad, AirPods, MX Keys and MX Master 3, calendar and automation access, sharing a terminal with the Rex app or a phone.

## Licence

[MIT](LICENSE), like Brimsy and Notchi. The licences of the parts it uses are in [upstream/THIRD-PARTY-LICENSES.txt](upstream/THIRD-PARTY-LICENSES.txt); [mediaremote-adapter](app/Vendor/mediaremote-adapter/VERSION.md) is BSD-3-Clause, with one small change so that it ends with the app; [SwiftTerm](app/Vendor/SwiftTerm/VERSION.md) and [Sparkle](app/Vendor/Sparkle/VERSION.md) are MIT.
