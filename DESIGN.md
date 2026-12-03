---
name: Super App
description: The settings window as the CONTROLS spread of a 90s handheld game manual.
colors:
  paper: "#F3F1EA"
  paper-dark: "#1C1B19"
  console: "#CFCBC3"
  console-dark: "#262522"
  key: "#FBFAF6"
  key-dark: "#24231F"
  ink: "#1B1B1B"
  ink-dark: "#ECE8DF"
  soft: "#55524B"
  soft-dark: "#A9A49A"
  rule: "#D4CFC4"
  rule-dark: "#3A3833"
  red: "#D7262E"
  red-dark: "#F0525A"
  red-text: "#A8191F"
  red-text-dark: "#FF8A8F"
  marker: "#D7262E"
  green: "#2F6B2F"
  green-dark: "#7FBF6A"
typography:
  headline:
    fontFamily: "SF Pro, -apple-system, system-ui"
    fontSize: "22px"
    fontWeight: 700
  title:
    fontFamily: "SF Pro, -apple-system, system-ui"
    fontSize: "14px"
    fontWeight: 700
  row:
    fontFamily: "SF Pro, -apple-system, system-ui"
    fontSize: "13px"
    fontWeight: 600
  body:
    fontFamily: "SF Pro, -apple-system, system-ui"
    fontSize: "13px"
    fontWeight: 400
  note:
    fontFamily: "SF Pro, -apple-system, system-ui"
    fontSize: "12px"
    fontWeight: 400
  keycap:
    fontFamily: "SF Pro, -apple-system, system-ui"
    fontSize: "13px"
    fontWeight: 600
    letterSpacing: "1px"
  label:
    fontFamily: "SF Pro, -apple-system, system-ui"
    fontSize: "11px"
    fontWeight: 600
  stamp:
    fontFamily: "SF Pro Condensed, -apple-system, system-ui"
    fontSize: "10px"
    fontWeight: 800
    letterSpacing: "0.8px"
rounded:
  stamp: "2px"
  key: "4px"
  panel: "6px"
  card: "8px"
spacing:
  unit: "4px"
  sm: "8px"
  md: "12px"
  lg: "16px"
  xl: "28px"
  top: "40px"
components:
  keycap-cell:
    backgroundColor: "{colors.key}"
    textColor: "{colors.ink}"
    typography: "{typography.keycap}"
    rounded: "{rounded.key}"
    width: "124px"
    height: "26px"
  keycap-cell-empty:
    backgroundColor: "{colors.key}"
    textColor: "{colors.soft}"
    rounded: "{rounded.key}"
  keycap-cell-recording:
    backgroundColor: "{colors.key}"
    textColor: "{colors.red-text}"
    rounded: "{rounded.key}"
  callout-marker:
    backgroundColor: "{colors.marker}"
    textColor: "#FFFFFF"
    size: "18px"
  callout-marker-recording:
    backgroundColor: "{colors.ink}"
    textColor: "{colors.paper}"
  sidebar-item:
    textColor: "{colors.ink}"
    typography: "{typography.body}"
    rounded: "{rounded.key}"
    height: "28px"
    padding: "0 8px"
  sidebar-item-selected:
    backgroundColor: "{colors.ink}"
    textColor: "{colors.paper}"
    rounded: "{rounded.key}"
  binding-row:
    typography: "{typography.row}"
    height: "36px"
    padding: "0 4px"
  binding-row-selected:
    backgroundColor: "{colors.key}"
  stamp-exception:
    textColor: "{colors.red-text}"
    typography: "{typography.stamp}"
    rounded: "{rounded.stamp}"
    padding: "2px 6px"
  stamp-granted:
    textColor: "{colors.green}"
    rounded: "{rounded.stamp}"
  stamp-unbound:
    textColor: "{colors.soft}"
    rounded: "{rounded.stamp}"
  keyboard-diagram:
    backgroundColor: "{colors.key}"
    textColor: "{colors.soft}"
    rounded: "{rounded.key}"
    height: "180px"
  cheat-card:
    backgroundColor: "{colors.paper}"
    rounded: "{rounded.card}"
    padding: "22px"
---

# Design System: Super App

## Overview

**Creative North Star: "Handheld Manual"**

The settings window reads as the CONTROLS spread of a 90s handheld game instruction manual. Every shortcut and gesture is called out on a line drawing of the thing you press (a keyboard, a trackpad, a Magic Mouse), numbered to the row that rebinds it. The ground is printed-manual paper, the sidebar is console grey, everything is drawn in a single ink at a small set of fixed stroke weights, and red is the printer's spot colour for callouts and live recording.

Density is a reference page, not a form. Rows are fixed height, keycap cells are fixed width so the combo column never jitters, and state is printed onto the row (a stamp, a dashed keycap) rather than expressed by fading it. The window refuses System Settings' grouped inset forms and coloured icon tiles; native AppKit controls (segmented pickers, switches, push buttons) are kept and tinted, not reskinned.

The world is a native macOS one: SF Pro for all text, SF Symbols in ink for sidebar icons, Mac keycap glyphs (⌘ ⌥ ⇧ ⌃ ⌫ ⎋ ⇥) as legends and in copy. The only bespoke letterforms are the 3x5 pixel numerals inside callout markers, which tie the page to the pixel S app icon.

**Key Characteristics:**
- Line drawings of the input device, with numbered red callout badges inside the called key's top-right corner.
- One ink for text and line art; strokes at fixed weights by role.
- Two flat neutral layers (paper content, console sidebar), separated by a 1 pt ink line.
- Fixed-width keycap cells (124 x 26) as the recorder and the combo column.
- Stamps for exceptions only; module-off bindings drawn with a dashed keycap, never dimmed.

## Colors

A warm paper-and-ink palette with one spot red; every colour has a light and a dark value (`-dark` keys), resolved per appearance.

### Primary
- **Callout Red** (`marker`): the callout badge fill, identical in both modes so white pixel numerals keep 4.9:1. Also the 14% tint on called keys, and the lit-key fill while a shortcut is recording.
- **Spot Red** (`red` / `red-dark`): non-text marks only. The recording ring and halo on a keycap cell, gesture arrows and tap rings in the glyphs, and the tint of module switches.
- **Red Ink** (`red-text` / `red-text-dark`): red used as text. CONFLICT and NEEDED stamps, the conflict line under a binding, sidebar problem badges, the recording keycap's live text, and destructive or corrective text actions ("Forget", "Check Again"). At least 4.5:1 on paper and console.

### Secondary
- **Print Green** (`green` / `green-dark`): the GRANTED stamp on the Permissions page. Nowhere else.

### Neutral
- **Manual Paper** (`paper` / `paper-dark`): the content ground and the cheat-sheet card.
- **Console Grey** (`console` / `console-dark`): the sidebar, the second neutral layer.
- **Keycap White** (`key` / `key-dark`): keycap and recorder-cell fill, gesture-glyph surfaces, the cheat-sheet preview panel, and the selected binding row.
- **Ink** (`ink` / `ink-dark`): all primary text and all line art. Also the selection fill (Ink.lit), carrying paper-coloured text (Ink.litText).
- **Soft Ink** (`soft` / `soft-dark`): secondary text, notes, unbound and empty states, unlit key legends (at least 7:1 on paper).
- **Rule** (`rule` / `rule-dark`): hairlines between rows, and the outline of fixed, non-editable keycaps.

### Named Rules
**The Ink Selection Rule.** Selection is an ink fill with paper text (sidebar item, highlighted key on the drawing), never red. A selected or hovered binding row takes a keycap-white fill and lights its key and modifiers on the drawing.

**The Spot Colour Rule.** Red is the printer's second plate: callout badges, recording, gesture motion marks, problems, and the module-switch tint. Red as text always uses Red Ink, never Spot Red.

## Typography

**Display Font:** SF Pro (system)
**Body Font:** SF Pro (system)
**Label/Mono Font:** SF Pro Condensed for stamps; drawn 3x5 pixel numerals for callout numbers.

**Character:** The platform face, ranked by weight and size rather than by a second family, so the page reads as a printed reference with Mac-native legibility. Pixel numerals are the one piece of drawn type and appear only inside callout markers.

### Hierarchy
- **Headline** (700, 22 pt): the page title in the header row, above a 2 pt ink rule.
- **Title** (700, 14 to 15 pt): full feature rows and the cheat-sheet card's name; permission titles use 600 at 14 pt.
- **Row** (600, 13 pt): binding and gesture row names, section titles (700), keycap text (with 1 pt tracking).
- **Body** (400, 13 pt): sidebar items, page subtitles in soft ink, inline control labels.
- **Note** (400, 12 pt): source lines under rows ("From Rectangle Pro"), conflict lines, notes, cheat-sheet entries; combos in the cheat sheet use 700 with 0.8 pt tracking.
- **Label** (600, 11 pt): sidebar group names (Controls, Features, System) in sentence case, soft ink; the status line under the brand row at 400.
- **Stamp** (800 condensed, 10 pt, 0.8 pt tracking, uppercase): stamp text only.

### Named Rules
**The Pixel Numeral Rule.** The 3x5 pixel digits are drawn only inside callout markers and in-key badges. Never as running text, headings or counts.

## Layout

A resizable window, 880 x 620 by default (minimum 820 x 560), with a full-size content view: a 208 pt console sidebar, a 1 pt ink divider, then a scrolling paper content column with 28 pt side padding, 40 pt top and 24 pt bottom. The sidebar stacks the brand row (32 pt pixel S, name, live/dry-run status), grouped page list, and the Live / Dry Run segmented control with Pause at its foot.

A page opens with its header row (title, trailing segmented control or module switch, soft subtitle, 2 pt ink rule, 16 pt gap). Binding pages follow with the keyboard drawing (5 rows of 28 pt keys with 4 pt gaps under a 22 pt legend strip such as "⌥⌘ + key", unit capped at 36 pt), then per-module compact feature lines (1 pt ink rule below) and numbered binding rows.

Rows are fixed height: binding rows 36 pt, gesture rows 52 pt, sidebar items 28 pt, cheat-sheet entries 24 pt. The trailing edge is a fixed column: keycap cell 124 pt, then an 80 pt stamp column, so cells align whether or not a stamp is present.

A 4 pt unit (from the icon's pixel) is declared in the theme and most spacing lands on it (4, 8, 12, 16, 28, 40); it is a guideline the layout mostly follows, not an enforced grid.

## Elevation & Depth

The window is flat. Depth comes from the two neutral layers, ink rules and outlines, and the keycap-white fill of cells and drawn keys. The one shadow belongs to the floating cheat-sheet card, which sits over other apps' windows.

### Shadow Vocabulary
- **Floating card** (black at 25%, 24 pt blur, 10 pt down): the hold-⌘ cheat-sheet overlay only.

### Named Rules
**The Printed Page Rule.** Nothing inside the settings window casts a shadow. If an element needs to stand forward, it gets an ink outline or a keycap-white fill.

## Shapes

Square-ish and drawn. Keys, keycap cells and sidebar selection use 4 pt corners; stamps 2 pt; colour swatches 3 pt; the cheat-sheet preview panel 6 pt; the floating card 8 pt. Callout markers and in-key badges are hard squares.

Strokes are fixed by role: 1 pt for hairlines, section rules and the sidebar divider; 1.25 pt for a keycap cell at rest and gesture-glyph surfaces; 1.5 pt for drawn keys, badges, stamps and the preview panel; 1.75 pt for a hovered cell and gesture arrows (square caps, miter joins); 2 pt for the page header rule, the floating card and a recording cell. The Magic Mouse glyph is a fully rounded capsule; the trackpad is a 5 pt-cornered slab.

## Components

### Keycap Cell (recorder)
Tactile and fixed. A 124 x 26 keycap-white cell with 4 pt corners and a 1.25 pt ink outline, combo text at 13 pt semibold with 1 pt tracking. Empty shows "None" in soft ink.
- **Hover:** outline thickens to 1.75 pt.
- **Recording:** 2 pt Spot Red outline plus a 4 pt red halo at 25%, text in Red Ink ("Press keys…", then live modifiers).
- **Module off:** a dashed outline (4 on, 3 off), text unchanged. Still editable.
- **Fixed binding** (taps are always ⌘-Click): same cell outlined in Rule, not editable.

### Callout Marker
An 18 pt square in Callout Red with a 1.5 pt ink stroke and white pixel numerals, in a 26 pt leading column of each binding row. On the keyboard the same badge is 13 pt, drawn inside the called key's top-right corner, and the key's legend shifts left and turns bold. While its shortcut records, the marker inverts: ink fill, red stroke, paper numerals.

### Stamp
Outlined uppercase label (10 pt condensed heavy, 2 pt corners, 1.5 pt stroke in its own colour) sitting in the 80 pt stamp column. CONFLICT and NEEDED are Red Ink and rotated -3 degrees; UNBOUND is soft ink; GRANTED is Print Green.

### Keyboard Diagram
A line drawing of an ANSI Mac keyboard in keycap white with 1.5 pt ink strokes and 4 pt corners, soft-ink legends. Called keys take a 14% Callout Red tint and a numbered badge. Hovering, focusing or selecting a row lights its key and modifiers with an ink fill and paper legend; while recording, the lit keys fill Callout Red with white legends.

### Gesture Glyph
A 64 x 44 drawing: trackpad slab or Magic Mouse capsule in keycap white with a 1.25 pt ink stroke, ink finger dots, and red motion marks (an arrow, or rings for a tap). Mouse arrows sit beside the outline, never across it.

### Binding Row
Callout marker, a 13 pt semibold name over a 12 pt note (source in soft ink, or the conflict in Red Ink, or "Changed · default …"), an optional reset arrow, the keycap cell, and the stamp column. 36 pt high, 1 pt rule below; selected or hovered rows fill keycap white.

### Navigation (sidebar)
Console grey, 208 pt. Items are 28 pt high with a 16 pt SF Symbol in ink and 13 pt text; the selected item fills ink with paper text and 4 pt corners. Problem counts sit trailing in 11 pt bold Red Ink (paper on the selected item). Arrow keys move the selection.

### Cheat Sheet Card
The hold-⌘ overlay: paper card, 8 pt corners, 2 pt ink border, 22 pt padding, the floating shadow. Brand row, then columns of groups, each headed 12 pt bold over a 1.5 pt ink rule, entries 24 pt high over hairlines, combos bold and tracked; gestures as glyph plus combo. In settings the same content previews in a keycap-white panel with a 1.5 pt ink outline and 6 pt corners.

### Native controls
Segmented pickers, switches, checkboxes and push buttons stay AppKit. Module switches (InkToggle) are tinted Spot Red; segmented controls, checkboxes and push buttons keep their system appearance. Text-only actions are borderless: soft ink for neutral ("Pause Super App"), Red Ink for corrective or destructive ("Forget", "Check Again").

### Brand assets
The app icon is a pixel-art red S with a black outline, white highlight and grey drop shadow on a silver squircle, drawn by `tools/make-icons.swift`; its reds come from that script, not from these UI tokens. The menu-bar badge is a template image: solid for live, outlined for dry run, a corner dot when awake, dimmed when paused, red when the mic is muted.

### Not yet in this world
The clipboard picker, the mic HUD, the QR result panel, the drag shelf (paper sheet, console header and action strip, dashed drop area when empty, ink selection on tiles, red outline while a drop hovers) and the selection bar (paper strip, 1.5 pt ink outline, buttons fill with ink on hover) use the same system. AppKit surfaces take the tokens from `InkNS` and draw panels with `InkPanelView` (paper fill, 2 pt ink outline, 8 pt corners) and outlined cells with `InkLabel` (keycaps such as ⌘1, stamp-style labels such as SD-JWT · DECODED); their selection is the same ink fill with paper text. The install window (`tools/make-dmg-background.swift`) is dark art with a #77746F label band under each icon, so Finder's black (light mode) or white (dark mode) labels both read at about 4.5:1.

## Do's and Don'ts

### Do:
- **Do** draw the device being controlled and number its called keys, with the badge inside the key's top-right corner and the same number on the row.
- **Do** use ink for selection (ink fill, paper text) and keep red for callouts, recording, motion marks, problems and the module-switch tint.
- **Do** set red text in Red Ink (#A8191F light, #FF8A8F dark), never Spot Red.
- **Do** keep combos in fixed 124 pt keycap cells with an 80 pt stamp column, so the column never moves.
- **Do** show a module-off binding with a dashed keycap outline at full contrast.
- **Do** keep strokes to the role weights (1, 1.25, 1.5, 1.75, 2 pt).
- **Do** use Mac keycap glyphs (⌘ ⌥ ⇧ ⌃ ⌫ ⎋) for keys and combos; they are the manual's material.

### Don't:
- **Don't** use System Settings' grouped inset forms or coloured icon tiles.
- **Don't** stamp normal state: no ON or OFF stamps. Stamps mark exceptions (CONFLICT, UNBOUND, NEEDED, GRANTED).
- **Don't** dim a settings binding row because its module is off; the dashed keycap carries that state. (The cheat sheet, a quick reference, lists only active, bound shortcuts.)
- **Don't** draw leader lines from callouts across the keyboard.
- **Don't** use pixel numerals outside callout markers.
- **Don't** add shadows inside the settings window; the cheat-sheet overlay is the only floating surface.
