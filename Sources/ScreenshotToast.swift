// The card after a screenshot, like CleanShot X's: thumbnail, Save to Desktop, close.
// Stays about six seconds and holds while the pointer is over it, so there is time to react.

import AppKit
import SwiftUI

final class ScreenshotToastModel: ObservableObject {
    @Published var thumbnail: NSImage?
    @Published var detail = ""
    @Published var savedURL: URL?
    @Published var hovering = false   // pointer over the card: the action grows into a big button
    var data = Data()
    var fileURL: URL?          // our copy in the screenshots folder, when there is one
    var fileExtension = "png"
}

struct ScreenshotToastView: View {
    @ObservedObject var model: ScreenshotToastModel
    var onSave: () -> Void
    var onReveal: () -> Void
    var onClose: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            HStack(alignment: .center, spacing: 0) {
                Group {
                    if let t = model.thumbnail {
                        Image(nsImage: t).resizable().aspectRatio(contentMode: .fit)
                    } else {
                        Image(systemName: "photo").font(.system(size: 22)).foregroundStyle(Ink.soft)
                    }
                }
                .frame(width: 96, height: 64)
                .background(RoundedRectangle(cornerRadius: 3).fill(Ink.key))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(Ink.ink, lineWidth: 1.25))
                .accessibilityHidden(true)
                .padding(.trailing, 14)

                // The fixed labels set the column's size, so the card is the same size before and after
                // Save; the file name truncates to fit instead of widening it.
                sizer.hidden()
                    .overlay(alignment: .topLeading) { details.frame(maxWidth: .infinity, alignment: .leading) }
            }
            .overlay { if model.hovering { bigAction.transition(.opacity) } }
            .padding(.trailing, 6)

            Button(action: onClose) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Ink.soft)
                    .frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(.leading, 14).padding(.trailing, 10).padding(.vertical, 14)
        .fixedSize()
        .background(RoundedRectangle(cornerRadius: 8).fill(Ink.paper))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Ink.ink, lineWidth: 2))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .tint(Ink.red)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.savedURL == nil ? "Screenshot Copied" : "Saved to Desktop")
                    .font(.system(size: 14, weight: .bold)).foregroundStyle(Ink.ink).lineLimit(1)
                Text(model.savedURL?.lastPathComponent ?? model.detail)
                    .font(.system(size: 12)).foregroundStyle(Ink.soft).lineLimit(1).truncationMode(.middle)
            }
            if model.savedURL == nil {
                Button("Save to Desktop", action: onSave).controlSize(.small)
            } else {
                Button("Show in Finder", action: onReveal).controlSize(.small)
            }
        }
    }

    /// Both states' fixed labels stacked, plus a typical size line: the widest sets the column.
    private var sizer: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                ZStack(alignment: .leading) {
                    Text("Screenshot Copied")
                    Text("Saved to Desktop")
                }
                .font(.system(size: 14, weight: .bold))
                Text("0000×0000 · 000 KB").font(.system(size: 12))
            }
            ZStack(alignment: .leading) {
                Button("Save to Desktop") {}
                Button("Show in Finder") {}
            }
            .controlSize(.small)
        }
        .accessibilityHidden(true)
    }

    /// Covers the thumbnail and text while hovered: one large target instead of the small push button.
    /// The small button stays underneath for VoiceOver and keyboard users.
    private var bigAction: some View {
        let saved = model.savedURL != nil
        return ZStack {
            Rectangle().fill(Ink.paper).padding(-2)   // past the thumbnail's stroke
            Button(action: saved ? onReveal : onSave) {
                HStack(spacing: 8) {
                    Image(systemName: saved ? "folder" : "arrow.down.to.line")
                    Text(saved ? "Show in Finder" : "Save to Desktop")
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Ink.litText)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 6).fill(Ink.lit))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .accessibilityHidden(true)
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

    static func thumbnail(_ data: Data) -> NSImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: 256,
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
