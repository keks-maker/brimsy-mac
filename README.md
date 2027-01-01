# Brimsy for Mac

The community version of [Brimsy](https://github.com/LucasDelcloo/brimsy) for the Mac. Brimsy is the living notch for Windows by LucasDelcloo, with music, timers, tasks and mascots, and is itself based on [Notchi](https://github.com/NiAlCa/notchi) by NiAlCa.

It is agreed with Lucas that the Mac version lives in a repository of its own, and this is it. It is maintained here, not by him: **please report anything wrong with the Mac version [in this repository](https://github.com/keks-maker/brimsy-mac/issues), not to Lucas.**

![Closed with three sessions, open with their cards, and grown into the terminal of one](images/terminal-steps.png)

The notch shows what your AI sessions are doing. Point at it to see them as cards, click one, and its Rex terminal opens right there, ready to type in. The pictures here show sample data.

> **Early version.** The download is 0.2.0, a beta, based on Brimsy 0.11.0. The code in this repository already follows Brimsy 0.11.3, and this page describes the code: what the [changelog](CHANGELOG.md) lists as not in a download yet is not in 0.2.0. Not everything from Windows is there, see [Differences from Windows](#differences-from-windows), and some of it has hardly been used on a real Mac, see [Known problems](#known-problems).

Brimsy for Mac speaks English, German, Spanish, Dutch, French and Simplified Chinese; it starts in the language of your Mac.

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
2. Point at the notch and click a session's card, or click its mascot in the closed notch. A session that was already running appears after its next step.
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

Music with lyrics, Pomodoro with a timer and a stopwatch, water, shelf, tasks and planner, clipboard with search, device batteries and a calendar. Files on the shelf can be packed into a zip, and text can be copied out of a copied picture. The calendar shows the events of your macOS calendars and of iCal addresses you add. The batteries include Bluetooth mice, keyboards and trackpads, and each AirPod and the case; see [Device batteries](#device-batteries) for what shows when.

Also in the closed notch and around it:

- A notice before an appointment.
- A photo of every screenshot that macOS saves as a file, with buttons for the shelf, editing and the text in it (off until you switch it on).
- A dot while a program uses the microphone; a click or your own shortcut mutes it.
- Switching between players when more than one is open.
- A notice when an AI helper is nearly full, and a click on its mascot goes to its session.
- A short tour for new users, and your settings saved to a file and loaded again, also from and to Windows.

![All pages, with sample data](images/pages.png)

### Looks

Five styles including Liquid Glass, sizes from 80 to 160 %, and the look of [Rusty Files](https://github.com/gelenmedya/rustyfiles) for Mac, followed live. Files can be dragged both ways between the two.

![Five styles and the look of Rusty Files](images/styles.png)

All ten mascots come with their poses and colours. Under Mascot > Character in Settings you choose what yours does while you use the Mac. Since 0.11.0 it acts out many more notices, with a controller, an alarm clock, a sleep mask or a coffee.

![The ten mascots, idle, working and asleep](images/mascots.png)

### Made for the Mac

- The notch sits at the top centre of one display, which you choose, or it follows the display where you work or where the mouse is. It can also hide until you need it. Closed, it keeps clear of the menu bar items; open, it grows out of the top edge.
- A Settings window with search, alert sounds, keyboard shortcuts and start at login.

![The Settings window](images/settings.png)

## How it is built

- `upstream/` is Brimsy 0.11.3 as a git submodule, unmodified. Its `core` crate has no Windows calls, so its logic is used as it is, and so are its page and drawing files.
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

Compared with Brimsy 0.11.3. If you find a difference that is not listed here, please open an issue.

### Left out on purpose

| What | Why |
| --- | --- |
| Num Lock and airplane mode in the notch, with their switches and animations | The Mac has neither. |
| *Battery health* (how much of a laptop's battery is left, with *Full report*) | It is a button in the battery panel of the taskbar row, which the Mac does not have. macOS shows the battery's health in System Settings. |
| Notifications of other apps in the notch, and with them "Don't say it twice" for AI helpers | macOS has no interface for it. The way around it needs access to the whole disk, which does not fit Brimsy's privacy. |
| The taskbar row, also as a bar across the screen, and its panels (Start, search, More, network, sound, battery, notifications), except the calendar; with Start also the sums in its search | They replace the Windows taskbar. The Mac has its menu bar and Control Centre for this. |
| "App notifications" among what Do not disturb keeps away | The Mac version shows no notifications of other apps. |
| Hiding the system's own volume and brightness bar | macOS has no interface for it, so its bar shows next to the one in the notch. |
| Name of the Wi-Fi network in the network notice | macOS would ask for your location. |
| A green dot while a program uses the camera | macOS already shows one in the menu bar. The mascot still looks at a small light for a moment when a program starts using it. The microphone has its dot, because a click on it mutes. |
| The mascot holding a shield when the battery reaches its charge limit | macOS does not tell apps that a charge limit holds the battery. The shield appears when a full battery is plugged in. |
| The button for the log folder in About | Brimsy on the Mac writes no log file. |
| The alert sound "Windows" | It is the reminder sound of Windows. A settings file from Windows with it stays silent on the Mac until you choose another. |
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
| German wording | Many setting names and explanations are worded differently (for example "Notch kurz wegschieben" instead of "Beiseite"), "Notch" is feminine ("die Notch"), and a few such sentences from `core` are replaced while drawing. For these, English and the other languages are unchanged. | Users could not tell what several settings do, and "die Notch" is the usual German gender. |
| The explanations of the closed song and its "What's new" tile | In every language they say that title and artist disappear while a mascot stands beside them, for example while an AI helper works (also with "Title only"). The behaviour is that of Windows. | The Windows wording does not say so, and the song seemed to be missing. |
| The explanation next to Lyrics | In every language it says what is sent to LRCLIB, without calling that the only thing Brimsy sends over the internet. | It is not the only thing: Brimsy also asks GitHub for new versions and loads calendars added by iCal address. |
| A Pomodoro restarted in full screen or during Do not disturb | One that ends there and is restarted there stays silent afterwards. On Windows it is still reported. | The notice would be about a round that has already been replaced. |
| The Agents page | With two or more sessions, or with a terminal from Rex, every session has a card, and helpers without a session have none. A single session without a terminal from Rex keeps the Windows page while it is working, and also while its program is not known; once it is quiet and its program still runs, it has a card. More cards than fit are on further pages (Windows: six tiles at most, every connected helper has one, and a single one is shown close up). | So that each session and its terminal is one click away. |
| Reset on the mascot page of one AI helper | Brings only that helper back to the mascot for everything (Windows: resets the whole Mascot section) | So that the mascot you chose for everything is not lost. |
| Progress of your own tools (`--progress`, `--detail`) | The bar on a card of the Agents page does not glide to the new value, the line under the mascot does | The cards of the Mac are its own. |
| A session that stays quiet | Keeps its card on the Agents page for as long as its program runs, and still counts when the sessions are named (Windows: goes after 20 minutes). For Cursor, Antigravity, Hermes, Copilot and your own tools, whose program is not known, it goes after 20 minutes. | So that you can still go back to it. |
| Width of the closed notch | Limited by the menu bar items next to it, without Accessibility access to 250 points | It must not cover menus and icons. |
| New versions | Asked from a signed list in this repository and installed with [Sparkle](https://sparkle-project.org): the download has to carry our signature and the same Apple signature as the app in use (Windows: GitHub's release answer and a checksum). A copy you built yourself without a certificate does not update itself. If the app cannot be replaced without an administrator password (a standard account, or installed by another one), "Update" leads to the download page instead. | The Mac has no installer like the Windows one. As root, the app's Apple signature could not be checked before replacing it. |
| Started from Downloads, the Desktop or a disk image | Brimsy says at the start that it belongs in Applications and can open that folder; it moves nothing itself. | macOS runs a fresh download from a temporary place, where updates and the connection to AI helpers do not last. |
| A place to drop a file that comes out while you drag it | Comes out for a real file dragged from any app (Windows: from Explorer, Rusty Files and other file managers). File promises, such as attachments out of some apps, are not recognised, and dragging text or a window does nothing. Brimsy only looks whether what is in the air is a file, without asking for a new permission. | macOS tells what kind of thing is dragged, Windows does not. |
| A closed notch that is Hidden | Clicks at the top edge go through to what is behind until the notch comes out; the strip itself takes them only with "Only on click" (Windows: the strip of 3 pixels always takes them). Beside a real notch the strip is the notch itself and takes clicks with any setting. While a file is dragged to the edge, the notch takes it. Beside a real notch, pointing at the notch itself brings it out. | Nothing invisible should swallow a click, and the real notch is the place to point at. |
| "Where you work" | The display of the front window of the app in use, looked at when you change app or desktop and when you let go of the mouse button. A window moved to another display with the keyboard alone is noticed at the next of these (Windows: at once). | Watching windows themselves needs Accessibility access, which Brimsy does not ask for here. |
| "Where the mouse is" and "Where you work" | Chosen in the same list as the display (Windows: a second choice under the map of the displays). There is no full-width bar that would keep the notch on the main display. | The Settings window is built anew, and the Mac has no taskbar row. |
| Right-click on the notch | Opens a menu with Settings and Quit, instead of minimal mode or the next screen | It is the quickest way to Settings when the menu bar icon is hidden behind other icons, and there is no Dock icon. |
| Menu of the icon in the menu bar | Only Settings and Quit. Do not disturb, start at login, the mascot, the thin line and locking the notch aside are in Settings, most also as a shortcut (Windows: also in the menu of its tray icon). | The menu is kept short. |
| Several AI sessions at once in the closed notch | Up to four figures side by side (Windows: three), the others as a number | There is room for one more. |
| AI helpers beside the song | Up to four figures, resting ones included. A click on a figure goes to its session, and pointing anywhere in that part keeps the notch closed. Beside a real notch there is no song in the wings to stand beside, so the helpers take them. | The Mac row holds one figure more than the Windows one, and a real notch leaves no room in the middle. |
| The settings file | Works with Windows files in both directions. In addition to what stays on a PC, what needs a permission or belongs to this Mac stays: the Rex terminals, calendar, control of Music and Spotify, reading copies and charging over Bluetooth. A file never switches on "Files you download". The Mac adds whether finished sessions stay, which Windows ignores. | Loading a file must not make macOS ask for anything. |
| Removing Brimsy | Turn off the AI helpers and "Start at login" in Settings first, then move the app to the Trash (Windows: the uninstaller does this). | A Mac app has no uninstaller. |
| Settings window | A native macOS window | The Windows window is Windows code, so it was built anew. |
| What's new | Names only what there is on the Mac, from 0.9.3 to 0.11.3; of the four tiles, "Every session has its figure" takes the place of the taskbar one. It is a page below "About Brimsy", opened by a row there. A click shows the part of Settings with the row marked; the search does not look into the page. The Windows point that notification settings have parts of their own is left out: on the Mac they are together under "Notifications". | Much of the Windows page is about things the Mac does not have. |
| Calendar | Shows the events of the macOS calendars (after you allow it) and of the iCal addresses you add, each event once. The notice before an appointment covers both; events that macOS marks as cancelled give none. | There is no Rusty Files dock calendar to read; the macOS calendars are there instead. |
| Fetching a calendar address | The request names only "Brimsy" (Windows: also its version and "Windows") | Nothing about the Mac needs to be sent. |
| Keeping a calendar address | The list of addresses and the last copies are encrypted with a key kept in your login Keychain (Windows: encrypted for your Windows user). The Keychain is only asked once there is an address. If access is denied, the settings say so and nothing is changed or deleted; restart to try again | The Mac has no Windows data protection. |
| Files you download | They land on the shelf only when you switch it on, also in a new installation (Windows: on from the start) | macOS would ask for the Downloads folder right after the first start. |
| A photo of every snip | For screenshots that macOS saves as a file in the folder chosen under ⇧⌘5 (the Desktop unless you choose another), also ones made by other apps that mark their files the same way. A screenshot that only goes to the clipboard (with Control, or many screenshot apps) brings no notice. It appears as soon as the file is there; Brimsy learns that from the file events of that folder, not from Spotlight. With macOS's floating preview on (the default), macOS saves the file only once the preview is gone, a few seconds after the shot: the notice cannot come earlier, and the settings say how to turn the preview off (Brimsy only reads that setting). Every file is announced once: a copy of it, a saved edit or a second screenshot that is identical to the byte brings no second notice. If your Desktop is kept in iCloud, a screenshot just taken on another Mac can be announced here too. | macOS does not say which app put a picture on the clipboard, so a screenshot there cannot be told from any copied picture, and a synced file does not say which Mac made it. |
| The switch "A photo of every snip" | Off until you switch it on. It needs neither the Clipboard page nor "Read what you copy" (Windows: the notice belongs to the clipboard). Without that page or its images, the copy for the preview and "copy text" exists only while the notice is up, is not saved in the history and is deleted afterwards. macOS asks for the folder if it is a protected one, such as the Desktop; if you later choose another such folder under ⇧⌘5, the settings say so and macOS asks when you click there (Windows: on from the start). | Without that access macOS leaves the screenshots out without a word, and no question should appear out of nowhere. |
| The buttons of that photo | The notice says "Saved" at once, because the screenshot already is a file, and names the folder it is in; its size appears once you put it on the shelf or copy its text (Windows: the size until it is saved). "To the shelf" puts that file itself on the shelf, "Edit" opens it in your default app for pictures; if the file is gone by then, the notice says so instead, and "Save" writes the kept copy back where the file was (for a screenshot over 40 MB only the scaled-down copy; the notice then says "Scaled down" and gives its real size). With "Read what you copy" off, the Clipboard page still offers to turn it on and shows these photos behind "Images". A copy is kept among the copied pictures, a scaled-down one for screenshots over 40 MB (Windows: copies it into Screenshots, edits in the Snipping Tool). | No second copy of your screenshot should lie around in another place, and an edit of a copy in the cache would be lost. |
| Text out of a picture | Read by macOS, on your Mac. | Windows' text recognition does not exist on the Mac. |
| Do not disturb | Its groups are switches that are always shown (Windows: folded out below the main switch) | The Settings window is built anew. |
| Pages in Settings | One entry "Pages" lists the pages of the notch with order and switches; a click on a page opens its settings, with the calendar listed below. A page's switch is only in this list, also for Devices and Agents (Windows: a section "Order and visibility" and one per page). | Twelve entries in the sidebar were hard to take in, and two switches appeared twice. |
| Sidebar of the Settings window | Eleven entries without groups: General, Open and close, Look, Closed notch, Mascot, Pages, Notifications, Mac and devices, AI helpers, Shortcuts and About Brimsy, with "What's new" below About; on "Closed notch" the choice between normal, minimal and hidden is called "Shape" (Windows: groups with sections, only the group of the open page unfolded) | With one group open at a time, pages were hard to find and switching between them felt restless; eleven entries fit without scrolling. |
| Order of the pages | Moved with the arrows only (Windows: also by dragging) | The Settings window is built anew. |
| Parts of Settings that differ | Sorted by what you want to change rather than as on Windows. General holds start at login, language, display, menu bar and the settings file; Open and close also what moves the notch aside (its shortcut is recorded there only) and hiding it; Closed notch its form, battery, date and time, and what it shows while music plays (song, equalizer and video thumbnail are there only); Notifications Do not disturb, how long notices stay, their sound and breaks; Mac and devices the notices of the Mac, volume and keys and the snip photo; AI helpers the connections and their notices. No taskbar and no app notifications. The search also finds the former names. Switches that exist only on the Mac are marked "Mac only". | So that each thing is in one place and found without knowing the Windows layout. The taskbar row and app notifications are not on the Mac. |
| Reset in Settings | Brings back what the open entry shows (Windows: what its section holds). General resets only the display of the notch; AI helpers resets what the helpers report and finished sessions; Shortcuts leaves the shortcut that moves the notch aside, which Open and close resets. | The entries are sorted differently than the Windows sections. |
| Search in Settings | The hits appear with their switches and can be used right there; the arrow on a row, or the name of the part, goes to its page and marks it (Windows: a list of hits, a click goes there) | The Mac window shows the rows themselves while you type. |
| Reading device batteries | One switch, that of Devices in the list of pages, turns the page and the reading on (Windows: two switches) | Batteries are read for the page only. |
| Report a problem | Opens the new-issue page of this repository, without filling anything in (Windows: the issues of Brimsy's repository) | Problems of the Mac version belong here. |
| Music | Read through [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter), or from Music and Spotify with Automation | macOS has no public interface for what is playing. |
| Switching between players | A player without an app name is offered as "another player" in the tooltip. A click only changes what the Music page shows, as on Windows. When you then press a button for a player that is not the one macOS has elected, Brimsy makes it the elected one for a moment, sends the command and lets go. macOS may go on treating that player as the current one, so the media keys of the keyboard and Control Centre can follow it until another player starts. Without mediaremote-adapter (Music and Spotify with Automation only), or if macOS refuses twice in a row, there is no switching and Brimsy shows what macOS reports. | macOS ignores the player a command is addressed to and gives it to the elected one. |
| App icons | Cut to their visible part and reduced once to the pixels they are drawn in; small drawings on a plain tile are not enlarged as on Windows. | Mac icons are designed as tiles and would lose their shape. |
| The button to the player's window | Brings the app of the player to the front, not a particular window or tab of it. | macOS only says which app is playing. |
| The picture of a video after a change of browser window | Stays until the browser sends the new one; two windows with the same title cannot be told apart. | macOS reports one player per app, without the window. |
| Tooltips | Dark with light text in every style (Windows 0.11.2: in the light style, and on light glass, the text takes the dark ink and the box looks empty). | The words could not be read. |
| Frosted and Liquid styles | Made with the glass of macOS. The fine controls are Transparency and Edge highlight only, so the ready-made looks differ only in these; Vivid has no stronger colours. The glass is cut to the shape of the notch, so the edge light macOS draws on Liquid Glass shows along the bottom only; sides and corners have the line of the look. | The Windows effects do not exist on the Mac. |
| Fine controls Blur, Edge lens, Edge rainbow, Color and Shadow of the glass styles | Not shown | macOS glass offers no setting for blur, lens, colour split or saturation, and the notch window has no room for a shadow of its own. |
| Glass performance (Smoothness, Blur quality, Freeze when idle) | Not shown | macOS draws the glass itself; Brimsy copies nothing from the screen. |
| Automatic light or dark of the glass styles | Follows the appearance of the Mac | Looking at what is behind would mean recording the screen. |
| Keep out of captures | Some recording apps still show the notch | macOS does not let an app rule this out. |
| An open notch while you take a screenshot | Stays open only with the screenshot tools of macOS; with other screenshot apps it closes as usual. | macOS does not say which window selects an area, so Brimsy looks for the ones of its own tools. |
| Rusty Files | Its look can be followed, chosen under Look; there is no add-on mode | The add-on belongs to the Windows app. |
| Caps Lock notice, and Esc outside a text field | Need Accessibility access | macOS only reports these keys with it. |
| A click on an AI helper's notice | Brings the app or terminal it runs in to the front; in the Claude and Codex apps it also asks for that conversation. The exact window only with Accessibility access and if one title contains the folder; the tab only in Rex. Without such an app (tmux, screen, SSH) the Agents page opens. With Rex terminals in the notch switched on, a notice from a session in Rex opens its terminal in the notch. | Choosing a window or tab of another app needs a permission on the Mac. |
| Going to an AI helper's window from its card or its mascot | The button and the click work only where that very session's window or conversation is known (Windows: also when only the helper's app is open). The same limits as for a notice apply: with several windows of one app, the right one only as described above. With Rex terminals in the notch switched on, a click on the mascot of a session in Rex opens its terminal in the notch; the button on the card goes to Rex. | So that a click never leads to another session. |
| Clicking a working mascot in the closed notch | Only the mascot itself leads to its session (Windows: with one mascot, anywhere on the closed notch) | The rest of the notch keeps behaving as before. |
| Pointing at a working mascot in the closed notch | Moving onto the mascot from elsewhere on the notch also stops it from opening for a moment (Windows: only entering the notch on it does), and while the mouse button is held on the mascot it stays and the notch stays closed (Windows: it can leave and the notch open) | Only the mascot itself leads to its session, so the pointer often reaches it from beside it and must have time to click. |
| Downloads on the shelf | macOS asks for the Downloads folder when you switch it on. Safari unpacks some archives by itself; what is left is a folder, which is not added. | macOS protects this folder. Folders are never added, as on Windows. |
| Links in a zip made from the shelf | A link (symbolic link) goes into the zip as a link, also one that lies on the shelf itself. What it points to is not packed. Windows programs may show it as a small file with the path. | A link on the Mac can point anywhere, so following it could pack files you did not choose. (Windows packs what a linked file holds and keeps a linked folder empty.) |
| The mascot noticing the camera and microphone | It watches only while the microphone's dot or its switch under Character is on, without asking for a permission. For the microphone only programs that use a microphone count, not sound that is played or captured from other apps, and not the listening of Siri and dictation. | macOS tells which programs record; its own listening would count all the time. |
| The microphone's dot | Appears for the same programs as the mascot's notice (not for Siri and dictation). Beside a real notch it sits right of the notch, under the equalizer or battery, and also stays while a mascot is out on the left. | macOS has its own way to tell which programs record. |
| Muting the microphone | Mutes the one input device macOS uses (Windows: the default device and the one for calls). A device without a mute switch stays as it is and the notice says "Microphone on"; Brimsy does not turn its input level down instead. As on Windows, a program that picked another microphone is not muted, and quitting Brimsy leaves the microphone as it is. | On many devices the lowest input level is not silence, call apps move the level by themselves, and a remembered level could get lost. |
| The microphone key of a keyboard | Mac keyboards have none and Brimsy does not handle one; the notice still appears when a key or a program switches the device's own mute. | Reading other keys needs a permission. |
| A reminder and the notice at the end of the timer or a phase | When the Pomodoro or timer ends while a reminder (water, task, appointment, move break, the login question, the tour greeting) is showing, it rings on time and its notice with the buttons appears after the reminder is gone; other notices that waited (network, download, helper) follow it. Opening the notch counts the notice as seen. A reminder you open the notch over (click, shortcut, dragging files) comes back after closing, without a second sound; clicking an appointment opens the calendar on its day and counts as seen. A move break or the login question also comes back after full screen or Do Not Disturb. The drop place that comes out while you drag a file covers no reminder for good: a standing one, or a timer or phase that ends during the drag, appears once the drag is over; only if the Pomodoro's notice is standing and the timer ends during the drag, the timer's notice alone comes back, not both. (Windows shows the end notice over the reminder at once, and counts a reminder you open over as seen, a move break or the login question also when full screen hides it; behind the drop place its notices run out unseen.) | A message is never covered halfway, and its buttons stay within reach. |
| Coffee at a break, and the camera and microphone light | Missing when the space next to the notch is very narrow | There is only room for the mascot itself, which stays in view. (The closed bar on Windows is never that narrow.) |
| Brightness notice | Only for built-in and Apple displays | macOS does not report it for others. |
| Charging mark of Bluetooth devices | Shown whenever macOS reports it. For Logitech devices connected directly over Bluetooth, Brimsy can ask the device itself: switch on "Charging over Bluetooth" under Pages, Devices (off by default, the Windows app has no such switch) and allow Bluetooth. Which devices show what is in the table [Device batteries](#device-batteries). | macOS does not report charging for Logitech devices. The question uses Logitech's own protocol, so it does not work for other makers. The permission dialog should not appear unasked. |
| The tour for new users: steps | Without the taskbar row step. The mascot shows the Mac keys (⇧⌘4 for a snip, ⌘ and click for several) and says "Mac", "Start at login?". | The Mac has its menu bar, and the keys differ. |
| The tour: the gear | Clicking the gear (or opening Settings) ends the Settings step; "That's it!" waits for the next time the notch opens (Windows: a guide goes on in the Settings window). | The guide is not built yet, and the Settings window closes the notch. |
| The tour: a real screenshot | Counts only with "A photo of every snip" on and saved as a file; otherwise the mascot says it shows you itself. | The tour switches nothing on and asks for no permission. |
| The tour: two fingers | The swipe lessons appear when the Mac has a trackpad, built in or connected (Windows: a precision touchpad). | |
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
| Batteries of devices with their own receiver, and of a UPS on USB | 0.5.0 |
| Connecting and disconnecting a Bluetooth audio device from the Devices page, its list view, and bringing back a single hidden device (Reset on Devices brings all back) | 0.5.0 |
| Separate play and pause commands (the Mac sends one toggle) | 0.9.1 |
| The guide in Settings at the end of the tour (a ring that walks through styles, pages, mascot, Do not disturb and shortcuts) | 0.10.0 |

## Privacy

Brimsy has no account and no analytics. This is everything Brimsy sends off your Mac:

| When | What goes where |
| --- | --- |
| You show lyrics on the Music page (the switch for fetching them is on) | Title, artist, album and length of the song, and the name "Brimsy" with its version, to [LRCLIB](https://lrclib.net). |
| "Ask Claude Code for its limits" is on (off until you turn it on) | While the Agents page or a terminal in the notch is open, every five minutes at most (every minute while it fails), Brimsy runs `claude -p /usage`. Claude Code then contacts Anthropic with your sign-in. It uses no tokens. |
| "Tell me about new versions" is on, under About (on from the start) | Brimsy fetches a small list from this repository at GitHub, soon after the start or waking up and then every 6 hours while it runs. Nothing about you is in the request; as with every request, GitHub sees your IP address, and the name "Brimsy" with its version. |
| You added a calendar by its iCal address | Brimsy fetches that address about every half hour while it runs, sooner after a failed try. The request names only "Brimsy"; as with every request, the calendar's server sees your IP address. The addresses and the last copies are stored encrypted, with a key in your login Keychain. |
| You click *Update* | The new version is downloaded from the releases of this repository at GitHub. |
| You click a link | Your browser opens it. |

Everything else stays on the Mac. AI helpers report to Brimsy locally, through hooks that are added to their settings file after a backup; turning a helper off removes them, so do that, and turn off "Start at login", before you delete the app. Rex is reached over its local socket, only while a terminal is open and, briefly, when you go to a session that runs in Rex by its notice, its card button or its mascot. What you see and type there is never logged or saved. Calendar, automation, accessibility, Bluetooth, Downloads folder and screenshot folder access are asked only when you turn on something that needs them. Screenshots are read from that folder and text in pictures is read by macOS, both on your Mac; a copy of each announced screenshot is kept with the copied pictures, only while its notice is up if the Clipboard page or its images are off. Muting the microphone and noticing that it is in use need no permission, and nothing is recorded. With "Charging over Bluetooth" on, Brimsy asks connected Logitech devices for their charging state and nothing else; it never uses Input Monitoring. The clipboard page is off until you turn it on, and copies marked as confidential are never kept.

## Known problems

- If the pointer rests right below the closed notch, it can still open when a notice such as the volume makes it grow.
- While music plays, the closed notch makes macOS itself (WindowServer) work noticeably more, because of the moving equaliser.
- A selection in a Rex terminal can get lost when you change the font size, for example if the same text appears twice.
- Pictures that a Rex terminal showed before you opened it are missing in the notch. Sessions in tmux or screen, or on another Rex server, show only their details.
- Hardly or not tried on a real Mac yet: one with a real notch, full-screen apps, pressing the shortcuts, batteries of devices other than Magic Trackpad, AirPods, MX Keys and MX Master 3, calendar and automation access, sharing a terminal with the Rex app or a phone.

## Licence

[MIT](LICENSE), like Brimsy and Notchi. The licences of the parts it uses are in [upstream/THIRD-PARTY-LICENSES.txt](upstream/THIRD-PARTY-LICENSES.txt); [mediaremote-adapter](app/Vendor/mediaremote-adapter/VERSION.md) is BSD-3-Clause, with small changes, so that it ends with the app and can switch between players; [SwiftTerm](app/Vendor/SwiftTerm/VERSION.md) and [Sparkle](app/Vendor/Sparkle/VERSION.md) are MIT.
