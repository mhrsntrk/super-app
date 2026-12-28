<img src="docs/media/icon.png" alt="" width="120" align="right">

# Super App

One menu-bar app instead of a drawer of Mac utilities. Trackpad gestures, window shortcuts and
layouts, screenshots, text and QR capture, clipboard history, a drag shelf, actions on selected
text, mic mute, Keep Awake and a colour picker, in about a megabyte.

**[Download the latest release](https://github.com/mhrsntrk/super-app/releases/latest)**: a
notarized DMG, free and MIT licensed. macOS 14 or later.

[![ci](https://img.shields.io/github/actions/workflow/status/mhrsntrk/super-app/ci.yml?branch=main&label=ci)](https://github.com/mhrsntrk/super-app/actions/workflows/ci.yml)
[![release](https://img.shields.io/github/v/release/mhrsntrk/super-app?label=release)](https://github.com/mhrsntrk/super-app/releases/latest)
[![license](https://img.shields.io/badge/license-MIT-blue)](LICENSE)
[![platform](https://img.shields.io/badge/macOS-14%2B-lightgrey?logo=apple)](#quickstart)

Super App started as a way to quit BetterTouchTool, Rectangle Pro, CleanShot X, Paste and Lungo
without losing the parts of them I used every day. It was built from those apps' real settings,
read out of their preference files, so the defaults are a working setup rather than a demo: the
same gestures, the same shortcuts, the same 5 pt window gap. Every feature is a switch, and the app
starts in a dry run that logs what it would do, so it can sit next to the apps it replaces until
you are ready to quit them.

<p align="center">
  <img src="docs/media/settings-shortcuts-light.png" alt="Settings window: every shortcut called out on a keyboard drawing" width="49%">
  <img src="docs/media/clipboard-picker.png" alt="Clipboard picker with a decoded SD-JWT in the preview" width="49%">
</p>

## Honest comparison

The apps Super App replaces are better at their own job. If you use BetterTouchTool's hundreds of
triggers, CleanShot's annotation editor or Paste's iCloud history, keep them. What Super App offers
is narrow:

- One app, one set of permissions, one menu, one settings window, roughly 0% CPU and 50 MB of memory
  when idle.
- The everyday 20% of five apps, with no subscriptions and no accounts.
- A few things none of them do: QR codes and selected text decoded as OpenID4VP requests,
  credential offers, JWTs and SD-JWTs; copied screenshots shrunk with a lossless palette encoder;
  a drag shelf that syncs between your Macs through iCloud Drive.

| Replaces | What Super App covers | What it does not |
|---|---|---|
| BetterTouchTool | 3-finger trackpad and 2-finger Magic Mouse swipes and taps, rebindable | Per-app gestures, the other trigger types |
| Rectangle Pro | Halves, thirds, maximize, tidy, 2×2, move between displays, edge snapping, layouts per display setup | Most of its other actions, its own gestures |
| CleanShot X | Screen, area and toolbar captures to the clipboard; text and QR capture; pin to screen | Annotation, scrolling capture, recording to a file, cloud upload |
| Paste | Searchable history with preview, pins, transforms, edit, Universal Clipboard | Pinboards, history sync across devices |
| Lungo | Keep Awake with durations, plus blocking idle sleep | |
| Yoink, Dropover | Drag shelf with actions, kept in iCloud Drive | Multiple shelves |
| PopClip | A bar of actions on selected text | Extensions |
| iStat Menus | A window (⇧⌘X) with CPU per core, GPU, memory and pressure, network, the busiest processes and power controls | Menu-bar meters, sensors, fans, battery, disks, per-process network |

## How it works

```mermaid
flowchart LR
    subgraph in["What it listens to"]
        mt["Trackpad and mouse touches<br/>(MultitouchSupport)"]
        hk["Global shortcuts<br/>(Carbon hot keys)"]
        ev["Mouse and modifier events<br/>(NSEvent monitors)"]
        pb["Clipboard changes<br/>(pasteboard poll)"]
    end
    subgraph app["Super App"]
        mods["Modules, each with a switch<br/>and a dry run"]
    end
    subgraph out["What it does"]
        keys["Posts key and click events"]
        ax["Moves windows<br/>(Accessibility API)"]
        cap["Captures and reads the screen<br/>(screencapture, Vision)"]
        sys["Mic mute, Keep Awake<br/>(CoreAudio, IOKit)"]
    end
    in --> mods --> out
    mods --> local["This Mac: encrypted clipboard history,<br/>Keychain key, layouts, log"]
    mods --> icloud["iCloud Drive › Super App:<br/>settings.json, Shelf/"]
```

Everything runs locally. The only network requests are a daily read of this repository's latest
release (`api.github.com`) and, when it is newer, its signed DMG. Both can be turned off. Data that crosses to your other Macs goes
through your own iCloud Drive: the settings file and items you drop on the shelf, nothing else.

## Quickstart

1. Download the DMG from [Releases](https://github.com/mhrsntrk/super-app/releases/latest), open it
   and drag Super App onto Applications.
2. Launch it. A setup window walks you through four steps: what it covers, the two permissions
   (Accessibility for gestures, trackpad sliders, windows, paste-back and selection actions; Screen Recording for
   screenshots, text and QR capture, pin), which features to turn on (it spots BetterTouchTool,
   Rectangle Pro, CleanShot X and Paste if they are running and offers to quit them), and Live or
   Dry Run. Reopen it any time from the menu: **Setup Guide…**
3. A pixel S badge stays in the menu bar, outlined while in dry run. In dry run, gestures,
   trackpad sliders, shortcuts, hiding the Protection Override pill and Desk Handoff's automatic moves are recognised and written to
   `~/Library/Logs/SuperApp.log` instead of acting.
4. Keep macOS's own 3-finger gestures off in System Settings › Trackpad, or both fire.

Hold ⌘ on its own for a second at any time to see every active shortcut and gesture.

<p align="center">
  <img src="docs/media/cheat-sheet.png" alt="Cheat sheet: every active shortcut and gesture" width="80%">
</p>

## What you get

**Gestures.** Three-finger swipes left and right switch tabs, up opens one, down closes one, and a
tap is a ⌘-click. On a Magic Mouse, two-finger swipes and a tap do the same. Each output is a
shortcut you can rebind. Only fingers actually touching the surface count, so a resting thumb does
not turn a scroll into a swipe.

**Trackpad Sliders.** Hold left ⌥ and slide one finger up or down: the left third of the trackpad sets
the brightness of the display the pointer is on, the right third sets the volume. The pointer stays
put, a small card shows the level, and the trackpad ticks at each step. Works on a MacBook's own
trackpad and a Magic Trackpad. The key, the width and what each side does can be changed. Off by
default; turn it on in **Settings › Gestures**.

**Windows.** Halves, thirds, almost-maximize, maximize, tidy into a grid and tile the front four,
all with a 5 pt gap. Press a half shortcut again to go to two thirds, then one third. Move a window
to the next or previous display in the same relative place. Drag a window to the left, top or
right edge to snap it; edges shared with another display are ignored.

**Layouts per display setup.** Window positions are remembered for each arrangement of displays
and restored when that arrangement comes back, for example when you dock. Windows are matched by
title first, so browser tabs changing their titles do not swap windows.

**Capture.** Screen, area and the macOS capture toolbar, straight to the clipboard. Copy text from
any area of the screen (on-device Vision). Scan a QR code and see it decoded field by field,
including OpenID4VP presentation requests, OpenID4VCI credential offers and JWTs. Pin any area of
the screen above all windows as a reference.

**Clipboard history.** A picker over the current app with search, a preview pane, pins, quick
paste with ⌘1 to ⌘9, editing (⌘E) and transforms (⌘T): decode a JWT or SD-JWT with its
disclosures, format or minify JSON, Base64 and URL encoding, strip tracking from links, change
case, sort and dedupe lines. Copies from your iPhone arrive through Universal Clipboard and are kept
too. Copies that password managers mark as concealed are never stored.

**Drag shelf.** Shake the pointer while dragging files and a shelf appears; drop anything on it,
switch apps, drag it all out again. Actions chain on the shelf: shrink images, PDFs and video,
convert between JPEG, PNG, HEIC and WebP, remove location and camera metadata, zip, unzip and
rename, read text or QR codes from images, checksums, copy as paths or Markdown links, and send by
AirDrop or any share service. The shelf is a folder in iCloud Drive, so your other Mac sees the same
items.

**Selected text.** Select text anywhere and a small bar offers copy, search or open, and the
transforms that fit the selection. ⇧-click replaces the selection where the app allows it.

**Shrink copied images.** Screenshots you copy are re-encoded before you paste: a lossless
256-colour PNG when the image allows it, otherwise the smaller of a palette PNG and a JPEG
(photos always JPEG). A typical text screenshot loses about half its size. The last ten originals
stay on your Mac and one menu item restores the latest.

**Mic mute, Keep Awake, colour picker.** ⌃⌥M mutes the microphone in every app, including a headset
connected while muted, and the menu-bar badge turns red. Keep Awake blocks idle sleep for a chosen
time, display included or not. The colour picker copies any pixel as HEX, `rgb()`, `hsl()` or a
SwiftUI `Color`, converted to sRGB first.

**System Monitor.** ⇧⌘X opens a window with CPU (per efficiency and performance core, load),
GPU, memory (as Activity Monitor counts it, with pressure and swap), network (rates, Wi-Fi signal,
totals), disk (space available, used and purgeable as Finder counts them, read and write rates) and
thermal state, with graphs of the last three minutes. The busiest processes, by
CPU or memory, can be quit, force quit, or moved to the background (efficiency cores, low priority).
The footer turns Low Power Mode off or on and flushes the DNS cache (both ask for your password
through macOS's own prompt), and sets Keep Awake. It reads Mach, sysctl and IOKit counters every two
seconds while on, and lists processes only while the window is open. Click elsewhere to close it,
or pin it to keep it open.

**Hide the Protection Override pill.** macOS 27.3 shows a pill under the menu bar counting the apps with
System & App Protection Override (called Accessibility before), Super App included. This hides it for
all of them, and for apps you add later. It is there to tell you which apps can control your Mac, so
check that list in System Settings now and then; hiding the pill changes nobody's access. macOS then
shows a plain icon that cannot be dragged out; a second switch removes that too, each time macOS brings it
back after login, wake or unlock. The pill needs your permission for one
settings file and the icon for one folder, asked for in **Settings › Utilities**. Turning it off brings the pill back for the apps
Super App hid, so do that before you delete the app. Off by default, and turned on per Mac: this switch does
not sync. How the setting works was worked out by
[Disbar](https://github.com/stuible/disbar) and [NoLive](https://github.com/syscl/NoLive).

**Desk Handoff.** For two Macs on one desk monitor behind a USB-C switch. When the monitor's USB
arrives on a Mac, your Bluetooth trackpad, Logitech Easy-Switch mouse and headphones follow it:
the Mac you leave moves the mouse to the other Mac's channel, disconnects the headphones and
releases the trackpad; the Mac you arrive at connects the headphones, and the trackpad joins at your
first touch. Keyboard and webcam plugged into the monitor switch with it. Works with both lids
closed. Off by default; pick the devices on each Mac in **Settings › Desk Handoff**.

**Settings.** One window, drawn as the controls page of a 90s handheld manual: every shortcut is
numbered on a keyboard drawing and can be rebound by clicking its key cell. Settings and
shortcuts sync between your Macs through iCloud Drive, per setting, so changes on two Macs do not
overwrite each other.

<p align="center">
  <img src="docs/media/shelf.png" alt="Drag shelf with actions" width="49%">
  <img src="docs/media/qr-panel.png" alt="A scanned OpenID4VP request, decoded" width="49%">
</p>

## Default shortcuts

All of these can be changed in **Settings › Shortcuts**.

| Shortcut | Action | Module |
|---|---|---|
| ⌥⌘H / ⌥⌘L | Left / right half (again: two thirds, one third) | Window shortcuts |
| ⌥⌘J / ⌥⌘K | First / last third | Window shortcuts |
| ⌥⌘C / ⌥⌘M | Almost maximize / maximize | Window shortcuts |
| ⌥⌘T / ⌥⌘X | Tidy all windows / tile the front four | Window shortcuts |
| ⌃⌥⌘← / ⌃⌥⌘→ | Move to previous / next display | Window shortcuts |
| ⇧⌘3 / ⇧⌘4 / ⇧⌘5 | Capture screen / area / toolbar | Screenshots |
| ⇧⌘1 / ⇧⌘2 | Copy text from screen / scan QR code | Text and QR |
| ⌃⌥P | Pin an area to the screen | Text and QR |
| ⇧⌘V | Clipboard history | Clipboard history |
| ⌃⌥D | Show or hide the shelf | Drag shelf |
| ⌃⌥A | Actions on the selected text | Selection actions |
| ⌃⌥M | Mute or unmute the microphone | Mic mute |
| ⌃⌥T | Bring the trackpad here | Desk Handoff |
| ⇧⌘X | Show or hide System Monitor | System Monitor |
| Hold ⌘ | Cheat sheet | Cheat sheet |

## Privacy and security

- **Clipboard history never leaves your Mac.** It is stored in
  `~/Library/Application Support/Super App/Clipboard`, encrypted with AES-GCM under a key that is
  created once and kept in this Mac's login Keychain. It is not synced, and its contents never
  appear in the log, which records counts and sizes only.
- **Password-manager copies are skipped.** Anything marked concealed, transient or auto-generated
  (the `org.nspasteboard` conventions) is not stored, shrunk or shown.
- **Selected text is read through Accessibility**, never by copying. Secure text fields are skipped.
  The ⌃⌥A shortcut falls back to a copy for apps that hide their selection, and puts your clipboard
  back afterwards.
- **iCloud Drive carries two things:** `settings.json` (switches, shortcuts, small preferences) and
  the shelf folder. Only what you drop on the shelf goes there. Large drops ask first.
- **The only network traffic** is updates from this repository's releases: a daily check, then the
  new DMG when there is one. The downloaded app is installed only if it is signed by the same
  Developer ID team (Apple-anchored certificate) and passes Gatekeeper; anything else is discarded.
  It goes in when you choose **Install and Relaunch** or when you quit. Turn the daily check off in
  Quick Settings (⌥-click the menu).
- **Desk Handoff asks for Bluetooth** only when you turn it on. It talks to the devices you pick and
  to nothing else; the devices and the mouse channel stay on each Mac and are not synced.
- **It is not sandboxed and uses a private framework.** Gestures and sliders need `MultitouchSupport`, brightness
  needs `DisplayServices`, and global
  shortcuts, event posting and window control need Accessibility. That is why Super App ships as a
  Developer ID signed, hardened-runtime, notarized download and not through the App Store.

Report vulnerabilities as described in [SECURITY.md](SECURITY.md).

## Where things live

| What | Where |
|---|---|
| Settings | `defaults read com.mhrsntrk.superapp` |
| Clipboard history (encrypted) | `~/Library/Application Support/Super App/Clipboard/` |
| Originals of shrunk images (last 10) | `~/Library/Application Support/Super App/Originals/` |
| Screenshots (newest 50) | `~/Library/Application Support/Super App/Screenshots/` |
| Synced settings | `iCloud Drive/Super App/settings.json` |
| Shelf | `iCloud Drive/Super App/Shelf/`, or `~/Library/Application Support/Super App/Shelf/` when kept on this Mac |
| Log (rotated at 1 MB) | `~/Library/Logs/SuperApp.log` |
| History key | Keychain item "Super App clipboard history" |

To remove everything: quit the app, delete it and the folders above, delete the Keychain item, and
run `defaults delete com.mhrsntrk.superapp`.

## Command-line flags

The app binary is `Super App.app/Contents/MacOS/SuperApp`.

| Flag | What it does |
|---|---|
| `--run-tests` | Runs the test suite headless and exits non-zero on any failure. Never touches your clipboard, shelf, settings or iCloud Drive. |
| `--dry-run` | Starts in dry run for this launch only. |
| `--selftest` | Logs window maths, capture rules, transforms, QR decoding and a Keep Awake cycle. |
| `--test-mic` | Mutes the current microphone for about a second and checks it comes back. |
| `--test-sliders` | Reads brightness and volume, writes the same values back, prints the result and exits. |
| `--test-shelf <dir>` | Runs every shelf action in a temporary folder and renders the shelf. |
| `--render-settings <dir>` | Renders every settings page in light and dark to PNG. |
| `--render-panels <dir>` | Renders the clipboard picker, QR panel, HUD and System Monitor. |
| `--monitor-dump` | Prints three live System Monitor samples, for checking against Activity Monitor, and exits. |
| `--open-settings` | Opens the settings window at launch. |

## Building from source

No Xcode project and no dependencies: one `swiftc` call over `Sources/`.

```sh
./build.sh                  # build/Super App.app, signed ad-hoc
./build.sh install          # and copy it to /Applications
"build/Super App.app/Contents/MacOS/SuperApp" --run-tests
```

CI builds the same way and runs the tests on every push. An ad-hoc build works on your own Mac;
Accessibility has to be granted again whenever the signature changes, so sign with a stable
identity if you rebuild often. Copy `.env.notary.example` to `.env.notary` (gitignored) and set
`SIGN_ID` for that.

Releases are made with `./release.sh`, which signs with Developer ID, notarizes and staples the app
and a DMG with a custom install window, and publishes it as a GitHub release. It reads the signing
identity and an App Store Connect API key from `.env.notary`.

## Project status

Young, and honest about it.

- **Tested in code:** transforms and decoders, clipboard capture rules, image shrinking, settings
  sync merging between two simulated Macs, window maths, the gesture recogniser against synthetic
  touch frames, every shelf action, mic bookkeeping and layout matching. 188 checks, run in CI.
- **Built but not yet in daily use:** gestures with real fingers, trackpad sliders, the Magic Mouse, edge snapping,
  layout restores when docking, the selection bar in every app, and the shelf syncing to a second
  Mac. Expect rough edges there, and please open an issue when you find one.
- **Fragile by nature:** `MultitouchSupport` and `DisplayServices` are private, so a macOS release can break
  gestures, trackpad sliders or the brightness slider.

Ideas and what is next are in [IDEAS.md](IDEAS.md). Issues and pull requests are welcome; see
[CONTRIBUTING.md](CONTRIBUTING.md).

## Non-goals

No App Store version: the sandbox rules out gestures and window control. No account, no server, no
analytics. No clipboard sync through anyone's cloud. Not a full CleanShot or BetterTouchTool clone:
the point is the everyday part, small enough to read in an afternoon.

## Using an agent

[`AGENTS.md`](AGENTS.md) (also readable as `CLAUDE.md`) carries the build and test commands, the
rules that are not style preferences, and the traps this repository has already hit.

## Design

The product brief is [PRODUCT.md](PRODUCT.md) and the visual system is [DESIGN.md](DESIGN.md): the
settings window, panels and icons follow one "handheld manual" language, with paper, ink and a
single red for marks.

## License

MIT. See [LICENSE](LICENSE).

## Third-party

None bundled. Super App links only Apple frameworks, plus the private `MultitouchSupport`. Optional
tools it calls when present: `cwebp` (WebP conversion on the shelf) and, for releases only,
[`dmgbuild`](https://github.com/dmgbuild/dmgbuild) (MIT) to lay out the install window.
