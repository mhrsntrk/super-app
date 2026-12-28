import AppKit
import notify

// MARK: - Hide the Protection Override pill
//
// macOS 27.3 shows a pill in the menu bar counting the apps that use System & App Protection
// Override (Accessibility, before). macOS keeps a list of apps whose pill is hidden; this adds to it.
// How that list works was documented by Disbar (github.com/stuible/disbar) and
// NoLive (github.com/syscl/NoLive).

/// Pure parts, covered by `--run-tests`.
enum PillList {
    /// "bundle:com.example.app" or "path:/usr/local/bin/tool", as macOS writes them, to a list entry.
    static func clientID(_ key: String) -> String {
        for prefix in ["bundle:", "path:"] where key.hasPrefix(prefix) { return String(key.dropFirst(prefix.count)) }
        return key
    }

    /// The apps in macOS's saved `DisplayInUseState`.
    static func clients(inState data: Data?) -> [String] {
        guard let data, let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let entries = plist["clients"] as? [[String: Any]] else { return [] }
        return entries.compactMap { ($0["client"] as? [String: Any])?["identityKey"] as? String }.map(clientID)
    }

    /// The saved list. nil when it cannot be trusted: never write then, or other entries are lost.
    static func hidden(in domain: [String: Any]?) -> [String]? {
        guard let domain else { return nil }
        guard let value = domain[OverridePill.listKey] else { return [] }
        return value as? [String]
    }

    /// The list as one plist value for `defaults write`. With `-array` it rejects paths such as "/opt/(x)".
    static func xml(_ list: [String]) -> String {
        "<array>" + list.map { "<string>\(CFXMLCreateStringByEscapingEntities(nil, $0 as CFString, nil) as String)</string>" }.joined() + "</array>"
    }

    static func adding(_ ids: [String], to list: [String]) -> [String] {
        var out = list
        for id in ids where !out.contains(id) { out.append(id) }
        return out
    }

    static func removing(_ ids: [String], from list: [String]) -> [String] { list.filter { !ids.contains($0) } }
}

/// Keeps the pill hidden for every app that shows it, while the module is on.
final class OverridePill {
    static let shared = OverridePill()
    static let domain = "com.apple.universalaccess"
    static let listKey = "APIUsageLiveActivityHiddenClients"
    /// AXVisualSupportAgent re-reads the list when this is posted.
    static let changedNote = "com.apple.accessibility.api-usage.live-activity-hidden-clients.changed"
    static let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences/\(domain).plist")
    static var supported: Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0))
    }

    enum Status: Equatable { case off, working, needsAccess, unreadable, saved(Int) }
    /// Main thread only.
    private(set) var status = Status.off { didSet { if status != oldValue { onChange?() } } }
    var onChange: (() -> Void)?

    private let queue = DispatchQueue(label: "superapp.pill", qos: .utility)
    private var timer: Timer?
    private var wake: NSObjectProtocol?
    private var covered: Set<String> = []   // main thread only: apps the last pass dealt with
    private var usedBookmark = false

    /// Apps this Mac's Super App added to the list, so turning the feature off removes only those.
    private static let oursKey = "Pill.added", bookmarkKey = "Pill.bookmark"
    private var ours: [String] {
        get { defaults.stringArray(forKey: Self.oursKey) ?? [] }
        set { defaults.set(newValue, forKey: Self.oursKey) }
    }

    /// Matches the module's switch. Called whenever a setting changes, so it does nothing when nothing is due.
    func sync() {
        guard Self.supported else { return }
        if active(.pill) {
            useBookmark()
            if timer == nil {
                timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in self?.checkForNewApps() }
                timer?.tolerance = 5
                wake = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.hide() }
            }
            hide()
        } else {
            timer?.invalidate(); timer = nil
            if let wake { NSWorkspace.shared.notificationCenter.removeObserver(wake) }
            wake = nil
            covered = []
            status = .off
            if !ours.isEmpty { useBookmark(); restore() }
        }
    }

    /// Cheap, in-process: starts a pass only when an app appears that the last one did not cover.
    private func checkForNewApps() {
        if !Set(Self.appsInUse()).isSubset(of: covered) { hide() }
    }

    /// Apps macOS counts now. Its saved state can be missing altogether (seen on 27.3 with two apps counted),
    /// so every third-party owner of an event tap is included, listen-only ones too: Logi Options+ is
    /// counted for one. An app in the list that shows no pill does no harm.
    private static func appsInUse() -> [String] {
        let state = UserDefaults(suiteName: domain)?.data(forKey: "DisplayInUseState")
        var ids = PillList.adding(PillList.clients(inState: state), to: [Bundle.main.bundleIdentifier ?? "com.mhrsntrk.superapp"])
        var taps = [CGEventTapInformation](repeating: CGEventTapInformation(), count: 128)
        var count: UInt32 = 0
        guard CGGetEventTapList(UInt32(taps.count), &taps, &count) == .success else { return ids }
        for tap in taps.prefix(Int(count)) {
            guard let id = NSRunningApplication(processIdentifier: tap.tappingProcess)?.bundleIdentifier, !id.hasPrefix("com.apple.") else { continue }
            ids = PillList.adding([id], to: ids)
        }
        return ids
    }

    private func hide() {
        let ids = Self.appsInUse()
        covered.formUnion(ids)
        if isDryRun { return log("dry: would hide the Protection Override pill for \(ids.count) app(s)") }
        if status == .off { status = .working }
        queue.async { [self] in
            guard let before = Self.savedList() else { return finish(.unreadable) }
            let missing = ids.filter { !before.contains($0) }
            guard !missing.isEmpty else { return finish(.saved(ids.count)) }
            // Noted first: if the app stops halfway, turning the feature off still cleans up.
            let previous = ours
            ours = PillList.adding(missing, to: previous)
            let after = Self.save(PillList.adding(missing, to: before))
            guard let after, missing.allSatisfy(after.contains) else {
                ours = previous
                return finish(.needsAccess)
            }
            log("pill: hidden for \(missing.count) more app(s), saved")
            finish(.saved(ids.count))
        }
    }

    /// Takes this app's own additions out again, leaving apps that were already hidden alone.
    private func restore() {
        if isDryRun { return log("dry: would show the Protection Override pill again") }
        queue.async { [self] in
            guard !ours.isEmpty, let before = Self.savedList() else { return }
            let mine = ours
            guard let after = Self.save(PillList.removing(mine, from: before)), !after.contains(where: mine.contains) else {
                return log("pill: could not restore the list, will retry")
            }
            ours = []
            log("pill: showing again for \(mine.count) app(s)")
        }
    }

    private func finish(_ new: Status) {
        DispatchQueue.main.async { [self] in
            guard timer != nil else { return }   // turned off meanwhile
            if new != status { log("pill: \(new)") }
            status = new
        }
    }

    // MARK: The saved list (only on `queue`)

    /// Read by a fresh process, because this one's preferences cache also shows writes macOS refused.
    static func savedList(domain: String = domain) -> [String]? {
        guard let data = runDefaults(["export", domain, "-"]) else { return nil }
        return PillList.hidden(in: (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any])
    }

    /// Saves the list and returns what is really on disk afterwards.
    static func save(_ list: [String], domain: String = domain) -> [String]? {
        let args = list.isEmpty ? ["delete", domain, listKey] : ["write", domain, listKey, PillList.xml(list)]
        guard runDefaults(args) != nil else { return nil }
        if domain == Self.domain { notify_post(changedNote) }
        return savedList(domain: domain)
    }

    private static func runDefaults(_ arguments: [String]) -> Data? {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        p.arguments = arguments
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? data : nil
    }

    // MARK: Access to the settings file

    /// macOS protects the file. Choosing it in an open panel gives Super App access to just that file.
    func requestAccess() {
        let only = OnlyThisFile(Self.file)
        let panel = NSOpenPanel()
        panel.delegate = only
        panel.directoryURL = Self.file
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.showsHiddenFiles = true
        panel.prompt = "Allow"
        panel.message = "Select \(Self.file.lastPathComponent), then click Allow. Super App changes only the list of hidden pills in it."
        let answer = withExtendedLifetime(only) { panel.runModal() }
        guard answer == .OK, let url = panel.url, url.standardizedFileURL.path == Self.file.path else { return }
        _ = url.startAccessingSecurityScopedResource()
        usedBookmark = true
        if let mark = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
            defaults.set(mark, forKey: Self.bookmarkKey)
        }
        sync()
    }

    /// macOS remembers the choice itself; the bookmark is a second way back to it after a relaunch.
    private func useBookmark() {
        guard !usedBookmark, let mark = defaults.data(forKey: Self.bookmarkKey) else { return }
        usedBookmark = true
        var stale = false
        _ = (try? URL(resolvingBookmarkData: mark, options: .withSecurityScope, bookmarkDataIsStale: &stale))?.startAccessingSecurityScopedResource()
    }
}

/// Greys out everything but one file in an open panel.
private final class OnlyThisFile: NSObject, NSOpenSavePanelDelegate {
    let path: String
    init(_ url: URL) { path = url.standardizedFileURL.path }
    func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
        let p = url.standardizedFileURL.path
        return p == path || path.hasPrefix(p + "/")
    }
}
