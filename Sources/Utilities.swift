// Keep Awake (replacing Lungo) and a screen colour picker.

import AppKit
import IOKit.pwr_mgt

// MARK: - Keep Awake

/// Unlike Lungo, which holds only a display-sleep assertion, this also blocks
/// system idle sleep, so network connections and background jobs keep running.
/// It cannot stop sleep when the lid closes without an external display.
final class KeepAwake {
    static let shared = KeepAwake()

    static let durations: [(String, TimeInterval?)] = [
        ("15 Minutes", 15 * 60), ("30 Minutes", 30 * 60), ("1 Hour", 3600), ("2 Hours", 7200),
        ("4 Hours", 4 * 3600), ("8 Hours", 8 * 3600), ("Until Turned Off", nil),
    ]
    /// Lungo's saved default.
    static let defaultDuration: TimeInterval = 4 * 3600

    private(set) var until: Date?          // nil = off; .distantFuture = indefinitely
    private var assertions: [IOPMAssertionID] = []
    private var timer: Timer?
    var onChange: (() -> Void)?

    var isOn: Bool { until != nil }

    var keepDisplayOn: Bool {
        get { defaults.object(forKey: "KeepAwake.display") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "KeepAwake.display"); if let u = until { start(until: u) } }
    }

    init() {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil,
                                                          queue: .main) { [weak self] _ in self?.check() }
    }

    func start(for duration: TimeInterval?) {
        start(until: duration.map { Date().addingTimeInterval($0) } ?? .distantFuture)
    }

    private func start(until end: Date) {
        release()
        var types = [kIOPMAssertionTypePreventUserIdleSystemSleep]
        if keepDisplayOn { types.append(kIOPMAssertionTypePreventUserIdleDisplaySleep) }
        for t in types {
            var id: IOPMAssertionID = 0
            let r = IOPMAssertionCreateWithName(t as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                "Super App: Keep Awake" as CFString, &id)
            if r == kIOReturnSuccess { assertions.append(id) } else { log("keep awake: assertion \(t) failed \(r)") }
        }
        until = end
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in self?.check() }
        log("keep awake: on \(end == .distantFuture ? "until turned off" : "until \(end)"), display \(keepDisplayOn ? "on" : "may sleep")")
        onChange?()
    }

    func stop() {
        guard isOn else { return }
        release()
        until = nil
        timer?.invalidate(); timer = nil
        log("keep awake: off")
        onChange?()
    }

    /// Wall-clock check, so time spent asleep still counts.
    private func check() {
        if let u = until, Date() >= u { stop() }
    }

    private func release() {
        assertions.forEach { IOPMAssertionRelease($0) }
        assertions.removeAll()
    }

    var statusText: String {
        guard let u = until else { return "Off" }
        if u == .distantFuture { return "On until turned off" }
        let left = max(0, u.timeIntervalSinceNow)
        let f = DateComponentsFormatter()
        f.allowedUnits = left >= 3600 ? [.hour, .minute] : [.minute]
        f.unitsStyle = .abbreviated
        return "On until \(u.formatted(date: .omitted, time: .shortened)) (\(f.string(from: left) ?? "") left)"
    }
}

// MARK: - Colour picker

enum ColorFormat: String, CaseIterable {
    case hex = "HEX", rgb = "rgb()", hsl = "hsl()", swiftUI = "SwiftUI"

    func string(_ c: NSColor) -> String {
        let s = srgb(c)
        let (r, g, b) = (s.r, s.g, s.b)
        switch self {
        case .hex: return hexString(c)
        case .rgb: return "rgb(\(Int((r * 255).rounded())), \(Int((g * 255).rounded())), \(Int((b * 255).rounded())))"
        case .hsl:
            let mx = max(r, g, b), mn = min(r, g, b), l = (mx + mn) / 2, d = mx - mn
            var h: CGFloat = 0, sat: CGFloat = 0
            if d > 0 {
                sat = d / (1 - abs(2 * l - 1))
                h = mx == r ? ((g - b) / d).truncatingRemainder(dividingBy: 6) : mx == g ? (b - r) / d + 2 : (r - g) / d + 4
                h *= 60; if h < 0 { h += 360 }
            }
            return "hsl(\(Int(h.rounded())), \(Int((sat * 100).rounded()))%, \(Int((l * 100).rounded()))%)"
        case .swiftUI:
            return String(format: "Color(red: %.3f, green: %.3f, blue: %.3f)", r, g, b)
        }
    }
}

/// Components in sRGB, clamped. Screens here are P3, so raw components would be wrong.
func srgb(_ c: NSColor) -> (r: CGFloat, g: CGFloat, b: CGFloat) {
    let s = c.usingColorSpace(.sRGB) ?? c.usingColorSpace(.extendedSRGB) ?? c
    func cl(_ v: CGFloat) -> CGFloat { min(1, max(0, v)) }
    return (cl(s.redComponent), cl(s.greenComponent), cl(s.blueComponent))
}

func hexString(_ c: NSColor) -> String {
    let s = srgb(c)
    return String(format: "#%02X%02X%02X", Int((s.r * 255).rounded()), Int((s.g * 255).rounded()), Int((s.b * 255).rounded()))
}

final class ColorPicker {
    static let shared = ColorPicker()
    private let sampler = NSColorSampler()

    var format: ColorFormat {
        get { ColorFormat(rawValue: defaults.string(forKey: "Color.format") ?? "") ?? .hex }
        set { defaults.set(newValue.rawValue, forKey: "Color.format") }
    }

    /// Recent colours as sRGB hex, newest first.
    var recent: [String] {
        get { defaults.stringArray(forKey: "Color.recent") ?? [] }
        set { defaults.set(Array(newValue.prefix(8)), forKey: "Color.recent") }
    }

    func pick() {
        sampler.show { [weak self] c in
            guard let self, let c else { return }
            let hex = hexString(c)
            self.recent = [hex] + self.recent.filter { $0 != hex }
            self.copy(c)
        }
    }

    func copy(_ c: NSColor) {
        let text = format.string(c)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        log("colour: copied \(text)")
    }

    func copy(hex: String) {
        if let c = color(hex: hex) { copy(c) }
    }

    func color(hex: String) -> NSColor? {
        guard hex.count == 7, let v = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat(v >> 16 & 0xff) / 255, green: CGFloat(v >> 8 & 0xff) / 255,
                       blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }

    /// Small rounded swatch for menu items.
    func swatch(_ c: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 14, height: 14), flipped: false) { r in
            let p = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3)
            c.setFill(); p.fill()
            NSColor.separatorColor.setStroke(); p.stroke()
            return true
        }
    }
}
