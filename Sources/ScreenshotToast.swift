// The card after a screenshot, like CleanShot X's quick access overlay: at rest only the capture,
// as a fixed-size card. Hovering dims it and shows the Save pill and a close button.
// Stays about six seconds and holds while the pointer is over it, so there is time to react.

import AppKit
import CoreImage
import SwiftUI

final class ScreenshotToastModel: ObservableObject {
    @Published var thumbnail: NSImage?
    @Published var backdrop: NSImage?   // the thumbnail blurred, behind the fitted capture
    @Published var detail = ""
    @Published var savedURL: URL?
    @Published var hovering = false   // pointer over the card: show the controls
    var data = Data()
    var fileURL: URL?          // our copy in the screenshots folder, when there is one
    var fileExtension = "png"
}

struct ScreenshotToastView: View {
    @ObservedObject var model: ScreenshotToastModel
    var onSave: () -> Void
    var onReveal: () -> Void
    var onClose: () -> Void

    /// Fixed for every capture and state, about a Mac screen's shape.
    static let size = CGSize(width: 220, height: 140)

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        // The fill image is clipped in its own frame first, so it cannot grow the card and push the
        // corner controls out of view.
        return Ink.key
            .frame(width: Self.size.width, height: Self.size.height)
            .overlay {
                if let t = model.thumbnail {
                    // Whole capture, fitted, over a blurred fill of itself: odd-shaped region captures
                    // keep their edges and the card has no empty bars.
                    ZStack {
                        if let b = model.backdrop {
                            Image(nsImage: b).resizable().aspectRatio(contentMode: .fill)
                                .frame(width: Self.size.width, height: Self.size.height).opacity(0.6)
                        }
                        Image(nsImage: t).resizable().aspectRatio(contentMode: .fit)
                    }
                    .frame(width: Self.size.width, height: Self.size.height).clipped()
                } else {
                    Image(systemName: "photo").font(.system(size: 28)).foregroundStyle(Ink.soft)
                }
            }
            .overlay { if model.hovering { controls.transition(.opacity) } }
            .clipShape(shape)
        .overlay(shape.stroke(Ink.ink, lineWidth: 2))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.savedURL == nil ? "Screenshot copied, \(model.detail)" : "Screenshot saved to Desktop")
        .accessibilityAction(named: model.savedURL == nil ? "Save to Desktop" : "Show in Finder") {
            if model.savedURL == nil { onSave() } else { onReveal() }
        }
        .accessibilityAction(named: "Close", onClose)
    }

    /// Dim layer, the one action as a pill in the middle, close in the top-right corner.
    private var controls: some View {
        let saved = model.savedURL != nil
        return ZStack {
            Color.black.opacity(0.45)
            Button(action: saved ? onReveal : onSave) {
                HStack(spacing: 6) {
                    Image(systemName: saved ? "folder" : "arrow.down.to.line")
                    Text(saved ? "Show in Finder" : "Save")
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Ink.ink)
                .padding(.horizontal, 16).frame(height: 30)
                .background(Capsule().fill(Ink.paper))
                .overlay(Capsule().stroke(Ink.ink, lineWidth: 1.5))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)

            Button(action: onClose) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(Ink.ink)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(Ink.paper))
                    .overlay(Circle().stroke(Ink.ink, lineWidth: 1.25))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)

            if saved {
                Text("SAVED")
                    .font(.system(size: 10, weight: .bold)).tracking(0.8).foregroundStyle(Ink.ink)
                    .padding(.horizontal, 6).frame(height: 18)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Ink.paper))
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(Ink.ink, lineWidth: 1.25))
                    .padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
        }
    }
}

final class ScreenshotToast {
    static let shared = ScreenshotToast()
    static let visibleFor: TimeInterval = 6

    private let model = ScreenshotToastModel()
    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?
    private var hovering = false
    private var generation = 0

    /// `fileURL` is our saved copy when there is one; otherwise `data` is written out on save.
    func show(data: Data, fileURL: URL?, fileExtension: String, detail: String) {
        model.data = data
        model.fileURL = fileURL
        model.fileExtension = fileExtension
        model.detail = detail
        model.savedURL = nil
        model.thumbnail = Self.thumbnail(data)
        model.backdrop = model.thumbnail.flatMap(Self.blurred)
        generation += 1

        let p = panel ?? make()
        panel = p
        let size = p.contentView?.fittingSize ?? NSSize(width: 360, height: 92)
        let m = NSEvent.mouseLocation
        let s = NSScreen.screens.first { NSMouseInRect(m, $0.frame, false) } ?? NSScreen.main
        if let vf = s?.visibleFrame {
            p.setFrame(NSRect(x: vf.minX + 20, y: vf.minY + 20, width: size.width, height: size.height), display: true)
        }
        p.alphaValue = 1
        p.orderFrontRegardless()
        NSAccessibility.post(element: p, notification: .announcementRequested,
                             userInfo: [.announcement: "Screenshot copied", .priority: NSAccessibilityPriorityLevel.high.rawValue])
        schedule(Self.visibleFor)
    }

    /// Draws the card to a PNG (for checking the look): copied, then saved.
    func render(data: Data, appearance: NSAppearance.Name, to dir: String) {
        show(data: data, fileURL: nil, fileExtension: "png", detail: "3456×2234 · 571 KB")
        let states = [("toast", false, false), ("toast-saved", true, false), ("toast-hover", false, true), ("toast-saved-hover", true, true)]
        for (name, saved, hover) in states {
            model.savedURL = saved ? URL(fileURLWithPath: "/Desktop/Screenshot 2026-12-04 at 11.30.12.png") : nil
            model.hovering = hover
            guard let v = panel?.contentView else { return }
            v.appearance = NSAppearance(named: appearance)
            v.layoutSubtreeIfNeeded(); resizeToFit(); v.layoutSubtreeIfNeeded(); v.display()
            if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath:
                    "\(dir)/\(name)-\(appearance == .darkAqua ? "dark" : "light").png"))
            }
            v.appearance = nil
        }
        model.hovering = false
        panel?.orderOut(nil)
    }

    private func make() -> NSPanel {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 92),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .statusBar
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        let view = ScreenshotToastView(
            model: model,
            onSave: { [weak self] in self?.save() },
            onReveal: { [weak self] in
                if let u = self?.model.savedURL { NSWorkspace.shared.activateFileViewerSelecting([u]) }
                self?.hide()
            },
            onClose: { [weak self] in self?.hide() })
        let host = ToastHostingView(rootView: view)
        host.onHover = { [weak self] inside in
            guard let self else { return }
            self.hovering = inside
            withAnimation(.easeOut(duration: 0.12)) { self.model.hovering = inside }
            if inside { self.hideWork?.cancel(); self.panel?.alphaValue = 1 } else { self.schedule(3) }
        }
        p.contentView = host
        return p
    }

    private func schedule(_ seconds: TimeInterval) {
        hideWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, !self.hovering else { return }
            self.hide()
        }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }

    func hide() {
        hideWork?.cancel()
        guard let p = panel, p.isVisible else { return }
        let gen = generation
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.2; p.animator().alphaValue = 0 },
                                             completionHandler: { [weak self] in
            // A new screenshot shown during the fade keeps the card.
            if gen == self?.generation { p.orderOut(nil) }
        })
    }

    private func save() {
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        let base = model.fileURL?.deletingPathExtension().lastPathComponent ?? {
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
            return "Screenshot \(f.string(from: Date()))"
        }()
        let target = Self.freeName(in: desktop, base: base, ext: model.fileExtension)
        do {
            if let src = model.fileURL, FileManager.default.fileExists(atPath: src.path) {
                try FileManager.default.copyItem(at: src, to: target)
            } else {
                try model.data.write(to: target, options: .withoutOverwriting)
            }
            model.savedURL = target
            log("capture: saved to Desktop")
            resizeToFit()
            schedule(3)
        } catch {
            log("capture: save to Desktop failed")
            HUD.show("Could Not Save", symbol: "exclamationmark.triangle.fill", tint: .systemRed, detail: "Desktop is not writable")
        }
    }

    private func resizeToFit() {
        guard let p = panel, let v = p.contentView else { return }
        let size = v.fittingSize
        p.setFrame(NSRect(origin: p.frame.origin, size: size), display: true)
    }

    /// "Name.png", then "Name 2.png", "Name 3.png"…
    static func freeName(in dir: URL, base: String, ext: String) -> URL {
        var url = dir.appendingPathComponent("\(base).\(ext)")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent("\(base) \(n).\(ext)"); n += 1
        }
        return url
    }

    /// Baked with Core Image rather than SwiftUI's `.blur`, which offscreen renders (`--render-panels`)
    /// leave sharp, so the picture checked is the one shown.
    static func blurred(_ image: NSImage) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let input = CIImage(cgImage: cg)
        let radius = Double(max(cg.width, cg.height)) / 25
        guard let f = CIFilter(name: "CIGaussianBlur") else { return nil }
        f.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        f.setValue(radius, forKey: kCIInputRadiusKey)
        guard let out = f.outputImage?.cropped(to: input.extent),
              let res = CIContext().createCGImage(out, from: input.extent) else { return nil }
        return NSImage(cgImage: res, size: image.size)
    }

    static func thumbnail(_ data: Data) -> NSImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: 512,
                  kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
}

/// First click works without activating, and hover is tracked even though Super App is never the active app.
final class ToastHostingView<V: View>: NSHostingView<V> {
    var onHover: ((Bool) -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.owner === self && $0.userInfo?["toast"] != nil }.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: ["toast": true]))
    }
    override func mouseEntered(with event: NSEvent) { super.mouseEntered(with: event); onHover?(true) }
    override func mouseExited(with event: NSEvent) { super.mouseExited(with: event); onHover?(false) }
}
