import AppKit
import ApplicationServices

// MARK: - Remove the icon macOS shows instead of the pill
//
// With every pill hidden, macOS puts a plain icon in the menu bar that cannot be dragged out. Control
// Center keeps a list of menu bar apps with an "allowed" flag, but reads the icon's flag only when it
// changes from allowed to not allowed while the icon is showing. So: wait until the icon is really on
// screen, allow it, give macOS a moment to notice, disallow it. The icon returns after login, wake or
// unlock, and is removed again. Found by Disbar (github.com/stuible/disbar) and r/MacOSBeta.

/// Pure parts, covered by `--run-tests`. The list alternates keys and values: [key, value, key, value, ...].
enum MenuBarList {
    static func entries(_ data: Data?) -> [Any]? {
        guard let data, let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [Any],
              list.count.isMultiple(of: 2) else { return nil }
        return list
    }

    private static func indices(of id: String, in list: [Any]) -> [Int] {
        stride(from: 0, to: list.count, by: 2).filter { ((list[$0] as? [String: Any])?["bundle"] as? [String: Any])?["_0"] as? String == id }
    }

    /// nil when the app is not in the list.
    static func isAllowed(_ id: String, in list: [Any]) -> Bool? {
        indices(of: id, in: list).first.flatMap { (list[$0 + 1] as? [String: Any])?["isAllowed"] as? Bool }
    }

    /// The list with one app's flag set, everything else untouched. nil if its entry looks unfamiliar.
    static func setting(_ allowed: Bool, for id: String, in list: [Any]) -> [Any]? {
        var out = list
        let found = indices(of: id, in: list)
        for i in found {
            guard var value = list[i + 1] as? [String: Any], value["isAllowed"] is Bool else { return nil }
            value["isAllowed"] = allowed
            out[i + 1] = value
        }
        if found.isEmpty {
            let key: [String: Any] = ["bundle": ["_0": id]]
            out += [key, ["isAllowed": allowed, "location": key, "menuItemLocations": [key]] as [String: Any]]
        }
        return out
    }

    static func removing(_ id: String, from list: [Any]) -> [Any] {
        let found = Set(indices(of: id, in: list))
        return stride(from: 0, to: list.count, by: 2).filter { !found.contains($0) }.flatMap { [list[$0], list[$0 + 1]] }
    }
}

final class OverrideIcon {
    static let shared = OverrideIcon()
    static let agent = "com.apple.accessibility.AXVisualSupportAgent"
    static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Group Containers/group.com.apple.controlcenter/Library/Preferences", isDirectory: true)
    static let domain = folder.appendingPathComponent("group.com.apple.controlcenter").path
    static let listKey = "trackedApplications"

    /// The second switch, under the pill's. Per Mac, like the pill's.
    static var wanted: Bool {
        get { defaults.bool(forKey: "Pill.icon") }
        set { defaults.set(newValue, forKey: "Pill.icon") }
    }

    enum Status: Equatable { case off, watching, removed, needsAccess, stuck }
    /// Main thread only.
    private(set) var status = Status.off { didSet { if status != oldValue { log("pill icon: \(status)"); OverridePill.shared.onChange?() } } }

    private let queue = DispatchQueue(label: "superapp.pillicon", qos: .utility)
    private var timer: Timer?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var busy = false          // main thread only, as the two below
    private var failures = 0
    private var notBefore = Date.distantPast
    /// What the entry was before the first change: "none", "allowed" or "disallowed".
    private static let originalKey = "Pill.iconOriginal"

    func sync() {
        guard OverridePill.supported else { return }
        if active(.pill), Self.wanted {
            FileGrant.controlCenter.reapply()
            if timer == nil {
                timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.check() }
                timer?.tolerance = 2
                let w = NSWorkspace.shared.notificationCenter, d = DistributedNotificationCenter.default()
                for (center, name) in [(w, NSWorkspace.didWakeNotification), (w, NSWorkspace.sessionDidBecomeActiveNotification),
                                       (d as NotificationCenter, Notification.Name("com.apple.screenIsUnlocked"))] {
                    observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.expectIcon() }))
                }
                status = .watching
            }
            expectIcon()
        } else {
            timer?.invalidate(); timer = nil
            observers.forEach { $0.0.removeObserver($0.1) }
            observers = []
            status = .off
            if defaults.string(forKey: Self.originalKey) != nil { FileGrant.controlCenter.reapply(); restore() }
        }
    }

    /// The icon comes back about now: forget earlier failures and look a few times in quick succession.
    private func expectIcon() {
        failures = 0; notBefore = .distantPast
        for delay in [0.5, 2, 4] { DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.check() } }
    }

    private func check() {
        guard timer != nil, !busy, sessionOnScreen, Date() >= notBefore else { return }
        busy = true
        queue.async { [self] in
            guard Self.iconOnScreen() else { return done(nil) }
            if isDryRun { log("dry: would remove the Protection Override icon"); return done(nil) }
            guard flip() else { return done(.needsAccess) }
            for _ in 0..<10 {
                Thread.sleep(forTimeInterval: 0.3)
                if !Self.iconOnScreen() { return done(.removed) }
            }
            done(.stuck)
        }
    }

    private func done(_ result: Status?) {
        DispatchQueue.main.async { [self] in
            busy = false
            guard timer != nil, let result else { return }
            status = result
            if result == .removed { failures = 0; return }
            // 10 s, 20 s, 40 s ... up to 10 minutes, so a macOS that ignores this is not nagged.
            failures += 1
            notBefore = Date().addingTimeInterval(min(600, 5 * pow(2, Double(failures))))
        }
    }

    /// Allowed, a pause so macOS sees it, then not allowed. False when the list could not be changed.
    private func flip() -> Bool {
        guard let list = Self.savedList() else { return false }
        if defaults.string(forKey: Self.originalKey) == nil {
            let was = MenuBarList.isAllowed(Self.agent, in: list)
            defaults.set(was.map { $0 ? "allowed" : "disallowed" } ?? "none", forKey: Self.originalKey)
        }
        guard Self.set(true) else { return false }
        Thread.sleep(forTimeInterval: 1.5)
        return Self.set(false)
    }

    private func restore() {
        if isDryRun { return log("dry: would allow the Protection Override icon again") }
        queue.async {
            guard let original = defaults.string(forKey: Self.originalKey), let list = Self.savedList() else { return }
            let new = original == "none" ? MenuBarList.removing(Self.agent, from: list)
                : MenuBarList.setting(original == "allowed", for: Self.agent, in: list)
            guard let new, Self.save(new) else { return log("pill icon: could not restore, will retry") }
            defaults.removeObject(forKey: Self.originalKey)
            log("pill icon: allowed again")
        }
    }

    // MARK: The saved list (only on `queue`)

    private static func savedList() -> [Any]? {
        guard let data = OverridePill.runDefaults(["export", domain, "-"]),
              let all = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        return MenuBarList.entries(all[listKey] as? Data)   // nil when missing: never write over what cannot be read
    }

    private static func set(_ allowed: Bool) -> Bool {
        guard let list = savedList(), let new = MenuBarList.setting(allowed, for: agent, in: list), save(new) else { return false }
        return savedList().flatMap { MenuBarList.isAllowed(agent, in: $0) } == allowed
    }

    private static func save(_ list: [Any]) -> Bool {
        guard let data = try? PropertyListSerialization.data(fromPropertyList: list, format: .binary, options: 0) else { return false }
        return OverridePill.runDefaults(["write", domain, listKey, "-data", data.map { String(format: "%02x", $0) }.joined()]) != nil
    }

    // MARK: Is the icon there?

    /// Asks for the agent's menu bar items, then what is really drawn at that spot: a removed icon can
    /// still be listed. Needs Accessibility; without it, or on the lock screen, the answer is no.
    static func iconOnScreen() -> Bool {
        guard AXIsProcessTrusted(), let app = NSRunningApplication.runningApplications(withBundleIdentifier: agent).first else { return false }
        func value(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
            AXUIElementSetMessagingTimeout(e, axTimeout)
            var v: CFTypeRef?
            return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
        }
        guard let bar = value(AXUIElementCreateApplication(app.processIdentifier), "AXExtrasMenuBar"), CFGetTypeID(bar) == AXUIElementGetTypeID(),
              let items = value(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] else { return false }
        let everything = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(everything, axTimeout)
        return items.contains { item in
            var origin = CGPoint.zero, size = CGSize.zero
            guard let p = value(item, kAXPositionAttribute), CFGetTypeID(p) == AXValueGetTypeID(), AXValueGetValue(p as! AXValue, .cgPoint, &origin),
                  let s = value(item, kAXSizeAttribute), CFGetTypeID(s) == AXValueGetTypeID(), AXValueGetValue(s as! AXValue, .cgSize, &size),
                  size.width > 4, size.height > 4 else { return false }
            var hit: AXUIElement?, owner: pid_t = 0
            guard AXUIElementCopyElementAtPosition(everything, Float(origin.x + size.width / 2), Float(origin.y + size.height / 2), &hit) == .success,
                  let hit, AXUIElementGetPid(hit, &owner) == .success else { return false }
            return owner == app.processIdentifier
        }
    }
}

// MARK: - Access to one protected settings file or folder

/// macOS protects both settings this feature changes. Choosing one in an open panel gives Super App
/// access to just that one; macOS remembers it, and the bookmark is a second way back after a relaunch.
final class FileGrant {
    static let universalAccess = FileGrant(OverridePill.file, key: "Pill.bookmark", isFolder: false,
        message: "Select \(OverridePill.file.lastPathComponent), then click Allow. Super App changes only the list of hidden pills in it.")
    static let controlCenter = FileGrant(OverrideIcon.folder, key: "Pill.iconBookmark", isFolder: true,
        message: "Click Allow to choose this Preferences folder. Super App changes only one entry in Control Center's list of menu bar icons.")

    private let url: URL, key: String, isFolder: Bool, message: String
    private var applied = false

    private init(_ url: URL, key: String, isFolder: Bool, message: String) {
        self.url = url; self.key = key; self.isFolder = isFolder; self.message = message
    }

    /// True when the right file was chosen.
    func request() -> Bool {
        let only = OnlyThis(url)
        let panel = NSOpenPanel()
        panel.delegate = only
        panel.directoryURL = url
        panel.canChooseFiles = !isFolder
        panel.canChooseDirectories = isFolder
        panel.showsHiddenFiles = true
        panel.prompt = "Allow"
        panel.message = message
        let answer = withExtendedLifetime(only) { panel.runModal() }
        guard answer == .OK, let picked = panel.url, picked.standardizedFileURL.path == url.standardizedFileURL.path else { return false }
        _ = picked.startAccessingSecurityScopedResource()
        applied = true
        if let mark = try? picked.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
            defaults.set(mark, forKey: key)
        }
        return true
    }

    func reapply() {
        guard !applied, let mark = defaults.data(forKey: key) else { return }
        applied = true
        var stale = false
        _ = (try? URL(resolvingBookmarkData: mark, options: .withSecurityScope, bookmarkDataIsStale: &stale))?.startAccessingSecurityScopedResource()
    }
}

/// Greys out everything but one item in an open panel.
private final class OnlyThis: NSObject, NSOpenSavePanelDelegate {
    let path: String
    init(_ url: URL) { path = url.standardizedFileURL.path }
    func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
        let p = url.standardizedFileURL.path
        return p == path || path.hasPrefix(p + "/")
    }
}
