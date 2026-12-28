import AppKit

// MARK: - Modules and settings

enum Module: String, CaseIterable {
    case gestures = "Gestures"
    case windowKeys = "Window shortcuts"
    case snapping = "Edge snapping"
    case screenshots = "Screenshots"
    case clipboard = "Clipboard History"
    case mic = "Mic Mute Shortcut"
    case scan = "Text & QR Capture"
    case layouts = "Display Layouts"
    case cheatSheet = "Cheat Sheet"
    case shrinkImages = "Shrink Copied Images"
    case selectionBar = "Selection Actions"
    case shelf = "Drag Shelf"
    case desk = "Desk Handoff"
    case monitor = "System Monitor"
    case sliders = "Trackpad Sliders"
    case pill = "Hide Protection Override Pill"

    /// Window and screenshot modules start off: Rectangle Pro and CleanShot X
    /// own those hotkeys until they are quit.
    var defaultOn: Bool { [.gestures, .mic, .scan, .cheatSheet, .shrinkImages, .selectionBar, .shelf, .monitor].contains(self) }

    /// Shown inside the module's submenu.
    var replaces: String? {
        switch self {
        case .gestures: return "Replaces BetterTouchTool. Turn its gestures off."
        case .windowKeys, .snapping: return "Replaces Rectangle Pro. Quit it before turning on."
        case .screenshots: return "Replaces CleanShot X. Quit it before turning on."
        case .clipboard: return "Replaces Paste. Quit it before turning on."
        case .mic, .scan, .cheatSheet, .selectionBar, .sliders, .pill: return nil
        case .shrinkImages: return "Replaces Clop and Squash for copied images."
        case .shelf: return "Replaces Yoink, Dropover, Archiver and PDF Squeezer."
        case .layouts: return "Moves windows when displays change. Rectangle Pro does not do this."
        case .desk: return "Moves your Bluetooth trackpad, mouse and headphones to the Mac the desk monitor is on."
        case .monitor: return "Replaces iStat Menus for a look at CPU, GPU, memory, network and disk."
        }
    }

    var isOn: Bool {
        get { defaults.object(forKey: "Module.\(rawValue)") as? Bool ?? defaultOn }
        nonmutating set { defaults.set(newValue, forKey: "Module.\(rawValue)") }
    }
}

let defaults = UserDefaults.standard

/// Master switch.
var isEnabled: Bool {
    get { defaults.object(forKey: "Enabled") as? Bool ?? true }
    set { defaults.set(newValue, forKey: "Enabled") }
}

/// Dry run: gestures, shortcuts, the clipboard's automatic ⌘V and automatic image
/// shrinking are logged instead of performed. Explicit menu actions (Keep Awake, Pick Colour) always run. On by default.
var isDryRun: Bool {
    get { CommandLine.arguments.contains("--dry-run") || (defaults.object(forKey: "DryRun") as? Bool ?? true) }
    set { defaults.set(newValue, forKey: "DryRun") }
}

func active(_ m: Module) -> Bool { isEnabled && m.isOn }

/// The screen under a point, or any screen; nil only when no display is attached.
func screen(at p: NSPoint) -> NSScreen? {
    NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens.first
}

// MARK: - Log

let logURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Logs/SuperApp.log")
private let logQueue = DispatchQueue(label: "swipes.log")
private let stamp = ISO8601DateFormatter()

/// Off in `--run-tests`, so tests never write to the user's log.
var logEnabled = true

func log(_ msg: String) {
    guard logEnabled else { return }
    let line = "\(stamp.string(from: Date())) \(msg)\n"
    logQueue.async {
        // Rotate at 1 MB: keep one previous file.
        if let size = try? logURL.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 1_000_000 {
            let old = logURL.deletingPathExtension().appendingPathExtension("1.log")
            try? FileManager.default.removeItem(at: old)
            try? FileManager.default.moveItem(at: logURL, to: old)
        }
        if let h = try? FileHandle(forWritingTo: logURL) {
            h.seekToEndOfFile()
            h.write(line.data(using: .utf8)!)
            try? h.close()
        } else {
            try? line.write(to: logURL, atomically: true, encoding: .utf8)
        }
    }
}

/// Waits for queued log lines to be written; call before `exit`.
func flushLog() { logQueue.sync {} }

/// Bring Super App's windows forward. The cooperative `NSApp.activate()` is refused when the
/// frontmost app has not yielded (always the case from a menu-bar app), which left windows behind.
@available(macOS, deprecated: 14.0)
private func forceActivate() { NSApp.activate(ignoringOtherApps: true) }

func bringAppToFront() {
    forceActivate()
}
