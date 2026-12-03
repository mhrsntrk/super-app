# Super App

One small menu-bar app for macOS that covers the parts of BetterTouchTool, Rectangle Pro, CleanShot X, Paste, Lungo, Yoink and PopClip I actually used: trackpad gestures, window shortcuts and layouts, screenshots, text and QR capture, clipboard history, a drag shelf, actions on selected text, mic mute, Keep Awake and a colour picker. Plain Swift, no dependencies, about 0% CPU at idle.

[![CI](https://github.com/mhrsntrk/super-app/actions/workflows/ci.yml/badge.svg)](https://github.com/mhrsntrk/super-app/actions/workflows/ci.yml)

**Install:** download the latest notarized DMG from [Releases](https://github.com/mhrsntrk/super-app/releases), open it and drag Super App to Applications. Requires macOS 14 or later. Super App checks Releases once a day and tells you when a new version is out (it never installs anything by itself).

## Gestures (from BetterTouchTool)

| Device | Gesture | Sends |
|---|---|---|
| Trackpad | 3-finger swipe left / right | ⌥⌘← / ⌥⌘→ (previous / next tab) |
| Trackpad | 3-finger swipe up / down | ⌘T / ⌘W |
| Trackpad | 3-finger tap | ⌘ + click |
| Magic Mouse | 2-finger swipe up / down | ⌘T / ⌘W |
| Magic Mouse | 2-finger tap | ⌘ + click |

## Windows (from Rectangle Pro, 5 px gap)

| Shortcut | Action |
|---|---|
| ⌥⌘C | Almost maximize (90%, centred) |
| ⌥⌘H / ⌥⌘L | Left / right half; press again for two thirds, again for one third |
| ⌥⌘J / ⌥⌘K | First / last third |
| ⌥⌘M | Maximize |
| ⌥⌘T | Tidy: all windows on the screen into a grid |
| ⌥⌘X | Tile 2×2: the four front-most windows |
| ⌃⌥⌘→ / ⌃⌥⌘← | Move the window to the next / previous display, same relative place |

Drag a window to the left, top or right screen edge to snap it to the left half, full screen or right half.

## Screenshots (from CleanShot X, copied to the clipboard)

| Shortcut | Action |
|---|---|
| ⌘⇧3 | Screen under the cursor |
| ⌘⇧4 | Area (press space to pick a window) |
| ⌘⇧5 | macOS capture toolbar, which also records video |

Not included: annotation editor, scrolling capture, OCR, cloud upload, Quick Access overlay.

## Copy text and scan QR codes

| Shortcut | Action |
|---|---|
| ⇧⌘1 | Drag over an area; its text is copied (on-device Vision; cannot read Turkish) |
| ⌃⌥P | Drag over an area to pin it above every window (⎋, double-click or ✕ closes it) |
| ⇧⌘2 | Drag over a QR code; its content is copied and a panel decodes it: OpenID4VP requests (`client_id`, `request_uri`), OID4VCI credential offers (pretty JSON), JWTs, links |

Both need Screen Recording permission.

## Clipboard history (from Paste)

⌘⇧V opens a picker over the current app. Type to search, use ↑↓ to move, ↩ to paste, ⇧↩ to paste as plain text, ⌘1 to ⌘9 to paste one of the first nine items, ⌘P to pin and ⌘⌫ to delete.

- A preview pane shows the whole item: full text with counts, the image, or the files. JWTs, SD-JWTs and JSON are decoded automatically.
- ⌘T transforms the selected text and pastes the result: decode JWT / SD-JWT (with disclosures), pretty-print or minify JSON, Base64 and URL encode/decode, remove tracking from links, change case, sort or dedupe lines.

- Stores text (with rich text), images and files. Keeps the last 300 items; pinned items are never dropped.
- Never stores copies that password managers mark as concealed or transient.
- History stays on this Mac in `~/Library/Application Support/Super App/Clipboard`, encrypted (AES-GCM) with a key kept in this Mac's Keychain. Clipboard contents never go to the log.
- The menu shows pinned and recent items (click one to copy it) and has Clear History.
- **Edit an item:** ⌘E in the picker edits the selected text or link in the preview pane. ⌘↩ saves, ⌘⇧↩ saves and pastes, ⎋ cancels. Editing drops rich-text formatting. The Clipboard menu also has **Edit Current Clipboard…**, which opens the newest item ready to edit.
- **iPhone and iPad copies** (Universal Clipboard) are recorded too, labelled "Universal Clipboard", and copied images from the phone are shrunk like any other. They are read off the main thread because macOS fetches them from the device on first read.

## Drag shelf

Shake the pointer while dragging files (or press ⌃⌥D) and a shelf appears. Drop files, images, text or links; switch apps; drag them out again, one at a time or all at once with the stack handle. Space previews, ⌘A selects all, ⌫ moves to the Trash.

The shelf is a folder in `iCloud Drive/Super App/Shelf` (or on this Mac only, in settings), so the Air sees the same items. Items are copied in, never moved, and removing them sends them to the Trash. Only what you drop there goes to iCloud.

Actions work on the selection (or everything) and add their result as a new item, so they chain:

- **Shrink:** images (palette PNG for screenshots, JPEG for photos), PDFs, videos (HEVC).
- **Convert:** JPEG, PNG, HEIC, WebP (needs `cwebp`); half size (@1x) or 1280 px wide; images to one PDF; PDF pages to images.
- **Clean:** removes location, camera and other metadata from images and PDFs; keeps photo orientation.
- **Zip:** zip, unzip, rename with `{name}`, `{n}`, `{date}`.
- **Read:** copy text from images (Vision), scan QR codes, SHA-256, file info; copy as paths, Markdown links, file URLs or base64 data URIs.
- **Send:** AirDrop, any Share service, or copy to a folder (recent folders remembered).

## Selection actions

Select text in any app and a small bar offers Copy, Search (or Open for a link), the most useful transforms for that text (Decode JWT, Format JSON, Base64, URL Decode, Clean Link) and More. A click copies the result; ⇧-click replaces the selection where the app allows it. ⌃⌥A opens the bar for the current selection. Text is read through Accessibility, never by copying, and password fields are skipped. In settings the bar can show on every selection, only when ⌥ is held, or only from the shortcut.

## Shrink copied images

Copied screenshots and images are re-encoded smaller before you paste: a lossless palette PNG when the image has 256 colours or fewer (most UI screenshots), a 256-colour PNG or JPEG otherwise, whichever is smaller (photos always JPEG to avoid banding). A result is used only if it saves at least 15%. The last 10 originals stay on this Mac; **Restore Last Original Image** is in the Clipboard menu. Dry run only logs the sizes.

## Display layouts

Remembers where windows are for each display setup (for example an external 4K display versus the built-in display alone), every 90 seconds or when saved by hand, and restores them when that setup reconnects. Off by default because it moves windows; dry run only logs.

## Keep Awake (from Lungo)

Durations from 15 minutes to "until turned off". The default is 4 hours, as in Lungo. While it is on, the menu-bar icon shows a pixel dot in its corner.

Unlike Lungo, it also blocks system idle sleep, not only display sleep, so Tailscale and downloads keep running. Closing the lid without an external display still sleeps the Mac.

## Microphone mute

⌃⌥M mutes or unmutes the microphone for every app. A pop-up confirms each change, and the menu-bar badge turns red while muted.

- Uses the input device's hardware mute where it has one, otherwise sets input volume to 0 and restores the old level afterwards.
- A headset or AirPods connected while muted are muted too.
- Quitting Super App unmutes. After a crash, the next launch restores the microphone.
- `--test-mic` mutes for about a second, checks the device and unmutes.

## Colour picker

Pick a colour anywhere on screen and copy it as HEX, `rgb()`, `hsl()` or a SwiftUI `Color`. Colours are converted to sRGB first, so values from P3 displays are correct. The last eight colours are kept in the menu.

## Settings window and cheat sheet

Open with Settings… (⌘,) in the menu. Designed as the CONTROLS page of a 90s handheld manual: each shortcut is called out with a red pixel number on a keyboard line drawing, gestures are drawn on a trackpad and mouse. Click a key cell and press a new combo to rebind it (⎋ cancels, ⌫ clears); conflicts are stamped on the row. Gesture outputs are rebindable the same way.

Hold ⌘ on its own (0.9 s by default) to see every active shortcut and gesture; release to close.

## iCloud settings sync

Feature switches, every shortcut and gesture binding, and small preferences are kept in `iCloud Drive/Super App/settings.json` and picked up by your other Macs within about 20 seconds. The first sync on a Mac merges instead of overwriting. Clipboard history, layouts, dry run and pause never sync.

## Menu-bar icon

A pixel badge with the S cut out of it. Solid means live, outlined means dry run, dimmed means paused, a corner dot means Keep Awake is on, and red means the microphone is muted.

## Use

- Each feature has its own toggle. Window shortcuts, edge snapping, screenshots, clipboard history and layouts start off. Quit the app a feature replaces before turning it on, or both will respond.
- **Dry run** (on by default) logs instead of acting for: gestures, window shortcuts, edge snapping, layout restores, screenshots, the clipboard's automatic ⌘V and automatic image shrinking. Everything you trigger on purpose still works in dry run: mic mute, Keep Awake, the colour picker, text and QR capture, pin, the shelf, the clipboard picker and selection actions. The log is `~/Library/Logs/SuperApp.log` (rotated at 1 MB).
- Needs Accessibility permission (keys, clicks, windows, paste-back, selection) and Screen Recording permission (screenshots, text and QR capture, pin).
- Touches come from the private `MultitouchSupport` framework, so a macOS update could break gestures.
- If Super App crashes, the menu offers the macOS crash report on the next launch.

## Build and test

```sh
./build.sh              # builds build/Super App.app (ad-hoc signed unless .env.notary sets SIGN_ID)
./build.sh install      # also installs it to ~/Applications
"build/Super App.app/Contents/MacOS/SuperApp" --run-tests   # exits non-zero on any failure
```

The test run never touches your clipboard, shelf, settings or iCloud Drive: it uses private pasteboards, temporary folders and in-memory values. CI runs the same build and tests on every push. Other flags: `--selftest`, `--render-settings <dir>`, `--render-panels <dir>`, `--test-shelf <dir>`, `--test-mic` (mutes the current mic for about a second) and `--open-settings`.

Design notes live in `PRODUCT.md`, `DESIGN.md` and `.impeccable/surfaces/`; open ideas in `IDEAS.md`.

## Release for other Macs

Copy `.env.notary.example` to `.env.notary` and fill it in. `./release.sh` builds, signs with Developer ID (hardened runtime), notarizes and staples the app, wraps it in a DMG with a custom install window (art from `tools/make-dmg-background.swift`, Finder layout in `tools/dmg-settings.py`, built with `dmgbuild` in `build/.venv`), notarizes and staples that, and writes `releases/Super-App-<version>.dmg` (synced by Syncthing; `build/` and `dist/` are not). Bump `CFBundleShortVersionString` in `Info.plist` first. It then publishes the DMG as a GitHub release (`--no-publish` skips that). The Developer ID certificate is pinned by SHA-1 in `.env.notary`, which matters when two certificates share a name.

## Licence

MIT. See `LICENSE`.
