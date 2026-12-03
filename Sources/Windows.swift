// Window management, ported from Rectangle Pro (the actions actually bound there).
//
// Coordinates: Accessibility uses a top-left origin on the primary display,
// NSScreen a bottom-left one. Everything here is converted to AX space.

import AppKit
import ApplicationServices

enum WindowAction: String, CaseIterable {
    case almostMaximize = "Almost maximize"
    case leftHalf = "Left half"
    case rightHalf = "Right half"
    case firstThird = "First third"
    case lastThird = "Last third"
    case maximize = "Maximize"
    case tidy = "Tidy (grid all windows)"
    case tile2x2 = "Tile 2×2 (front 4 windows)"
}

/// Gap between windows and screen edges, from Rectangle Pro's gapSize.
let windowGap: CGFloat = 5

// MARK: - AX helpers

private func axAttr<T>(_ el: AXUIElement, _ name: String) -> T? {
    var v: CFTypeRef?
    guard AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success else { return nil }
    return v as? T
}

func frame(of w: AXUIElement) -> CGRect? {
    guard let pv: AXValue = axAttr(w, kAXPositionAttribute), let sv: AXValue = axAttr(w, kAXSizeAttribute) else { return nil }
    var p = CGPoint.zero, s = CGSize.zero
    AXValueGetValue(pv, .cgPoint, &p)
    AXValueGetValue(sv, .cgSize, &s)
    return CGRect(origin: p, size: s)
}

func setFrame(_ w: AXUIElement, _ r: CGRect) {
    var p = r.origin, s = r.size
    let pv = AXValueCreate(.cgPoint, &p)!, sv = AXValueCreate(.cgSize, &s)!
    // size, position, size: avoids clamping when moving across displays
    AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, sv)
    AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, pv)
    AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, sv)
}

func focusedWindow() -> AXUIElement? {
    guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
    return axAttr(AXUIElementCreateApplication(app.processIdentifier), kAXFocusedWindowAttribute)
}

/// Window under a point given in AX coordinates.
func window(at p: CGPoint) -> AXUIElement? {
    var el: AXUIElement?
    guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &el) == .success,
          let e = el else { return nil }
    if (axAttr(e, kAXRoleAttribute) as String?) == kAXWindowRole { return e }
    return axAttr(e, kAXWindowAttribute)
}

// MARK: - Screen geometry

private var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

/// NSScreen rect (bottom-left origin) -> AX rect (top-left origin).
func toAX(_ r: CGRect) -> CGRect {
    CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
}

/// AX rect -> NSScreen rect. The flip is its own inverse.
func toCocoa(_ r: CGRect) -> CGRect { toAX(r) }

func screen(containingAX r: CGRect) -> NSScreen? {
    let c = toCocoa(r)
    let center = CGPoint(x: c.midX, y: c.midY)
    return NSScreen.screens.first { $0.frame.contains(center) }
        ?? NSScreen.screens.max { $0.frame.intersection(c).area < $1.frame.intersection(c).area }
}

private extension CGRect { var area: CGFloat { isNull ? 0 : width * height } }

/// Usable area of a screen in AX space, inset by half the gap
/// (each cell is inset by the other half, so edges and seams both get `windowGap`).
func workArea(_ s: NSScreen) -> CGRect {
    toAX(s.visibleFrame).insetBy(dx: windowGap / 2, dy: windowGap / 2)
}

func cell(_ area: CGRect, col: Int, cols: Int, row: Int = 0, rows: Int = 1, span: Int = 1) -> CGRect {
    let w = area.width / CGFloat(cols), h = area.height / CGFloat(rows)
    return CGRect(x: area.minX + w * CGFloat(col), y: area.minY + h * CGFloat(row),
                  width: w * CGFloat(span), height: h).insetBy(dx: windowGap / 2, dy: windowGap / 2)
}

func target(_ action: WindowAction, area a: CGRect) -> CGRect {
    switch action {
    case .maximize: return a.insetBy(dx: windowGap / 2, dy: windowGap / 2)
    case .almostMaximize: return a.insetBy(dx: a.width * 0.05, dy: a.height * 0.05)
    case .leftHalf: return cell(a, col: 0, cols: 2)
    case .rightHalf: return cell(a, col: 1, cols: 2)
    case .firstThird: return cell(a, col: 0, cols: 3)
    case .lastThird: return cell(a, col: 2, cols: 3)
    case .tidy, .tile2x2: return a
    }
}

// MARK: - Visible windows in front-to-back order

/// Standard, unminimized windows on `screen` in the current Space, front-most first.
func visibleWindows(on screen: NSScreen) -> [AXUIElement] {
    let cg = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]]) ?? []
    let onScreen: [(pid: pid_t, rect: CGRect)] = cg.compactMap { info in
        guard (info[kCGWindowLayer as String] as? Int) == 0,
              let pid = info[kCGWindowOwnerPID as String] as? pid_t,
              let b = info[kCGWindowBounds as String] as? [String: CGFloat],
              let r = CGRect(dictionaryRepresentation: b as CFDictionary) else { return nil }
        return (pid, r)
    }
    var found: [(z: Int, w: AXUIElement)] = []
    for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && !app.isHidden {
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        for w in (axAttr(ax, kAXWindowsAttribute) as [AXUIElement]?) ?? [] {
            guard (axAttr(w, kAXSubroleAttribute) as String?) == kAXStandardWindowSubrole,
                  (axAttr(w, kAXMinimizedAttribute) as Bool?) != true,
                  let f = frame(of: w), self_screen(f) == screen,
                  let z = onScreen.firstIndex(where: { $0.pid == app.processIdentifier
                      && abs($0.rect.minX - f.minX) < 2 && abs($0.rect.minY - f.minY) < 2
                      && abs($0.rect.width - f.width) < 2 }) else { continue }
            found.append((z, w))
        }
    }
    return found.sorted { $0.z < $1.z }.map(\.w)
}

private func self_screen(_ f: CGRect) -> NSScreen? { screen(containingAX: f) }

/// Lay windows out in an even grid; the last row stretches to fill.
func grid(_ windows: [AXUIElement], in area: CGRect) -> [(AXUIElement, CGRect)] {
    let n = windows.count
    guard n > 0 else { return [] }
    let cols = Int(Double(n).squareRoot().rounded(.up))
    let rows = (n + cols - 1) / cols
    return windows.enumerated().map { i, w in
        let row = i / cols, col = i % cols
        let inRow = row == rows - 1 ? n - row * cols : cols
        return (w, cell(area, col: col, cols: inRow, row: row, rows: rows))
    }
}

// MARK: - Run an action

func run(_ action: WindowAction, window w: AXUIElement? = nil, screen forced: NSScreen? = nil) {
    guard AXIsProcessTrusted() else { return log("window: Accessibility not granted") }
    guard let win = w ?? focusedWindow(), let f = frame(of: win), let s = forced ?? screen(containingAX: f) else {
        return log("window: no focused window")
    }
    let area = workArea(s)
    let moves: [(AXUIElement, CGRect)]
    switch action {
    case .tidy: moves = grid(visibleWindows(on: s), in: area)
    case .tile2x2: moves = grid(Array(visibleWindows(on: s).prefix(4)), in: area)
    default: moves = [(win, target(action, area: area))]
    }
    let desc = moves.map { r in "(\(Int(r.1.minX)),\(Int(r.1.minY)) \(Int(r.1.width))x\(Int(r.1.height)))" }
    log("\(isDryRun ? "[dry] " : "")window \(action.rawValue) on \(s.localizedName): \(desc.joined(separator: " "))")
    if isDryRun { return }
    for (w, r) in moves { setFrame(w, r) }
}

// MARK: - Edge snapping (drag a window to the left/top/right edge)

enum SnapZone { case left, top, right
    var action: WindowAction { switch self { case .left: .leftHalf; case .top: .maximize; case .right: .rightHalf } }
}

final class Snapper {
    private var dragWindow: AXUIElement?
    private var startFrame: CGRect?
    private var isMovingWindow = false
    private var dragEvents = 0
    private var zone: SnapZone?
    private var zoneScreen: NSScreen?
    private let preview: NSWindow = {
        let w = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        w.isOpaque = false
        w.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.18)
        w.level = .floating
        w.ignoresMouseEvents = true
        w.hasShadow = false
        w.collectionBehavior = [.canJoinAllSpaces, .transient]
        w.contentView?.wantsLayer = true
        w.contentView?.layer?.borderColor = NSColor.controlAccentColor.cgColor
        w.contentView?.layer?.borderWidth = 2
        w.contentView?.layer?.cornerRadius = 10
        return w
    }()
    private var monitors: [Any] = []

    func start() {
        stop()
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in self?.down() }!,
            NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { [weak self] _ in self?.dragged() }!,
            NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in self?.up() }!,
        ]
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        reset()
    }

    private func reset() {
        dragWindow = nil; startFrame = nil; isMovingWindow = false; dragEvents = 0
        zone = nil; zoneScreen = nil
        preview.orderOut(nil)
    }

    private var cursorAX: CGPoint {
        let m = NSEvent.mouseLocation
        return CGPoint(x: m.x, y: primaryHeight - m.y)
    }

    private func down() {
        reset()
        guard active(.snapping), AXIsProcessTrusted(), let w = window(at: cursorAX) else { return }
        dragWindow = w
        startFrame = frame(of: w)
    }

    private func dragged() {
        guard let w = dragWindow, let start = startFrame else { return }
        dragEvents += 1
        if !isMovingWindow {
            // Only a moved (not resized) window counts as a drag-to-snap.
            guard dragEvents % 3 == 0, let now = frame(of: w) else { return }
            if now.size == start.size && now.origin != start.origin { isMovingWindow = true }
            else if now.size != start.size { dragWindow = nil; return }
            else { return }
        }
        let m = NSEvent.mouseLocation
        guard let s = NSScreen.screens.first(where: { NSMouseInRect(m, $0.frame, false) }) else { return }
        let edge: CGFloat = 4
        let z: SnapZone? = m.x <= s.frame.minX + edge ? .left
            : m.x >= s.frame.maxX - edge ? .right
            : m.y >= s.frame.maxY - edge ? .top : nil
        guard z != zone || s != zoneScreen else { return }
        zone = z; zoneScreen = s
        if let z {
            preview.setFrame(toCocoa(target(z.action, area: workArea(s))), display: true)
            preview.orderFrontRegardless()
        } else {
            preview.orderOut(nil)
        }
    }

    private func up() {
        defer { reset() }
        guard isMovingWindow, let z = zone, let w = dragWindow, let s = zoneScreen else { return }
        // Let the app finish its own drag before we resize, on the screen the preview showed.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { run(z.action, window: w, screen: s) }
    }
}
