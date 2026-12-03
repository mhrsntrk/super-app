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
    // Repeat-press cycle states for the half shortcuts.
    case leftTwoThirds = "Left two thirds"
    case leftThird = "Left third"
    case rightTwoThirds = "Right two thirds"
    case rightThird = "Right third"
    case nextDisplay = "Next display"
    case previousDisplay = "Previous display"
}

/// Pressing a half shortcut again on the same window cycles half → two thirds → one third.
func nextCycle(after a: WindowAction) -> WindowAction? {
    switch a {
    case .leftHalf: .leftTwoThirds
    case .leftTwoThirds: .leftThird
    case .leftThird: .leftHalf
    case .rightHalf: .rightTwoThirds
    case .rightTwoThirds: .rightThird
    case .rightThird: .rightHalf
    default: nil
    }
}

/// Accessibility calls into a hung app must not freeze Super App.
let axTimeout: Float = 0.25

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
    let el = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(el, axTimeout)
    return axAttr(el, kAXFocusedWindowAttribute)
}

/// Window under a point given in AX coordinates.
func window(at p: CGPoint) -> AXUIElement? {
    var el: AXUIElement?
    let system = AXUIElementCreateSystemWide()
    AXUIElementSetMessagingTimeout(system, axTimeout)
    guard AXUIElementCopyElementAtPosition(system, Float(p.x), Float(p.y), &el) == .success,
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
    case .leftTwoThirds: return cell(a, col: 0, cols: 3, span: 2)
    case .leftThird: return cell(a, col: 0, cols: 3)
    case .rightTwoThirds: return cell(a, col: 1, cols: 3, span: 2)
    case .rightThird: return cell(a, col: 2, cols: 3)
    case .tidy, .tile2x2, .nextDisplay, .previousDisplay: return a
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

/// The last half/third placement, so a repeat press on the same window cycles.
private var lastPlacement: (action: WindowAction, window: AXUIElement, frame: CGRect, at: Date)?

/// Shortcut entry point for the half keys: repeat presses cycle the width.
func runCycling(_ base: WindowAction) {
    var action = base
    if let last = lastPlacement, Date().timeIntervalSince(last.at) < 2, let w = focusedWindow(), CFEqual(w, last.window),
       let f = frame(of: w), abs(f.minX - last.frame.minX) < 3, abs(f.width - last.frame.width) < 3,
       sameSide(base, last.action), let next = nextCycle(after: last.action) {
        action = next   // same key again on the same, untouched window: next width
    }
    run(action)
}

private func sameSide(_ a: WindowAction, _ b: WindowAction) -> Bool {
    let left: Set<WindowAction> = [.leftHalf, .leftTwoThirds, .leftThird]
    let right: Set<WindowAction> = [.rightHalf, .rightTwoThirds, .rightThird]
    return (left.contains(a) && left.contains(b)) || (right.contains(a) && right.contains(b))
}

/// Same relative place and size, on the next (or previous) display left to right.
func displayTarget(_ f: CGRect, from s: NSScreen, forward: Bool) -> (NSScreen, CGRect)? {
    let screens = NSScreen.screens.sorted { $0.frame.minX < $1.frame.minX }
    guard screens.count > 1, let i = screens.firstIndex(of: s) else { return nil }
    let t = screens[(i + (forward ? 1 : screens.count - 1)) % screens.count]
    let a = workArea(s), b = workArea(t)
    let rx = (f.minX - a.minX) / max(a.width, 1), ry = (f.minY - a.minY) / max(a.height, 1)
    let w = min(f.width, b.width), h = min(f.height, b.height)
    let x = min(max(b.minX + rx * b.width, b.minX), b.maxX - w), y = min(max(b.minY + ry * b.height, b.minY), b.maxY - h)
    return (t, CGRect(x: x, y: y, width: w, height: h))
}

func run(_ action: WindowAction, window w: AXUIElement? = nil, screen forced: NSScreen? = nil) {
    guard AXIsProcessTrusted() else { return log("window: Accessibility not granted") }
    guard let win = w ?? focusedWindow(), let f = frame(of: win), var s = forced ?? screen(containingAX: f) else {
        return log("window: no focused window")
    }
    let area = workArea(s)
    let moves: [(AXUIElement, CGRect)]
    switch action {
    case .tidy: moves = grid(visibleWindows(on: s), in: area)
    case .tile2x2: moves = grid(Array(visibleWindows(on: s).prefix(4)), in: area)
    case .nextDisplay, .previousDisplay:
        guard let (t, r) = displayTarget(f, from: s, forward: action == .nextDisplay) else { return log("window: only one display") }
        s = t; moves = [(win, r)]
    default: moves = [(win, target(action, area: area))]
    }
    if moves.count == 1, nextCycle(after: action) != nil { lastPlacement = (action, win, moves[0].1, Date()) }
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
        w.backgroundColor = InkNS.marker.withAlphaComponent(0.14)
        w.level = .floating
        w.ignoresMouseEvents = true
        w.hasShadow = false
        w.collectionBehavior = [.canJoinAllSpaces, .transient]
        w.contentView?.wantsLayer = true
        w.contentView?.layer?.borderColor = InkNS.marker.cgColor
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
            else if dragEvents > 45 { dragWindow = nil; return }   // a selection or other drag: stop asking AX
            else { return }
        }
        let m = NSEvent.mouseLocation
        guard let s = NSScreen.screens.first(where: { NSMouseInRect(m, $0.frame, false) }) else { return }
        let edge: CGFloat = 4
        // An edge shared with another display is a seam to cross, not a snap zone.
        func neighbour(_ x: CGFloat? = nil, top: Bool = false) -> Bool {
            NSScreen.screens.contains { o in
                guard o != s else { return false }
                if top { return abs(o.frame.minY - s.frame.maxY) < 2 && o.frame.minX < m.x && m.x < o.frame.maxX }
                return abs((x == s.frame.minX ? o.frame.maxX : o.frame.minX) - x!) < 2 && o.frame.minY < m.y && m.y < o.frame.maxY
            }
        }
        let z: SnapZone? = m.x <= s.frame.minX + edge && !neighbour(s.frame.minX) ? .left
            : m.x >= s.frame.maxX - edge && !neighbour(s.frame.maxX) ? .right
            : m.y >= s.frame.maxY - edge && !neighbour(top: true) ? .top : nil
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
