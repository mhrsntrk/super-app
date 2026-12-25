// What the shelf can do with its items. Every action works on the selection (or everything
// when nothing is selected) and writes its result as a new item on the shelf, so actions
// chain: clean → shrink → AirDrop.

import AppKit
import AVFoundation
import CryptoKit
import ImageIO
import PDFKit
import Quartz
import SwiftUI
import UniformTypeIdentifiers
import Vision

enum ShelfAction {
    // MARK: Shrink

    /// Images via ImageShrink, PDFs via the system "Reduce File Size" Quartz filter, videos via HEVC export.
    static func shrink(_ items: [ShelfItem], in store: ShelfStore) async -> String {
        var saved = 0, done = 0
        for i in items {
            let before = i.size
            if i.isImage, let data = try? Data(contentsOf: i.url), let r = ImageShrink.shrink(data) {
                let out = store.uniqueURL(base(i) + "-small." + (r.utType == .jpeg ? "jpg" : "png"))
                try? r.data.write(to: out); saved += before - r.after; done += 1
            } else if i.isPDF {
                let out = store.uniqueURL(base(i) + "-small.pdf")
                if shrinkPDF(i.url, to: out), let after = fileSize(out), after < Int(Double(before) * 0.9) { saved += before - after; done += 1 }
                else { try? FileManager.default.removeItem(at: out) }
            } else if i.isVideo {
                let out = store.uniqueURL(base(i) + "-small.mp4")
                if await exportVideo(i.url, to: out), let after = fileSize(out), after < before {
                    saved += before - after; done += 1
                } else { try? FileManager.default.removeItem(at: out) }
            }
        }
        return done == 0 ? "Nothing got smaller" : "Shrunk \(done) item\(done == 1 ? "" : "s"), saved \(ImageShrink.size(saved))"
    }

    /// Image settings for PDF shrink. Gentler than Preview's "Reduce File Size" (JPEG 0.7, 144 dpi,
    /// 2400 px), which visibly softens screenshots and scans: high-quality JPEG at about 220 dpi.
    static let pdfShrinkQuality = 0.85, pdfShrinkDPI = 220, pdfShrinkMaxPixels = 3500

    /// Recompresses the images inside a PDF with a Quartz filter. Text and vector art stay as they are.
    /// PDFKit's own `optimizeImagesForScreen`/`saveImagesAsJPEG` options change nothing on current macOS.
    static func shrinkPDF(_ src: URL, to out: URL) -> Bool {
        let props: [String: Any] = [
            "Name": "Super App Shrink", "FilterType": 1, "Domains": ["Applications": true],
            "FilterData": ["ColorSettings": ["ImageSettings": [
                "Compression Quality": pdfShrinkQuality, "ImageCompression": "ImageJPEGCompress",
                "ImageScaleSettings": ["ImageResolution": pdfShrinkDPI, "ImageScaleInterpolate": true,
                                       "ImageSizeMax": pdfShrinkMaxPixels, "ImageSizeMin": 0]]]]]
        guard let doc = PDFDocument(url: src), !doc.isEncrypted,   // never drop encryption
              let filter = QuartzFilter(properties: props) else { return false }
        // Through PDFKit, so links, annotations and the outline survive.
        if doc.write(to: out, withOptions: [PDFDocumentWriteOption(rawValue: "QuartzFilter"): filter]) { return true }
        // Fallback: redraw the pages into a filtered context (pages only).
        guard let cg = CGPDFDocument(src as CFURL), cg.numberOfPages > 0,
              let ctx = CGContext(out as CFURL, mediaBox: nil, nil), filter.apply(to: ctx) else { return false }
        for n in 1...cg.numberOfPages {
            guard let page = cg.page(at: n) else { continue }
            var box = page.getBoxRect(.mediaBox)
            ctx.beginPage(mediaBox: &box); ctx.drawPDFPage(page); ctx.endPage()
        }
        ctx.closePDF()
        filter.remove(from: ctx)
        return true
    }

    private static func exportVideo(_ src: URL, to dst: URL) async -> Bool {
        let asset = AVURLAsset(url: src)
        guard let s = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHEVC1920x1080) else { return false }
        if #available(macOS 15, *) {
            do { try await s.export(to: dst, as: .mp4); return true } catch { log("shelf: video export failed"); return false }
        }
        s.outputURL = dst
        s.outputFileType = .mp4
        await s.export()
        if s.status != .completed { log("shelf: video export failed") }
        return s.status == .completed
    }

    // MARK: Convert

    enum Format: String, CaseIterable { case jpg = "JPEG", png = "PNG", heic = "HEIC", webp = "WebP" }

    static func convert(_ items: [ShelfItem], to f: Format, in store: ShelfStore) -> String {
        var n = 0
        for i in items where i.isImage {
            let out = store.uniqueURL(base(i) + "." + (f == .jpg ? "jpg" : f.rawValue.lowercased()))
            if f == .webp {
                // macOS has no WebP encoder; use cwebp when installed.
                guard let cwebp = ["/opt/homebrew/bin/cwebp", "/usr/local/bin/cwebp"].first(where: { FileManager.default.isExecutableFile(atPath: $0) })
                else { return "WebP needs cwebp (brew install webp)" }
                if run(cwebp, ["-quiet", "-q", "85", i.url.path, "-o", out.path]) { n += 1 }
            } else if let img = cgImage(i.url) {
                let type: UTType = f == .jpg ? .jpeg : f == .png ? .png : .heic
                if write(img, to: out, type: type, props: orientationOnly(i.url)) { n += 1 }
            }
        }
        return "Converted \(n) image\(n == 1 ? "" : "s") to \(f.rawValue)"
    }

    /// Scale to half (Retina to @1x) or to a maximum width.
    static func resize(_ items: [ShelfItem], half: Bool, width: Int = 1280, in store: ShelfStore) -> String {
        var n = 0
        for i in items where i.isImage {
            guard let src = CGImageSourceCreateWithURL(i.url as CFURL, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                  let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int else { continue }
            let target = half ? max(w, h) / 2 : Int(Double(max(w, h)) * Double(width) / Double(w))
            guard target < max(w, h) else { continue }
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: target,
                                         kCGImageSourceCreateThumbnailWithTransform: true]
            guard let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { continue }
            let type = UTType(filenameExtension: i.ext) ?? .png
            let out = store.uniqueURL(base(i) + (half ? "@1x" : "-\(width)w") + "." + i.ext)
            if write(img, to: out, type: type, props: [:]) { n += 1 }
        }
        return "Resized \(n) image\(n == 1 ? "" : "s")"
    }

    static func imagesToPDF(_ items: [ShelfItem], in store: ShelfStore) -> String {
        let doc = PDFDocument()
        for i in items where i.isImage {
            if let img = NSImage(contentsOf: i.url), let page = PDFPage(image: img) { doc.insert(page, at: doc.pageCount) }
        }
        guard doc.pageCount > 0 else { return "No images to combine" }
        doc.write(to: store.uniqueURL("Images \(store.stamp()).pdf"))
        return "Made a \(doc.pageCount)-page PDF"
    }

    static func pdfToImages(_ items: [ShelfItem], in store: ShelfStore) -> String {
        var n = 0
        for i in items where i.isPDF {
            guard let doc = PDFDocument(url: i.url) else { continue }
            for p in 0..<doc.pageCount {
                guard let page = doc.page(at: p) else { continue }
                let box = page.bounds(for: .mediaBox)
                let img = page.thumbnail(of: NSSize(width: box.width * 2, height: box.height * 2), for: .mediaBox)
                if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: store.uniqueURL("\(base(i)) p\(p + 1).png")); n += 1
                }
            }
        }
        return "Rendered \(n) page\(n == 1 ? "" : "s")"
    }

    // MARK: Clean

    /// Removes location, camera and other metadata; keeps orientation so photos stay upright.
    static func clean(_ items: [ShelfItem], in store: ShelfStore) -> String {
        var n = 0
        for i in items {
            if i.isImage, let img = cgImage(i.url) {
                let type = UTType(filenameExtension: i.ext) ?? .png
                let out = store.uniqueURL(base(i) + "-clean." + i.ext)
                if write(img, to: out, type: type, props: orientationOnly(i.url).merging([kCGImageDestinationLossyCompressionQuality: 0.92]) { a, _ in a }) { n += 1 }
            } else if i.isPDF, let src = CGPDFDocument(i.url as CFURL), !src.isEncrypted,
                      cleanPDF(src, to: store.uniqueURL(base(i) + "-clean.pdf")) {
                n += 1
            }
        }
        return n == 0 ? "Nothing to clean (images and PDFs only)" : "Removed metadata from \(n) item\(n == 1 ? "" : "s")"
    }

    /// Redraws every page into a fresh PDF with no info dictionary and no XMP metadata.
    /// Page content (vector text, images) is kept; annotations and links are not carried over.
    static func cleanPDF(_ src: CGPDFDocument, to url: URL) -> Bool {
        guard src.numberOfPages > 0, let ctx = CGContext(url as CFURL, mediaBox: nil, [kCGPDFContextCreator: ""] as CFDictionary) else { return false }
        for i in 1...src.numberOfPages {
            guard let page = src.page(at: i) else { continue }
            var box = page.getBoxRect(.mediaBox)
            ctx.beginPage(mediaBox: &box)
            ctx.drawPDFPage(page)
            ctx.endPage()
        }
        ctx.closePDF()
        return true
    }

    // MARK: Pack

    static func zip(_ items: [ShelfItem], in store: ShelfStore) -> String {
        guard !items.isEmpty else { return "Nothing to zip" }
        if items.count == 1 {
            let out = store.uniqueURL(items[0].name + ".zip")
            return run("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", items[0].url.path, out.path]) ? "Zipped \(items[0].name)" : "Zip failed"
        }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("Shelf Items \(store.stamp())")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        for i in items { try? FileManager.default.copyItem(at: i.url, to: tmp.appendingPathComponent(i.name)) }
        let out = store.uniqueURL(tmp.lastPathComponent + ".zip")
        return run("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", tmp.path, out.path]) ? "Zipped \(items.count) items" : "Zip failed"
    }

    static func unzip(_ items: [ShelfItem], in store: ShelfStore) -> String {
        var n = 0
        for i in items where i.isZip {
            let out = store.uniqueURL(base(i))
            if run("/usr/bin/ditto", ["-x", "-k", i.url.path, out.path]) { n += 1 }
        }
        return n == 0 ? "No zip files selected" : "Unzipped \(n) archive\(n == 1 ? "" : "s")"
    }

    /// Pattern tokens: {name} original name, {n} sequence number, {date} today.
    static func rename(_ items: [ShelfItem], pattern: String, in store: ShelfStore) -> String {
        let d = DateFormatter(); d.dateFormat = "yyyy-MM-dd"
        var n = 0
        for (k, i) in items.enumerated() {
            var name = pattern.replacingOccurrences(of: "{name}", with: base(i))
                .replacingOccurrences(of: "{n}", with: String(format: "%02d", k + 1))
                .replacingOccurrences(of: "{date}", with: d.string(from: Date()))
                .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            while name.hasPrefix(".") { name.removeFirst() }   // a hidden name would vanish from the shelf
            guard !name.isEmpty else { continue }
            let dst = store.uniqueURL(i.ext.isEmpty ? name : "\(name).\(i.ext)")
            if (try? FileManager.default.moveItem(at: i.url, to: dst)) != nil { n += 1 }
        }
        return "Renamed \(n) item\(n == 1 ? "" : "s")"
    }

    // MARK: Read

    static func readText(_ items: [ShelfItem], in store: ShelfStore) -> String {
        var all: [String] = []
        for i in items {
            if i.isText, let s = try? String(contentsOf: i.url, encoding: .utf8) { all.append(s); continue }
            guard i.isImage, let img = cgImage(i.url) else { continue }
            let req = VNRecognizeTextRequest()
            req.recognitionLevel = .accurate; req.usesLanguageCorrection = true; req.automaticallyDetectsLanguage = true
            try? VNImageRequestHandler(cgImage: img).perform([req])
            let lines = ScreenScan.linesInReadingOrder(req.results ?? [])
            if !lines.isEmpty { all.append(lines.joined(separator: "\n")) }
        }
        guard !all.isEmpty else { return "No text found" }
        let text = all.joined(separator: "\n\n")
        copy(text)
        return "Copied \(text.count) characters of text"
    }

    static func readQR(_ items: [ShelfItem]) -> String {
        for i in items where i.isImage {
            guard let img = cgImage(i.url) else { continue }
            let req = VNDetectBarcodesRequest()
            try? VNImageRequestHandler(cgImage: img).perform([req])
            if let payload = req.results?.compactMap(\.payloadStringValue).first {
                copy(payload)
                DispatchQueue.main.async { QRResultPanel.shared.show(raw: payload, decoded: decodePayload(payload), extra: 0) }
                return "QR code copied"
            }
        }
        return "No QR code found"
    }

    static func sha256(_ url: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        var hasher = SHA256()
        while let chunk = try? h.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func checksums(_ items: [ShelfItem]) -> String {
        let lines = items.compactMap { i in sha256(i.url).map { "\($0)  \(i.name)" } }
        copy(lines.joined(separator: "\n"))
        return "Copied SHA-256 for \(lines.count) item\(lines.count == 1 ? "" : "s")"
    }

    static func info(_ items: [ShelfItem]) -> String {
        let lines: [String] = items.map { i in
            var parts = [i.name, ImageShrink.size(i.size)]
            if i.isImage, let src = CGImageSourceCreateWithURL(i.url as CFURL, nil),
               let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
               let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int {
                parts.append("\(w)×\(h)")
                if p[kCGImagePropertyGPSDictionary] != nil { parts.append("has location") }
            }
            if i.isPDF, let d = PDFDocument(url: i.url) { parts.append("\(d.pageCount) pages") }
            if let t = UTType(filenameExtension: i.ext)?.localizedDescription { parts.append(t) }
            return parts.joined(separator: " · ")
        }
        copy(lines.joined(separator: "\n"))
        return lines.count == 1 ? lines[0] : "Copied info for \(lines.count) items"
    }

    // MARK: Copy as

    enum CopyKind: String, CaseIterable { case paths = "Paths", markdown = "Markdown Links", fileURLs = "File URLs", dataURI = "Base64 Data URI" }

    static func copyAs(_ items: [ShelfItem], _ k: CopyKind) -> String {
        let out: [String] = items.compactMap { i in
            switch k {
            case .paths: return i.url.path
            case .markdown: return "[\(i.name)](\(i.url.absoluteString))"
            case .fileURLs: return i.url.absoluteString
            case .dataURI:
                guard i.size <= 3_000_000, let d = try? Data(contentsOf: i.url) else { return nil }
                let mime = UTType(filenameExtension: i.ext)?.preferredMIMEType ?? "application/octet-stream"
                return "data:\(mime);base64,\(d.base64EncodedString())"
            }
        }
        copy(out.joined(separator: "\n"))
        return "Copied \(out.count) \(k.rawValue.lowercased())"
    }

    // MARK: Send

    static func airDrop(_ items: [ShelfItem]) -> String {
        let urls = items.map(\.url)
        guard let s = NSSharingService(named: .sendViaAirDrop), s.canPerform(withItems: urls) else { return "AirDrop is not available" }
        s.perform(withItems: urls)
        return "AirDrop: \(urls.count) item\(urls.count == 1 ? "" : "s")"
    }

    static func shareServices(for items: [ShelfItem]) -> [NSSharingService] {
        NSSharingService.sharingServices(forItems: items.map(\.url))
    }

    static var recentFolders: [URL] {
        get { (defaults.stringArray(forKey: "Shelf.folders") ?? []).map { URL(fileURLWithPath: $0) } }
        set { defaults.set(Array(newValue.map(\.path).prefix(4)), forKey: "Shelf.folders") }
    }

    /// Copies (never moves) the items into a folder.
    static func send(_ items: [ShelfItem], to folder: URL) -> String {
        var n = 0
        for i in items {
            var dst = folder.appendingPathComponent(i.name), k = 2
            while FileManager.default.fileExists(atPath: dst.path) {
                dst = folder.appendingPathComponent("\(base(i)) \(k)" + (i.ext.isEmpty ? "" : ".\(i.ext)")); k += 1
            }
            if (try? FileManager.default.copyItem(at: i.url, to: dst)) != nil { n += 1 }
        }
        recentFolders = [folder] + recentFolders.filter { $0 != folder }
        return "Copied \(n) item\(n == 1 ? "" : "s") to \(folder.lastPathComponent)"
    }

    // MARK: Helpers

    static func base(_ i: ShelfItem) -> String { (i.name as NSString).deletingPathExtension }
    static func fileSize(_ u: URL) -> Int? { try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize }
    static func cgImage(_ u: URL) -> CGImage? {
        guard let s = CGImageSourceCreateWithURL(u as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(s, 0, nil)
    }
    static func orientationOnly(_ u: URL) -> [CFString: Any] {
        guard let s = CGImageSourceCreateWithURL(u as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
              let o = p[kCGImagePropertyOrientation] else { return [:] }
        return [kCGImagePropertyOrientation: o]
    }
    @discardableResult
    static func write(_ img: CGImage, to url: URL, type: UTType, props: [CFString: Any]) -> Bool {
        guard let d = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(d, img, props as CFDictionary)
        return CGImageDestinationFinalize(d)
    }
    @discardableResult
    static func run(_ tool: String, _ args: [String]) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        do { try p.run(); p.waitUntilExit(); return p.terminationStatus == 0 } catch { return false }
    }
    static func copy(_ s: String) {
        DispatchQueue.main.async {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(s, forType: .string)
        }
    }
}

// MARK: - Action bar

struct ShelfActionBar: View {
    @ObservedObject var store: ShelfStore

    var body: some View {
        let t = store.targets
        let imgs = t.contains(where: \.isImage), pdfs = t.contains(where: \.isPDF)
        HStack(spacing: 6) {
            DragAllHandle(store: store).frame(width: 30, height: 26).help("Drag the selection (or everything) out")
            Rectangle().fill(Ink.rule).frame(width: 1, height: 20)
            button("Shrink") { items in await ShelfAction.shrink(items, in: store) }
                .disabled(!(imgs || pdfs || t.contains(where: \.isVideo)))
            menu("Convert") {
                ForEach(ShelfAction.Format.allCases, id: \.self) { f in
                    Button("To \(f.rawValue)") { go { ShelfAction.convert($0, to: f, in: store) } }
                }
                Divider()
                Button("Half Size (@1x)") { go { ShelfAction.resize($0, half: true, in: store) } }
                Button("1280 px Wide") { go { ShelfAction.resize($0, half: false, width: 1280, in: store) } }
                Divider()
                Button("Images to One PDF") { go { ShelfAction.imagesToPDF($0, in: store) } }
                Button("PDF Pages to Images") { go { ShelfAction.pdfToImages($0, in: store) } }
            }
            button("Clean") { items in ShelfAction.clean(items, in: store) }.disabled(!(imgs || pdfs))
                .help("Remove location, camera and other metadata")
            menu("Zip") {
                Button("Zip") { go { ShelfAction.zip($0, in: store) } }
                Button("Unzip") { go { ShelfAction.unzip($0, in: store) } }
                Button("Rename…") { renamePrompt() }
            }
            menu("Read") {
                Button("Copy Text") { go { ShelfAction.readText($0, in: store) } }
                Button("Scan QR Code") { go { ShelfAction.readQR($0) } }
                Button("Copy SHA-256") { go { ShelfAction.checksums($0) } }
                Button("Info") { go { ShelfAction.info($0) } }
                Divider()
                ForEach(ShelfAction.CopyKind.allCases, id: \.self) { k in
                    Button("Copy as \(k.rawValue)") { go { ShelfAction.copyAs($0, k) } }
                }
            }
            Spacer(minLength: 0)
            menu("Send", primary: true) {
                // Sharing services are AppKit UI: run them on the main thread.
                Button("AirDrop") { HUD.show(ShelfAction.airDrop(store.targets), symbol: "tray.full") }
                ForEach(ShelfAction.shareServices(for: store.targets).filter { $0.title != "AirDrop" }, id: \.title) { s in
                    Button(s.title) { s.perform(withItems: store.targets.map(\.url)) }
                }
                Divider()
                ForEach(ShelfAction.recentFolders, id: \.self) { f in
                    Button("Copy to \(f.lastPathComponent)") { go { ShelfAction.send($0, to: f) } }
                }
                Button("Copy to Folder…") { chooseFolder() }
            }
        }
        .disabled(store.items.isEmpty || store.busy != nil)
        .padding(.horizontal, 10).frame(height: 44)
        .background(Ink.console)
        .overlay(alignment: .top) {
            ZStack(alignment: .leading) {
                Rectangle().fill(Ink.ink).frame(height: 1.5)
                if let b = store.busy {
                    Text(b).font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.ink)
                        .padding(.horizontal, 6).background(Ink.paper).offset(x: 14, y: -9)
                }
            }
        }
    }

    private func button(_ title: String, _ action: @escaping ([ShelfItem]) async -> String) -> some View {
        Button(title) { run(title, action) }
            .buttonStyle(.bordered).controlSize(.small).fixedSize()
    }

    private func menu<C: View>(_ title: String, primary: Bool = false, @ViewBuilder content: () -> C) -> some View {
        Menu(title, content: content).menuStyle(.borderedButton).controlSize(.small).fixedSize()
            .tint(primary ? Ink.ink : nil)
    }

    private func go(_ action: @escaping ([ShelfItem]) -> String) { run("Working", { action($0) }) }

    /// Snapshots the items on the main thread, then works in the background.
    private func run(_ title: String, _ action: @escaping ([ShelfItem]) async -> String) {
        let items = store.targets
        guard !items.isEmpty else { return }
        store.busy = title == "Working" ? "Working…" : "\(title)…"
        Task.detached(priority: .userInitiated) {
            let msg = await action(items)
            await MainActor.run {
                store.busy = nil
                store.reload()
                log("shelf: \(title.lowercased()) done")
                HUD.show(msg, symbol: "tray.full")
            }
        }
    }

    private func renamePrompt() {
        let a = NSAlert()
        a.messageText = "Rename \(store.targets.count) item\(store.targets.count == 1 ? "" : "s")"
        a.informativeText = "Use {name} for the current name, {n} for a number, {date} for today."
        let f = NSTextField(string: "{name}-{n}"); f.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        a.accessoryView = f
        a.addButton(withTitle: "Rename"); a.addButton(withTitle: "Cancel")
        bringAppToFront()
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let pattern = f.stringValue
        go { ShelfAction.rename($0, pattern: pattern, in: store) }
    }

    private func chooseFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.prompt = "Copy Here"
        bringAppToFront()
        guard p.runModal() == .OK, let u = p.url else { return }
        go { ShelfAction.send($0, to: u) }
    }
}

/// Drag handle that drags every selected item (or all) out in one go.
struct DragAllHandle: NSViewRepresentable {
    let store: ShelfStore
    func makeNSView(context: Context) -> H { H(store: store) }
    func updateNSView(_ v: H, context: Context) { v.needsDisplay = true }

    final class H: NSView, NSDraggingSource {
        let store: ShelfStore
        init(store: ShelfStore) { self.store = store; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func draw(_ dirtyRect: NSRect) {
            let r = bounds.insetBy(dx: 1, dy: 1)
            let p = NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4)
            InkNS.key.setFill(); p.fill()
            InkNS.ink.setStroke(); p.lineWidth = 1.25; p.stroke()
            let img = NSImage(systemSymbolName: "square.stack.3d.up", accessibilityDescription: "Drag all")!
                .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))!
            let tinted = NSImage(size: img.size, flipped: false) { rr in img.draw(in: rr); InkNS.ink.set(); rr.fill(using: .sourceAtop); return true }
            tinted.draw(in: NSRect(x: bounds.midX - img.size.width / 2, y: bounds.midY - img.size.height / 2, width: img.size.width, height: img.size.height))
        }
        override func mouseDragged(with event: NSEvent) {
            let items = store.targets
            guard !items.isEmpty else { return }
            let drags: [NSDraggingItem] = items.enumerated().map { k, i in
                let d = NSDraggingItem(pasteboardWriter: i.url as NSURL)
                let icon = NSWorkspace.shared.icon(forFile: i.url.path)
                d.setDraggingFrame(NSRect(x: CGFloat(k) * 6, y: -CGFloat(k) * 6, width: 48, height: 48), contents: icon)
                return d
            }
            beginDraggingSession(with: drags, event: event, source: self)
        }
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .outsideApplication ? [.copy] : []
        }
    }
}
