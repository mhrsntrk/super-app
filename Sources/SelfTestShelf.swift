// `--test-shelf <dir>`: exercises image shrinking and every shelf action in a temporary
// folder (never the real iCloud shelf), then renders the shelf and selection bar.

import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

@MainActor
func shelfSelfTest(renderTo dir: String) async {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("superapp-shelftest-\(UUID().uuidString.prefix(6))")
    try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    let store = ShelfStore.shared
    store.overrideDir = tmp
    store.relocate()
    func t(_ s: String) { log("shelftest " + s) }

    // 1. Sample files: a text screenshot (opaque, alpha channel present), a photo-like JPEG with GPS, a transparent PNG.
    func bitmap(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> CGImage {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        draw(ctx); return ctx.makeImage()!
    }
    let shot = bitmap(1600, 1000) { c in
        c.setFillColor(.white); c.fill(CGRect(x: 0, y: 0, width: 1600, height: 1000))
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        for row in 0..<40 {
            NSAttributedString(string: "Line \(row): The quick brown fox jumps over the lazy dog, 0123456789 {json: true}",
                               attributes: [.font: NSFont.systemFont(ofSize: 18)]).draw(at: NSPoint(x: 20, y: 20 + row * 24))
        }
        NSGraphicsContext.current = nil
    }
    let photo = bitmap(1200, 900) { c in
        for k in 0..<300 {
            c.setFillColor(CGColor(red: .random(in: 0...1), green: .random(in: 0...1), blue: .random(in: 0...1), alpha: 1))
            c.fillEllipse(in: CGRect(x: .random(in: 0...1200), y: .random(in: 0...900), width: CGFloat(20 + k % 80), height: CGFloat(20 + k % 60)))
        }
    }
    let realPhoto = bitmap(1200, 900) { c in      // smooth gradients plus noise, like a camera photo
        for y in stride(from: 0, to: 900, by: 3) { for x in stride(from: 0, to: 1200, by: 3) {
            c.setFillColor(CGColor(red: Double(x) / 1200 + .random(in: -0.04...0.04), green: Double(y) / 900 + .random(in: -0.04...0.04),
                                   blue: 0.5 + .random(in: -0.08...0.08), alpha: 1))
            c.fill(CGRect(x: x, y: y, width: 3, height: 3))
        } }
    }
    let realURL = tmp.appendingPathComponent("camera.png")
    ShelfAction.write(realPhoto, to: realURL, type: .png, props: [:])
    let alpha = bitmap(600, 600) { c in
        c.clear(CGRect(x: 0, y: 0, width: 600, height: 600))
        c.setFillColor(CGColor(red: 0.84, green: 0.15, blue: 0.18, alpha: 1)); c.fillEllipse(in: CGRect(x: 50, y: 50, width: 500, height: 500))
    }
    let shotURL = tmp.appendingPathComponent("screenshot.png"), photoURL = tmp.appendingPathComponent("photo.jpg"),
        alphaURL = tmp.appendingPathComponent("badge.png")
    ShelfAction.write(shot, to: shotURL, type: .png, props: [kCGImagePropertyDPIWidth: 144, kCGImagePropertyDPIHeight: 144])
    ShelfAction.write(alpha, to: alphaURL, type: .png, props: [:])
    let gps: [CFString: Any] = [kCGImagePropertyGPSLatitude: 41.39, kCGImagePropertyGPSLatitudeRef: "N",
                                kCGImagePropertyGPSLongitude: 2.17, kCGImagePropertyGPSLongitudeRef: "E"]
    ShelfAction.write(photo, to: photoURL, type: .jpeg, props: [kCGImagePropertyGPSDictionary: gps,
        kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "TestCam", kCGImagePropertyTIFFModel: "X1"],
        kCGImagePropertyOrientation: 6, kCGImageDestinationLossyCompressionQuality: 0.95])

    // 2. ImageShrink on raw bytes.
    for (name, url) in [("text screenshot", shotURL), ("transparent png", alphaURL), ("flat graphic jpeg", photoURL), ("camera-like png", realURL)] {
        let d = try! Data(contentsOf: url)
        if let r = ImageShrink.shrink(d) {
            t("shrink \(name): \(d.count) -> \(r.after) bytes (\(Int(100 - Double(r.after) * 100 / Double(d.count)))% smaller), \(r.utType == .jpeg ? "JPEG" : "PNG"), alpha kept=\(r.hadAlpha)")
        } else {
            t("shrink \(name): \(d.count) bytes, not smaller by 15%, left as is")
        }
    }

    store.reload()
    func item(_ name: String) -> ShelfItem { store.items.first { $0.name == name }! }

    // 3. Clean: read the output back and check what survived.
    t(ShelfAction.clean([item("photo.jpg")], in: store))
    store.reload()
    if let c = store.items.first(where: { $0.name.hasPrefix("photo-clean") }),
       let src = CGImageSourceCreateWithURL(c.url as CFURL, nil),
       let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
        let tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        t("clean readback: gps=\(p[kCGImagePropertyGPSDictionary] != nil) make=\(tiff?[kCGImagePropertyTIFFMake] as? String ?? "none") orientation=\(p[kCGImagePropertyOrientation] as? Int ?? 0)")
    }
    if let src = CGImageSourceCreateWithURL(photoURL as CFURL, nil), let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
        t("original still has gps=\(p[kCGImagePropertyGPSDictionary] != nil)")
    }

    // 4. Hash vs shasum.
    let mine = ShelfAction.sha256(shotURL) ?? "?"
    let p = Process(); let pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/shasum"); p.arguments = ["-a", "256", shotURL.path]; p.standardOutput = pipe
    try? p.run(); p.waitUntilExit()
    let theirs = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.split(separator: " ").first.map(String.init) ?? "?"
    t("sha256 matches shasum: \(mine == theirs)")

    // 5. Zip round trip, conversions, PDF.
    t(ShelfAction.zip([item("screenshot.png"), item("badge.png")], in: store)); store.reload()
    if let z = store.items.first(where: { $0.isZip }) {
        t(ShelfAction.unzip([z], in: store)); store.reload()
        if let folder = store.items.first(where: { !$0.isZip && $0.name.hasPrefix("Shelf Items") }) {
            let inner = (try? FileManager.default.subpathsOfDirectory(atPath: folder.url.path))?.filter { $0.hasSuffix(".png") }.count ?? 0
            t("unzipped pngs: \(inner)")
        }
    }
    t(ShelfAction.convert([item("badge.png")], to: .webp, in: store))
    t(ShelfAction.convert([item("screenshot.png")], to: .heic, in: store))
    t(ShelfAction.resize([item("screenshot.png")], half: true, in: store))
    t(ShelfAction.imagesToPDF([item("screenshot.png"), item("badge.png")], in: store))
    store.reload()
    if let pdf = store.items.first(where: \.isPDF) { t(ShelfAction.pdfToImages([pdf], in: store)); t(ShelfAction.clean([pdf], in: store)) }
    t(await ShelfAction.shrink([item("screenshot.png")], in: store))
    t(ShelfAction.readText([item("screenshot.png")], in: store))
    t(ShelfAction.info([item("photo.jpg")]))
    t(ShelfAction.rename([item("badge.png")], pattern: "{name}-{n}", in: store))
    store.add(text: "eyJhbGciOiJFUzI1NiJ9.eyJpc3MiOiJodHRwczovL2lzc3Vlci5leGFtcGxlIn0.c2ln")
    store.add(link: URL(string: "https://su.engineering/academy")!)
    store.reload()
    t("items now: \(store.items.count) (" + store.items.map(\.name).sorted().joined(separator: ", ") + ")")

    // 6. Renders.
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    store.selection = [item("screenshot.png").url]
    for dark in [false, true] {
        let host = NSHostingView(rootView: ShelfView(store: store))
        host.frame = NSRect(x: 0, y: 0, width: 500, height: 400)
        let w = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        w.contentView = host
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        _ = store.items.map { Thumbs.shared.image(for: $0) }
        try? await Task.sleep(nanoseconds: 600_000_000)   // let thumbnails land
        host.layoutSubtreeIfNeeded()
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/shelf-\(dark ? "dark" : "light").png"))
        }
        SelectionBar.renderPreview(to: URL(fileURLWithPath: "\(dir)/selection-\(dark ? "dark" : "light").png"), dark: dark)
    }
    // Empty state too.
    let emptyDir = tmp.appendingPathComponent("empty"); try? FileManager.default.createDirectory(at: emptyDir, withIntermediateDirectories: true)
    store.overrideDir = emptyDir; store.relocate()
    let host = NSHostingView(rootView: ShelfView(store: store))
    host.frame = NSRect(x: 0, y: 0, width: 500, height: 400)
    let w = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    w.contentView = host; host.appearance = NSAppearance(named: .darkAqua); host.layoutSubtreeIfNeeded()
    if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/shelf-empty-dark.png"))
    }

    store.overrideDir = nil; store.relocate()
    try? FileManager.default.removeItem(at: tmp)
    t("done; temp folder removed, real shelf untouched")
}
