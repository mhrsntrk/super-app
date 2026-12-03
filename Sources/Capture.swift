// Screenshots, replacing the CleanShot X hotkeys. Uses the system `screencapture`
// tool and copies the result to the clipboard. Needs Screen Recording permission.

import AppKit

enum Capture: String, CaseIterable {
    case fullscreen = "Capture screen"
    case area = "Capture area (space = window)"
    case allInOne = "Capture toolbar (incl. recording)"

    var arguments: [String] {
        switch self {
        case .fullscreen: return ["-c", "-D", "\(displayIndexUnderCursor())"]
        case .area: return ["-i", "-c"]
        case .allInOne: return ["-i", "-U", "-c"]
        }
    }
}

/// 1-based `screencapture -D` index of the display under the cursor.
private func displayIndexUnderCursor() -> Int {
    var ids = [CGDirectDisplayID](repeating: 0, count: 16)
    var n: UInt32 = 0
    CGGetActiveDisplayList(16, &ids, &n)
    let m = NSEvent.mouseLocation
    guard let s = NSScreen.screens.first(where: { NSMouseInRect(m, $0.frame, false) }),
          let id = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
          let i = ids.prefix(Int(n)).firstIndex(of: id) else { return 1 }
    return i + 1
}

func run(_ capture: Capture) {
    let args = capture.arguments
    log("\(isDryRun ? "[dry] " : "")capture \(capture.rawValue): screencapture \(args.joined(separator: " "))")
    if isDryRun { return }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    p.arguments = args
    p.terminationHandler = { proc in
        if proc.terminationStatus != 0 { log("capture exited \(proc.terminationStatus)") }
    }
    do { try p.run() } catch { log("capture failed: \(error)") }
}


// MARK: - Pin to screen

/// Drag over an area; the capture floats above every window until closed (⎋, double-click or ✕).
enum Pin {
    private static var panels: [NSPanel] = []

    static func captureAndPin() {
        guard CGPreflightScreenCaptureAccess() else {
            HUD.show("Screen Recording Needed", symbol: "exclamationmark.triangle.fill", tint: .systemOrange)
            _ = CGRequestScreenCaptureAccess(); return
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("superapp-pin-\(UUID().uuidString).png")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-i", "-x", url.path]
        p.terminationHandler = { _ in
            DispatchQueue.main.async {
                defer { try? FileManager.default.removeItem(at: url) }
                guard let img = NSImage(contentsOf: url) else { return }   // cancelled
                show(img, at: NSEvent.mouseLocation)
            }
        }
        do { try p.run() } catch { log("pin: screencapture failed") }
    }

    static func show(_ img: NSImage, at point: NSPoint) {
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let rep = img.representations.first
        var size = NSSize(width: CGFloat(rep?.pixelsWide ?? Int(img.size.width)) / scale,
                          height: CGFloat(rep?.pixelsHigh ?? Int(img.size.height)) / scale)
        if let s = screen(at: point) {   // keep it on screen
            let maxW = s.visibleFrame.width * 0.8, maxH = s.visibleFrame.height * 0.8
            let k = min(1, maxW / size.width, maxH / size.height)
            size = NSSize(width: size.width * k, height: size.height * k)
        }
        let panel = PinPanel(contentRect: NSRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height),
                             styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        panel.level = .floating
        panel.isMovableByWindowBackground = true
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentAspectRatio = size
        let view = PinView(image: img)
        view.onClose = { [weak panel] in if let panel { close(panel) } }
        panel.contentView = view
        panel.orderFrontRegardless()
        panels.append(panel)
        log("pin: pinned \(Int(size.width))x\(Int(size.height))")
    }

    static func close(_ p: NSPanel) { p.orderOut(nil); panels.removeAll { $0 === p } }
    static func closeAll() { panels.forEach { $0.orderOut(nil) }; panels.removeAll() }
}

final class PinPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { Pin.close(self) }
}

/// The pinned image with a 1.5 pt ink frame and a close mark on hover.
final class PinView: NSView {
    let image: NSImage
    var onClose: (() -> Void)?
    private var hovering = false { didSet { needsDisplay = true } }
    init(image: NSImage) { self.image = image; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    private var closeRect: NSRect { NSRect(x: 8, y: bounds.maxY - 28, width: 20, height: 20) }
    override func mouseDown(with e: NSEvent) {
        if e.clickCount == 2 { onClose?(); return }
        if hovering, closeRect.contains(convert(e.locationInWindow, from: nil)) { onClose?(); return }
        super.mouseDown(with: e)
    }
    override func draw(_ dirtyRect: NSRect) {
        image.draw(in: bounds)
        InkNS.ink.setStroke()
        let frame = NSBezierPath(rect: bounds.insetBy(dx: 0.75, dy: 0.75)); frame.lineWidth = 1.5; frame.stroke()
        guard hovering else { return }
        let c = NSBezierPath(ovalIn: closeRect)
        InkNS.paper.setFill(); c.fill(); InkNS.ink.setStroke(); c.lineWidth = 1.5; c.stroke()
        let x = NSBezierPath()
        x.move(to: NSPoint(x: closeRect.minX + 6, y: closeRect.minY + 6)); x.line(to: NSPoint(x: closeRect.maxX - 6, y: closeRect.maxY - 6))
        x.move(to: NSPoint(x: closeRect.minX + 6, y: closeRect.maxY - 6)); x.line(to: NSPoint(x: closeRect.maxX - 6, y: closeRect.minY + 6))
        x.lineWidth = 1.5; x.stroke()
    }
}
