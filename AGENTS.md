# Working on Super App with a coding agent

Conventions and traps for anyone, human or agent, changing this repository. Read `PRODUCT.md`
for what the product is and `DESIGN.md` before touching anything with a pixel in it.

Also readable as `CLAUDE.md`; the file is symlinked so both conventions find it.

## Commands

```sh
./build.sh                       # build/Super App.app (ad-hoc unless .env.notary sets SIGN_ID)
./build.sh install               # and copy to /Applications
"build/Super App.app/Contents/MacOS/SuperApp" --run-tests   # must print "0 failed"
RELEASE_NOTES="..." ./release.sh # notarized DMG + GitHub release; bump CFBundleShortVersionString first
```

There is no Xcode project. `build.sh` is one `swiftc` call over `Sources/*.swift` with
`Sources/MultitouchSupport.h` as the bridging header.

## Rules that are not style preferences

**Never touch an iCloud Drive path on the main thread.** Shelf and settings-sync file work runs on
their background queues. `open()` on an iCloud path can block indefinitely (a download, or a
pending privacy prompt) and once hung the whole app at launch.

**Clipboard and selection contents never reach the log**, a test's output, or iCloud. Log kinds,
counts and sizes. History is encrypted at rest (`Vault.swift`); keep it that way.

**Tests never touch real user data.** `--run-tests` uses private pasteboards
(`NSPasteboard(name:)`), temporary folders, `ShelfStore(testDir:)` and pure functions. Add a test for
every bug fix, starting with the input that triggered it.

**Dry run means no side effects for automatic behaviour.** Gestures, trackpad sliders, window moves, snapping, layout
restores, hiding the Protection Override pill, screenshots, the clipboard's automatic ⌘V and automatic image shrinking log instead of
acting. Explicit user actions (mic, Keep Awake, picker, shelf, selection bar) always run. The
README states this split; keep them in sync.

**Accessibility calls get a timeout** (`axTimeout`, 0.25 s) so a hung app cannot freeze Super App.

**Copied images that Super App writes carry `ImageShrink.ownType`**, and Super App's own pasteboard
writes go through `Clipboard.shared.markOwnChange`, or the history and the shrinker loop on each
other.

**User-facing strings:** no em-dashes, no double punctuation. Commit messages are exempt.

**Look at rendered output.** Any change with pixels gets rendered (`--render-settings`,
`--render-panels`, `--test-shelf`) and the PNG opened. Several bugs here were invisible in code and
obvious in a picture.

## Traps this repository has already hit

- **`swiftc` without `-target` requires the building Mac's own macOS.** 3.1 shipped needing macOS 27.3
  while `Info.plist` said 14.0. `build.sh` takes the target from `LSMinimumSystemVersion` and fails if
  the binary disagrees; notarization and Gatekeeper do not catch this.
- **Older Swift on CI** (macos-15 runner) gives "unable to type-check this expression in reasonable
  time" on long literal expressions that compile fine locally. Split them.
- **`QuickLookThumbnailing` does not build with plain `swiftc`** against the current SDK (its module
  pulls in ExtensionFoundation headers). Thumbnails use ImageIO instead.
- **JPEG beats nothing on text screenshots.** Only the palette encoder in `ImageShrink.quantize`
  shrinks them; measure with the self-test before changing encoders.
- **`MultitouchSupport` finger states:** only 3 (making touch) and 4 (touching) are fingers on the
  surface. Counting all contacts turned scrolls with a resting thumb into ⌘W.
- **Touch frames reach every logged-in account.** With fast user switching, a second Super App off screen
  also saw the trackpad, and gestures broke in the account on screen. `startDevices()` and `perform()`
  check `sessionOnScreen`; keep the check there, because wake and device rescans run off screen too.
- **Changing the bundle id or signing identity resets Accessibility** and other privacy grants.
  Settings migrate (`migrateDefaultsFromOldBundleID`); grants do not.
- **The source folder may be synced without `.git`** (for example by Syncthing). On a second Mac,
  clone the repo rather than trusting the synced copy's status.

## Non-goals

No App Store build, no account or server, no clipboard sync through a cloud, no analytics. See the
README's Non-goals section.
