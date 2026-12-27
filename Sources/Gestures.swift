// Trackpad and Magic Mouse gestures, ported from BetterTouchTool.
// Raw touches come from the private MultitouchSupport framework.

import AppKit
import IOKit

// MARK: - Bindings

enum Gesture: String, CaseIterable {
    case tpSwipeLeft = "Trackpad: 3-finger swipe left"
    case tpSwipeRight = "Trackpad: 3-finger swipe right"
    case tpSwipeUp = "Trackpad: 3-finger swipe up"
    case tpSwipeDown = "Trackpad: 3-finger swipe down"
    case tpTap = "Trackpad: 3-finger tap"
    case mouseSwipeUp = "Mouse: 2-finger swipe up"
    case mouseSwipeDown = "Mouse: 2-finger swipe down"
    case mouseTap = "Mouse: 2-finger tap"
}

extension Gesture {
    var id: String { String(describing: self) }
    var isMouse: Bool { rawValue.hasPrefix("Mouse") }
    /// The part after "Trackpad: " / "Mouse: ".
    var shortName: String { String(rawValue.split(separator: ":", maxSplits: 1).last ?? "").trimmingCharacters(in: .whitespaces) }
    var fingers: Int { isMouse ? 2 : 3 }
}

/// User override for a gesture's output; nil = default. Stored as "key,carbonMods" or "click".
func gestureOutput(_ g: Gesture) -> Output? {
    guard let s = defaults.string(forKey: "Gesture.\(g.id)") else { return gestureBindings[g] }
    if s == "click" { return .cmdClick }
    let p = s.split(separator: ",").compactMap { UInt32($0) }
    guard p.count == 2 else { return gestureBindings[g] }
    let combo = KeyCombo(key: p[0], mods: p[1])
    var f: CGEventFlags = []
    let m = combo.menuMods
    if m.contains(.command) { f.insert(.maskCommand) }
    if m.contains(.option) { f.insert(.maskAlternate) }
    if m.contains(.control) { f.insert(.maskControl) }
    if m.contains(.shift) { f.insert(.maskShift) }
    if (123...126).contains(p[0]) { f.formUnion([.maskNumericPad, .maskSecondaryFn]) }
    return .keys(CGKeyCode(p[0]), f, combo.label)
}

func setGestureOutput(_ g: Gesture, _ combo: KeyCombo?) {
    if let c = combo { defaults.set("\(c.key),\(c.mods)", forKey: "Gesture.\(g.id)") }
    else { defaults.removeObject(forKey: "Gesture.\(g.id)") }
}

/// The default output as a combo, for the recorder (nil for ⌘-click).
func gestureCombo(_ g: Gesture) -> KeyCombo? {
    guard case .keys(let k, let f, _)? = gestureOutput(g) else { return nil }
    var m: UInt32 = 0
    if f.contains(.maskCommand) { m |= 256 }
    if f.contains(.maskShift) { m |= 512 }
    if f.contains(.maskAlternate) { m |= 2048 }
    if f.contains(.maskControl) { m |= 4096 }
    return KeyCombo(key: UInt32(k), mods: m)
}

enum Output {
    case keys(CGKeyCode, CGEventFlags, String)
    case cmdClick

    var label: String {
        switch self {
        case .keys(_, _, let l): return l
        case .cmdClick: return "⌘-Click"
        }
    }
}

private let cmd: CGEventFlags = .maskCommand
private let cmdOptArrow: CGEventFlags = [.maskCommand, .maskAlternate, .maskNumericPad, .maskSecondaryFn]

let gestureBindings: [Gesture: Output] = [
    .tpSwipeLeft: .keys(123, cmdOptArrow, "⌥⌘←"),
    .tpSwipeRight: .keys(124, cmdOptArrow, "⌥⌘→"),
    .tpSwipeUp: .keys(17, cmd, "⌘T"),
    .tpSwipeDown: .keys(13, cmd, "⌘W"),
    .tpTap: .cmdClick,
    .mouseSwipeUp: .keys(17, cmd, "⌘T"),
    .mouseSwipeDown: .keys(13, cmd, "⌘W"),
    .mouseTap: .cmdClick,
]

// MARK: - Device kinds and tuning (normalized surface units, 0...1 per axis)

struct Profile {
    let fingers: Int
    let swipeX: Float?          // nil = no horizontal swipes
    let swipeY: Float
    let tapMaxMove: Float
    let tapMaxTime: Double
    let left, right, up, down, tap: Gesture?
}

let trackpadProfile = Profile(fingers: 3, swipeX: 0.10, swipeY: 0.12, tapMaxMove: 0.03, tapMaxTime: 0.30,
                              left: .tpSwipeLeft, right: .tpSwipeRight, up: .tpSwipeUp, down: .tpSwipeDown,
                              tap: .tpTap)
let mouseProfile = Profile(fingers: 2, swipeX: nil, swipeY: 0.18, tapMaxMove: 0.04, tapMaxTime: 0.30,
                           left: nil, right: nil, up: .mouseSwipeUp, down: .mouseSwipeDown, tap: .mouseTap)

/// Magic Mouse family IDs; everything else is treated as a trackpad.
let mouseFamilies: Set<Int32> = [112, 113, 114]

// MARK: - Login session

/// With fast user switching, every logged-in account can run its own Super App, and touch frames reach
/// the ones off screen too. Only the account on screen may listen, or each gesture is handled twice.
/// A session that is switched away can lack the key altogether, so anything but true means off screen.
func isOnScreen(_ session: [String: Any]?) -> Bool { session?[kCGSessionOnConsoleKey as String] as? Bool ?? false }

/// Read live, not cached: wake and device rescans also run in accounts that are off screen.
var sessionOnScreen: Bool { isOnScreen(CGSessionCopyCurrentDictionary() as? [String: Any]) }

// MARK: - Output

func perform(_ gesture: Gesture, detail: String) {
    guard active(.gestures), let out = gestureOutput(gesture) else { return }
    guard sessionOnScreen else { return log("gesture ignored: another account is on screen") }
    log("\(isDryRun ? "[dry] " : "")\(gesture.rawValue) -> \(out.label) \(detail)")
    if isDryRun { return }
    guard AXIsProcessTrusted() else { return log("skipped: Accessibility not granted") }
    let src = CGEventSource(stateID: .hidSystemState)
    switch out {
    case .keys(let code, let flags, _):
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down)
            e?.flags = flags
            e?.post(tap: .cghidEventTap)
        }
    case .cmdClick:
        let loc = CGEvent(source: nil)?.location ?? .zero
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            let e = CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: loc, mouseButton: .left)
            e?.flags = .maskCommand
            e?.setIntegerValueField(.mouseEventClickState, value: 1)
            e?.post(tap: .cghidEventTap)
        }
    }
}

// MARK: - Recognizer (one per device)

/// Uptime of the last physical mouse button press (from the event's own timestamp).
/// A tap that overlaps a real click is the click, not a tap. Guarded by `lock`.
private var _lastButtonPress = 0.0
var lastButtonPress: Double {
    get { lock.lock(); defer { lock.unlock() }; return _lastButtonPress }
    set { lock.lock(); _lastButtonPress = max(_lastButtonPress, newValue); lock.unlock() }
}

/// MultitouchSupport contact states: 3 = making touch, 4 = touching. Hover (1, 2),
/// lifting (5), lingering (6) and out of range (7) are not fingers on the surface.
@inline(__always) func isTouching(_ f: MTFinger) -> Bool { f.state == 3 || f.state == 4 }

struct Recognizer {
    let profile: Profile
    var active = false, cancelled = false, fired = false
    var maxFingers = 0
    var startTime = 0.0, startUptime = 0.0
    var origin: (x: Float, y: Float)?
    var maxDrift: Float = 0
    /// Finger count went down and then up again inside one touch: never a tap.
    var wobble = false
    var lastCount = 0, droppedFromMax = false
    var maxSize: Float = 0
    /// Exactly the gesture's finger count is down on a trackpad: macOS would scroll the page meanwhile.
    var holdsScroll = false

    init(profile: Profile) { self.profile = profile }
    mutating func reset() { self = Recognizer(profile: profile) }

    /// Returns a gesture to fire, its detail, and the session's start uptime (for the click check).
    mutating func frame(_ fingers: UnsafeMutablePointer<MTFinger>?, count raw: Int, time: Double) -> (Gesture, String, Double)? {
        let p = profile
        // Keep only contacts actually touching the surface.
        var touching: [MTFinger] = []
        if let f = fingers { for i in 0..<raw where isTouching(f[i]) { touching.append(f[i]) } }
        let n = touching.count
        for t in touching { maxSize = max(maxSize, t.size) }

        holdsScroll = p.fingers == 3 && n == p.fingers && maxFingers <= p.fingers
        if n == 0 {
            defer { reset() }
            guard active else { return nil }
            let dur = time - startTime
            if maxFingers >= 2, isDryRun {
                let s = String(format: "touch: %d fingers, %.2fs, drift=%.3f, max size %.2f%@%@%@", maxFingers, dur, maxDrift, maxSize,
                               cancelled ? ", too many fingers" : "", wobble ? ", count wobbled" : "", fired ? ", fired" : "")
                DispatchQueue.main.async { log(s) }
            }
            if !cancelled, !fired, !wobble, maxFingers == p.fingers,
               dur < p.tapMaxTime, maxDrift < p.tapMaxMove, let tap = p.tap {
                return (tap, String(format: "dur=%.2fs drift=%.3f", dur, maxDrift), startUptime)
            }
            return nil
        }
        if !active {
            active = true
            startTime = time
            startUptime = ProcessInfo.processInfo.systemUptime
        }
        if n < lastCount { droppedFromMax = true }
        else if n > lastCount, droppedFromMax { wobble = true }
        lastCount = n
        maxFingers = max(maxFingers, n)
        if maxFingers > p.fingers { cancelled = true }
        guard n == p.fingers, !cancelled else {
            origin = nil
            return nil
        }
        var cx: Float = 0, cy: Float = 0
        for t in touching { cx += t.normalized.pos.x; cy += t.normalized.pos.y }
        cx /= Float(n); cy /= Float(n)
        guard let o = origin else { origin = (cx, cy); return nil }
        let dx = cx - o.x, dy = cy - o.y
        maxDrift = max(maxDrift, (dx * dx + dy * dy).squareRoot())
        guard !fired, !wobble else { return nil }
        let detail = String(format: "dx=%.3f dy=%.3f", dx, dy)
        if let sx = p.swipeX, abs(dx) >= sx, abs(dx) > abs(dy) * 1.5, let g = dx < 0 ? p.left : p.right {
            fired = true
            return (g, detail, startUptime)
        }
        if abs(dy) >= p.swipeY, abs(dy) > abs(dx) * 1.5, let g = dy > 0 ? p.up : p.down {  // y grows upward
            fired = true
            return (g, detail, startUptime)
        }
        return nil
    }
}

private var recognizers: [Int: Recognizer] = [:]
private var sliders: [Int: SliderTracker] = [:]   // trackpads only
private let lock = NSLock()
private var seenDevices = Set<Int>()
private(set) var touchFrames = 0  // diagnostics: proves callbacks arrive

private let contactCallback: MTContactCallbackFunction = { device, fingers, n, time, _ in
    let key = Int(bitPattern: device)
    lock.lock()
    touchFrames &+= 1
    var hit: (Gesture, String, Double)?
    var slide: SliderTracker.Event?
    var sliding = false, touch = ""
    if !seenDevices.contains(key) {
        seenDevices.insert(key)
        DispatchQueue.main.async { log("first touch frame from a device") }
    }
    if var r = recognizers[key] {
        hit = r.frame(fingers, count: Int(n), time: time)
        recognizers[key] = r
        // Frames arrive every few ms while touching; the hold lapses shortly after the fingers lift.
        if r.holdsScroll, active(.gestures), !isDryRun { scrollHeldUntil = ProcessInfo.processInfo.systemUptime + 0.12 }
    }
    if var s = sliders[key], active(.sliders) || s.isSliding {
        let touches = fingers.map { Array(UnsafeBufferPointer(start: $0, count: Int(n))) } ?? []
        slide = s.frame(touches, share: SliderSettings.zone.share, keyHeld: { TrackpadSliders.keyHeld }, canStart: TrackpadSliders.canStart)
        sliders[key] = s
        sliding = s.isSliding
        if slide != nil { touch = String(format: "size %.2f, %.0f mm wide trackpad", s.size, s.width) }
        if sliding {
            hit = nil   // a palm landing during a slide is not a gesture
            if !isDryRun { scrollHeldUntil = ProcessInfo.processInfo.systemUptime + 0.12 }
        }
    }
    lock.unlock()
    if sliding { TrackpadSliders.shared.frameArrived() }
    if let slide { TrackpadSliders.shared.handle(slide, touch: touch) }
    if let (g, d, start) = hit {
        if g == .tpTap || g == .mouseTap {
            // Wait briefly: if a real click lands for this touch, it was a click, not a tap.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                if lastButtonPress < start { perform(g, detail: d) } else { log("gesture: tap dropped, real click") }
            }
        } else {
            DispatchQueue.main.async { perform(g, detail: d) }
        }
    }
    return 0
}

// MARK: - Devices

struct DeviceInfo { let family: Int32; var isMouse: Bool { mouseFamilies.contains(family) } }
private(set) var deviceInfo: [DeviceInfo] = []
private var devices: [MTDeviceRef] = []
private var deviceList: CFMutableArray?

func startDevices() {
    stopDevices()
    guard sessionOnScreen else { return log("devices: not listening, another account is on screen") }
    guard let list = MTDeviceCreateList()?.takeRetainedValue() else { return }
    deviceList = list
    lock.lock()
    for i in 0..<CFArrayGetCount(list) {
        guard let raw = CFArrayGetValueAtIndex(list, i) else { continue }
        let dev = UnsafeMutableRawPointer(mutating: raw)
        var family: Int32 = 0
        _ = MTDeviceGetFamilyID(dev, &family)
        let info = DeviceInfo(family: family)
        recognizers[Int(bitPattern: dev)] = Recognizer(profile: info.isMouse ? mouseProfile : trackpadProfile)
        if !info.isMouse {
            var w: Int32 = 0, h: Int32 = 0
            _ = MTDeviceGetSensorSurfaceDimensions(dev, &w, &h)
            // Falls back to a MacBook's size if the driver does not say.
            sliders[Int(bitPattern: dev)] = SliderTracker(width: w > 0 ? Float(w) / 100 : 125, height: h > 0 ? Float(h) / 100 : 77)
        }
        deviceInfo.append(info)
        devices.append(dev)
    }
    lock.unlock()
    for dev in devices {
        MTRegisterContactFrameCallback(dev, contactCallback)
        MTDeviceStart(dev, 0)
    }
    ScrollGuard.start()
    log("devices: " + deviceInfo.map { "\($0.isMouse ? "mouse" : "trackpad")(family \($0.family))" }.joined(separator: ", "))
}

func stopDevices() {
    ScrollGuard.stop()
    for dev in devices {
        MTUnregisterContactFrameCallback(dev, contactCallback)
        MTDeviceStop(dev)
    }
    lock.lock()
    devices.removeAll(); deviceInfo.removeAll(); recognizers.removeAll(); sliders.removeAll(); seenDevices.removeAll()
    lock.unlock()
    deviceList = nil
}

private var restartWork: DispatchWorkItem?
func scheduleRestart(_ why: String) {
    restartWork?.cancel()
    let w = DispatchWorkItem { log("rescan: \(why)"); startDevices() }
    restartWork = w
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: w)
}

private var notifyPort: IONotificationPortRef?
private var addedIter: io_iterator_t = 0

/// Re-scan when a multitouch device (Magic Trackpad, Magic Mouse) appears, on wake,
/// and track physical clicks for the Magic Mouse tap filter.
func watchDevices() {
    notifyPort = IONotificationPortCreate(kIOMainPortDefault)
    if let port = notifyPort {
        CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(), .defaultMode)
        let cb: IOServiceMatchingCallback = { _, iter in
            var n = 0
            while case let s = IOIteratorNext(iter), s != 0 { IOObjectRelease(s); n += 1 }
            if n > 0 { DispatchQueue.main.async { scheduleRestart("device added") } }
        }
        IOServiceAddMatchingNotification(port, kIOFirstMatchNotification,
                                         IOServiceMatching("AppleMultitouchDevice"), cb, nil, &addedIter)
        while case let s = IOIteratorNext(addedIter), s != 0 { IOObjectRelease(s) }
    }
    NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
                                                      object: nil, queue: .main) { _ in scheduleRestart("wake") }
    let ws = NSWorkspace.shared.notificationCenter
    ws.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { _ in
        restartWork?.cancel()
        stopDevices()
        TrackpadSliders.shared.releasePointer()
        log("devices: stopped, switched to another account")
    }
    ws.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { _ in
        startDevices()
        scheduleRestart("account back on screen")   // again once the switch has settled
    }
    // Event timestamps are uptime-based, like the session start, and don't depend on how busy main is.
    NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { e in
        lastButtonPress = e.timestamp
    }
    // Clicks in Super App's own windows never reach the global monitor.
    NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { e in
        lastButtonPress = e.timestamp
        return e
    }
}

// MARK: - Scroll guard

/// Uptime until which scroll events are swallowed (three fingers on the trackpad). Guarded by `lock`.
private var _scrollHeldUntil = 0.0
var scrollHeldUntil: Double {
    get { lock.lock(); defer { lock.unlock() }; return _scrollHeldUntil }
    set { _scrollHeldUntil = newValue }   // written inside the contact callback, which holds `lock`
}

/// macOS turns a three-finger vertical swipe into page scrolling as well. While three fingers are down
/// (and for the momentum that follows), scroll events are dropped so only the gesture acts.
enum ScrollGuard {
    private static var tap: CFMachPort?
    private static var source: CFRunLoopSource?
    /// Last time a scroll was dropped: momentum events after it belong to the same swipe.
    private static var lastDropped = 0.0

    static func start() {
        guard tap == nil, AXIsProcessTrusted(), sessionOnScreen else { return }
        let mask = CGEventMask(1 << CGEventType.scrollWheel.rawValue)
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: mask, callback: { _, type, event, _ in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let t = ScrollGuard.tap { CGEvent.tapEnable(tap: t, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            return ScrollGuard.shouldDrop(event) ? nil : Unmanaged.passUnretained(event)
        }, userInfo: nil) else { return log("scroll guard: event tap unavailable") }
        tap = t
        source = CFMachPortCreateRunLoopSource(nil, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
    }

    static func stop() {
        if let t = tap { CGEvent.tapEnable(tap: t, enable: false) }
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        tap = nil; source = nil
    }

    static func shouldDrop(_ e: CGEvent) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        if now < scrollHeldUntil { lastDropped = now; return true }
        let momentum = e.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0
        if momentum, now - lastDropped < 1.0 { lastDropped = now; return true }
        return false
    }
}
