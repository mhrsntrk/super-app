// Draws the install window background for the DMG, in the Handheld Manual world.
// Run: swift tools/make-dmg-background.swift . <version>
// Writes Resources/dmg-background.tiff (1x + 2x). Window is 640 x 400 pt; icons sit at
// x 170 and 470, y 196 (Finder coordinates, top-left origin), 112 pt icons; Finder prints each
// name inside the plate below its icon.

import AppKit

let W: CGFloat = 640, H: CGFloat = 428   // 28 pt spare: Finder may count the title bar in the window height
let version = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "1.0"

func hex(_ v: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(v >> 16 & 0xff) / 255, green: CGFloat(v >> 8 & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: a)
}
let paper = hex(0x1C1B19), console = hex(0x262522), ink = hex(0xECE8DF), soft = hex(0xA9A49A), rule = hex(0x3A3833)
let labelBand = hex(0x77746F)   // relative luminance ~0.18: white 4.6:1, black 4.5:1
let red = hex(0xD7262E), redLit = hex(0xFF6A5A), redDark = hex(0x9E0000), black = hex(0x000000), shadow = hex(0x0E0D0C)

let digits: [Character: [String]] = [
    "1": ["010", "110", "010", "010", "111"], "2": ["111", "001", "111", "100", "111"],
]

func render(scale: CGFloat) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * scale), pixelsHigh: Int(H * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: W, height: H)
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext
    cg.interpolationQuality = .none
    // top-left origin, like Finder's icon coordinates
    cg.translateBy(x: 0, y: H); cg.scaleBy(x: 1, y: -1)

    func fill(_ r: CGRect, _ c: NSColor) { cg.setFillColor(c.cgColor); cg.fill(r) }
    func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ font: NSFont, _ c: NSColor, center: Bool = false, tracking: CGFloat = 0) {
        let attr = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: c, .kern: tracking])
        let size = attr.size()
        cg.saveGState()
        cg.translateBy(x: 0, y: H); cg.scaleBy(x: 1, y: -1)   // AppKit text wants bottom-left
        attr.draw(at: NSPoint(x: center ? x - size.width / 2 : x, y: H - y - size.height))
        cg.restoreGState()
    }

    // Ground and frame
    fill(CGRect(x: 0, y: 0, width: W, height: H), paper)
    fill(CGRect(x: 0, y: 0, width: W, height: 92), console)
    fill(CGRect(x: 0, y: 92, width: W, height: 2), ink)

    // Header: title and instruction
    text("Super App", 36, 26, .systemFont(ofSize: 24, weight: .bold), ink)
    text("Drag Super App onto Applications to install.", 36, 58, .systemFont(ofSize: 13), soft)
    text("v\(version)", W - 36 - NSAttributedString(string: "v\(version)", attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold)]).size().width,
         32, .systemFont(ofSize: 12, weight: .semibold), soft)

    // Icon plates: keycap outlines the icons sit in, with step badges
    for (i, cx) in [170.0, 470.0].enumerated() {
        let plate = CGRect(x: cx - 84, y: 124, width: 168, height: 168)
        let p = CGPath(roundedRect: plate, cornerWidth: 10, cornerHeight: 10, transform: nil)
        // Label band: Finder writes icon names in black (light mode) or white (dark mode).
        // This warm mid-grey gives both about 4.5:1, so the name reads in either mode.
        cg.saveGState(); cg.addPath(p); cg.clip()
        fill(CGRect(x: plate.minX, y: 254, width: plate.width, height: plate.maxY - 254), labelBand)
        cg.restoreGState()
        cg.addPath(p); cg.setStrokeColor(rule.cgColor); cg.setLineWidth(1.5); cg.strokePath()
        // pixel step badge on the plate's top-right corner
        let b = CGRect(x: plate.maxX - 30, y: plate.minY + 8, width: 22, height: 22)
        fill(b, red)
        cg.setStrokeColor(black.cgColor); cg.setLineWidth(1.5); cg.stroke(b.insetBy(dx: 0.75, dy: 0.75))
        let px: CGFloat = 2.4
        let d = digits[i == 0 ? "1" : "2"]!
        let ox = b.midX - 1.5 * px, oy = b.midY - 2.5 * px
        for (r, row) in d.enumerated() { for (c, bit) in row.enumerated() where bit == "1" {
            fill(CGRect(x: ox + CGFloat(c) * px, y: oy + CGFloat(r) * px, width: px, height: px), .white)
        } }
    }

    // Pixel arrow between the plates, built like the app icon: outline, highlight, shade, drop shadow.
    let u: CGFloat = 6
    var cells = Set<[Int]>()
    for x in 0..<9 { for y in 3..<6 { cells.insert([x, y]) } }               // shaft
    for x in 9..<14 { let h = 13 - x; for y in (4 - h)...(4 + h) { cells.insert([x, y]) } }  // head
    let ax = 320 - 7 * u, ay = 208 - 4.5 * u
    func cell(_ c: [Int], _ col: NSColor, dx: Int = 0, dy: Int = 0) {
        fill(CGRect(x: ax + CGFloat(c[0] + dx) * u, y: ay + CGFloat(c[1] + dy) * u, width: u, height: u), col)
    }
    var outline = Set<[Int]>()
    for c in cells { for dx in -1...1 { for dy in -1...1 where !cells.contains([c[0] + dx, c[1] + dy]) { outline.insert([c[0] + dx, c[1] + dy]) } } }
    for c in outline.union(cells) { cell(c, shadow, dx: 1, dy: 1) }
    for c in outline { cell(c, black) }
    for c in cells {
        let lit = !cells.contains([c[0], c[1] - 1])
        let dark = !cells.contains([c[0], c[1] + 1])
        cell(c, lit ? redLit : dark ? redDark : red)
    }

    // Footer rule and note
    fill(CGRect(x: 36, y: 356, width: W - 72, height: 1), rule)
    text("Signed and notarized. Opens from the menu bar; grant Accessibility on first launch.", 36, 366,
         .systemFont(ofSize: 11), soft)

    NSGraphicsContext.current = nil
    return rep.representation(using: .png, properties: [:])!
}

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let tmp = FileManager.default.temporaryDirectory
let p1 = tmp.appendingPathComponent("dmg-bg.png"), p2 = tmp.appendingPathComponent("dmg-bg@2x.png")
try! render(scale: 1).write(to: p1)
try! render(scale: 2).write(to: p2)
try? FileManager.default.copyItem(at: p2, to: root.appendingPathComponent("Resources/dmg-background-preview.png"))
let out = root.appendingPathComponent("Resources/dmg-background.tiff")
try? FileManager.default.removeItem(at: out)
let t = Process()
t.executableURL = URL(fileURLWithPath: "/usr/bin/tiffutil")
t.arguments = ["-cathidpicheck", p1.path, p2.path, "-out", out.path]
try! t.run(); t.waitUntilExit()
print("wrote \(out.path)")
