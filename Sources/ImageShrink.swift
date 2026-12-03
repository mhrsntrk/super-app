// Shrinks images: copied to the clipboard (automatically) and on the drag shelf (on demand).
// macOS encoders only (no pngquant): opaque images become JPEG, images with real
// transparency are re-encoded as PNG. A result is used only if it is clearly smaller.

import AppKit
import ImageIO
import UniformTypeIdentifiers

enum ImageShrink {
    struct Result {
        let data: Data
        let utType: UTType
        let before: Int
        let after: Int
        let hadAlpha: Bool
    }

    /// Smaller encodings must save at least this share to be worth using.
    static let minSaving = 0.15
    static let jpegQuality = 0.86

    /// Pure: original bytes in, smaller bytes out (or nil when nothing would be gained).
    /// Opaque images try a 256-colour palette PNG (lossless when the image has ≤256 colours,
    /// which most UI screenshots do) and a JPEG; the smaller wins. Transparent images get a PNG.
    static func shrink(_ data: Data) -> Result? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] ?? [:]
        let alpha = usesAlpha(img)
        // Keep DPI and orientation so Retina screenshots paste at the right size; drop everything else.
        var keep: [CFString: Any] = [:]
        for k in [kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight, kCGImagePropertyOrientation] { keep[k] = props[k] }

        var candidates: [(Data, UTType)] = []
        if alpha {
            if let d = encode(img, .png, keep) { candidates.append((d, .png)) }
        } else {
            // Photos (very many distinct colours) would band at 256 colours: JPEG only for those.
            if !looksPhotographic(img), let q = quantize(img), let d = encode(q, .png, keep) { candidates.append((d, .png)) }
            var jp = keep; jp[kCGImageDestinationLossyCompressionQuality] = jpegQuality
            if let d = encode(img, .jpeg, jp) { candidates.append((d, .jpeg)) }
        }
        guard let best = candidates.min(by: { $0.0.count < $1.0.count }) else { return nil }
        let before = data.count
        guard Double(best.0.count) <= Double(before) * (1 - minSaving) else { return nil }
        return Result(data: best.0, utType: best.1, before: before, after: best.0.count, hadAlpha: alpha)
    }

    /// Samples a downscaled copy and counts occupied 15-bit colour buckets.
    static func looksPhotographic(_ img: CGImage) -> Bool {
        let scale = min(1, 400.0 / Double(max(img.width, img.height)))
        let w = max(1, Int(Double(img.width) * scale)), h = max(1, Int(Double(img.height) * scale))
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
        ctx.interpolationQuality = .none
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        var seen = Set<Int>()
        var i = 0
        while i < px.count { seen.insert(Int(px[i] >> 3) << 10 | Int(px[i + 1] >> 3) << 5 | Int(px[i + 2] >> 3)); i += 4 }
        return seen.count > 3000
    }

    static func encode(_ img: CGImage, _ type: UTType, _ props: [CFString: Any]) -> Data? {
        let buf = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(buf, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, img, props as CFDictionary)
        return CGImageDestinationFinalize(dst) ? buf as Data : nil
    }

    /// Opaque image → 8-bit indexed image (≤256 colours). Exact when the image already has
    /// ≤256 colours; otherwise median cut over a 15-bit histogram, nearest colour per bucket.
    static func quantize(_ img: CGImage) -> CGImage? {
        let w = img.width, h = img.height, n = w * h
        guard n > 0, n <= 40_000_000 else { return nil }
        var px = [UInt8](repeating: 0, count: n * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))

        // Exact palette if possible.
        var exact: [UInt32: UInt8] = [:]
        var palette: [UInt8] = []
        var isExact = true
        var i = 0
        while i < px.count {
            let key = UInt32(px[i]) << 16 | UInt32(px[i + 1]) << 8 | UInt32(px[i + 2])
            if exact[key] == nil {
                if exact.count == 256 { isExact = false; break }
                exact[key] = UInt8(exact.count)
                palette += [px[i], px[i + 1], px[i + 2]]
            }
            i += 4
        }
        var indices = [UInt8](repeating: 0, count: n)
        if isExact {
            for p in 0..<n {
                let o = p * 4
                indices[p] = exact[UInt32(px[o]) << 16 | UInt32(px[o + 1]) << 8 | UInt32(px[o + 2])]!
            }
        } else {
            // 15-bit histogram (5 bits per channel).
            var hist = [Int](repeating: 0, count: 32768)
            var sums = [(Int, Int, Int)](repeating: (0, 0, 0), count: 32768)
            for p in 0..<n {
                let o = p * 4
                let b = Int(px[o] >> 3) << 10 | Int(px[o + 1] >> 3) << 5 | Int(px[o + 2] >> 3)
                hist[b] += 1
                sums[b].0 += Int(px[o]); sums[b].1 += Int(px[o + 1]); sums[b].2 += Int(px[o + 2])
            }
            var boxes: [[Int]] = [hist.indices.filter { hist[$0] > 0 }]
            func channel(_ b: Int, _ c: Int) -> Int { c == 0 ? b >> 10 : c == 1 ? (b >> 5) & 31 : b & 31 }
            while boxes.count < 256 {
                // Split the box with the most pixels along its widest channel, at the pixel median.
                guard let bi = boxes.indices.filter({ boxes[$0].count > 1 }).max(by: { boxes[$0].reduce(0) { $0 + hist[$1] } < boxes[$1].reduce(0) { $0 + hist[$1] } })
                else { break }
                let box = boxes[bi]
                let ranges = (0..<3).map { c -> Int in let v = box.map { channel($0, c) }; return v.max()! - v.min()! }
                let c = ranges.firstIndex(of: ranges.max()!)!
                let sorted = box.sorted { channel($0, c) < channel($1, c) }
                let total = sorted.reduce(0) { $0 + hist[$1] }
                var acc = 0, cut = 1
                for (k, b) in sorted.enumerated() { acc += hist[b]; if acc * 2 >= total { cut = max(1, min(k + 1, sorted.count - 1)); break } }
                boxes[bi] = Array(sorted[..<cut]); boxes.append(Array(sorted[cut...]))
            }
            var cols: [(Int, Int, Int)] = []
            for box in boxes {
                let cnt = box.reduce(0) { $0 + hist[$1] }
                let r = box.reduce(0) { $0 + sums[$1].0 }, g = box.reduce(0) { $0 + sums[$1].1 }, bl = box.reduce(0) { $0 + sums[$1].2 }
                cols.append((r / max(cnt, 1), g / max(cnt, 1), bl / max(cnt, 1)))
            }
            palette = cols.flatMap { [UInt8($0.0), UInt8($0.1), UInt8($0.2)] }
            // Nearest palette entry per occupied bucket, then map pixels.
            var lut = [UInt8](repeating: 0, count: 32768)
            for b in hist.indices where hist[b] > 0 {
                let r = sums[b].0 / hist[b], g = sums[b].1 / hist[b], bl = sums[b].2 / hist[b]
                var best = 0, bestD = Int.max
                for (k, c) in cols.enumerated() {
                    let d = (c.0 - r) * (c.0 - r) * 2 + (c.1 - g) * (c.1 - g) * 4 + (c.2 - bl) * (c.2 - bl) * 3
                    if d < bestD { bestD = d; best = k }
                }
                lut[b] = UInt8(best)
            }
            for p in 0..<n {
                let o = p * 4
                indices[p] = lut[Int(px[o] >> 3) << 10 | Int(px[o + 1] >> 3) << 5 | Int(px[o + 2] >> 3)]
            }
        }
        let count = palette.count / 3
        guard count > 0, let space = palette.withUnsafeBufferPointer({
            CGColorSpace(indexedBaseSpace: CGColorSpaceCreateDeviceRGB(), last: count - 1, colorTable: $0.baseAddress!)
        }), let provider = CGDataProvider(data: Data(indices) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider,
                       decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// True only if some pixel is actually transparent (screenshots carry an alpha channel but are opaque).
    /// Scans at full resolution, row band by row band, and stops at the first transparent pixel.
    static func usesAlpha(_ img: CGImage) -> Bool {
        switch img.alphaInfo { case .none, .noneSkipFirst, .noneSkipLast: return false; default: break }
        let w = img.width, h = img.height, band = 256
        var px = [UInt8](repeating: 0, count: w * band * 4)
        var y = 0
        while y < h {
            let rows = min(band, h - y)
            guard let ctx = CGContext(data: &px, width: w, height: rows, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return true }
            ctx.clear(CGRect(x: 0, y: 0, width: w, height: rows))
            // Draw so that image rows y..<y+rows land in this band.
            ctx.draw(img, in: CGRect(x: 0, y: -(h - y - rows), width: w, height: h))
            var i = 3
            let end = w * rows * 4
            while i < end { if px[i] < 255 { return true }; i += 4 }
            y += rows
        }
        return false
    }

    static func size(_ n: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file) }

    // MARK: Clipboard

    /// Marks pasteboard contents Super App wrote, so the watcher never processes them again.
    static let ownType = NSPasteboard.PasteboardType("com.mhrsntrk.superapp.shrunk")

    /// Originals of the last few shrunk copies, kept locally so one can be restored.
    static let originals = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Super App/Originals", isDirectory: true)

    private static let queue = DispatchQueue(label: "superapp.shrink", qos: .userInitiated)

    /// Called by the clipboard watcher for every new pasteboard change.
    static func handle(_ pb: NSPasteboard, change: Int) {
        guard active(.shrinkImages) else { return }
        let types = Set((pb.types ?? []).map(\.rawValue))
        // Only pure image copies: no files, no text, nothing marked private or already ours.
        let skip: Set<String> = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
                                 "org.nspasteboard.AutoGeneratedType", ownType.rawValue,
                                 NSPasteboard.PasteboardType.fileURL.rawValue, NSPasteboard.PasteboardType.string.rawValue,
                                 NSPasteboard.PasteboardType.rtf.rawValue, NSPasteboard.PasteboardType.html.rawValue]
        guard types.isDisjoint(with: skip) else { return }
        queue.async {
            // Read here, not on the main thread: Universal Clipboard images are fetched from the phone on first read.
            guard let data = pb.data(forType: .png) ?? pb.data(forType: .tiff), let r = shrink(data) else { return }
            DispatchQueue.main.async {
                // A newer copy may have landed while encoding: never overwrite it.
                guard pb.changeCount == change else { return log("shrink: skipped, clipboard changed meanwhile") }
                let note = "\(size(r.before)) → \(size(r.after)) as \(r.utType == .jpeg ? "JPEG" : "PNG")"
                if isDryRun { return log("[dry] shrink: image \(note)") }
                keepOriginal(data)
                pb.clearContents()
                // JPEG for apps that take it; PNG and TIFF made on demand for apps that read only those.
                let item = NSPasteboardItem()
                item.setData(r.data, forType: NSPasteboard.PasteboardType(r.utType.identifier))
                if r.utType == .jpeg { item.setDataProvider(LazyImageProvider.shared(for: r.data), forTypes: [.png, .tiff]) }
                item.setData(Data(), forType: ownType)
                pb.writeObjects([item])
                Clipboard.shared.markOwnChange(pb.changeCount)
                log("shrink: image \(note)")
                HUD.show("Image Shrunk", symbol: "arrow.down.right.and.arrow.up.left", detail: note)
            }
        }
    }

    private static func keepOriginal(_ data: Data) {
        try? FileManager.default.createDirectory(at: originals, withIntermediateDirectories: true)
        let url = originals.appendingPathComponent("\(Int(Date().timeIntervalSince1970 * 1000)).img")
        try? data.write(to: url)
        let all = ((try? FileManager.default.contentsOfDirectory(at: originals, includingPropertiesForKeys: nil)) ?? [])
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        for old in all.dropFirst(10) { try? FileManager.default.removeItem(at: old) }
    }

    /// Puts the most recent original back on the clipboard.
    static func restoreLastOriginal() {
        let all = ((try? FileManager.default.contentsOfDirectory(at: originals, includingPropertiesForKeys: nil)) ?? [])
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        guard let url = all.first, let data = try? Data(contentsOf: url), let img = NSImage(data: data) else {
            return HUD.show("No Original to Restore", symbol: "photo")
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([img])
        pb.setData(Data(), forType: ownType)
        Clipboard.shared.markOwnChange(pb.changeCount)
        HUD.show("Original Restored", symbol: "photo", detail: size(data.count))
    }
}


/// Supplies PNG or TIFF for a shrunk JPEG only if an app asks for them.
final class LazyImageProvider: NSObject, NSPasteboardItemDataProvider {
    private static var current: LazyImageProvider?
    let jpeg: Data
    init(_ jpeg: Data) { self.jpeg = jpeg }
    static func shared(for jpeg: Data) -> LazyImageProvider { let p = LazyImageProvider(jpeg); current = p; return p }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        guard let src = CGImageSourceCreateWithData(jpeg as CFData, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return }
        let t: UTType = type == .tiff ? .tiff : .png
        if let d = ImageShrink.encode(img, t, [:]) { item.setData(d, forType: type) }
    }
}
