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

    /// Display setup identity: names and sizes, order-independent.
    var currentKey: String {
        NSScreen.screens.map { "\($0.localizedName) \(Int($0.frame.width))x\(Int($0.frame.height))" }.sorted().joined(separator: " + ")
    }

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
        let windows = capture()
        guard !windows.isEmpty else { return log("layouts: nothing to save") }
        store[currentKey] = SavedLayout(windows: windows, savedAt: Date(), pinned: pinned)
        persist()
        log("layouts: \(pinned ? "saved" : "remembered") \(windows.count) windows for \(currentKey)")
        if pinned { HUD.show("Layout Saved", symbol: "rectangle.3.group", detail: "\(windows.count) windows · \(shortName(currentKey))") }
    }

    private func autoSnapshot() {
        guard active(.layouts), autoRemember, currentKey == lastKey, store[currentKey]?.pinned != true else { return }
        save(pinned: false)
    }

    func forget(_ key: String) { store[key] = nil; persist() }

    private func capture() -> [SavedWindow] {
        guard AXIsProcessTrusted() else { return [] }
        var out: [SavedWindow] = []
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && !app.isHidden {
            guard let bid = app.bundleIdentifier, bid != Bundle.main.bundleIdentifier else { continue }
            let ax = AXUIElementCreateApplication(app.processIdentifier)
            var v: CFTypeRef?
            AXUIElementCopyAttributeValue(ax, kAXWindowsAttribute as CFString, &v)
            for (i, w) in ((v as? [AXUIElement]) ?? []).enumerated() {
                var sub: CFTypeRef?, min: CFTypeRef?, title: CFTypeRef?
                AXUIElementCopyAttributeValue(w, kAXSubroleAttribute as CFString, &sub)
                AXUIElementCopyAttributeValue(w, kAXMinimizedAttribute as CFString, &min)
                AXUIElementCopyAttributeValue(w, kAXTitleAttribute as CFString, &title)
                guard (sub as? String) == kAXStandardWindowSubrole, (min as? Bool) != true, let f = frame(of: w) else { continue }
                out.append(SavedWindow(bundleID: bid, title: title as? String ?? "", index: i, frame: f))
            }
        }
        return out
    }

    // MARK: Restore

    private func screensChanged() {
        settleWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let key = self.currentKey
            guard key != self.lastKey else { return }
            log("layouts: display setup is now \(key)")
            self.lastKey = key
            if active(.layouts), self.store[key] != nil { self.restore() }
        }
        settleWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: w)   // let macOS finish moving windows first
    }

    func restore() {
        guard let layout = store[currentKey] else { return log("layouts: none saved for \(currentKey)") }
        guard AXIsProcessTrusted() else { return log("layouts: Accessibility not granted") }
        var moved = 0
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let bid = app.bundleIdentifier else { continue }
            let saved = layout.windows.filter { $0.bundleID == bid }
            guard !saved.isEmpty else { continue }
            var v: CFTypeRef?
            AXUIElementCopyAttributeValue(AXUIElementCreateApplication(app.processIdentifier), kAXWindowsAttribute as CFString, &v)
            let live = (v as? [AXUIElement]) ?? []
            var used = Set<Int>()
            for s in saved {
                let byTitle = live.indices.first { i in
                    !used.contains(i) && !s.title.isEmpty && {
                        var t: CFTypeRef?; AXUIElementCopyAttributeValue(live[i], kAXTitleAttribute as CFString, &t)
                        return (t as? String) == s.title
                    }()
                }
                guard let i = byTitle ?? (live.indices.contains(s.index) && !used.contains(s.index) ? s.index : nil) else { continue }
                used.insert(i)
                if !isDryRun { setFrame(live[i], s.frame) }
                moved += 1
            }
        }
        log("\(isDryRun ? "[dry] " : "")layouts: restored \(moved) of \(layout.windows.count) windows for \(currentKey)")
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
