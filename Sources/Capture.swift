// Screenshots, replacing the CleanShot X hotkeys. Uses the system `screencapture`
// tool and copies the result to the clipboard. Needs Screen Recording permission.

import AppKit

enum Capture: String, CaseIterable {
    case fullscreen = "Capture screen"
    case area = "Capture area (space = window)"
    case allInOne = "Capture toolbar (incl. recording)"

    var arguments: [String] {
        switch self {
        case .fullscreen: return ["-c", "-D", "\(displayIndexUnderCursor())"]
        case .area: return ["-i", "-c"]
        case .allInOne: return ["-i", "-U", "-c"]
        }
    }
}

/// 1-based `screencapture -D` index of the display under the cursor.
private func displayIndexUnderCursor() -> Int {
    var ids = [CGDirectDisplayID](repeating: 0, count: 16)
    var n: UInt32 = 0
    CGGetActiveDisplayList(16, &ids, &n)
    let m = NSEvent.mouseLocation
    guard let s = NSScreen.screens.first(where: { NSMouseInRect(m, $0.frame, false) }),
          let id = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
          let i = ids.prefix(Int(n)).firstIndex(of: id) else { return 1 }
    return i + 1
}

func run(_ capture: Capture) {
    let args = capture.arguments
    log("\(isDryRun ? "[dry] " : "")capture \(capture.rawValue): screencapture \(args.joined(separator: " "))")
    if isDryRun { return }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    p.arguments = args
    p.terminationHandler = { proc in
        if proc.terminationStatus != 0 { log("capture exited \(proc.terminationStatus)") }
    }
    do { try p.run() } catch { log("capture failed: \(error)") }
}
