// Window layouts per display setup: remembered automatically while a setup is
// stable, restored when that setup comes back (e.g. docking to the LG).

import AppKit
import ApplicationServices

struct SavedWindow: Codable {
    var bundleID: String
    var title: String
    var index: Int          // position among that app's windows, for untitled windows
    var frame: CGRect       // AX coordinates
}

struct SavedLayout: Codable {
    var windows: [SavedWindow]
    var savedAt: Date
    var pinned: Bool        // saved by hand: automatic snapshots never overwrite it
}

final class Layouts {
    static let shared = Layouts()

    private var store: [String: SavedLayout] = [:]
    private var snapshotTimer: Timer?
    private var settleWork: DispatchWorkItem?
    private var lastKey = ""
    /// Automatic snapshots wait this long after any display change, so a flicker can't save a scrambled layout.
    private var lastScreenChange = Date.distantPast
    static let quietPeriod: TimeInterval = 300

    var autoRemember: Bool {
        get { defaults.object(forKey: "Layouts.autoRemember") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "Layouts.autoRemember") }
    }

    init() {
        if let d = defaults.data(forKey: "Layouts.store"), let s = try? JSONDecoder().decode([String: SavedLayout].self, from: d) {
            store = s
        }
        lastKey = currentKey
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in self?.screensChanged() }
    }

    /// Display setup identity: each display's name, size and position (so a rearranged setup is a different setup).
    static func key(for screens: [(name: String, frame: CGRect)]) -> String {
        screens.map { "\($0.name) \(Int($0.frame.width))x\(Int($0.frame.height))@\(Int($0.frame.minX)),\(Int($0.frame.minY))" }
            .sorted().joined(separator: " + ")
    }
    var currentKey: String { Self.key(for: NSScreen.screens.map { ($0.localizedName, $0.frame) }) }

    var currentLayout: SavedLayout? { store[currentKey] }
    var allSetups: [(String, SavedLayout)] { store.sorted { $0.key < $1.key }.map { ($0.key, $0.value) } }

    func sync() {
        snapshotTimer?.invalidate(); snapshotTimer = nil
        guard active(.layouts) else { return }
        snapshotTimer = Timer.scheduledTimer(withTimeInterval: 90, repeats: true) { [weak self] _ in self?.autoSnapshot() }
        snapshotTimer?.tolerance = 30
    }

    // MARK: Save

    func save(pinned: Bool) {
        let fresh = capture()
        guard !fresh.isEmpty else { return log("layouts: nothing to save") }
        // Keep windows of apps that are quit or hidden right now; replace the rest.
        let liveApps = Set(fresh.map(\.bundleID))
        let kept = (store[currentKey]?.windows ?? []).filter { !liveApps.contains($0.bundleID) }
        let windows = fresh + kept
        store[currentKey] = SavedLayout(windows: windows, savedAt: Date(), pinned: pinned)
        persist()
        log("layouts: \(pinned ? "saved" : "remembered") \(windows.count) windows")
        if pinned { HUD.show("Layout Saved", symbol: "rectangle.3.group", detail: "\(windows.count) windows · \(shortName(currentKey))") }
    }

    private func autoSnapshot() {
        guard active(.layouts), autoRemember, currentKey == lastKey, store[currentKey]?.pinned != true,
              Date().timeIntervalSince(lastScreenChange) > Self.quietPeriod else { return }
        save(pinned: false)
    }

    func forget(_ key: String) { store[key] = nil; persist() }

    private func windows(of app: NSRunningApplication) -> [AXUIElement] {
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, axTimeout)
        var v: CFTypeRef?
        AXUIElementCopyAttributeValue(ax, kAXWindowsAttribute as CFString, &v)
        return (v as? [AXUIElement]) ?? []
    }

    private func title(_ w: AXUIElement) -> String {
        var t: CFTypeRef?
        AXUIElementCopyAttributeValue(w, kAXTitleAttribute as CFString, &t)
        return t as? String ?? ""
    }

    private func capture() -> [SavedWindow] {
        guard AXIsProcessTrusted() else { return [] }
        var out: [SavedWindow] = []
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && !app.isHidden {
            guard let bid = app.bundleIdentifier, bid != Bundle.main.bundleIdentifier else { continue }
            for (i, w) in windows(of: app).enumerated() {
                var sub: CFTypeRef?, min: CFTypeRef?
                AXUIElementCopyAttributeValue(w, kAXSubroleAttribute as CFString, &sub)
                AXUIElementCopyAttributeValue(w, kAXMinimizedAttribute as CFString, &min)
                guard (sub as? String) == kAXStandardWindowSubrole, (min as? Bool) != true, let f = frame(of: w) else { continue }
                out.append(SavedWindow(bundleID: bid, title: title(w), index: i, frame: f))
            }
        }
        return out
    }

    // MARK: Restore

    private func screensChanged() {
        lastScreenChange = Date()
        settleWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let key = self.currentKey
            let changed = key != self.lastKey
            self.lastKey = key
            log("layouts: display setup \(changed ? "changed" : "flickered")")
            // Restore on a new setup, and also after a flicker back to the same one (macOS has moved windows).
            if active(.layouts), self.store[key] != nil { self.restore() }
        }
        settleWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: w)   // let macOS finish moving windows first
    }

    /// Pure: assigns saved windows (by index in `saved`) to live windows (by index in `liveTitles`).
    /// Titles first, then the saved position, then any free window; each live window is used once.
    static func match(saved: [SavedWindow], liveTitles: [String]) -> [Int: Int] {
        var used = Set<Int>(), out: [Int: Int] = [:]
        for (si, s) in saved.enumerated() where !s.title.isEmpty {
            if let li = liveTitles.indices.first(where: { !used.contains($0) && liveTitles[$0] == s.title }) { out[si] = li; used.insert(li) }
        }
        for (si, s) in saved.enumerated() where out[si] == nil {
            let li = (liveTitles.indices.contains(s.index) && !used.contains(s.index)) ? s.index
                : liveTitles.indices.first { !used.contains($0) }
            if let li { out[si] = li; used.insert(li) }
        }
        return out
    }

    func restore() {
        guard let layout = store[currentKey] else { return log("layouts: none saved for this setup") }
        guard AXIsProcessTrusted() else { return log("layouts: Accessibility not granted") }
        var moved = 0
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let bid = app.bundleIdentifier else { continue }
            let saved = layout.windows.filter { $0.bundleID == bid }
            guard !saved.isEmpty else { continue }
            let live = windows(of: app)
            for (si, li) in Self.match(saved: saved, liveTitles: live.map(title)) {
                if !isDryRun { setFrame(live[li], saved[si].frame) }
                moved += 1
            }
        }
        log("\(isDryRun ? "[dry] " : "")layouts: restored \(moved) of \(layout.windows.count) windows")
        HUD.show(isDryRun ? "Layout Restore (Dry Run)" : "Layout Restored", symbol: "rectangle.3.group",
                 detail: "\(moved) windows · \(shortName(currentKey))")
    }

    private func persist() {
        if let d = try? JSONEncoder().encode(store) { defaults.set(d, forKey: "Layouts.store") }
    }

    func shortName(_ key: String) -> String {
        key.components(separatedBy: " + ").map { $0.components(separatedBy: " ").dropLast().joined(separator: " ") }.joined(separator: " + ")
    }
}
