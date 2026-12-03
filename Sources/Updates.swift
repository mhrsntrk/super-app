// Update check against GitHub Releases, and pointers to crash reports.
// The check reads one public JSON document; nothing is downloaded or installed automatically.

import AppKit

final class Updates {
    static let shared = Updates()
    static let repo = "mhrsntrk/super-app"

    var enabled: Bool {
        get { defaults.object(forKey: "Updates.check") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "Updates.check"); schedule() }
    }

    private(set) var available: (version: String, page: URL, dmg: URL?)?
    private var timer: Timer?
    var onChange: (() -> Void)?

    var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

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

    func check(userInitiated: Bool) {
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("SuperApp-UpdateCheck", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 15
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let self else { return }
            let doc = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let tag = (doc?["tag_name"] as? String)?.trimmingCharacters(in: CharacterSet(charactersIn: "v"))
            let page = (doc?["html_url"] as? String).flatMap(URL.init(string:))
            let dmg = ((doc?["assets"] as? [[String: Any]]) ?? []).first { ($0["name"] as? String)?.hasSuffix(".dmg") == true }
                .flatMap { $0["browser_download_url"] as? String }.flatMap(URL.init(string:))
            DispatchQueue.main.async {
                guard let tag, let page else {
                    if userInitiated { HUD.show("Could Not Check for Updates", symbol: "exclamationmark.triangle.fill", tint: .systemOrange) }
                    return
                }
                if Self.isNewer(tag, than: self.current) {
                    let isNew = self.available?.version != tag
                    self.available = (tag, page, dmg)
                    log("updates: \(tag) available")
                    if isNew || userInitiated { HUD.show("Super App \(tag) Available", symbol: "arrow.down.circle", detail: "Open the menu to download it") }
                } else {
                    self.available = nil
                    if userInitiated { HUD.show("Super App Is Up to Date", symbol: "checkmark.circle", detail: "Version \(self.current)") }
                }
                self.onChange?()
            }
        }.resume()
    }

    /// Opens the DMG download (or the release page) in the browser.
    func download() {
        guard let a = available else { return }
        NSWorkspace.shared.open(a.dmg ?? a.page)
    }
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
