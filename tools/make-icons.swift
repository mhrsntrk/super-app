// Draws the Super App icons as pixel art. Run: swift tools/make-icons.swift
// Outputs Resources/AppIcon.icns and the menu-bar template images.
import AppKit

typealias Px = (x: Int, y: Int)

// The S glyph, 14 x 19 units: bars 3 tall, verticals 4 wide. Row 0 is the top.
let glyphW = 14, glyphH = 19
func sGlyph() -> Set<String> {
    var s = Set<String>()
    func rect(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) {
        for y in y0...y1 { for x in x0...x1 { s.insert("\(x),\(y)") } }
    }
    rect(0, 0, 13, 2)     // top bar
    rect(0, 0, 3, 10)     // upper-left stroke
    rect(0, 8, 13, 10)    // middle bar
    rect(10, 8, 13, 18)   // lower-right stroke
    rect(0, 16, 13, 18)   // bottom bar
    rect(10, 3, 13, 4)    // top terminal
    rect(0, 14, 3, 15)    // bottom terminal
    // stepped (rounded) outer corners
    for c in ["0,0", "1,0", "0,1", "13,0", "12,0", "13,1", "0,18", "1,18", "0,17", "13,18", "12,18", "13,17",
              "13,4", "0,14", "13,8", "0,10"] { s.remove(c) }
    return s
}

func png(_ size: Int, _ draw: (CGContext) -> Void) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext
    cg.translateBy(x: 0, y: CGFloat(size)); cg.scaleBy(x: 1, y: -1)  // top-left origin
    draw(cg)
    NSGraphicsContext.current = nil
    return rep.representation(using: .png, properties: [:])!
}

func color(_ hex: UInt32) -> CGColor {
    CGColor(red: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: 1)
}

// MARK: App icon (512 master, 32-unit grid of 16 px)

func appIcon(_ size: Int) -> Data {
    png(size) { cg in
        let k = CGFloat(size) / 512
        cg.scaleBy(x: k, y: k)
        cg.interpolationQuality = .none
        // silver squircle, as Copy Center
        let bg = CGPath(roundedRect: CGRect(x: 50, y: 50, width: 412, height: 412), cornerWidth: 92, cornerHeight: 92, transform: nil)
        cg.addPath(bg); cg.setFillColor(color(0xC0C0C0)); cg.fillPath()

        let glyph = sGlyph()
        func has(_ x: Int, _ y: Int) -> Bool { glyph.contains("\(x),\(y)") }
        let u: CGFloat = 16, ox: CGFloat = 120, oy: CGFloat = 72
        func cell(_ x: Int, _ y: Int, _ c: UInt32, dx: Int = 0, dy: Int = 0) {
            cg.setFillColor(color(c))
            cg.fill(CGRect(x: ox + CGFloat(x + 1 + dx) * u, y: oy + CGFloat(y + 1 + dy) * u, width: u, height: u))
        }
        // outline = empty cells touching the glyph (8-neighbourhood)
        var outline: [Px] = []
        for y in -1...glyphH { for x in -1...glyphW where !has(x, y) {
            if (-1...1).contains(where: { dy in (-1...1).contains { dx in has(x + dx, y + dy) } }) { outline.append((x, y)) }
        } }
        for p in outline { cell(p.x, p.y, 0x808080, dx: 1, dy: 1) }          // drop shadow
        for y in 0..<glyphH { for x in 0..<glyphW where has(x, y) { cell(x, y, 0x808080, dx: 1, dy: 1) } }
        for p in outline { cell(p.x, p.y, 0x000000) }                         // outline
        for y in 0..<glyphH { for x in 0..<glyphW where has(x, y) {
            let lit = !has(x, y - 1) || !has(x - 1, y)
            let dark = !has(x, y + 1) || !has(x + 1, y)
            cell(x, y, lit && !dark ? 0xFF6A5A : dark && !lit ? 0x9E0000 : 0xE00000)
        } }
        // pixel sparkle: the "super"
        for (x, y) in [(17, -1), (17, 1), (16, 0), (18, 0)] { cell(x, y, 0xFFFFFF) }
        cell(17, 0, 0xFFD400)
    }
}

// MARK: Menu-bar template (18 pt: badge with a knocked-out S)

func menuIcon(scale: Int, hollow: Bool, awake: Bool = false) -> Data {
    png(18 * scale) { cg in
        let u = CGFloat(scale)
        func px(_ x: Int, _ y: Int) { cg.fill(CGRect(x: CGFloat(x) * u, y: CGFloat(y) * u, width: u, height: u)) }
        cg.setFillColor(.black)
        // stepped-corner badge, 16 x 16 pt at (1,1)
        var badge = Set<String>()
        for y in 1...16 { for x in 1...16 {
            let cx = min(x - 1, 16 - x), cy = min(y - 1, 16 - y)
            if cx + cy >= 2 || (cx >= 1 && cy >= 1) { badge.insert("\(x),\(y)") }
        } }
        if awake {
            // notch the top-right corner and drop a 3x3 pixel "on" dot into it
            for y in 1...3 { for x in 14...16 { badge.remove("\(x),\(y)") } }
            for y in 0...1 { for x in 16...17 { px(x, y) } }
        }
        // 8 x 10 S, stroke 2, at (5,4)
        var s = Set<String>()
        func r(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) { for y in y0...y1 { for x in x0...x1 { s.insert("\(x + 5),\(y + 4)") } } }
        r(0, 0, 7, 1); r(0, 0, 1, 5); r(0, 4, 7, 5); r(6, 4, 7, 9); r(0, 8, 7, 9); r(6, 2, 7, 2); r(0, 7, 1, 7)
        for c in ["5,4", "12,4", "5,13", "12,13", "5,9", "12,8"] { s.remove(c) }
        if hollow {
            // dry run: badge outline only, S solid
            for p in badge {
                let xy = p.split(separator: ",").map { Int($0)! }
                let edge = [(0, 1), (1, 0), (0, -1), (-1, 0)].contains { !badge.contains("\(xy[0] + $0.0),\(xy[1] + $0.1)") }
                if edge { px(xy[0], xy[1]) }
            }
            for p in s { let xy = p.split(separator: ",").map { Int($0)! }; px(xy[0], xy[1]) }
        } else {
            for p in badge.subtracting(s) { let xy = p.split(separator: ",").map { Int($0)! }; px(xy[0], xy[1]) }
        }
    }
}

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let res = root.appendingPathComponent("Resources")
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! appIcon(base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try! appIcon(base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
try! appIcon(1024).write(to: res.appendingPathComponent("AppIcon-1024.png"))
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", res.appendingPathComponent("AppIcon.icns").path]
try! p.run(); p.waitUntilExit()
for (name, hollow) in [("MenuIcon", false), ("MenuIconDry", true)] {
    for awake in [false, true] {
        let n = name + (awake ? "Awake" : "")
        try! menuIcon(scale: 1, hollow: hollow, awake: awake).write(to: res.appendingPathComponent("\(n).png"))
        try! menuIcon(scale: 2, hollow: hollow, awake: awake).write(to: res.appendingPathComponent("\(n)@2x.png"))
    }
}
print("icons written to \(res.path)")
