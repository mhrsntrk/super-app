// Updates from GitHub Releases, installed in place.
//
// A daily check reads the latest release. When it is newer, the DMG is downloaded in the
// background, mounted read-only, and its app copied to a staging folder. The staged app must be
// signed by the same Developer ID team as the running app (Apple-anchored certificate chain) and
// pass Gatekeeper, or it is thrown away. Then: "Install Update and Relaunch" in the menu, or it
// installs by itself when Super App quits. A small shell script waits for this process to exit,
// swaps the bundle (rolling back on failure) and reopens it. Same team and bundle id, so the
// Accessibility and Screen Recording grants carry over.

import AppKit
import Security

final class Updates {
    static let shared = Updates()
    static let repo = "mhrsntrk/super-app"

    var enabled: Bool {
        get { defaults.object(forKey: "Updates.check") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "Updates.check"); schedule() }
    }

    struct Release: Equatable { let version: String; let page: URL; let dmg: URL?; let notes: String }
    enum State: Equatable { case idle, downloading(String), ready(String), failed(String) }

    private(set) var available: Release?
    private(set) var state: State = .idle {
        didSet { onChange?(); NotificationCenter.default.post(name: .updatesChanged, object: nil) }
    }
    /// When a staged update is ready and Super App quits, install it then.
    var installOnQuit: Bool {
        get { defaults.object(forKey: "Updates.installOnQuit") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "Updates.installOnQuit") }
    }
    private(set) var lastChecked: Date? {
        get { defaults.object(forKey: "Updates.lastChecked") as? Date }
        set { defaults.set(newValue, forKey: "Updates.lastChecked") }
    }
    private var staged: URL?
    private var installing = false
    private var timer: Timer?
    private let queue = DispatchQueue(label: "superapp.updates", qos: .utility)
    var onChange: (() -> Void)?

    var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }
    static let stagingRoot = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("com.mhrsntrk.superapp/Updates", isDirectory: true)

    func schedule() {
        timer?.invalidate(); timer = nil
        guard enabled else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.check(userInitiated: false) }
        timer = Timer.scheduledTimer(withTimeInterval: 24 * 3600, repeats: true) { [weak self] _ in self?.check(userInitiated: false) }
    }

    /// "1.10" > "1.9": numeric, component by component.
    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    /// Pure: the GitHub "latest release" document as a release, nil when it is unusable.
    static func parse(_ doc: [String: Any]) -> Release? {
        guard let tag = (doc["tag_name"] as? String)?.trimmingCharacters(in: CharacterSet(charactersIn: "v")),
              let page = (doc["html_url"] as? String).flatMap(URL.init(string:)) else { return nil }
        let dmg = ((doc["assets"] as? [[String: Any]]) ?? []).first { ($0["name"] as? String)?.hasSuffix(".dmg") == true }
            .flatMap { $0["browser_download_url"] as? String }.flatMap(URL.init(string:))
        return Release(version: tag, page: page, dmg: dmg, notes: doc["body"] as? String ?? "")
    }

    func check(userInitiated: Bool) {
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("SuperApp-UpdateCheck", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 15
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let self else { return }
            let doc = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let release = doc.flatMap(Self.parse)
            DispatchQueue.main.async { self.handle(release, userInitiated: userInitiated) }
        }.resume()
    }

    private func handle(_ release: Release?, userInitiated: Bool) {
        if release != nil { lastChecked = Date() }
        guard let r = release else {
            if userInitiated { HUD.show("Could Not Check for Updates", symbol: "exclamationmark.triangle.fill", tint: .systemOrange) }
            return
        }
        guard Self.isNewer(r.version, than: current) else {
            available = nil; state = .idle
            if userInitiated { HUD.show("Super App Is Up to Date", symbol: "checkmark.circle", detail: "Version \(current)") }
            return
        }
        available = r
        log("updates: \(r.version) available")
        if case .ready(let v) = state, v == r.version {
            if userInitiated { offerInstall(r) }
            return
        }
        if case .downloading = state { return }
        prepare(r) { [weak self] ok in
            guard let self else { return }
            if ok {
                if userInitiated { self.offerInstall(r) }
                else { HUD.show("Super App \(r.version) Ready", symbol: "arrow.down.circle", detail: "Installs when you quit, or now from the menu") }
            } else if userInitiated {
                // Could not stage (dev build, or a check failed): the old way still works.
                let a = NSAlert()
                a.messageText = "Super App \(r.version) is available"
                a.informativeText = "It could not be installed automatically. Download it from GitHub?"
                a.addButton(withTitle: "Download"); a.addButton(withTitle: "Later")
                bringAppToFront()
                if a.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(r.dmg ?? r.page) }
            }
        }
    }

    private func offerInstall(_ r: Release) {
        let a = NSAlert()
        a.messageText = "Super App \(r.version) is ready to install"
        let notes = r.notes.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "## ", with: "")
        a.informativeText = "You have \(current).\n\n" + String(notes.prefix(600))
        a.addButton(withTitle: "Install and Relaunch")
        a.addButton(withTitle: "Later")
        bringAppToFront()
        if a.runModal() == .alertFirstButtonReturn { installAndRelaunch() }
    }

    // MARK: Download and stage

    private func prepare(_ r: Release, done: @escaping (Bool) -> Void) {
        guard let dmg = r.dmg, let team = Self.teamID(of: Bundle.main.bundleURL) else {
            log("updates: no DMG, or this build is not Developer ID signed: manual install only")
            state = .failed(r.version); return done(false)
        }
        state = .downloading(r.version)
        URLSession.shared.downloadTask(with: dmg) { [weak self] file, response, _ in
            guard let self else { return }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            var stagedApp: URL?
            if let file, status == 200 { stagedApp = Self.stage(dmg: file, version: r.version, team: team) }
            DispatchQueue.main.async {
                if let app = stagedApp {
                    self.staged = app; self.state = .ready(r.version)
                    log("updates: \(r.version) staged")
                    done(true)
                } else {
                    self.state = .failed(r.version)
                    log("updates: \(r.version) could not be staged")
                    done(false)
                }
            }
        }.resume()
    }

    /// Mounts the DMG read-only, copies the app out, verifies it. Runs off the main thread.
    static func stage(dmg: URL, version: String, team: String) -> URL? {
        let fm = FileManager.default
        let dir = stagingRoot.appendingPathComponent(version, isDirectory: true)
        try? fm.removeItem(at: stagingRoot)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let mount = fm.temporaryDirectory.appendingPathComponent("superapp-update-\(UUID().uuidString)")
        try? fm.createDirectory(at: mount, withIntermediateDirectories: true)
        guard shell("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path]) else { return nil }
        defer { _ = shell("/usr/bin/hdiutil", ["detach", mount.path, "-force"]); try? fm.removeItem(at: mount) }
        let src = mount.appendingPathComponent("Super App.app")
        let app = dir.appendingPathComponent("Super App.app")
        guard shell("/usr/bin/ditto", [src.path, app.path]),
              let info = Bundle(url: app)?.infoDictionary,
              info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
              info["CFBundleShortVersionString"] as? String == version,
              isTrusted(app, team: team) else {
            try? fm.removeItem(at: stagingRoot); return nil
        }
        return app
    }

    // MARK: Trust

    /// The Developer ID team that signed a bundle; nil for ad-hoc or unsigned builds.
    static func teamID(of url: URL) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let d = info as? [String: Any] else { return nil }
        return d[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// Valid signature, Apple-anchored Developer ID certificate from `team`, and Gatekeeper accepts it.
    static func isTrusted(_ app: URL, team: String) -> Bool {
        var code: SecStaticCode?, req: SecRequirement?
        let r = "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(r as CFString, [], &req) == errSecSuccess, let req else { return false }
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode)
        guard SecStaticCodeCheckValidity(code, flags, req) == errSecSuccess else { return false }
        return shell("/usr/sbin/spctl", ["--assess", "--type", "execute", app.path])
    }

    // MARK: Install

    /// Waits for the app ($0 = pid) to exit, swaps $2 for $1, rolls back if the copy fails, reopens when $3 = 1.
    static let installScript = """
    pid="$0"; new="$1"; dest="$2"; relaunch="$3"
    \(shareWithAdmins)
    while kill -0 "$pid" 2>/dev/null; do sleep 0.2; done
    old="$dest.updating"
    rm -rf "$old"
    if [ -d "$new" ] && mv "$dest" "$old" && /usr/bin/ditto "$new" "$dest"; then
      rm -rf "$old"; rm -rf "$(dirname "$new")"
      share "$(dirname "$dest")" "$dest"
    else
      [ -d "$old" ] && { rm -rf "$dest"; mv "$old" "$dest"; }
    fi
    [ "$relaunch" = 1 ] && /usr/bin/open "$dest"
    exit 0
    """

    /// The same swap as root, for an app another account installed.
    /// $0 = staged app, $1 = installed app, $2 = team, $3 = bundle id, $4 = version.
    /// Other processes can write to the staging folder and to /Applications, so root copies, checks and sets
    /// permissions in its own home folder and touches /Applications only to move finished bundles.
    static let adminScript = """
    new="$0"; dest="$1"; team="$2"; id="$3"; version="$4"
    \(shareWithAdmins)
    umask 077
    if [ "$(/usr/bin/id -u)" = 0 ]; then base=/private/var/root; else base="${TMPDIR:-/tmp}"; fi
    work="$(/usr/bin/mktemp -d "$base/superapp-update.XXXXXX")" || exit 1
    trap '/bin/rm -rf "$work"' EXIT
    tmp="$work/Super App.app"
    /usr/bin/ditto --noacl "$new" "$tmp" || exit 1
    if [ "$(/usr/bin/id -u)" = 0 ]; then /usr/sbin/chown -R root:admin "$tmp" || exit 1; fi
    /bin/chmod -R -N "$tmp" && /bin/chmod -R u=rwX,go=rX "$tmp" && /bin/chmod -R u-s,g-s,o-t "$tmp" || exit 1
    /usr/bin/codesign --verify --deep --strict -R "=identifier \\"$id\\" and anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \\"$team\\"" "$tmp" || exit 2
    /usr/sbin/spctl --assess --type execute "$tmp" || exit 2
    [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$tmp/Contents/Info.plist")" = "$version" ] || exit 2
    share "$(/usr/bin/dirname "$dest")" "$tmp"
    /bin/mv "$dest" "$work/old" || exit 3
    /bin/mv -h "$tmp" "$dest" || { /bin/mv -h "$work/old" "$dest"; exit 4; }
    exit 0
    """

    /// share FOLDER APP: lets every admin account install the next update, not just this one. Only when FOLDER
    /// is one where admins can already replace the app (/Applications), so it gives nobody new power over it.
    static let shareWithAdmins = """
    share() { case "$(/usr/bin/stat -f '%Sg %Sp' "$1")" in "admin d"????w*) /usr/bin/chgrp -R admin "$2" 2>/dev/null && /bin/chmod -R g+w "$2";; esac; }
    """

    var isReady: Bool { if case .ready = state { return staged != nil } else { return false } }

    func installAndRelaunch() { install(relaunch: true) }

    /// Called from applicationWillTerminate: a staged update goes in on a normal quit.
    func installOnQuitIfReady() { if !installing, installOnQuit { install(relaunch: false, quitting: true) } }

    private func install(relaunch: Bool, quitting: Bool = false) {
        guard isReady, let app = staged, !installing else { return }
        let dest = Bundle.main.bundleURL
        guard FileManager.default.isWritableFile(atPath: dest.deletingLastPathComponent().path),
              FileManager.default.isWritableFile(atPath: dest.path) else {
            log("updates: the app belongs to another account, \(quitting ? "left for later" : "asking for an administrator")")
            if !quitting { installAsAdmin(app, over: dest) }
            return
        }
        installing = true
        log("updates: installing\(relaunch ? " and relaunching" : " on quit")")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", Self.installScript, "\(ProcessInfo.processInfo.processIdentifier)", app.path, dest.path, relaunch ? "1" : "0"]
        do { try p.run() } catch { installing = false; return log("updates: could not start installer") }
        if !quitting { NSApp.terminate(nil) }
    }

    /// Swaps the app through macOS's own password prompt while this copy still runs, then relaunches.
    /// Cancelled or failed: nothing changed, and the update stays ready in the menu.
    private func installAsAdmin(_ app: URL, over dest: URL) {
        guard let team = Self.teamID(of: Bundle.main.bundleURL), let id = Bundle.main.bundleIdentifier, case .ready(let version) = state else { return }
        installing = true
        bringAppToFront()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", "on run argv",
                       "-e", "set c to \"/bin/sh -c\"",
                       "-e", "repeat with a in argv", "-e", "set c to c & \" \" & quoted form of (a as text)", "-e", "end repeat",
                       "-e", "do shell script c with prompt \"Super App was installed by another account on this Mac. Enter an administrator password to update it.\" with administrator privileges",
                       "-e", "end run", Self.adminScript, app.path, dest.path, team, id, version]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        p.terminationHandler = { [weak self] p in
            DispatchQueue.main.async {
                guard p.terminationStatus == 0 else {
                    self?.installing = false
                    log("updates: administrator install cancelled or failed")
                    return HUD.show("Update Not Installed", symbol: "xmark.circle", detail: "Try again from the menu")
                }
                log("updates: installed as administrator, relaunching")
                let open = Process()
                open.executableURL = URL(fileURLWithPath: "/bin/sh")
                open.arguments = ["-c", "while kill -0 \"$0\" 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$1\"",
                                  "\(ProcessInfo.processInfo.processIdentifier)", dest.path]
                try? open.run()
                NSApp.terminate(nil)
            }
        }
        do { try p.run() } catch { installing = false; log("updates: could not ask for an administrator") }
    }
}

extension Notification.Name {
    static let updatesChanged = Notification.Name("SuperApp.updatesChanged")
}

@discardableResult
private func shell(_ tool: String, _ args: [String]) -> Bool {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: tool)
    p.arguments = args
    p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return false }
    p.waitUntilExit()
    return p.terminationStatus == 0
}

/// macOS writes crash reports to DiagnosticReports; surface new ones for Super App.
enum CrashReports {
    static let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports")

    static func unseen() -> [URL] {
        let seen = defaults.object(forKey: "Crash.seen") as? Date ?? .distantPast
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.creationDateKey])) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix("SuperApp") && $0.pathExtension == "ips" }
            .filter { ((try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast) > seen }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    static func showLatest() {
        if let f = unseen().first { NSWorkspace.shared.activateFileViewerSelecting([f]) }
        defaults.set(Date(), forKey: "Crash.seen")
    }
}
