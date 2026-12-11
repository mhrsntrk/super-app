// Desk Handoff: moves a Bluetooth Magic Trackpad (or Magic Keyboard/Mouse) to whichever Mac the desk
// monitor is plugged into. Wired devices on the monitor's USB hub follow a USB-C switch by themselves;
// a Bluetooth Magic accessory keeps one pairing at a time, so the Mac that has it must unpair it
// and the other must connect it.
//
// Bluetooth calls run in a short-lived worker process (this binary with `--bt-worker`): `openConnection`
// can block for 20 s or hang, and a killed worker cannot freeze the menu bar. The worker is a child of
// the app, so macOS charges Bluetooth permission to Super App.

import AppKit
import IOBluetooth
import IOKit
import IOKit.pwr_mgt
import IOKit.usb

// MARK: - Worker results

struct BTDevice: Codable, Equatable {
    var name: String
    var address: String
    var paired: Bool
    var connected: Bool
    var major: UInt32       // Bluetooth class of device, major: 5 = peripheral
}

struct BTResult: Codable, Equatable {
    var ok: Bool
    var detail: String
    var devices: [BTDevice]? = nil
    var device: BTDevice? = nil
    var path: String? = nil     // how a connect succeeded: already, open, pair+open
    var hosts: Int? = nil       // Logitech Easy-Switch: channel count and the current one (0-based)
    var current: Int? = nil
    var ms: Int = 0

    static func fail(_ detail: String) -> BTResult { BTResult(ok: false, detail: detail) }
}

// MARK: - Worker (runs in the child process)

enum BTWorker {
    /// `SuperApp --bt-worker <list|status|release|connect> [address]`: one JSON line on stdout, then exit.
    static func main(_ args: [String]) -> Never {
        let op = args.first ?? "", address = args.count > 1 ? args[1] : ""
        let start = Date()
        var r: BTResult
        switch op {
        case "list": r = list()
        case "status": r = status(address)
        case "release": r = release(address)
        case "release-force": r = release(address, force: true)
        case "claim": r = claim(address)
        case "connect": r = connect(address)
        case "disconnect": r = disconnect(address)
        case "mouse-info": r = LogiHost.info(address)
        case "mouse-host": r = LogiHost.set(address, channel: args.count > 2 ? Int(args[2]) ?? -1 : -1)
        default: r = .fail("unknown op \(op)")
        }
        r.ms = Int(Date().timeIntervalSince(start) * 1000)
        let data = (try? JSONEncoder().encode(r)) ?? Data("{\"ok\":false,\"detail\":\"encode\"}".utf8)
        FileHandle.standardOutput.write(data + Data("\n".utf8))
        exit(r.ok ? 0 : 1)
    }

    static func describe(_ d: IOBluetoothDevice) -> BTDevice {
        BTDevice(name: d.name ?? d.addressString ?? "?", address: d.addressString ?? "", paired: d.isPaired(),
                 connected: d.isConnected(), major: UInt32(d.deviceClassMajor))
    }

    static func list() -> BTResult {
        let all = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        return BTResult(ok: true, detail: "\(all.count) paired", devices: all.map(describe))
    }

    static func device(_ address: String) -> IOBluetoothDevice? {
        guard BTAddress.isValid(address) else { return nil }
        return IOBluetoothDevice(addressString: address)
    }

    static func status(_ address: String) -> BTResult {
        guard let d = device(address) else { return .fail("bad address") }
        return BTResult(ok: true, detail: "status", device: describe(d))
    }

    /// Spins the run loop (IOBluetooth delivers state changes on it) until `done` or the deadline.
    static func wait(_ seconds: TimeInterval, until done: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if done() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return done()
    }

    /// Unpairs, so the accessory is free for the other Mac. `remove` is not public API; Magic Dibs,
    /// blueutil and BT-Switch use the same selector. Only while connected: unpairing over a live link
    /// tells the accessory it is free; with no link it would still believe it belongs here.
    /// `force` (manual recovery only) unpairs without a link.
    static func release(_ address: String, force: Bool = false) -> BTResult {
        guard let d = device(address) else { return .fail("bad address") }
        guard d.isPaired() else {
            if d.isConnected() { d.closeConnection() }
            return BTResult(ok: true, detail: "not paired here", device: describe(d))
        }
        guard d.isConnected() || force else { return BTResult(ok: false, detail: "not connected here", device: describe(d)) }
        let sel = NSSelectorFromString("remove")
        guard d.responds(to: sel) else { return .fail("remove unavailable on this macOS") }
        _ = d.perform(sel)
        let gone = wait(6) { !d.isPaired() }
        if d.isConnected() { d.closeConnection() }
        let off = wait(4) { !d.isConnected() }
        return BTResult(ok: gone, detail: gone ? (off ? "unpaired" : "unpaired, link still closing") : "still paired after 6 s", device: describe(d))
    }

    /// Takes an accessory the other Mac has released. A Magic accessory keeps one pairing, so this
    /// Mac's own record is stale (reconnecting with it hangs): delete it and pair fresh. The caller
    /// decides the record is stale; this never runs on a guess. A released accessory accepts the
    /// pairing only once it is touched, so callers retry while asking for a click. Bounded at about
    /// 20 s, under the client's timeout, and cleans up on failure so no half-open pairing blocks the
    /// next try or the other Mac.
    static func claim(_ address: String) -> BTResult {
        guard let d = device(address) else { return .fail("bad address") }
        if d.isConnected() && d.isPaired() { return BTResult(ok: true, detail: "already connected", device: describe(d), path: "already") }
        let sel = NSSelectorFromString("remove")
        if d.isPaired(), d.responds(to: sel) { _ = d.perform(sel); _ = wait(4) { !d.isPaired() } }
        let pairer = Pairer()
        guard let p = IOBluetoothDevicePair(device: d) else { return .fail("no pairing object") }
        p.delegate = pairer
        let started = p.start()
        guard started == kIOReturnSuccess else { return BTResult(ok: false, detail: "pairing did not start \(String(format: "0x%x", started))", device: describe(d)) }
        _ = wait(12) { pairer.finished }
        if d.isPaired() && !d.isConnected() { _ = d.openConnection() }
        let ok = wait(5) { d.isConnected() && d.isPaired() }
        if !ok {
            p.stop()
            if d.isConnected() { d.closeConnection() }
        }
        return BTResult(ok: ok, detail: ok ? "claimed" : "claim failed (pair \(pairer.finished ? (pairer.error.map { String(format: "0x%x", $0) } ?? "ok") : "timeout"))",
                        device: describe(d), path: ok ? "pair" : nil)
    }

    /// Connects an accessory that keeps several pairings (headphones such as Sony's WH-1000XM5 keep
    /// up to eight and stay connected to two hosts), so this Mac's pairing is still valid: no release,
    /// no click. `openConnection` can block for about 20 s when the device is off or out of range.
    static func connect(_ address: String) -> BTResult {
        guard let d = device(address) else { return .fail("bad address") }
        guard d.isPaired() else { return BTResult(ok: false, detail: "not paired with this Mac", device: describe(d)) }
        if d.isConnected() { return BTResult(ok: true, detail: "already connected", device: describe(d), path: "already") }
        let rc = d.openConnection()
        let ok = wait(6) { d.isConnected() }
        return BTResult(ok: ok, detail: ok ? "connected" : "connect failed (\(String(format: "0x%x", rc)))", device: describe(d), path: ok ? "open" : nil)
    }

    /// Closes the link but keeps the pairing: hands a multi-host device (headphones) to another Mac.
    static func disconnect(_ address: String) -> BTResult {
        guard let d = device(address) else { return .fail("bad address") }
        if d.isConnected() { d.closeConnection() }
        let off = wait(6) { !d.isConnected() }
        return BTResult(ok: off, detail: off ? "disconnected" : "still connected after 6 s", device: describe(d))
    }

    final class Pairer: NSObject, IOBluetoothDevicePairDelegate {
        var finished = false
        var error: IOReturn?
        func devicePairingFinished(_ sender: Any!, error: IOReturn) { finished = true; if error != kIOReturnSuccess { self.error = error } }
        // Magic accessories use Just Works; confirm numeric comparison if asked.
        func devicePairingUserConfirmationRequest(_ sender: Any!, numericValue: BluetoothNumericValue) {
            (sender as? IOBluetoothDevicePair)?.replyUserConfirmation(true)
        }
    }
}

enum BTAddress {
    /// "aa-bb-cc-dd-ee-ff" or with colons, as IOBluetooth prints and accepts.
    static func isValid(_ s: String) -> Bool {
        let parts = s.split(whereSeparator: { $0 == "-" || $0 == ":" })
        return parts.count == 6 && parts.allSatisfy { $0.count == 2 && $0.allSatisfy(\.isHexDigit) }
    }
    static func normalized(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: ":", with: "-")
    }
}

// MARK: - Worker client (runs in the app)

enum BTWorkerClient {
    /// Runs one worker op off the main thread, killing it after `timeout`. Completion on main.
    static func run(_ op: String, _ address: String = "", timeout: TimeInterval = 30, completion: @escaping (BTResult) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let r = runSync(op, address, timeout: timeout)
            DispatchQueue.main.async { completion(r) }
        }
    }

    static func runSync(_ op: String, _ address: String, _ extra: String? = nil, timeout: TimeInterval) -> BTResult {
        guard let exe = Bundle.main.executableURL else { return .fail("no executable") }
        let p = Process()
        p.executableURL = exe
        p.arguments = ["--bt-worker", op] + (address.isEmpty ? [] : [address]) + (extra.map { [$0] } ?? [])
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return .fail("worker did not start") }
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            p.terminate()
            _ = done.wait(timeout: .now() + 2)
            if p.isRunning { kill(p.processIdentifier, SIGKILL) }
            return .fail("worker timed out after \(Int(timeout)) s during \(op)")
        }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        guard let line = data.split(separator: UInt8(ascii: "\n")).last,
              let r = try? JSONDecoder().decode(BTResult.self, from: Data(line)) else { return .fail("worker gave no result") }
        return r
    }
}

// MARK: - Logitech Easy-Switch (HID++ 2.0, feature 0x1814 Change Host)

/// Moves a Logitech mouse or keyboard to another of its Easy-Switch channels, as its own button does.
/// Only the Mac it is connected to can send this, so the Mac leaving the desk hands it on.
/// Runs in the worker. `id` is "vvvv:pppp" (hex vendor:product).
enum LogiHost {
    static let changeHost: (UInt8, UInt8) = (0x18, 0x14)

    static func parse(_ id: String) -> (Int, Int)? {
        let p = id.split(separator: ":")
        guard p.count == 2, let v = Int(p[0], radix: 16), let pr = Int(p[1], radix: 16) else { return nil }
        return (v, pr)
    }

    final class Link {
        let dev: IOHIDDevice
        var manager: IOHIDManager?   // keeps the device open for the life of the link
        var reply: [UInt8] = []
        let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
        init(_ dev: IOHIDDevice) {
            self.dev = dev
            IOHIDDeviceScheduleWithRunLoop(dev, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
            IOHIDDeviceRegisterInputReportCallback(dev, buf, 64, { ctx, _, _, _, id, report, len in
                guard id == 0x11, let ctx else { return }
                Unmanaged<Link>.fromOpaque(ctx).takeUnretainedValue().reply = Array(UnsafeBufferPointer(start: report, count: len))
            }, Unmanaged.passUnretained(self).toOpaque())
        }
        /// Long HID++ report 0x11 to the device itself (index 0xff over Bluetooth). Waits for the
        /// answer to the same feature and function when `wait` is set.
        func call(_ feature: UInt8, _ fn: UInt8, _ params: [UInt8] = [], wait: Bool = true) -> [UInt8]? {
            var r = [UInt8](repeating: 0, count: 20)
            r[0] = 0x11; r[1] = 0xff; r[2] = feature; r[3] = (fn << 4) | 0x0a
            for (i, x) in params.prefix(16).enumerated() { r[4 + i] = x }
            reply = []
            guard IOHIDDeviceSetReport(dev, kIOHIDReportTypeOutput, 0x11, r, r.count) == kIOReturnSuccess else { return nil }
            guard wait else { return [] }
            _ = BTWorker.wait(2) { self.reply.count > 4 && self.reply[2] == feature && self.reply[3] == r[3] }
            return reply.count > 4 && reply[2] == feature ? reply : nil
        }
    }

    /// The device and the index of its Change Host feature.
    static func open(_ id: String) -> (Link, UInt8)? {
        guard let (v, p) = parse(id) else { return nil }
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(mgr, [kIOHIDVendorIDKey: v, kIOHIDProductIDKey: p] as CFDictionary)
        guard IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess,
              let dev = (IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice>)?.first else { return nil }
        let link = Link(dev)
        link.manager = mgr
        guard let f = link.call(0x00, 0, [changeHost.0, changeHost.1]), f[4] != 0 else { return nil }
        return (link, f[4])
    }

    static func info(_ id: String) -> BTResult {
        guard let (link, idx) = open(id) else { return .fail("not connected here") }
        guard let r = link.call(idx, 0) else { return .fail("no answer") }
        var out = BTResult(ok: true, detail: "channel \(Int(r[5]) + 1) of \(r[4])")
        out.hosts = Int(r[4]); out.current = Int(r[5])
        return out
    }

    /// `channel` is 0-based. The device drops this Mac at once, so there is no answer to wait for.
    static func set(_ id: String, channel: Int) -> BTResult {
        guard let (link, idx) = open(id) else { return .fail("not connected here") }
        guard let r = link.call(idx, 0) else { return .fail("no answer") }
        let hosts = Int(r[4]), current = Int(r[5])
        guard (0..<hosts).contains(channel) else { return .fail("channel \(channel + 1) out of 1...\(hosts)") }
        if channel == current { return BTResult(ok: true, detail: "already on channel \(channel + 1)") }
        _ = link.call(idx, 1, [UInt8(channel)], wait: false)
        return BTResult(ok: true, detail: "switched from channel \(current + 1) to \(channel + 1)")
    }
}

// MARK: - Watcher: the monitor's USB device, sleep and wake

/// Observes the events the handoff reacts to. In this first version it only logs them (with the lid
/// state), to measure their order and timing on real hardware before anything acts on them.
final class DeskWatcher {
    static let shared = DeskWatcher()

    /// The desk monitor's own USB device. LG UltraFine/4K "LG Monitor Controls" by default.
    var vendorID: Int { defaults.object(forKey: "Desk.usbVendor") as? Int ?? 0x043e }
    var productID: Int { defaults.object(forKey: "Desk.usbProduct") as? Int ?? 0x9a39 }

    private(set) var monitorPresent = false
    var onEvent: ((DeskEvent) -> Void)?
    /// Runs before system sleep is acknowledged; call the completion to let sleep continue.
    var onWillSleep: ((@escaping () -> Void) -> Void)?

    private var port: IONotificationPortRef?
    private var addedIter: io_iterator_t = 0
    private var removedIter: io_iterator_t = 0
    private var rootPort: io_connect_t = 0
    private var powerPort: IONotificationPortRef?
    private var powerNotifier: io_object_t = 0
    private var observers: [Any] = []
    private var running = false

    func start() {
        guard !running else { return }
        running = true
        startUSB()
        startPower()
        let ws = NSWorkspace.shared.notificationCenter
        for (name, ev) in [(NSWorkspace.screensDidSleepNotification, DeskEvent.displaySlept),
                           (NSWorkspace.screensDidWakeNotification, .displayWoke),
                           (NSWorkspace.sessionDidResignActiveNotification, .sessionInactive),
                           (NSWorkspace.sessionDidBecomeActiveNotification, .sessionActive)] {
            observers.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.emit(ev) })
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                object: nil, queue: .main) { [weak self] _ in self?.emit(.screensChanged) })
        log("desk: watching USB \(String(format: "%04x:%04x", vendorID, productID)), monitor \(monitorPresent ? "present" : "absent"), lid \(Self.lidClosed.map { $0 ? "closed" : "open" } ?? "?")")
    }

    func stop() {
        guard running else { return }
        running = false
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0); NotificationCenter.default.removeObserver($0) }
        observers = []
        if addedIter != 0 { IOObjectRelease(addedIter); addedIter = 0 }
        if removedIter != 0 { IOObjectRelease(removedIter); removedIter = 0 }
        if let p = port { IONotificationPortDestroy(p); port = nil }
        if powerNotifier != 0 { IODeregisterForSystemPower(&powerNotifier); powerNotifier = 0 }
        if let p = powerPort { IONotificationPortDestroy(p); powerPort = nil }
        if rootPort != 0 { IOServiceClose(rootPort); rootPort = 0 }
        log("desk: watcher stopped")
    }

    private func emit(_ e: DeskEvent) {
        log("desk: \(e.rawValue) monitor=\(monitorPresent ? "present" : "absent") lid=\(Self.lidClosed.map { $0 ? "closed" : "open" } ?? "?") screens=\(NSScreen.screens.count)")
        if e == .displayWoke { checkUSBSoon() }
        if e == .didWake, !monitorPresent { holdAwakeForMonitor() }
        if e == .monitorArrived { endHold("monitor USB arrived") }
        onEvent?(e)
    }

    /// Measured on the MBP: after the switch wakes it, it can fall back asleep about 10 s later,
    /// before the monitor's USB hub has enumerated, and the keyboard and webcam are left behind
    /// until the cable is replugged. So after a wake without the monitor's USB, keep the Mac awake
    /// for a short while, and when an external display is already online count it as user
    /// activity (a full wake, like a key press).
    static let usbWaitAfterWake: TimeInterval = 20
    private var holdID: IOPMAssertionID = 0
    private var holdTimer: DispatchWorkItem?

    private func holdAwakeForMonitor() {
        guard holdID == 0 else { return }
        let r = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                                            IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                            "Desk Handoff: waiting for the desk monitor's USB" as CFString, &holdID)
        guard r == kIOReturnSuccess else { holdID = 0; return }
        let external = Self.externalDisplayOnline()
        if external {
            var activity: IOPMAssertionID = 0
            IOPMAssertionDeclareUserActivity("Desk Handoff: desk monitor connected" as CFString, kIOPMUserActiveLocal, &activity)
        }
        log("desk: holding awake up to \(Int(Self.usbWaitAfterWake)) s for monitor USB (external display \(external ? "online" : "none"))")
        let t = DispatchWorkItem { [weak self] in self?.endHold("no monitor USB after \(Int(Self.usbWaitAfterWake)) s") }
        holdTimer = t
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.usbWaitAfterWake, execute: t)
    }

    private func endHold(_ why: String) {
        holdTimer?.cancel(); holdTimer = nil
        guard holdID != 0 else { return }
        IOPMAssertionRelease(holdID); holdID = 0
        log("desk: awake hold ended: \(why)")
    }

    static func externalDisplayOnline() -> Bool {
        var ids = [CGDirectDisplayID](repeating: 0, count: 8)
        var n: UInt32 = 0
        guard CGGetOnlineDisplayList(8, &ids, &n) == .success else { return false }
        return ids.prefix(Int(n)).contains { CGDisplayIsBuiltin($0) == 0 }
    }

    /// Diagnostic: the monitor's picture is here but its USB is not. macOS blocks the data of an
    /// accessory it has not approved ("Allow accessories to connect") while video still works, so
    /// log each USB port's authorization to tell that apart from the switch itself.
    private var usbCheckPending = false
    private func checkUSBSoon() {
        guard !usbCheckPending else { return }
        usbCheckPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self else { return }
            self.usbCheckPending = false
            let external = NSScreen.screens.contains { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID).map { CGDisplayIsBuiltin($0) == 0 } ?? false }
            guard external, !self.monitorPresent else { return }
            log("desk: external display but no monitor USB; ports: \(Self.usbPortStates().joined(separator: ", "))")
        }
    }

    static func usbPortStates() -> [String] {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOPortTransportStateUSB2"), &iter) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iter) }
        var out: [String] = []
        var s = IOIteratorNext(iter)
        while s != 0 {
            func prop(_ k: String) -> Any? { IORegistryEntryCreateCFProperty(s, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
            let active = (prop("Active") as? Bool) ?? false
            out.append("\(active ? "active" : "idle") \(prop("AuthorizationStatusDescription") as? String ?? "?")")
            IOObjectRelease(s); s = IOIteratorNext(iter)
        }
        return out
    }

    // USB: first-match and terminated notifications for the monitor's device.
    private func startUSB() {
        guard let p = IONotificationPortCreate(kIOMainPortDefault) else { return }
        port = p
        IONotificationPortSetDispatchQueue(p, .main)
        func matching() -> CFMutableDictionary {
            let m = IOServiceMatching("IOUSBHostDevice") as NSMutableDictionary
            m["idVendor"] = vendorID
            m["idProduct"] = productID
            return m as CFMutableDictionary
        }
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOServiceAddMatchingNotification(p, kIOFirstMatchNotification, matching(), { ctx, iter in
            let me = Unmanaged<DeskWatcher>.fromOpaque(ctx!).takeUnretainedValue()
            if DeskWatcher.drain(iter) > 0 { me.monitorPresent = true; me.emit(.monitorArrived) }
        }, ctx, &addedIter)
        IOServiceAddMatchingNotification(p, kIOTerminatedNotification, matching(), { ctx, iter in
            let me = Unmanaged<DeskWatcher>.fromOpaque(ctx!).takeUnretainedValue()
            if DeskWatcher.drain(iter) > 0 { me.monitorPresent = false; me.emit(.monitorLeft) }
        }, ctx, &removedIter)
        // Arm both iterators; devices already present count as present without an event.
        monitorPresent = Self.drain(addedIter) > 0
        _ = Self.drain(removedIter)
    }

    @discardableResult static func drain(_ iter: io_iterator_t) -> Int {
        var n = 0
        var s = IOIteratorNext(iter)
        while s != 0 { n += 1; IOObjectRelease(s); s = IOIteratorNext(iter) }
        return n
    }

    // System power: will sleep / did wake. Sleep is acknowledged at once in this version.
    private func startPower() {
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        rootPort = IORegisterForSystemPower(ctx, &powerPort, { ctx, _, type, arg in
            let me = Unmanaged<DeskWatcher>.fromOpaque(ctx!).takeUnretainedValue()
            switch type {
            case PowerMessage.willSleep:
                me.emit(.willSleep)
                let token = Int(bitPattern: arg)
                guard let hook = me.onWillSleep else { IOAllowPowerChange(me.rootPort, token); break }
                // Sleep waits for the hook (macOS allows about 30 s; the release takes milliseconds).
                hook { IOAllowPowerChange(me.rootPort, token) }
            case PowerMessage.canSleep:
                IOAllowPowerChange(me.rootPort, Int(bitPattern: arg))
            case PowerMessage.hasPoweredOn:
                me.emit(.didWake)
            default: break
            }
        }, &powerNotifier)
        if let p = powerPort { IONotificationPortSetDispatchQueue(p, .main) }
    }

    /// The lid, from the power root domain; nil on a Mac without one.
    static var lidClosed: Bool? {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return nil }
        defer { IOObjectRelease(root) }
        return IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Bool
    }
}

/// IOKit's `iokit_common_msg` power messages: C macros Swift does not import.
enum PowerMessage {
    static let canSleep: UInt32 = 0xE000_0270
    static let willSleep: UInt32 = 0xE000_0280
    static let hasPoweredOn: UInt32 = 0xE000_0300
}

enum DeskEvent: String {
    case monitorArrived = "monitor arrived", monitorLeft = "monitor left"
    case willSleep = "will sleep", didWake = "did wake"
    case displaySlept = "display slept", displayWoke = "display woke"
    case sessionInactive = "session inactive", sessionActive = "session active"
    case screensChanged = "screens changed"
}

// MARK: - Probe (manual checks from the command line)

/// `open -n -a "Super App" --args --desk-probe <op> [address]`: runs one worker op through the app (so
/// the Bluetooth grant is Super App's, not the terminal's), logs the result and quits.
func runDeskProbe(_ args: [String]) {
    let op = args.first ?? "list", address = args.count > 1 ? args[1] : ""
    log("desk probe: \(op) \(address)")
    BTWorkerClient.run(op, address, timeout: 30) { r in
        let json = (try? JSONEncoder().encode(r)).flatMap { String(data: $0, encoding: .utf8) } ?? "?"
        log("desk probe result: \(json)")
        print(json)
        flushLog()
        exit(r.ok ? 0 : 1)
    }
}

// MARK: - Handoff

/// What a Mac does with the trackpad. Pure, so the rules are tested without Bluetooth.
enum DeskPolicy {
    enum SleepAction: Equatable { case nothing, release, logOnly }

    /// Before system sleep: a Mac that has lost the desk monitor gives the trackpad up, because once
    /// asleep it cannot answer, and the trackpad would stay tied to it. With the monitor still here
    /// (night-time sleep at the desk) it keeps it. Dry run only logs.
    static func beforeSleep(monitorPresent: Bool, hasDevice: Bool, dryRun: Bool) -> SleepAction {
        guard hasDevice, !monitorPresent else { return .nothing }
        return dryRun ? .logOnly : .release
    }

    /// Bring Trackpad Here keeps trying until the trackpad is clicked or the window closes.
    static let claimWindow: TimeInterval = 45
    static func shouldRetry(now: Date, deadline: Date) -> Bool { now < deadline }

    /// Two Macs on Easy-Switch: this one on `here`, so leave to the other (channel 2 unless here is 2).
    static func otherChannel(here: Int?) -> Int { here == 2 ? 1 : 2 }

    /// How long the monitor's USB must stay gone before the devices are handed on.
    static let leaveDebounce: TimeInterval = 1.5
}

final class DeskHandoff {
    static let shared = DeskHandoff()

    /// The accessory to move, by Bluetooth address.
    var device: String? {
        get { defaults.string(forKey: "Desk.device").flatMap { BTAddress.isValid($0) ? BTAddress.normalized($0) : nil } }
        set { defaults.set(newValue, forKey: "Desk.device") }
    }
    private(set) var claiming = false

    /// Headphones that follow the desk (multipoint, so a plain connect works; no click needed).
    var audio: String? {
        get { defaults.string(forKey: "Desk.audio").flatMap { BTAddress.isValid($0) ? BTAddress.normalized($0) : nil } }
        set { defaults.set(newValue, forKey: "Desk.audio") }
    }

    /// A Logitech mouse on Easy-Switch, "vvvv:pppp", and the channel (1-based) to hand it to when
    /// leaving: the other Mac's. Learned: this Mac's own channel is recorded whenever it holds the mouse.
    var mouse: String? {
        get { defaults.string(forKey: "Desk.mouse").flatMap { LogiHost.parse($0) != nil ? $0 : nil } }
        set { defaults.set(newValue, forKey: "Desk.mouse") }
    }
    /// Channel to hand the mouse to when leaving. Unless chosen, the one that is not this Mac's.
    var mouseLeaveTo: Int {
        get { defaults.object(forKey: "Desk.mouseLeaveTo") as? Int ?? DeskPolicy.otherChannel(here: mouseHere) }
        set { defaults.set(newValue, forKey: "Desk.mouseLeaveTo") }
    }
    /// This Mac's own channel (1-based), learned while it holds the mouse.
    var mouseHere: Int? { defaults.object(forKey: "Desk.mouseHere") as? Int }

    func learnMouseChannel() {
        guard let m = mouse else { return }
        BTWorkerClient.run("mouse-info", m, timeout: 6) { r in
            guard r.ok, let c = r.current else { return }
            if defaults.object(forKey: "Desk.mouseHere") as? Int != c + 1 { log("desk: mouse is on channel \(c + 1) here") }
            defaults.set(c + 1, forKey: "Desk.mouseHere")
        }
    }

    /// Bumped whenever the monitor arrives or leaves. A connect loop started under an older value
    /// stops: measured, an Air that kept trying after a quick switch back took the trackpad from the MBP.
    private(set) var generation = 0
    private func current(_ g: Int) -> Bool { g == generation }

    /// Monitor left: hand everything on now, not at sleep (a quick switch back may never sleep).
    func monitorLeft() {
        generation += 1
        claiming = false
        let gen = generation
        // A USB blip while you work must not throw the mouse to the other Mac: act only if the
        // monitor is still gone a moment later.
        DispatchQueue.main.asyncAfter(deadline: .now() + DeskPolicy.leaveDebounce) { [weak self] in
            guard let self, self.current(gen), !DeskWatcher.shared.monitorPresent else { return }
            guard !isDryRun else { log("desk: [dry] monitor left, would hand the devices on"); return }
            self.leave("monitor left", done: nil)
        }
    }

    /// Monitor arrived: bring the trackpad (needs a touch) and connect the headphones (in parallel).
    func monitorArrived() {
        generation += 1
        bringHere(automatic: true)
        // The other Mac hands the mouse over as it leaves; once it is here, note this Mac's channel.
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in self?.learnMouseChannel() }
        guard let a = audio else { return }
        if isDryRun { log("desk: [dry] would connect the headphones"); return }
        connectAudio(a, deadline: Date().addingTimeInterval(DeskPolicy.claimWindow), started: Date(), gen: generation)
    }

    /// The other Mac frees its multipoint slot only as it goes to sleep, a second or more after the
    /// monitor arrives here; until then the headphones refuse a third host. So keep trying.
    private func connectAudio(_ a: String, deadline: Date, started: Date, gen: Int, tries: Int = 1) {
        BTWorkerClient.run("connect", a, timeout: 20) { [weak self] r in
            guard let self else { return }
            let secs = Int(Date().timeIntervalSince(started))
            if !self.current(gen) {
                // The monitor moved on while this ran: do not keep headphones the desk has left.
                log("desk: headphones connect outdated (\(r.detail)), stopping")
                if r.ok, r.detail != "already connected", !DeskWatcher.shared.monitorPresent {
                    BTWorkerClient.run("disconnect", a, timeout: 8) { _ in }
                }
            } else if r.ok {
                log("desk: headphones: \(r.detail) after \(tries) tries in \(secs) s")
                if r.detail != "already connected" { HUD.show("Headphones Connected", symbol: "headphones") }
            } else if DeskPolicy.shouldRetry(now: Date(), deadline: deadline), DeskWatcher.shared.monitorPresent {
                log("desk: headphones try \(tries) failed: \(r.detail)")
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.connectAudio(a, deadline: deadline, started: started, gen: gen, tries: tries + 1) }
            } else {
                log("desk: headphones gave up after \(tries) tries in \(secs) s: \(r.detail)")
            }
        }
    }

    /// Explicit action (shortcut or menu), so it runs in dry run too. The trackpad accepts a new Mac
    /// only once it is touched, so this asks for a click and retries until it connects.
    /// `automatic`: started by the monitor arriving rather than by the user, so it stays quiet when
    /// the trackpad is already here and only logs in dry run.
    func bringHere(automatic: Bool = false) {
        guard let addr = device else {
            if !automatic { HUD.show("Choose the Trackpad First", symbol: "exclamationmark.triangle", detail: "Settings, Desk Handoff", duration: 3) }
            return
        }
        guard !claiming else { return }
        if automatic, isDryRun { log("desk: [dry] monitor arrived, would bring the trackpad here"); return }
        claiming = true
        let gen = generation
        BTWorkerClient.run("status", addr, timeout: 5) { [weak self] s in
            guard let self else { return }
            guard self.current(gen) else { return }
            if let d = s.device, d.connected, d.paired {
                self.claiming = false
                if !automatic { HUD.show("Trackpad Is Already Here", symbol: "checkmark.circle") }
                return
            }
            log("desk: bring here started\(automatic ? " (monitor arrived)" : "")")
            HUD.show("Click the Trackpad", symbol: "hand.tap", detail: "It connects to this Mac when you click it", duration: DeskPolicy.claimWindow)
            self.attempt(addr, deadline: Date().addingTimeInterval(DeskPolicy.claimWindow), started: Date(), gen: gen)
        }
    }

    private func attempt(_ addr: String, deadline: Date, started: Date, gen: Int, tries: Int = 1) {
        BTWorkerClient.run("claim", addr, timeout: 25) { [weak self] r in
            guard let self else { return }
            if !self.current(gen) {
                log("desk: claim outdated (\(r.detail)), stopping")
                // Claimed after the monitor left: give it straight back.
                if r.ok, !DeskWatcher.shared.monitorPresent { self.leave("late claim", done: nil) }
            } else if r.ok {
                self.claiming = false
                log("desk: trackpad claimed after \(tries) tries in \(Int(Date().timeIntervalSince(started))) s")
                HUD.show("Trackpad Connected", symbol: "checkmark.circle")
            } else if DeskPolicy.shouldRetry(now: Date(), deadline: deadline) {
                log("desk: claim try \(tries) failed: \(r.detail)")
                self.attempt(addr, deadline: deadline, started: started, gen: gen, tries: tries + 1)
            } else {
                self.claiming = false
                log("desk: bring here gave up after \(tries) tries: \(r.detail)")
                HUD.show("Trackpad Did Not Connect", symbol: "exclamationmark.triangle", tint: .systemRed,
                         detail: "Switch it off and on, then try again", duration: 5)
            }
        }
    }

    /// System sleep waits for this (the release takes well under a second). Usually the monitor
    /// leaving has already handed everything on, and this finds nothing left to do.
    func releaseBeforeSleep(_ done: @escaping () -> Void) {
        let action = DeskPolicy.beforeSleep(monitorPresent: DeskWatcher.shared.monitorPresent, hasDevice: device != nil, dryRun: isDryRun)
        guard action != .nothing else { done(); return }
        if action == .logOnly { log("desk: [dry] would release the trackpad before sleep"); flushLog(); done(); return }
        leave("before sleep", done: done)
    }

    /// One at a time: the monitor leaving and the sleep that follows both call this.
    private let leaveQueue = DispatchQueue(label: "desk.leave", qos: .userInteractive)

    /// Mouse to the other Mac's channel, headphones off, trackpad released. Each step is a no-op
    /// when that device is not here.
    private func leave(_ why: String, done: (() -> Void)?) {
        let mouse = self.mouse, leaveTo = mouseLeaveTo, audio = self.audio, trackpad = device
        leaveQueue.async {
            let t0 = Date()
            func ms() -> Int { Int(Date().timeIntervalSince(t0) * 1000) }
            if let m = mouse {
                var r = BTWorkerClient.runSync("mouse-host", m, String(leaveTo - 1), timeout: 6)
                // "no answer": it was mid-reconnect; one more go.
                if !r.ok, r.detail == "no answer" { r = BTWorkerClient.runSync("mouse-host", m, String(leaveTo - 1), timeout: 6) }
                log("desk: \(why): mouse \(r.detail) in \(ms()) ms")
            }
            if let a = audio {
                let h = BTWorkerClient.runSync("disconnect", a, timeout: 8)
                log("desk: \(why): headphones \(h.detail) in \(ms()) ms")
            }
            if let t = trackpad {
                let r = BTWorkerClient.runSync("release", t, timeout: 8)
                log("desk: \(why): trackpad \(r.detail) in \(ms()) ms")
            }
            flushLog()
            if let done { DispatchQueue.main.async { done() } }
        }
    }
}
