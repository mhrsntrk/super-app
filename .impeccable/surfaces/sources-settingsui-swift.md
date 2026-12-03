---
version: 1
slug: "sources-settingsui-swift"
primary_target: "Sources/SettingsUI.swift"
related_targets: ["Sources/CheatSheet.swift"]
---

# Settings window

Scope: Super App's settings window (macOS, AppKit window hosting SwiftUI) and the hold-⌘ cheat sheet overlay that reuses its components. Mode: Operate.

Audience and job: the owner, occasionally, to rebind a shortcut (most common), flip a feature, fix a permission, check iCloud sync. Must not feel like a generic System Settings clone. Native behaviour (keyboard navigation, VoiceOver, standard controls, light and dark) must keep working.

Chosen direction: Handheld Manual, picked by the roll; the user was away when the decision page was served, so it proceeded unattended on the assigned direction. Re-roll stays available.

## Direction contract

THESIS: Settings read as the CONTROLS spread of a 90s handheld game manual: every shortcut and gesture is called out on a line drawing of the thing you press, numbered to its row. Refuses System Settings' grouped inset forms and coloured icon tiles.

OWN-WORLD: Printed-manual paper ground (light #F3F1EA, dark #1C1B19), console-grey sidebar (#CFCBC3 / #262522), ink line art at 1.5 pt, icon red #D7262E for callouts, selection and recording, print green for ON stamps. SF Pro for all UI text; pixel numerals (drawn, 3x5 grid) only inside callout markers. Keycaps are outlined cells with square-ish 4 pt corners. Raises: 4 pt grid from the icon's pixel unit; one type size per row list, rank by weight and number; CONFLICT and OFF stamp onto rows; fixed-width keycap cells.

STORY: Open the window, land on Shortcuts, see the keyboard with numbered keys, click a keycap cell, press the new combo, see it land on the drawing. Same grammar for gestures (trackpad and mouse drawings), features, permissions, sync.

FIRST VIEWPORT: 880 x 620 window. Left: 208 pt grey sidebar with the pixel S brand row and status (live / dry run), then Controls (Shortcuts, Gestures, Cheat Sheet), Features (Windows & Layouts, Capture & Scan, Clipboard, Utilities), System (Permissions, iCloud Sync). Right: page title row with the group segmented control and the module switch, then a 190 pt keyboard line drawing with red numbered callouts, then the numbered binding rows (number, action, source note, fixed keycap recorder cell, state stamp).

Signature interaction: hovering or selecting a row lights its key and modifiers on the drawing; recording turns the callout and cell red until a combo lands.

FORM: assigned direction, position 6 of the grounded list; seed:833302c857ffe2b2

FINISH: unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance
