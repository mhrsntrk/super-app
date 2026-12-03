# Product

<!-- impeccable:product-schema 1 -->

## Platform

macos (native AppKit menu-bar agent, macOS 14+, no web surface)

## Users
The author, a product person who codes, on two Macs: a MacBook Pro usually docked to an external 4K display, and a MacBook Air. Works all day across terminals (Ghostty), browsers (Brave, Helium), Xcode, Slack and Zoom calls, and digital-identity tooling (wallets, verifiers, QR-based credential flows). Personal tool now; designed so it could be released later without a rewrite.

## Product Purpose
Replace a drawer of single-purpose Mac utilities (BetterTouchTool, Rectangle Pro, CleanShot X, Paste, Lungo) with one small menu-bar app that does only the parts actually used. Success: those apps can be quit, nothing in daily muscle memory breaks, and the whole thing stays light enough to forget it is running.

## Positioning
One app built from the owner's real configurations of the tools it replaces: bindings, shortcuts, gaps and defaults were read out of BetterTouchTool's database and the other apps' preferences, not reinvented. Every feature is a toggle that can coexist with the app it replaces until that app is quit.

## Operating Context
- Lives in the menu bar; the menu is the everyday surface. The settings window is opened occasionally to change a shortcut, check permissions, or turn a feature on.
- Docks and undocks often (LG 4K plus built-in display), so window layouts change with the display setup.
- Frequent calls with Bluetooth and USB headsets.
- Two Macs; source folders are synced between them by a file-sync tool that does not carry `.git`, so build outputs and settings must not depend on per-machine paths. Settings sync goes through iCloud Drive.

## Capabilities and Constraints
- Shipped: trackpad and Magic Mouse gestures (private MultitouchSupport framework), window shortcuts and edge snapping (Accessibility API), screenshots via `screencapture`, clipboard history with picker, Keep Awake (IOKit power assertions), mic mute (CoreAudio), colour picker, dry-run mode, menu-bar icon states (live, dry run, paused, awake, muted).
- Also shipped: QR scan and text capture from screen (Vision), shortcut cheat sheet, settings window with shortcut recorder, settings sync via iCloud Drive (settings and shortcuts only, never clipboard contents), window layouts per display setup, transforms and preview in the clipboard picker, actions on selected text, automatic shrinking of copied images, and a drag shelf.
- The drag shelf lives in iCloud Drive by default so both Macs see it. Only items the owner explicitly drops there go to iCloud; clipboard history, image originals and automatic captures never do.
- Needs Accessibility and Screen Recording permissions. Not sandboxable as built (private framework, global event taps): a future App Store release would lose gestures; direct download is the realistic channel.
- Bundle id `com.mhrsntrk.swipes` is kept on purpose so granted permissions survive; display name is "Super App".
- Vision text recognition cannot read Turkish.

## Brand Commitments
- Name "Super App".
- App icon: pixel-art red S with black outline, white highlight and grey drop shadow on a silver squircle, drawn by `tools/make-icons.swift`. Same family as the owner's Copy Center (mid-90s grey desktop look) and Landline (pixel CRT green).
- Menu-bar icon: stepped pixel badge with the S knocked out; solid live, outlined dry run, corner dot awake, red when the mic is muted.
- Public-facing copy: no em-dashes, no filler phrasing.

## Evidence on Hand
- Icons: `Resources/AppIcon-1024.png`, `Resources/MenuIcon*.png`.
- No users, testimonials or metrics exist; none may be invented.

## Product Principles
1. Replace, don't reinvent: behaviour comes from the owner's real settings in the apps being replaced.
2. Coexist until switched: every feature is off or dry-run safe until the app it replaces is quit.
3. Invisible when working: the menu bar and a pop-up are enough; windows only open when asked.
4. Never surprise with side effects: clipboard contents never leave the Mac or reach logs, the mic is never left muted, permissions are explained where they are needed.
