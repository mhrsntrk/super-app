// Trackpad Sliders: hold a key (left ⌥) and slide one finger up or down on the left or right part
// of a trackpad to set brightness or volume. Touches come from the contact callback in Gestures.swift.

import AppKit
import AudioToolbox
import CoreAudio

// MARK: - Settings

enum SliderSide: String, CaseIterable { case left = "Left", right = "Right" }

enum SliderAction: String, CaseIterable {
    case brightness = "Brightness", volume = "Volume", off = "Off"
    var symbol: String { self == .volume ? "speaker.wave.2.fill" : "sun.max.fill" }
}

enum SliderKey: String, CaseIterable {
    case leftOption = "Left ⌥", leftControl = "Left ⌃", rightOption = "Right ⌥"
    var code: CGKeyCode { switch self { case .leftOption: 58; case .leftControl: 59; case .rightOption: 61 } }
    /// For the middle of a sentence: "left ⌥".
    var inline: String { rawValue.prefix(1).lowercased() + rawValue.dropFirst() }
    var flag: CGEventFlags { self == .leftControl ? .maskControl : .maskAlternate }
}

enum SliderZone: String, CaseIterable {
    case thirds = "Outer thirds", halves = "Halves"
    /// Share of the trackpad's width each slider covers.
    var share: Float { self == .halves ? 0.5 : 1.0 / 3 }
}

enum SliderSettings {
    private static func get<T: RawRepresentable>(_ k: String, _ d: T) -> T where T.RawValue == String {
        defaults.string(forKey: "Sliders.\(k)").flatMap(T.init(rawValue:)) ?? d
    }
    static var key: SliderKey {
        get { get("key", .leftOption) } set { defaults.set(newValue.rawValue, forKey: "Sliders.key") }
    }
    static var zone: SliderZone {
        get { get("zone", .thirds) } set { defaults.set(newValue.rawValue, forKey: "Sliders.zone") }
    }
    static func action(_ s: SliderSide) -> SliderAction { get("action.\(s.rawValue)", s == .left ? .brightness : .volume) }
    static func setAction(_ s: SliderSide, _ a: SliderAction) { defaults.set(a.rawValue, forKey: "Sliders.action.\(s.rawValue)") }
}

// MARK: - Tracker (pure, one per trackpad)

/// Follows one finger. A slide starts only when a single finger lands in a zone and then moves
/// mostly up or down while the key is held; anything else leaves the touch to macOS until it lifts.
struct SliderTracker {
    enum Event: Equatable {
        case began(SliderSide), moved(Float), ended(String), rejected(SliderSide, String)
    }
    enum Phase: Equatable {
        case idle
        case watching(id: Int32, side: SliderSide, x: Float, y: Float)
        case sliding(id: Int32, y: Float)
        case spent      // not ours: wait for every finger to lift
    }
    /// Surface size in millimetres, so a slide feels the same on a MacBook and a Magic Trackpad.
    let width: Float, height: Float
    var phase = Phase.idle
    static let startTravel: Float = 3      // mm before a touch counts as a slide

    init(width: Float, height: Float) { self.width = width; self.height = height }

    /// Largest contact of the touch, for telling palms from fingers in the log.
    var size: Float = 0

    var isSliding: Bool { if case .sliding = phase { return true }; return false }

    static func side(at x: Float, share: Float) -> SliderSide? { x < share ? .left : x > 1 - share ? .right : nil }

    /// `keyHeld`: the key is down. `canStart`: also nothing else is held and the side has an action.
    mutating func frame(_ all: [MTFinger], share: Float, keyHeld: () -> Bool, canStart: (SliderSide) -> Bool) -> Event? {
        let fingers = all.filter(isTouching)
        guard !fingers.isEmpty else {
            defer { phase = .idle; size = 0 }
            return isSliding ? .ended("lifted") : nil
        }
        size = max(size, fingers.map(\.size).max() ?? 0)
        switch phase {
        case .spent: return nil
        case .idle:
            let f = fingers[0]
            guard fingers.count == 1, let s = Self.side(at: f.normalized.pos.x, share: share) else { phase = .spent; return nil }
            phase = .watching(id: f.identifier, side: s, x: f.normalized.pos.x * width, y: f.normalized.pos.y * height)
            return nil
        case let .watching(id, side, x, y):
            func reject(_ why: String) -> Event? { phase = .spent; return keyHeld() ? .rejected(side, why) : nil }
            guard fingers.count == 1 else { return reject("\(fingers.count) contacts") }
            guard fingers[0].identifier == id else { return reject("finger changed") }
            let dx = fingers[0].normalized.pos.x * width - x, now = fingers[0].normalized.pos.y * height, dy = now - y
            guard max(abs(dx), abs(dy)) >= Self.startTravel else { return nil }
            guard abs(dy) > abs(dx) * 1.5 else { return reject("sideways") }
            guard canStart(side) else { return reject("typing, other key, button or no action") }
            phase = .sliding(id: id, y: now)
            return .began(side)
        case let .sliding(id, y):
            // Once sliding, a palm or thumb landing elsewhere does not matter; only our finger does.
            guard let f = fingers.first(where: { $0.identifier == id }) else { phase = .spent; return .ended("lifted") }
            guard keyHeld() else { phase = .spent; return .ended("key released") }
            let now = f.normalized.pos.y * height
            guard abs(now - y) >= 0.15 else { return nil }
            phase = .sliding(id: id, y: now)
            return .moved(now - y)
        }
    }
}

enum SliderMath {
    /// Finger travel for the whole range. Fits a MacBook trackpad (about 77 mm high) in one slide.
    static let fullTravel: Float = 60
    static let steps: Float = 16           // as many as the volume keys
    static func level(_ from: Float, movedBy mm: Float) -> Float { min(1, max(0, from + mm / fullTravel)) }
    static func step(_ level: Float) -> Int { Int((level * steps).rounded()) }
    static func percent(_ level: Float) -> String { "\(Int((level * 100).rounded()))%" }
}

// MARK: - What a slider sets

private struct SliderTarget {
    let name: String
    let read: () -> Float?
    let write: (Float) -> Bool
}

private enum SliderTargets {
    static func volume() -> (SliderTarget?, String) {
        var dev = AudioDeviceID(0), n = UInt32(MemoryLayout<AudioDeviceID>.size)
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                           mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &n, &dev) == noErr, dev != 0
        else { return (nil, "No sound output") }
        let name = Mic.shared.deviceName(dev) ?? "Sound output"
        func address(_ s: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
            AudioObjectPropertyAddress(mSelector: s, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        }
        var va = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume), settable: DarwinBoolean = false
        guard AudioObjectHasProperty(dev, &va), AudioObjectIsPropertySettable(dev, &va, &settable) == noErr, settable.boolValue
        else { return (nil, name) }
        func muted() -> Bool {
            var ma = address(kAudioDevicePropertyMute), m = UInt32(0), sz = UInt32(4)
            return AudioObjectHasProperty(dev, &ma) && AudioObjectGetPropertyData(dev, &ma, 0, nil, &sz, &m) == noErr && m != 0
        }
        return (SliderTarget(name: name, read: {
            if muted() { return 0 }
            var va = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume), v = Float32(0), sz = UInt32(4)
            return AudioObjectGetPropertyData(dev, &va, 0, nil, &sz, &v) == noErr ? v : nil
        }, write: { level in
            var va = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume), v = Float32(level)
            let ok = AudioObjectSetPropertyData(dev, &va, 0, nil, 4, &v) == noErr
            // Sliding up from mute unmutes, after the low level is in place so nothing blares.
            if ok, level > 0, muted() {
                var ma = address(kAudioDevicePropertyMute), off = UInt32(0)
                AudioObjectSetPropertyData(dev, &ma, 0, nil, 4, &off)
            }
            return ok
        }), name)
    }

    // Private DisplayServices: the built-in display and external ones macOS can dim. Resolved at
    // runtime, so a macOS release that drops it costs this slider and not the whole app.
    private typealias CanFn = @convention(c) (CGDirectDisplayID) -> Bool
    private typealias GetFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetFn = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private static let lib = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    private static func fn<T>(_ name: String, _: T.Type) -> T? { dlsym(lib, name).map { unsafeBitCast($0, to: T.self) } }
    private static let can = fn("DisplayServicesCanChangeBrightness", CanFn.self)
    private static let get = fn("DisplayServicesGetBrightness", GetFn.self)
    private static let set = fn("DisplayServicesSetBrightness", SetFn.self)

    /// The display the pointer is on.
    static func brightness() -> (SliderTarget?, String) {
        var id = CGMainDisplayID(), count = UInt32(0)
        if let p = CGEvent(source: nil)?.location { CGGetDisplaysWithPoint(p, 1, &id, &count) }
        if count == 0 { id = CGMainDisplayID() }
        let name = DispatchQueue.main.sync {
            NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == id }?.localizedName
        } ?? "Display"
        guard let can, let get, let set, can(id) else { return (nil, name) }
        return (SliderTarget(name: name, read: { var v: Float = 0; return get(id, &v) == 0 ? v : nil },
                             write: { set(id, $0) == 0 }), name)
    }
}

// MARK: - Pointer hold

/// Keeps the pointer still during a slide. Three layers, because none is documented to work alone from
/// a background app: detach the pointer from the device, swallow move events, and put it back if it drifts.
private enum PointerHold {
    private static let lock = NSLock()
    private static var anchor: CGPoint?
    private static var tap: CFMachPort?
    private static var corrections = 0, drift: CGFloat = 0

    static func prepare() {     // main thread
        guard tap == nil, AXIsProcessTrusted() else { return }
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: CGEventMask(1 << CGEventType.mouseMoved.rawValue), callback: { _, type, event, _ in
            type == .mouseMoved && PointerHold.isHeld ? nil : Unmanaged.passUnretained(event)
        }, userInfo: nil) else { return log("sliders: event tap unavailable") }
        CGEvent.tapEnable(tap: t, enable: false)    // costs nothing until a slide starts
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, t, 0), .commonModes)
        tap = t
    }

    static var isHeld: Bool { lock.lock(); defer { lock.unlock() }; return anchor != nil }

    static func begin() {
        lock.lock(); defer { lock.unlock() }
        anchor = CGEvent(source: nil)?.location
        corrections = 0; drift = 0
        CGAssociateMouseAndMouseCursorPosition(0)
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    static func correct() {
        lock.lock(); defer { lock.unlock() }
        guard let a = anchor, let p = CGEvent(source: nil)?.location else { return }
        let d = hypot(p.x - a.x, p.y - a.y)
        guard d > 1 else { return }
        drift = max(drift, d); corrections += 1
        CGWarpMouseCursorPosition(a)
    }

    /// Safe to call at any time, and more than once.
    @discardableResult static func end() -> String {
        lock.lock(); defer { lock.unlock() }
        guard anchor != nil else { return "pointer free" }
        anchor = nil
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        CGAssociateMouseAndMouseCursorPosition(1)
        return corrections == 0 ? "pointer still" : String(format: "pointer put back %d times, up to %.0f pt", corrections, drift)
    }
}

// MARK: - Controller

final class TrackpadSliders {
    static let shared = TrackpadSliders()

    private struct Session {
        let side: SliderSide, action: SliderAction, target: SliderTarget, dry: Bool
        let start: Float
        var level: Float, travel: Float = 0, failed = false
    }
    private let queue = DispatchQueue(label: "superapp.sliders", qos: .userInteractive)   // owns `session`
    private let watch = DispatchQueue(label: "superapp.sliders.watch", qos: .userInteractive)
    private let lock = NSLock()
    private var session: Session?
    private var pending: Float = 0          // mm not applied yet; guarded by `lock`
    private var lastFrame = 0.0             // guarded by `lock`
    private var watchdog: DispatchSourceTimer?   // guarded by `lock`

    static var keyHeld: Bool {
        active(.sliders) && CGEventSource.keyState(.combinedSessionState, key: SliderSettings.key.code)
    }

    static func canStart(_ side: SliderSide) -> Bool {
        guard SliderSettings.action(side) != .off else { return false }
        let mods = CGEventSource.flagsState(.combinedSessionState).intersection([.maskCommand, .maskShift, .maskControl, .maskAlternate])
        guard keyHeld else {
            // Tells a key that macOS does not report as expected apart from simply holding the other ⌥.
            if mods == SliderSettings.key.flag {
                let down = SliderKey.allCases.filter { CGEventSource.keyState(.combinedSessionState, key: $0.code) }.map(\.rawValue)
                log("slider: modifier held, but not \(SliderSettings.key.rawValue) (down: \(down.joined(separator: ", ")))")
            }
            return false
        }
        // ⌥← or ⌥⌫ with a palm on the trackpad is editing, not a slide.
        guard !typing(since: CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)) else { return false }
        // A held button means an ⌥-drag, which is macOS's.
        return mods == SliderSettings.key.flag && !CGEventSource.buttonState(.combinedSessionState, button: .left)
    }

    static func typing(since keyDown: Double) -> Bool { keyDown < 0.7 }

    /// `--test-sliders`: reads each level and writes the same value back, so nothing visibly changes.
    static func selfCheck() -> [String] {
        [("brightness", SliderTargets.brightness()), ("volume", SliderTargets.volume())].map { kind, found in
            guard let t = found.0, let v = t.read() else { return "\(kind): \(found.1), cannot be set" }
            if kind == "volume", v == 0 { return "\(kind): \(t.name) is muted or at 0, left alone" }
            let ok = t.write(v), back = t.read() ?? -1
            return "\(kind): \(t.name) read \(v), wrote it back \(ok ? "ok" : "FAILED"), reads \(back)"
        }
    }

    func prepare() { if active(.sliders) { PointerHold.prepare() } }
    func releasePointer() { PointerHold.end() }

    /// Every touch frame of a slide, from the contact callback's thread.
    func frameArrived() {
        lock.lock(); lastFrame = ProcessInfo.processInfo.systemUptime; lock.unlock()
        PointerHold.correct()
    }

    /// `touch`: contact size and trackpad, for the log.
    func handle(_ e: SliderTracker.Event, touch: String) {
        switch e {
        case .began(let side):
            let dry = isDryRun
            if !dry { PointerHold.begin() }
            lock.lock(); pending = 0; lastFrame = ProcessInfo.processInfo.systemUptime; lock.unlock()
            startWatchdog()
            queue.async { self.start(side, dry: dry) }
        case .moved(let mm):
            // Levels can be slower to set than touches arrive: add up, so nothing queues.
            lock.lock()
            let idle = pending == 0
            pending += mm
            lock.unlock()
            if idle { queue.async { self.apply() } }
        case .ended(let why): finish("\(why), \(touch)")
        case .rejected(let side, let why):
            log("slider \(side.rawValue.lowercased()): ignored, \(why), \(touch)")
        }
    }

    private func start(_ side: SliderSide, dry: Bool) {
        let action = SliderSettings.action(side)
        let (target, name) = action == .volume ? SliderTargets.volume() : SliderTargets.brightness()
        guard let target, let level = target.read() else {
            session = nil
            log("slider \(side.rawValue.lowercased()): \(action.rawValue.lowercased()) cannot be set on this device")
            if !dry { DispatchQueue.main.async { HUD.show("No \(action.rawValue) Control", symbol: action.symbol, tint: .systemRed, detail: name) } }
            return
        }
        session = Session(side: side, action: action, target: target, dry: dry, start: level, level: level)
        if !dry { DispatchQueue.main.async { HUD.level(action.rawValue, symbol: action.symbol, detail: name, level: level) } }
    }

    private func apply() {
        lock.lock(); let mm = pending; pending = 0; lock.unlock()
        guard var s = session, mm != 0 else { return }
        let old = s.level
        s.level = SliderMath.level(old, movedBy: mm)
        s.travel += abs(mm)
        if !s.dry, s.level != old {
            if !s.target.write(s.level) { s.failed = true }
            let level = s.level, action = s.action, name = s.target.name
            let tick = SliderMath.step(old) != SliderMath.step(level)
            DispatchQueue.main.async {
                if tick { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
                HUD.level(action.rawValue, symbol: action.symbol, detail: name, level: level)
            }
        }
        session = s
    }

    private func finish(_ why: String) {
        let pointer = PointerHold.end()
        lock.lock(); watchdog?.cancel(); watchdog = nil; lock.unlock()
        queue.async {
            self.apply()
            guard let s = self.session else { return }
            self.session = nil
            let p = SliderMath.percent
            // The level read back shows a display or device that accepts a change without making it.
            let back = s.dry ? "" : ", reads \(s.target.read().map(p) ?? "nothing")"
            var line = s.dry ? "[dry] " : ""
            line += "slider \(s.side.rawValue.lowercased()): \(s.action.rawValue.lowercased()) "
            line += "\(p(s.start)) to \(p(s.level))\(back)"
            if s.failed { line += ", set failed" }
            line += ", \(Int(s.travel)) mm, \(why), \(pointer)"
            log(line)
            guard !s.dry else { return }
            DispatchQueue.main.async {
                if s.failed { HUD.show("Could Not Set \(s.action.rawValue)", symbol: s.action.symbol, tint: .systemRed, detail: s.target.name) }
                else { HUD.announceLevel(s.action.rawValue, s.level) }
            }
        }
    }

    /// The pointer must never stay stuck: if touches stop arriving (sleep, trackpad gone, feature
    /// switched off) or the key is up, the slide ends without waiting for a lift.
    private func startWatchdog() {
        let t = DispatchSource.makeTimerSource(queue: watch)
        t.schedule(deadline: .now() + 0.1, repeating: 0.1)
        t.setEventHandler { [weak self] in
            guard let self else { return }
            self.lock.lock(); let silent = ProcessInfo.processInfo.systemUptime - self.lastFrame; self.lock.unlock()
            if silent > 0.4 { self.finish("touches stopped") } else if !Self.keyHeld { self.finish("key released") }
        }
        lock.lock(); watchdog?.cancel(); watchdog = t; lock.unlock()
        t.resume()
    }
}

// MARK: - Level HUD

/// The card's content: symbol, name, percentage and a 16-step bar. Drawn in place, so following a finger costs one redraw.
final class LevelView: NSView {
    var title = "", symbol = "", detail = "", level: Float = 0

    override func draw(_ dirtyRect: NSRect) {
        let ink: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15, weight: .bold), .foregroundColor: InkNS.ink]
        let digits: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .bold), .foregroundColor: InkNS.ink]
        let para = NSMutableParagraphStyle(); para.lineBreakMode = .byTruncatingTail
        let soft: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: InkNS.soft, .paragraphStyle: para]
        let x: CGFloat = 56, right = bounds.maxX - 20
        let config = NSImage.SymbolConfiguration(pointSize: 20, weight: .semibold).applying(.init(paletteColors: [InkNS.ink]))
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config) {
            img.draw(at: NSPoint(x: 32 - img.size.width / 2, y: bounds.midY - img.size.height / 2), from: .zero, operation: .sourceOver, fraction: 1)
        }
        let pct = SliderMath.percent(level) as NSString, w = pct.size(withAttributes: digits).width
        (title as NSString).draw(at: NSPoint(x: x, y: bounds.maxY - 34), withAttributes: ink)
        pct.draw(at: NSPoint(x: right - w, y: bounds.maxY - 34), withAttributes: digits)
        (detail as NSString).draw(in: NSRect(x: x, y: bounds.maxY - 52, width: right - x, height: 16), withAttributes: soft)
        // 16 cells, partly filled at the current step, so small moves show.
        let n = Int(SliderMath.steps), gap: CGFloat = 3
        let cell = (right - x - gap * CGFloat(n - 1)) / CGFloat(n)
        for i in 0..<n {
            let r = NSRect(x: x + CGFloat(i) * (cell + gap), y: 18, width: cell, height: 10)
            let part = CGFloat(min(1, max(0, level * SliderMath.steps - Float(i))))
            InkNS.rule.setFill(); r.fill()
            InkNS.ink.setFill(); NSRect(x: r.minX, y: r.minY, width: r.width * part, height: r.height).fill()
        }
    }
}
