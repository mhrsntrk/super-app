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

    static func runSync(_ op: String, _ address: String, timeout: TimeInterval) -> BTResult {
        guard let exe = Bundle.main.executableURL else { return .fail("no executable") }
        let p = Process()
        p.executableURL = exe
        p.arguments = ["--bt-worker", op] + (address.isEmpty ? [] : [address])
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
        onEvent?(e)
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
}

final class DeskHandoff {
    static let shared = DeskHandoff()

    /// The accessory to move, by Bluetooth address.
    var device: String? {
        get { defaults.string(forKey: "Desk.device").flatMap { BTAddress.isValid($0) ? BTAddress.normalized($0) : nil } }
        set { defaults.set(newValue, forKey: "Desk.device") }
    }
    private(set) var claiming = false

    /// Explicit action (shortcut or menu), so it runs in dry run too. The trackpad accepts a new Mac
    /// only once it is touched, so this asks for a click and retries until it connects.
    func bringHere() {
        guard let addr = device else {
            HUD.show("Choose the Trackpad First", symbol: "exclamationmark.triangle", detail: "Settings, Desk Handoff", duration: 3)
            return
        }
        guard !claiming else { return }
        claiming = true
        BTWorkerClient.run("status", addr, timeout: 5) { [weak self] s in
            guard let self else { return }
            if let d = s.device, d.connected, d.paired {
                self.claiming = false
                HUD.show("Trackpad Is Already Here", symbol: "checkmark.circle")
                return
            }
            log("desk: bring here started")
            HUD.show("Click the Trackpad", symbol: "hand.tap", detail: "It connects to this Mac when you click it", duration: DeskPolicy.claimWindow)
            self.attempt(addr, deadline: Date().addingTimeInterval(DeskPolicy.claimWindow), started: Date())
        }
    }

    private func attempt(_ addr: String, deadline: Date, started: Date, tries: Int = 1) {
        BTWorkerClient.run("claim", addr, timeout: 25) { [weak self] r in
            guard let self else { return }
            if r.ok {
                self.claiming = false
                log("desk: trackpad claimed after \(tries) tries in \(Int(Date().timeIntervalSince(started))) s")
                HUD.show("Trackpad Connected", symbol: "checkmark.circle")
            } else if DeskPolicy.shouldRetry(now: Date(), deadline: deadline) {
                log("desk: claim try \(tries) failed: \(r.detail)")
                self.attempt(addr, deadline: deadline, started: started, tries: tries + 1)
            } else {
                self.claiming = false
                log("desk: bring here gave up after \(tries) tries: \(r.detail)")
                HUD.show("Trackpad Did Not Connect", symbol: "exclamationmark.triangle", tint: .systemRed,
                         detail: "Switch it off and on, then try again", duration: 5)
            }
        }
    }

    /// System sleep waits for this (the release takes well under a second).
    func releaseBeforeSleep(_ done: @escaping () -> Void) {
        let action = DeskPolicy.beforeSleep(monitorPresent: DeskWatcher.shared.monitorPresent, hasDevice: device != nil, dryRun: isDryRun)
        guard action != .nothing, let addr = device else { done(); return }
        if action == .logOnly { log("desk: [dry] would release the trackpad before sleep"); flushLog(); done(); return }
        let t0 = Date()
        DispatchQueue.global(qos: .userInteractive).async {
            // The worker releases only over a live link, so a trackpad that is not here is left alone.
            let r = BTWorkerClient.runSync("release", addr, timeout: 8)
            log("desk: release before sleep: \(r.detail) in \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
            flushLog()
            DispatchQueue.main.async { done() }
        }
    }
}
