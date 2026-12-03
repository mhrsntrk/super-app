// Settings sync between Macs through a JSON file in iCloud Drive.
// Synced: feature toggles, rebound shortcuts, colour format, Keep Awake display option.
// Never synced: clipboard contents, layouts, dry run, pause, logs.

import AppKit

final class SettingsSync {
    static let shared = SettingsSync()

    let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Super App", isDirectory: true)
    var fileURL: URL { folder.appendingPathComponent("settings.json") }

    var isEnabled: Bool {
        get { defaults.object(forKey: "Sync.enabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "Sync.enabled"); start() }
    }
    var iCloudDriveAvailable: Bool {
        FileManager.default.fileExists(atPath: folder.deletingLastPathComponent().path)
    }

    private(set) var lastSynced: Date? { get { defaults.object(forKey: "Sync.last") as? Date } set { defaults.set(newValue, forKey: "Sync.last") } }
    private(set) var lastSource: String? { get { defaults.string(forKey: "Sync.source") } set { defaults.set(newValue, forKey: "Sync.source") } }
    private(set) var lastError: String?
    var onApply: (() -> Void)?

    private var timer: Timer?
    private var pushWork: DispatchWorkItem?
    private var applying = false
    private var lastSnapshot: [String: String] = [:]
    private let device = Host.current().localizedName ?? "This Mac"

    /// UserDefaults keys that travel, by prefix or exact name.
    private func isSynced(_ key: String) -> Bool {
        key.hasPrefix("Module.") || key.hasPrefix("Hotkey.") || key.hasPrefix("Gesture.") || key.hasPrefix("CheatSheet.") || ["Color.format", "KeepAwake.display", "Layouts.autoRemember", "Selection.trigger", "Shelf.iCloud"].contains(key)
    }

    private func snapshot() -> [String: String] {
        var out: [String: String] = [:]
        for (k, v) in defaults.dictionaryRepresentation() where isSynced(k) {
            if let b = v as? Bool { out[k] = b ? "bool:1" : "bool:0" } else if let s = v as? String { out[k] = "str:" + s }
        }
        return out
    }

    func start() {
        timer?.invalidate(); timer = nil
        NotificationCenter.default.removeObserver(self, name: UserDefaults.didChangeNotification, object: nil)
        guard isEnabled else { return }
        guard iCloudDriveAvailable else { lastError = "iCloud Drive is off on this Mac"; return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        lastSnapshot = snapshot()
        pull()
        NotificationCenter.default.addObserver(self, selector: #selector(defaultsChanged), name: UserDefaults.didChangeNotification, object: nil)
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in self?.pull() }
        timer?.tolerance = 10
    }

    @objc private func defaultsChanged() {
        guard !applying else { return }
        let now = snapshot()
        guard now != lastSnapshot else { return }
        lastSnapshot = now
        pushWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.push() }
        pushWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: w)
    }

    func syncNow() { push(); pull() }

    private func push() {
        let doc: [String: Any] = ["updatedAt": Date().timeIntervalSince1970, "device": device, "values": lastSnapshot]
        do {
            let d = try JSONSerialization.data(withJSONObject: doc, options: [.prettyPrinted, .sortedKeys])
            try d.write(to: fileURL, options: .atomic)
            lastSynced = Date(); lastSource = device; lastError = nil
            log("sync: pushed \(lastSnapshot.count) settings")
        } catch { lastError = "Could not write to iCloud Drive"; log("sync: push failed \(error)") }
    }

    private func pull() {
        // Ask iCloud to fetch the file if it is only a placeholder.
        try? FileManager.default.startDownloadingUbiquitousItem(at: fileURL)
        guard let d = try? Data(contentsOf: fileURL),
              let doc = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let at = doc["updatedAt"] as? Double, let values = doc["values"] as? [String: String] else {
            if lastSynced == nil, !FileManager.default.fileExists(atPath: fileURL.path) { push() }   // first Mac seeds the file
            return
        }
        let updated = Date(timeIntervalSince1970: at), source = doc["device"] as? String ?? "?"
        guard source != device, updated > (lastSynced ?? .distantPast) else { return }
        applying = true
        let current = snapshot()
        // First sync on this Mac merges (keeps its own changes); later syncs mirror the file exactly.
        let firstSync = lastSynced == nil
        if !firstSync {
            for k in Set(current.keys).subtracting(values.keys) { defaults.removeObject(forKey: k) }   // reset to default
        }
        for (k, v) in values where current[k] != v {
            if v.hasPrefix("bool:") { defaults.set(v == "bool:1", forKey: k) } else if v.hasPrefix("str:") { defaults.set(String(v.dropFirst(4)), forKey: k) }
        }
        applying = false
        lastSnapshot = snapshot()
        lastSynced = updated; lastSource = source; lastError = nil
        log("sync: applied \(values.count) settings from \(source)\(firstSync ? " (merged)" : "")")
        if firstSync { push() }
        onApply?()
    }
}
