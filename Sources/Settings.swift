import Foundation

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

    /// Window and screenshot modules start off: Rectangle Pro and CleanShot X
    /// own those hotkeys until they are quit.
    var defaultOn: Bool { [.gestures, .mic, .scan, .cheatSheet, .shrinkImages, .selectionBar, .shelf].contains(self) }

    /// Shown inside the module's submenu.
    var replaces: String? {
        switch self {
        case .gestures: return "Replaces BetterTouchTool. Turn its gestures off."
        case .windowKeys, .snapping: return "Replaces Rectangle Pro. Quit it before turning on."
        case .screenshots: return "Replaces CleanShot X. Quit it before turning on."
        case .clipboard: return "Replaces Paste. Quit it before turning on."
        case .mic, .scan, .cheatSheet, .selectionBar: return nil
        case .shrinkImages: return "Replaces Clop and Squash for copied images."
        case .shelf: return "Replaces Yoink, Dropover, Archiver and PDF Squeezer."
        case .layouts: return "Moves windows when displays change. Rectangle Pro does not do this."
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

// MARK: - Log

let logURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Logs/SuperApp.log")
private let logQueue = DispatchQueue(label: "swipes.log")
private let stamp = ISO8601DateFormatter()

func log(_ msg: String) {
    let line = "\(stamp.string(from: Date())) \(msg)\n"
    logQueue.async {
        if let h = try? FileHandle(forWritingTo: logURL) {
            h.seekToEndOfFile()
            h.write(line.data(using: .utf8)!)
            try? h.close()
        } else {
            try? line.write(to: logURL, atomically: true, encoding: .utf8)
        }
    }
}
