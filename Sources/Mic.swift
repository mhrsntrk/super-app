// System-wide microphone mute on a hotkey, plus a small on-screen HUD.
//
// Mutes the default input device with its hardware mute where available,
// otherwise by setting input volume to 0 (and restoring it). A newly selected
// input device (AirPods, headset) is muted too while mute is on.

import AppKit
import CoreAudio

final class Mic {
    static let shared = Mic()

    /// What the user asked for. The device state follows this.
    private(set) var wantMuted = false
    var onChange: (() -> Void)?

    private let system = AudioObjectID(kAudioObjectSystemObject)

    init() {
        restoreAfterCrash()
        var addr = address(kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeGlobal)
        AudioObjectAddPropertyListenerBlock(system, &addr, .main) { [weak self] _, _ in
            guard let self else { return }
            log("mic: input device is now \(self.deviceName(self.device) ?? "?")")
            if self.wantMuted { self.apply(true) }
            self.onChange?()
        }
    }

    // MARK: Public

    func toggle() { set(!isMuted) }

    func set(_ mute: Bool) {
        wantMuted = mute
        let ok = apply(mute)
        defaults.set(mute, forKey: "Mic.muted")
        let name = deviceName(device) ?? "microphone"
        log("mic: \(mute ? "muted" : "unmuted") \(name)\(ok ? "" : " (FAILED)")")
        HUD.show(ok ? (mute ? "Microphone Muted" : "Microphone On") : "Could Not Change Microphone",
                 symbol: mute ? "mic.slash.fill" : "mic.fill", tint: mute && ok ? .systemRed : nil,
                 detail: name)
        onChange?()
    }

    /// Actual state of the current input device.
    var isMuted: Bool {
        let d = device
        if let m = getUInt(d, kAudioDevicePropertyMute), m == 1 { return true }
        if let v = volume(d), v == 0 { return true }
        return false
    }

    var device: AudioDeviceID {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = address(kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeGlobal)
        AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &id)
        return id
    }

    var deviceDescription: String {
        let d = device
        guard d != 0 else { return "No input device" }
        let how = settable(d, kAudioDevicePropertyMute) ? "hardware mute"
            : volumeSettable(d) ? "volume to zero" : "cannot be muted"
        return "\(deviceName(d) ?? "Unknown input") · \(how)"
    }

    /// Unmute on quit, so the mic is never left silently muted.
    func releaseOnQuit() { if wantMuted { apply(false); defaults.set(false, forKey: "Mic.muted") } }

    // MARK: Device control

    @discardableResult
    private func apply(_ mute: Bool) -> Bool {
        let d = device
        guard d != 0 else { return false }
        if settable(d, kAudioDevicePropertyMute) {
            return setUInt(d, kAudioDevicePropertyMute, mute ? 1 : 0)
        }
        guard volumeSettable(d), let uid = deviceUID(d) else { return false }
        let key = "Mic.savedVolume.\(uid)"
        if mute {
            if let v = volume(d), v > 0 { defaults.set(Double(v), forKey: key) }
            return setVolume(d, 0)
        } else {
            let v = Float32(defaults.object(forKey: key) as? Double ?? 0.75)
            defaults.removeObject(forKey: key)
            return setVolume(d, v)
        }
    }

    /// If the app died while muted, put the mic back.
    private func restoreAfterCrash() {
        guard defaults.bool(forKey: "Mic.muted") else { return }
        apply(false)
        defaults.set(false, forKey: "Mic.muted")
        log("mic: restored after an unclean exit")
    }

    // MARK: CoreAudio helpers

    private func address(_ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeInput,
                         _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: element)
    }

    private func settable(_ d: AudioDeviceID, _ sel: AudioObjectPropertySelector, element: UInt32 = kAudioObjectPropertyElementMain) -> Bool {
        var addr = address(sel, kAudioDevicePropertyScopeInput, element)
        guard AudioObjectHasProperty(d, &addr) else { return false }
        var ok: DarwinBoolean = false
        return AudioObjectIsPropertySettable(d, &addr, &ok) == noErr && ok.boolValue
    }

    private func getUInt(_ d: AudioDeviceID, _ sel: AudioObjectPropertySelector) -> UInt32? {
        var addr = address(sel)
        guard AudioObjectHasProperty(d, &addr) else { return nil }
        var v: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(d, &addr, 0, nil, &size, &v) == noErr ? v : nil
    }

    private func setUInt(_ d: AudioDeviceID, _ sel: AudioObjectPropertySelector, _ v: UInt32) -> Bool {
        var addr = address(sel), value = v
        return AudioObjectSetPropertyData(d, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
    }

    /// Volume lives on the main element on some devices, per channel on others.
    private var volumeElements: [UInt32] { [kAudioObjectPropertyElementMain, 1, 2] }

    private func volumeSettable(_ d: AudioDeviceID) -> Bool {
        volumeElements.contains { settable(d, kAudioDevicePropertyVolumeScalar, element: $0) }
    }

    private func volume(_ d: AudioDeviceID) -> Float32? {
        for e in volumeElements {
            var addr = address(kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeInput, e)
            guard AudioObjectHasProperty(d, &addr) else { continue }
            var v: Float32 = 0, size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(d, &addr, 0, nil, &size, &v) == noErr { return v }
        }
        return nil
    }

    private func setVolume(_ d: AudioDeviceID, _ v: Float32) -> Bool {
        var any = false
        for e in volumeElements where settable(d, kAudioDevicePropertyVolumeScalar, element: e) {
            var addr = address(kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeInput, e), value = v
            if AudioObjectSetPropertyData(d, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &value) == noErr { any = true }
        }
        return any
    }

    private func string(_ d: AudioDeviceID, _ sel: AudioObjectPropertySelector) -> String? {
        var addr = address(sel, kAudioObjectPropertyScopeGlobal)
        var v: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(d, &addr, 0, nil, &size, &v) == noErr, let s = v?.takeRetainedValue() else { return nil }
        return s as String
    }

    func deviceName(_ d: AudioDeviceID) -> String? { string(d, kAudioObjectPropertyName) }
    private func deviceUID(_ d: AudioDeviceID) -> String? { string(d, kAudioDevicePropertyDeviceUID) }
}

// MARK: - HUD

/// Small printed card near the bottom of the screen under the cursor; fades out by itself.
/// Handheld Manual: paper, 2 pt ink outline, red only for a muted mic or a failure.
enum HUD {
    private static var panel: NSPanel?
    private static var hide: DispatchWorkItem?

    static func show(_ text: String, symbol: String, tint: NSColor? = nil, detail: String? = nil) {
        let p = panel ?? make()
        panel = p
        let card = p.contentView as! InkPanelView
        card.subviews.forEach { $0.removeFromSuperview() }

        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!)
        icon.symbolConfiguration = .init(pointSize: 20, weight: .semibold)
        icon.contentTintColor = tint == nil ? InkNS.ink : InkNS.marker
        let title = NSTextField(labelWithString: text)
        title.font = .systemFont(ofSize: 15, weight: .bold)
        title.textColor = InkNS.ink
        let sub = NSTextField(labelWithString: detail ?? "")
        sub.font = .systemFont(ofSize: 12); sub.textColor = InkNS.soft
        let texts = NSStackView(views: detail == nil ? [title] : [title, sub])
        texts.orientation = .vertical; texts.alignment = .leading; texts.spacing = 2
        let row = NSStackView(views: [icon, texts])
        row.spacing = 12; row.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 12, right: 28)
        row.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(row)
        NSLayoutConstraint.activate([row.topAnchor.constraint(equalTo: card.topAnchor), row.bottomAnchor.constraint(equalTo: card.bottomAnchor),
                                     row.leadingAnchor.constraint(equalTo: card.leadingAnchor), row.trailingAnchor.constraint(equalTo: card.trailingAnchor)])
        card.layoutSubtreeIfNeeded()
        let fit = row.fittingSize
        let size = NSSize(width: ceil(fit.width) + 8, height: ceil(fit.height))
        let m = NSEvent.mouseLocation
        let s = NSScreen.screens.first { NSMouseInRect(m, $0.frame, false) } ?? NSScreen.main!
        p.setFrame(NSRect(x: s.frame.midX - size.width / 2, y: s.visibleFrame.minY + 90, width: size.width, height: size.height), display: true)
        card.needsDisplay = true
        p.setAccessibilityLabel(([text, detail].compactMap { $0 }).joined(separator: ", "))
        NSAccessibility.post(element: p, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])

        hide?.cancel()
        p.alphaValue = 1
        p.orderFrontRegardless()
        let w = DispatchWorkItem {
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; p.animator().alphaValue = 0 }, completionHandler: { p.orderOut(nil) })
        }
        hide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: w)
    }

    /// Draws a HUD card to a PNG (for checking the look).
    static func render(_ text: String, symbol: String, tint: NSColor?, detail: String?, appearance: NSAppearance.Name, to url: URL) {
        show(text, symbol: symbol, tint: tint, detail: detail)
        guard let p = panel, let v = p.contentView else { return }
        v.appearance = NSAppearance(named: appearance)
        v.layoutSubtreeIfNeeded(); v.display()
        if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
        v.appearance = nil
        p.orderOut(nil)
    }

    private static func make() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.level = .statusBar
        p.ignoresMouseEvents = true
        p.hasShadow = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.contentView = InkPanelView(fill: InkNS.paper, stroke: InkNS.ink, lineWidth: 2, radius: 8)
        return p
    }
}
