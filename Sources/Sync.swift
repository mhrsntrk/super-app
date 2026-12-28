// Settings sync between Macs through a JSON file in iCloud Drive.
// Synced: feature toggles, rebound shortcuts and gestures, small preferences.
// Never synced: clipboard contents, layouts, dry run, pause, logs.
//
// Format v2: every key carries its own timestamp and device, so two Macs changing different
// settings both keep their change. Deleting a key (back to default) writes a tombstone. A key
// missing from the file is never treated as deleted, and a Mac with no local changes never
// seeds the file, so a fresh or stale Mac cannot wipe the other one.

import AppKit

final class SettingsSync {
    static let shared = SettingsSync()

    /// The settings this instance reads and stamps; tests pass a private suite.
    let store: UserDefaults
    init(store: UserDefaults = defaults) { self.store = store }

    struct Entry: Equatable {
        var v: String?          // nil = tombstone (reset to default)
        var t: Double           // when this value was set; 0 = never changed on that Mac
        var d: String           // device that set it
    }

    let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Super App", isDirectory: true)
    var fileURL: URL { folder.appendingPathComponent("settings.json") }

    var isEnabled: Bool {
        get { store.object(forKey: "Sync.enabled") as? Bool ?? true }
        set { store.set(newValue, forKey: "Sync.enabled"); start() }
    }
    /// Checked in the background (touching iCloud Drive can block); assumed available until known.
    private(set) var iCloudDriveAvailable = true

    private func refreshAvailability(then: @escaping () -> Void) {
        let root = folder.deletingLastPathComponent(), f = folder
        io.async { [weak self] in
            let ok = FileManager.default.fileExists(atPath: root.path)
            if ok { try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true) }
            DispatchQueue.main.async { self?.iCloudDriveAvailable = ok; then() }
        }
    }

    private(set) var lastSynced: Date? { get { store.object(forKey: "Sync.last") as? Date } set { store.set(newValue, forKey: "Sync.last") } }
    private(set) var lastSource: String? { get { store.string(forKey: "Sync.source") } set { store.set(newValue, forKey: "Sync.source") } }
    private(set) var lastError: String?
    var onApply: (() -> Void)?

    /// When each synced key last changed on this Mac (tombstones included).
    private var meta: [String: Double] {
        get { store.dictionary(forKey: "Sync.meta") as? [String: Double] ?? [:] }
        set { store.set(newValue, forKey: "Sync.meta") }
    }

    private var timer: Timer?
    private var pushWork: DispatchWorkItem?
    private var applying = false
    private var lastSnapshot: [String: String] = [:]
    private let io = DispatchQueue(label: "superapp.sync", qos: .utility)
    let device = Host.current().localizedName ?? "This Mac"

    /// Never shared: hiding macOS's Protection Override pill hides a security signal, so it is chosen on each Mac.
    static let perMac: Set<String> = ["Module.\(Module.pill.rawValue)"]

    /// What the iCloud file may change here: only settings this app shares, whatever else the file holds.
    func accepted(_ changes: [String: String?]) -> [String: String?] { changes.filter { isSynced($0.key) } }

    func isSynced(_ key: String) -> Bool {
        if Self.perMac.contains(key) { return false }
        return key.hasPrefix("Module.") || key.hasPrefix("Hotkey.") || key.hasPrefix("Gesture.") || key.hasPrefix("CheatSheet.") || key.hasPrefix("Sliders.") ||
            ["Color.format", "KeepAwake.display", "Layouts.autoRemember", "Selection.trigger", "Shelf.iCloud", "Updates.check", "Updates.installOnQuit"].contains(key)
    }

    func snapshot() -> [String: String] {
        var out: [String: String] = [:]
        for (k, v) in store.dictionaryRepresentation() where isSynced(k) {
            if let b = v as? Bool { out[k] = b ? "bool:1" : "bool:0" }
            else if let s = v as? String { out[k] = "str:" + s }
            else if let d = v as? Double { out[k] = "dbl:\(d)" }
        }
        return out
    }

    /// This Mac's view as entries: current values, plus tombstones for keys reset locally.
    private func localEntries() -> [String: Entry] {
        let snap = snapshot(), m = meta
        var out: [String: Entry] = [:]
        for (k, v) in snap { out[k] = Entry(v: v, t: m[k] ?? 0, d: device) }
        for (k, t) in m where snap[k] == nil { out[k] = Entry(v: nil, t: t, d: device) }
        return out
    }

    // MARK: Pure merge (tested by --run-tests)

    /// Per key, the newer entry wins (ties: device name order, so both Macs agree).
    /// Returns the merged document, what to change locally (nil value = remove), and whether to push.
    static func merge(local: [String: Entry], remote: [String: Entry]) -> (merged: [String: Entry], applyLocally: [String: String?], needsPush: Bool) {
        var merged = remote
        var apply: [String: String?] = [:]
        var push = false
        for k in Set(local.keys).union(remote.keys) {
            switch (local[k], remote[k]) {
            case let (l?, r?):
                let localWins = l.t > 0 && (l.t > r.t || (l.t == r.t && l.d > r.d))
                if localWins {
                    merged[k] = l
                    if l.v != r.v { push = true }
                } else {
                    merged[k] = r
                    if l.v != r.v { apply[k] = .some(r.v) }
                }
            case let (l?, nil):
                // Missing remotely: never a deletion. Only share it if it was changed here.
                if l.t > 0 { merged[k] = l; push = true }
            case let (nil, r?):
                merged[k] = r
                if r.v != nil { apply[k] = .some(r.v) }
            default: break
            }
        }
        return (merged, apply, push)
    }

    /// Reads v2 (per-key) and v1 (one timestamp for everything) documents.
    static func parse(_ doc: [String: Any]) -> [String: Entry]? {
        if (doc["version"] as? Int) == 2, let vals = doc["values"] as? [String: [String: Any]] {
            var out: [String: Entry] = [:]
            for (k, e) in vals { out[k] = Entry(v: e["v"] as? String, t: e["t"] as? Double ?? 0, d: e["d"] as? String ?? "?") }
            return out
        }
        if let at = doc["updatedAt"] as? Double, let vals = doc["values"] as? [String: String] {
            let dev = doc["device"] as? String ?? "?"
            return vals.mapValues { Entry(v: $0, t: at, d: dev) }
        }
        return nil
    }

    static func serialize(_ entries: [String: Entry]) -> [String: Any] {
        var vals: [String: [String: Any]] = [:]
        for (k, e) in entries {
            var d: [String: Any] = ["t": e.t, "d": e.d]
            if let v = e.v { d["v"] = v }
            vals[k] = d
        }
        return ["version": 2, "values": vals]
    }

    // MARK: Running

    func start() {
        timer?.invalidate(); timer = nil
        NotificationCenter.default.removeObserver(self, name: UserDefaults.didChangeNotification, object: store)
        guard isEnabled else { return }
        lastSnapshot = snapshot()
        refreshAvailability { [weak self] in
            guard let self else { return }
            if self.iCloudDriveAvailable { self.syncNow() } else { self.lastError = "iCloud Drive is off on this Mac" }
            ShelfStore.shared.relocateIfNeeded()
        }
        observeChanges()
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in self?.syncNow() }
        timer?.tolerance = 10
    }

    /// Stamps local changes. Separate from `start()` so tests can run it without iCloud.
    func observeChanges() {
        NotificationCenter.default.removeObserver(self, name: UserDefaults.didChangeNotification, object: store)
        lastSnapshot = snapshot()
        NotificationCenter.default.addObserver(self, selector: #selector(defaultsChanged), name: UserDefaults.didChangeNotification, object: store)
    }

    /// Per-key change times (read-only, for tests).
    var changeTimes: [String: Double] { meta }

    @objc private func defaultsChanged() {
        guard !applying else { return }
        let now = snapshot()
        guard now != lastSnapshot else { return }
        // Stamp each changed or removed key with the time of the change.
        // Writing `meta` posts this notification again, synchronously: update the snapshot first and
        // guard re-entry, or the handler recurses until the stack overflows.
        let before = lastSnapshot
        lastSnapshot = now
        var m = meta
        let t = Date().timeIntervalSince1970
        for k in Set(now.keys).union(before.keys) where now[k] != before[k] { m[k] = t }
        applying = true
        meta = m
        applying = false
        pushWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.syncNow() }
        pushWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: w)
    }

    /// Read the file off the main thread, merge, apply on main, write back if this Mac had newer keys.
    func syncNow() {
        guard isEnabled, iCloudDriveAvailable else { return }
        let local = localEntries()
        let url = fileURL
        let me = device
        io.async { [weak self] in
            guard let self else { return }
            try? FileManager.default.startDownloadingUbiquitousItem(at: url)
            let status = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus
            let placeholder = FileManager.default.fileExists(atPath: url.deletingLastPathComponent()
                .appendingPathComponent(".\(url.lastPathComponent).icloud").path)
            let exists = FileManager.default.fileExists(atPath: url.path)
            // Still downloading from iCloud: wait rather than act on a missing file.
            if placeholder || (exists && status == .notDownloaded) { return }

            var remote: [String: Entry] = [:]
            var remoteDevice: String?
            if exists {
                guard let d = try? Data(contentsOf: url), let doc = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                      let parsed = Self.parse(doc) else {
                    DispatchQueue.main.async { self.lastError = "Could not read the iCloud settings file" }
                    return
                }
                remote = parsed
                remoteDevice = parsed.values.filter { $0.d != me }.max { $0.t < $1.t }?.d
            }
            let result = Self.merge(local: local, remote: remote)
            DispatchQueue.main.async {
                let changes = self.accepted(result.applyLocally)
                if !changes.isEmpty { self.apply(changes, from: remoteDevice ?? "another Mac") }
                self.lastError = nil
                if result.needsPush { self.write(result.merged) }
                else if exists { self.lastSynced = Date(); if let r = remoteDevice { self.lastSource = r } }
            }
        }
    }

    private func apply(_ changes: [String: String?], from source: String) {
        applying = true
        var m = meta
        for (k, v) in changes {
            // `v` is the new value; nil means the key was reset to default on the other Mac.
            if let s = v {
                if s.hasPrefix("bool:") { store.set(s == "bool:1", forKey: k) }
                else if s.hasPrefix("str:") { store.set(String(s.dropFirst(4)), forKey: k) }
                else if s.hasPrefix("dbl:"), let d = Double(s.dropFirst(4)) { store.set(d, forKey: k) }
            } else {
                store.removeObject(forKey: k)
            }
            m[k] = nil   // the value now comes from the file; this Mac did not change it
        }
        meta = m
        applying = false
        lastSnapshot = snapshot()
        lastSynced = Date(); lastSource = source
        log("sync: applied \(changes.count) setting(s) from another Mac")
        onApply?()
    }

    private func write(_ entries: [String: Entry]) {
        let doc = Self.serialize(entries)
        let url = fileURL
        io.async { [weak self] in
            do {
                let d = try JSONSerialization.data(withJSONObject: doc, options: [.prettyPrinted, .sortedKeys])
                try d.write(to: url, options: .atomic)
                DispatchQueue.main.async {
                    self?.lastSynced = Date(); self?.lastSource = self?.device; self?.lastError = nil
                    log("sync: wrote \(entries.count) setting(s)")
                }
            } catch {
                DispatchQueue.main.async { self?.lastError = "Could not write to iCloud Drive"; log("sync: write failed") }
            }
        }
    }
}
