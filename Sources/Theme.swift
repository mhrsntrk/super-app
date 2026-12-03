// Handheld Manual: the settings window's visual system.
// Printed-manual paper, console-grey sidebar, ink line art, icon red for callouts.

import AppKit
import SwiftUI

enum Ink {
    private static func dyn(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            let hex = a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255,
                           blue: CGFloat(hex & 0xff) / 255, alpha: 1)
        })
    }
    static let paper = dyn(0xF3F1EA, 0x1C1B19)       // content ground
    static let console = dyn(0xCFCBC3, 0x262522)     // sidebar, second neutral layer
    static let key = dyn(0xFBFAF6, 0x24231F)         // keycap and cell fill
    static let ink = dyn(0x1B1B1B, 0xECE8DF)         // text and line art
    static let soft = dyn(0x55524B, 0xA9A49A)        // secondary text (≥ 7:1 on paper)
    static let rule = dyn(0xD4CFC4, 0x3A3833)        // hairlines
    static let red = dyn(0xD7262E, 0xF0525A)         // non-text marks: recording ring, switch tint
    static let redText = dyn(0xA8191F, 0xFF8A8F)     // red used as text (≥ 4.5:1 on paper and console)
    static let marker = Color(red: 0xD7 / 255, green: 0x26 / 255, blue: 0x2E / 255)  // callout fill, both modes (white numerals 4.9:1)
    static let green = dyn(0x2F6B2F, 0x7FBF6A)       // ON stamps
    static let lit = dyn(0x1B1B1B, 0xECE8DF)         // highlighted key fill
    static let litText = dyn(0xF3F1EA, 0x1C1B19)
}

/// The same tokens as NSColor, for the AppKit surfaces (clipboard picker, HUD).
enum InkNS {
    private static func dyn(_ light: UInt32, _ dark: UInt32) -> NSColor {
        NSColor(name: nil) { a in
            let hex = a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255,
                           blue: CGFloat(hex & 0xff) / 255, alpha: 1)
        }
    }
    static let paper = dyn(0xF3F1EA, 0x1C1B19)
    static let console = dyn(0xCFCBC3, 0x262522)
    static let key = dyn(0xFBFAF6, 0x24231F)
    static let ink = dyn(0x1B1B1B, 0xECE8DF)
    static let soft = dyn(0x55524B, 0xA9A49A)
    static let rule = dyn(0xD4CFC4, 0x3A3833)
    static let redText = dyn(0xA8191F, 0xFF8A8F)
    static let litText = dyn(0xF3F1EA, 0x1C1B19)
    static let marker = NSColor(srgbRed: 0xD7 / 255, green: 0x26 / 255, blue: 0x2E / 255, alpha: 1)
}

/// 4 pt grid, from the icon's pixel unit.
enum Grid {
    static let u: CGFloat = 4
    static func x(_ n: CGFloat) -> CGFloat { n * u }
}

// MARK: - Pixel numerals (3 x 5), only for callout markers

private let digits: [Character: [String]] = [
    "0": ["111", "101", "101", "101", "111"], "1": ["010", "110", "010", "010", "111"],
    "2": ["111", "001", "111", "100", "111"], "3": ["111", "001", "111", "001", "111"],
    "4": ["101", "101", "111", "001", "001"], "5": ["111", "100", "111", "001", "111"],
    "6": ["111", "100", "111", "101", "111"], "7": ["111", "001", "010", "010", "010"],
    "8": ["111", "101", "111", "101", "111"], "9": ["111", "101", "111", "001", "111"],
]

/// Draws `n` in pixel numerals, centred in `rect`.
func drawPixelNumber(_ n: Int, in rect: CGRect, px: CGFloat, color: Color, ctx: inout GraphicsContext) {
    let s = String(n)
    let w = CGFloat(s.count * 4 - 1) * px, h = 5 * px
    var x = rect.midX - w / 2
    let y = rect.midY - h / 2
    for ch in s {
        for (r, row) in (digits[ch] ?? []).enumerated() {
            for (c, bit) in row.enumerated() where bit == "1" {
                ctx.fill(Path(CGRect(x: x + CGFloat(c) * px, y: y + CGFloat(r) * px, width: px, height: px)), with: .color(color))
            }
        }
        x += 4 * px
    }
}

/// A red callout marker with a pixel number, as drawn on the diagrams and beside each row.
struct CalloutMarker: View {
    let number: Int
    var size: CGFloat = 20
    /// While its shortcut is being recorded the marker inverts to ink.
    var recording = false
    var body: some View {
        Canvas { ctx, sz in
            let r = CGRect(origin: .zero, size: sz).insetBy(dx: 0.75, dy: 0.75)
            ctx.fill(Path(r), with: .color(recording ? Ink.ink : Ink.marker))
            ctx.stroke(Path(r), with: .color(recording ? Ink.marker : Ink.ink), lineWidth: 1.5)
            drawPixelNumber(number, in: r, px: size >= 20 ? 2 : 1.6, color: recording ? Ink.paper : .white, ctx: &ctx)
        }
        .frame(width: size + (number > 9 ? 6 : 0), height: size)
        .accessibilityHidden(true)
    }
}

/// ON / OFF / CONFLICT / NEEDED stamps that sit at the end of a row.
struct Stamp: View {
    enum Kind { case on, off, conflict, needed, granted, unbound }
    let kind: Kind
    var text: String {
        switch kind { case .on: "ON"; case .off: "OFF"; case .conflict: "CONFLICT"; case .needed: "NEEDED"; case .granted: "GRANTED"; case .unbound: "UNBOUND" }
    }
    var color: Color {
        switch kind { case .on, .granted: Ink.green; case .off, .unbound: Ink.soft; case .conflict, .needed: Ink.redText }
    }
    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .heavy).width(.condensed))
            .tracking(0.8)
            .foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .overlay(RoundedRectangle(cornerRadius: 2).stroke(color, lineWidth: 1.5))
            .rotationEffect(.degrees(kind == .conflict || kind == .needed ? -3 : 0))
            .accessibilityHidden(true)
    }
}

/// A switch in the manual's ink.
struct InkToggle: View {
    let title: String
    @Binding var isOn: Bool
    var body: some View {
        Toggle(title, isOn: $isOn).toggleStyle(.switch).tint(Ink.red).labelsHidden().accessibilityLabel(title)
    }
}

/// Pixel S brand mark, same construction as the app icon.
struct BrandMark: View {
    var body: some View {
        Image(nsImage: NSImage(named: "AppIcon") ?? NSImage())
            .resizable().interpolation(.none).frame(width: 32, height: 32)
            .accessibilityHidden(true)
    }
}

// MARK: - AppKit primitives (resolve dynamic colours at draw time, so light/dark switch live)

/// A flat printed panel: fill, ink outline, corner radius. No shadow.
final class InkPanelView: NSView {
    var fill: NSColor { didSet { needsDisplay = true } }
    var stroke: NSColor?
    var lineWidth: CGFloat
    var radius: CGFloat
    /// Draw only a rule along the bottom edge instead of a full outline.
    var bottomRuleOnly = false

    init(fill: NSColor, stroke: NSColor? = nil, lineWidth: CGFloat = 0, radius: CGFloat = 0) {
        self.fill = fill; self.stroke = stroke; self.lineWidth = lineWidth; self.radius = radius
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
        let p = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
        fill.setFill(); p.fill()
        guard let stroke, lineWidth > 0 else { return }
        stroke.setStroke()
        if bottomRuleOnly {
            let rule = NSBezierPath()
            rule.move(to: NSPoint(x: bounds.minX, y: bounds.minY + lineWidth / 2))
            rule.line(to: NSPoint(x: bounds.maxX, y: bounds.minY + lineWidth / 2))
            rule.lineWidth = lineWidth; rule.stroke()
        } else {
            p.lineWidth = lineWidth; p.stroke()
        }
    }
}

/// Text in an outlined cell: keycaps (⌘1) and stamps (SD-JWT · DECODED).
final class InkLabel: NSView {
    var text = "" { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    var font: NSFont
    var color: NSColor = InkNS.ink
    var border: NSColor = InkNS.ink
    var fill: NSColor? = nil
    var radius: CGFloat = 4
    var inset = NSSize(width: 6, height: 2)
    var tracking: CGFloat = 0

    init(font: NSFont) { self.font = font; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }

    private var attributed: NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .kern: tracking])
    }
    override var intrinsicContentSize: NSSize {
        guard !text.isEmpty else { return .zero }
        let s = attributed.size()
        return NSSize(width: ceil(s.width) + inset.width * 2, height: ceil(s.height) + inset.height * 2)
    }
    override func draw(_ dirtyRect: NSRect) {
        guard !text.isEmpty else { return }
        let r = bounds.insetBy(dx: 0.75, dy: 0.75)
        let p = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
        if let fill { fill.setFill(); p.fill() }
        border.setStroke(); p.lineWidth = 1.25; p.stroke()
        let s = attributed.size()
        attributed.draw(at: NSPoint(x: bounds.midX - s.width / 2, y: bounds.midY - s.height / 2))
    }
}
