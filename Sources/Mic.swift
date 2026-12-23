// System-wide microphone mute on a hotkey, plus a small on-screen HUD.
//
// Mutes the default input device with its hardware mute where available,
// otherwise by setting input volume to 0 (and restoring it). A newly selected
// input device (AirPods, headset) is muted too while mute is on.

import AppKit
import CoreAudio

/// Which devices Super App muted and how, so every one of them can be restored.
/// Value: saved input volume, or `hardwareMute` when the device's own mute switch was used.
struct MicBook: Codable {
    static let hardwareMute: Float = -1
    var entries: [String: Float] = [:]

    mutating func recordMuted(uid: String, savedVolume: Float?) {
        if entries[uid] == nil { entries[uid] = savedVolume ?? Self.hardwareMute }
    }
}

final class Mic {
    static let shared = Mic()

    /// True only while mute is actually in effect (set after a successful apply).
    private(set) var wantMuted = false
    var onChange: (() -> Void)?

    private let system = AudioObjectID(kAudioObjectSystemObject)

    private var book: MicBook {
        get { (defaults.data(forKey: "Mic.book")).flatMap { try? JSONDecoder().decode(MicBook.self, from: $0) } ?? MicBook() }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "Mic.book") }
    }

    init() {
        restoreAll(reason: "restored after an unclean exit", onlyIfFlagged: true)
        var addr = address(kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeGlobal)
        AudioObjectAddPropertyListenerBlock(system, &addr, .main) { [weak self] _, _ in
            guard let self else { return }
            log("mic: input device changed")
            if self.wantMuted { _ = self.muteCurrent() }
            else if !self.book.entries.isEmpty { self.restoreAll(reason: "restored a device that came back", onlyIfFlagged: false) }
            self.onChange?()
        }
    }

    // MARK: Public

    /// Toggles from what the user asked for, not the device state, so a failed mute never sticks.
    func toggle() { set(!wantMuted) }

    func set(_ mute: Bool) {
        let name = deviceName(device) ?? "microphone"
        let ok: Bool
        if mute {
            ok = muteCurrent()
            if ok { wantMuted = true; defaults.set(true, forKey: "Mic.muted") }
        } else {
            ok = restoreAll(reason: "unmuted", onlyIfFlagged: false)
            wantMuted = false
            defaults.set(false, forKey: "Mic.muted")
        }
        log("mic: \(mute ? "mute" : "unmute") \(ok ? "ok" : "FAILED")")
        HUD.show(ok ? (mute ? "Microphone Muted" : "Microphone On") : (mute ? "Could Not Mute" : "Could Not Unmute"),
                 symbol: mute && ok ? "mic.slash.fill" : "mic.fill", tint: mute && ok ? .systemRed : (ok ? nil : .systemOrange),
                 detail: ok ? name : "\(name) has no mute or volume control")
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

    /// Unmute everything Super App muted, so no mic is ever left silent after quitting.
    func releaseOnQuit() { if wantMuted || !book.entries.isEmpty { restoreAll(reason: "unmuted on quit", onlyIfFlagged: false) } }

    // MARK: Device control

    /// Mutes the current default input and records how, by device UID.
    private func muteCurrent() -> Bool {
        let d = device
        guard d != 0, let uid = deviceUID(d) else { return false }
        if settable(d, kAudioDevicePropertyMute) {
            guard setUInt(d, kAudioDevicePropertyMute, 1) else { return false }
            var b = book; b.recordMuted(uid: uid, savedVolume: nil); book = b
            return true
        }
        guard volumeSettable(d) else { return false }
        let current = volume(d) ?? 0
        var b = book; b.recordMuted(uid: uid, savedVolume: current > 0 ? current : nil); book = b
        return setVolume(d, 0)
    }

    /// Restores every device in the book that is present now; absent ones stay booked until they return.
    @discardableResult
    private func restoreAll(reason: String, onlyIfFlagged: Bool) -> Bool {
        if onlyIfFlagged && !defaults.bool(forKey: "Mic.muted") && book.entries.isEmpty { return true }
        var b = book
        var allOK = true
        for (uid, saved) in b.entries {
            guard let d = deviceID(forUID: uid) else { continue }
            let ok: Bool
            if saved == MicBook.hardwareMute { ok = setUInt(d, kAudioDevicePropertyMute, 0) }
            else if saved > 0 { ok = setVolume(d, saved) }
            else { ok = true }   // no saved level: leave the volume alone rather than invent one
            if ok { b.entries[uid] = nil } else { allOK = false }
        }
        book = b
        if onlyIfFlagged { defaults.set(false, forKey: "Mic.muted") }
        log("mic: \(reason)\(b.entries.isEmpty ? "" : ", \(b.entries.count) device(s) still away")")
        return allOK
    }

    // MARK: CoreAudio helpers

    private func address(_ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeInput,
                         _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: element)
    }

    private func deviceID(forUID uid: String) -> AudioDeviceID? {
        var addr = address(kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr else { return nil }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return nil }
        return ids.first { deviceUID($0) == uid }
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

    func volume(_ d: AudioDeviceID) -> Float32? {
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
    func deviceUID(_ d: AudioDeviceID) -> String? { string(d, kAudioDevicePropertyDeviceUID) }
}

// MARK: - HUD

/// Small printed card near the bottom of the screen under the cursor; fades out by itself.
/// Handheld Manual: paper, 2 pt ink outline, red only for a muted mic or a failure.
enum HUD {
    private static var panel: NSPanel?
    private static var hide: DispatchWorkItem?
    private static var generation = 0

    static func show(_ text: String, symbol: String, tint: NSColor? = nil, detail: String? = nil, duration: TimeInterval = 1.4) {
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
        row.orientation = .horizontal; row.alignment = .centerY; row.spacing = 14
        row.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(row)
        // Padding as explicit constraints: NSStackView edgeInsets were not honoured by fittingSize, so text sat on the outline.
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: card.topAnchor, constant: 16),
            row.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -16),
            row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 20),
            row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -24),
        ])
        let fit = row.fittingSize
        let size = NSSize(width: max(240, ceil(fit.width) + 44), height: max(60, ceil(fit.height) + 32))
        let m = NSEvent.mouseLocation
        guard let s = NSScreen.screens.first(where: { NSMouseInRect(m, $0.frame, false) }) ?? NSScreen.main ?? NSScreen.screens.first else { return }
        p.setFrame(NSRect(x: s.frame.midX - size.width / 2, y: s.visibleFrame.minY + 90, width: size.width, height: size.height), display: true)
        card.needsDisplay = true
        p.setAccessibilityLabel(([text, detail].compactMap { $0 }).joined(separator: ", "))
        NSAccessibility.post(element: p, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])

        hide?.cancel()
        generation += 1
        let gen = generation
        p.alphaValue = 1
        p.orderFrontRegardless()
        let w = DispatchWorkItem {
            // A newer HUD shown during the fade must not be hidden by this one's completion.
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; p.animator().alphaValue = 0 },
                                                 completionHandler: { if gen == generation { p.orderOut(nil) } })
        }
        hide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: w)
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

    // MARK: Level (sliders)

    private static var levelPanel: NSPanel?
    private static var levelHide: DispatchWorkItem?

    /// A level that follows a finger: updates in place and stays silent to VoiceOver until `announceLevel`.
    static func level(_ title: String, symbol: String, detail: String, level: Float) {
        let p = levelPanel ?? {
            let p = make()
            let v = LevelView(frame: p.contentView!.bounds)
            v.autoresizingMask = [.width, .height]
            p.contentView!.addSubview(v)
            return p
        }()
        levelPanel = p
        let v = p.contentView!.subviews[0] as! LevelView
        v.title = title; v.symbol = symbol; v.detail = detail; v.level = level
        if levelHide == nil {   // first update of a slide: place it, and clear any other card
            panel?.orderOut(nil)
            let m = NSEvent.mouseLocation
            guard let s = NSScreen.screens.first(where: { NSMouseInRect(m, $0.frame, false) }) ?? NSScreen.main ?? NSScreen.screens.first else { return }
            p.setFrame(NSRect(x: s.frame.midX - 150, y: s.visibleFrame.minY + 90, width: 300, height: 92), display: false)
            p.orderFrontRegardless()
        }
        p.alphaValue = 1
        v.needsDisplay = true
        levelHide?.cancel()
        let w = DispatchWorkItem { levelHide = nil; p.orderOut(nil) }
        levelHide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: w)
    }

    static func announceLevel(_ title: String, _ level: Float) {
        guard let p = levelPanel else { return }
        NSAccessibility.post(element: p, notification: .announcementRequested,
                             userInfo: [.announcement: "\(title) \(SliderMath.percent(level))", .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    static func renderLevel(_ title: String, symbol: String, detail: String, level l: Float, appearance: NSAppearance.Name, to url: URL) {
        level(title, symbol: symbol, detail: detail, level: l)
        guard let p = levelPanel, let v = p.contentView else { return }
        v.appearance = NSAppearance(named: appearance)
        v.layoutSubtreeIfNeeded(); v.display()
        if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
        v.appearance = nil
        levelHide?.cancel(); levelHide = nil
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
