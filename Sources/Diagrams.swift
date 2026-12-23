// Line drawings for the manual: a keyboard with numbered callouts, and gesture glyphs.

import SwiftUI

struct KeyCallout: Equatable {
    let number: Int
    let combo: KeyCombo
}

/// ANSI keyboard, 14.5 units wide. (label, key code, width in units)
private let keyboardRows: [[(String, UInt32, CGFloat)]] = [
    [("`", 50, 1), ("1", 18, 1), ("2", 19, 1), ("3", 20, 1), ("4", 21, 1), ("5", 23, 1), ("6", 22, 1), ("7", 26, 1),
     ("8", 28, 1), ("9", 25, 1), ("0", 29, 1), ("-", 27, 1), ("=", 24, 1), ("⌫", 51, 1.5)],
    [("⇥", 48, 1.5), ("Q", 12, 1), ("W", 13, 1), ("E", 14, 1), ("R", 15, 1), ("T", 17, 1), ("Y", 16, 1), ("U", 32, 1),
     ("I", 34, 1), ("O", 31, 1), ("P", 35, 1), ("[", 33, 1), ("]", 30, 1), ("\\", 42, 1)],
    [("⇪", 57, 1.75), ("A", 0, 1), ("S", 1, 1), ("D", 2, 1), ("F", 3, 1), ("G", 5, 1), ("H", 4, 1), ("J", 38, 1),
     ("K", 40, 1), ("L", 37, 1), (";", 41, 1), ("'", 39, 1), ("↩", 36, 1.75)],
    [("⇧", 56, 2.25), ("Z", 6, 1), ("X", 7, 1), ("C", 8, 1), ("V", 9, 1), ("B", 11, 1), ("N", 45, 1), ("M", 46, 1),
     (",", 43, 1), (".", 47, 1), ("/", 44, 1), ("⇧", 60, 2.25)],
    [("fn", 63, 1), ("⌃", 59, 1), ("⌥", 58, 1), ("⌘", 55, 1.25), ("", 49, 5), ("⌘", 54, 1.25), ("⌥", 61, 1),
     ("←", 123, 1), ("↑↓", 126, 1), ("→", 124, 1)],
]

private func modifierKeys(_ mods: UInt32) -> Set<UInt32> {
    var s = Set<UInt32>()
    if mods & 256 != 0 { s.insert(55) }      // ⌘
    if mods & 512 != 0 { s.insert(56) }      // ⇧
    if mods & 2048 != 0 { s.insert(58) }     // ⌥
    if mods & 4096 != 0 { s.insert(59) }     // ⌃
    return s
}

/// Keyboard with numbered callouts: each called key wears its number as a pixel badge on
/// its top-right corner, so no leader ever crosses another key.
struct KeyboardDiagram: View {
    let callouts: [KeyCallout]
    var highlight: KeyCombo? = nil
    var recording = false
    /// Number of the callout being recorded, drawn inverted.
    var recordingNumber: Int? = nil

    static let keyH: CGFloat = 28, gap: CGFloat = 4, legendStrip: CGFloat = 22, badgeRise: CGFloat = 0
    /// Height the drawing needs at any width.
    static var height: CGFloat { legendStrip + badgeRise + 5 * keyH + 4 * gap + 2 }

    /// "⌥⌘ + key" when every callout shares its modifiers.
    private var legend: String? {
        let mods = Set(callouts.map(\.combo.mods))
        guard mods.count == 1, let m = mods.first, m != 0 else { return nil }
        return modifierSymbols(m) + " + key"
    }

    var body: some View {
        Canvas { ctx, size in
            let gap = Self.gap, keyH = Self.keyH
            let unit = min((size.width - 2) / 14.5, 36)
            let originX = (size.width - unit * 14.5) / 2
            let top = Self.legendStrip + Self.badgeRise
            var frames: [UInt32: CGRect] = [:]

            let lit: Set<UInt32> = highlight.map { modifierKeys($0.mods).union([$0.key]) } ?? []
            let called = Set(callouts.map(\.combo.key))
            func drawKey(_ rect: CGRect, _ label: String, _ code: UInt32) {
                frames[code] = rect
                let path = Path(roundedRect: rect, cornerRadius: 4)
                let on = lit.contains(code), isCalled = called.contains(code)
                ctx.fill(path, with: .color(on ? (recording ? Ink.marker : Ink.lit) : (isCalled ? Ink.marker.opacity(0.14) : Ink.key)))
                ctx.stroke(path, with: .color(Ink.ink), lineWidth: 1.5)
                if !label.isEmpty {
                    // Called keys shift their legend left to make room for the number badge.
                    ctx.draw(Text(label).font(.system(size: min(12, rect.height * 0.5), weight: on || isCalled ? .bold : .regular))
                                .foregroundColor(on ? (recording ? .white : Ink.litText) : (isCalled ? Ink.ink : Ink.soft)),
                             at: CGPoint(x: isCalled ? rect.minX + (rect.width - 13) / 2 : rect.midX, y: rect.midY))
                }
            }
            for (r, row) in keyboardRows.enumerated() {
                var x = originX
                for (label, code, w) in row {
                    let rect = CGRect(x: x + gap / 2, y: top + CGFloat(r) * (keyH + gap), width: unit * w - gap, height: keyH)
                    if label == "↑↓" {
                        // half-height arrow pair, as on the Mac keyboard
                        let h = (keyH - 2) / 2
                        drawKey(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: h), "↑", 126)
                        drawKey(CGRect(x: rect.minX, y: rect.minY + h + 2, width: rect.width, height: h), "↓", 125)
                    } else {
                        drawKey(rect, label, code)
                    }
                    x += unit * w
                }
            }
            if let legend {
                ctx.draw(Text(legend).font(.system(size: 12, weight: .semibold)).foregroundColor(Ink.soft),
                         at: CGPoint(x: originX + 2, y: Self.legendStrip / 2), anchor: .leading)
            }
            // Badges sit inside the called key's top-right corner, within its bounds.
            let badge: CGFloat = 13
            for c in callouts {
                guard let f = frames[c.combo.key] else { continue }
                let w = badge + (c.number > 9 ? 5 : 0)
                let br = CGRect(x: f.maxX - w - 1.5, y: f.minY + 1.5, width: w, height: badge)
                let inverted = c.number == recordingNumber
                ctx.fill(Path(br), with: .color(inverted ? Ink.ink : Ink.marker))
                ctx.stroke(Path(br.insetBy(dx: 0.75, dy: 0.75)), with: .color(inverted ? Ink.marker : Ink.ink), lineWidth: 1.5)
                drawPixelNumber(c.number, in: br, px: 1.4, color: inverted ? Ink.paper : .white, ctx: &ctx)
            }
        }
        .frame(height: Self.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Keyboard diagram with \(callouts.count) numbered keys")
    }
}

/// Small drawing of a gesture: the surface, finger dots, and an arrow or tap rings.
struct GestureGlyph: View {
    enum Motion { case left, right, up, down, tap }
    let mouse: Bool
    let fingers: Int
    let motion: Motion
    var width: CGFloat = 64
    var height: CGFloat = 44

    var body: some View {
        Canvas { ctx, size in
            let k = size.height / 44
            let surface: CGRect = mouse
                ? CGRect(x: size.width / 2 - 15 * k - 6 * k, y: 2, width: 30 * k, height: size.height - 4)
                : CGRect(x: 2, y: 4 * k, width: size.width - 4, height: size.height - 8 * k)
            let p = mouse ? Path(roundedRect: surface, cornerRadius: 15 * k) : Path(roundedRect: surface, cornerRadius: 5 * k)
            ctx.fill(p, with: .color(Ink.key))
            ctx.stroke(p, with: .color(Ink.ink), lineWidth: 1.25)
            let c = CGPoint(x: surface.midX, y: surface.midY)
            let spacing: CGFloat = (mouse ? 7 : 8) * k
            let dots = (0..<fingers).map { i in
                CGPoint(x: c.x + (CGFloat(i) - CGFloat(fingers - 1) / 2) * spacing, y: c.y + (mouse ? -6 * k : 0))
            }
            let r = 2.5 * k
            for d in dots { ctx.fill(Path(ellipseIn: CGRect(x: d.x - r, y: d.y - r, width: 2 * r, height: 2 * r)), with: .color(Ink.ink)) }
            let red = Ink.red
            switch motion {
            case .tap:
                for d in dots { ctx.stroke(Path(ellipseIn: CGRect(x: d.x - 2 * r, y: d.y - 2 * r, width: 4 * r, height: 4 * r)), with: .color(red), lineWidth: 1.25) }
            default:
                let (dx, dy): (CGFloat, CGFloat) = switch motion { case .left: (-1, 0); case .right: (1, 0); case .up: (0, -1); default: (0, 1) }
                let start: CGPoint, len: CGFloat
                if mouse {
                    // arrow beside the mouse, so it never crosses the outline
                    len = surface.height * 0.55
                    start = CGPoint(x: surface.maxX + 8 * k, y: surface.midY - dy * len / 2)
                } else if dy != 0 {
                    len = surface.height * 0.28
                    start = CGPoint(x: c.x, y: c.y + dy * 4 * k)
                } else {
                    len = 14 * k
                    start = CGPoint(x: c.x + dx * (CGFloat(fingers) * spacing / 2 + 1), y: c.y)
                }
                let end = CGPoint(x: start.x + dx * len, y: start.y + dy * len)
                var a = Path(); a.move(to: start); a.addLine(to: end)
                // arrowhead
                let back = CGPoint(x: end.x - dx * 4, y: end.y - dy * 4)
                a.move(to: CGPoint(x: back.x - dy * 3.5, y: back.y - dx * 3.5)); a.addLine(to: end)
                a.addLine(to: CGPoint(x: back.x + dy * 3.5, y: back.y + dx * 3.5))
                ctx.stroke(a, with: .color(red), style: StrokeStyle(lineWidth: 1.75, lineCap: .square, lineJoin: .miter))
            }
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }
}

extension Gesture {
    var motion: GestureGlyph.Motion {
        switch self {
        case .tpSwipeLeft: .left
        case .tpSwipeRight: .right
        case .tpSwipeUp, .mouseSwipeUp: .up
        case .tpSwipeDown, .mouseSwipeDown: .down
        case .tpTap, .mouseTap: .tap
        }
    }
}

/// A trackpad with one slider zone marked and a red up-and-down arrow in it.
struct SliderGlyph: View {
    let side: SliderSide
    let share: CGFloat
    var width: CGFloat = 64
    var height: CGFloat = 44

    var body: some View {
        Canvas { ctx, size in
            let k = size.height / 44
            let pad = CGRect(x: 2, y: 4 * k, width: size.width - 4, height: size.height - 8 * k)
            let outline = Path(roundedRect: pad, cornerRadius: 5 * k)
            ctx.fill(outline, with: .color(Ink.key))
            let w = pad.width * share
            let zone = CGRect(x: side == .left ? pad.minX : pad.maxX - w, y: pad.minY, width: w, height: pad.height)
            var inner = ctx
            inner.clip(to: outline)
            inner.fill(Path(zone), with: .color(Ink.rule))
            ctx.stroke(outline, with: .color(Ink.ink), lineWidth: 1.25)
            let x = zone.midX, top = pad.minY + 6 * k, bottom = pad.maxY - 6 * k, head: CGFloat = 3.5
            var a = Path()
            a.move(to: CGPoint(x: x, y: top)); a.addLine(to: CGPoint(x: x, y: bottom))
            for (tip, back) in [(top, top + 4), (bottom, bottom - 4)] {
                a.move(to: CGPoint(x: x - head, y: back)); a.addLine(to: CGPoint(x: x, y: tip)); a.addLine(to: CGPoint(x: x + head, y: back))
            }
            ctx.stroke(a, with: .color(Ink.red), style: StrokeStyle(lineWidth: 1.75, lineCap: .square, lineJoin: .miter))
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }
}
