// Global hotkeys via Carbon RegisterEventHotKey (no extra permission needed).
// Every hotkey has a stable id and a default; the user can rebind or clear it.

import AppKit
import Carbon.HIToolbox

struct KeyCombo: Equatable, Codable {
    var key: UInt32     // virtual key code
    var mods: UInt32    // Carbon modifier mask

    var label: String { modifierSymbols(mods) + keyName(key) }

    /// For NSMenuItem key equivalents.
    var menuKey: String { keyName(key).lowercased() }
    var menuMods: NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if mods & UInt32(cmdKey) != 0 { f.insert(.command) }
        if mods & UInt32(optionKey) != 0 { f.insert(.option) }
        if mods & UInt32(controlKey) != 0 { f.insert(.control) }
        if mods & UInt32(shiftKey) != 0 { f.insert(.shift) }
        return f
    }

    init(key: UInt32, mods: UInt32) { self.key = key; self.mods = mods }

    /// From a key-down event (used by the recorder). Needs at least one of ⌘ ⌥ ⌃.
    init?(event e: NSEvent) {
        let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var m: UInt32 = 0
        if f.contains(.command) { m |= UInt32(cmdKey) }
        if f.contains(.option) { m |= UInt32(optionKey) }
        if f.contains(.control) { m |= UInt32(controlKey) }
        if f.contains(.shift) { m |= UInt32(shiftKey) }
        guard m & UInt32(cmdKey | optionKey | controlKey) != 0 else { return nil }
        self.init(key: UInt32(e.keyCode), mods: m)
    }
}

/// ⌃⌥⇧⌘ in Apple's canonical order.
func modifierSymbols(_ m: UInt32) -> String {
    var s = ""
    if m & UInt32(controlKey) != 0 { s += "⌃" }
    if m & UInt32(optionKey) != 0 { s += "⌥" }
    if m & UInt32(shiftKey) != 0 { s += "⇧" }
    if m & UInt32(cmdKey) != 0 { s += "⌘" }
    return s
}

/// The character a key produces on the current layout, or its symbol.
func keyName(_ code: UInt32) -> String {
    let special: [UInt32: String] = [
        36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "⎋", 117: "⌦", 123: "←", 124: "→", 125: "↓", 126: "↑",
        115: "↖", 119: "↘", 116: "⇞", 121: "⇟", 122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]
    if let s = special[code] { return s }
    guard let src = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
          let raw = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return "#\(code)" }
    let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
    var dead: UInt32 = 0
    var chars = [UniChar](repeating: 0, count: 4)
    var len = 0
    let st = data.withUnsafeBytes { buf -> OSStatus in
        UCKeyTranslate(buf.bindMemory(to: UCKeyboardLayout.self).baseAddress, UInt16(code), UInt16(kUCKeyActionDisplay),
                       0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &len, &chars)
    }
    guard st == noErr, len > 0 else { return "#\(code)" }
    return String(utf16CodeUnits: chars, count: len).uppercased()
}

struct Hotkey {
    let id: String
    let defaultCombo: KeyCombo
    let title: String
    let module: Module
    let action: () -> Void

    /// nil = cleared by the user.
    var combo: KeyCombo? {
        guard let s = defaults.string(forKey: "Hotkey.\(id)") else { return defaultCombo }
        if s.isEmpty { return nil }
        let p = s.split(separator: ",").compactMap { UInt32($0) }
        return p.count == 2 ? KeyCombo(key: p[0], mods: p[1]) : defaultCombo
    }
    var label: String { combo?.label ?? "None" }
    var isDefault: Bool { combo == defaultCombo }

    func set(_ c: KeyCombo?) {
        if c == defaultCombo { defaults.removeObject(forKey: "Hotkey.\(id)") }
        else { defaults.set(c.map { "\($0.key),\($0.mods)" } ?? "", forKey: "Hotkey.\(id)") }
        syncHotkeys(force: true)
    }
}

private let cmdOpt = UInt32(cmdKey | optionKey)
private let cmdShift = UInt32(cmdKey | shiftKey)
private let ctrlOpt = UInt32(controlKey | optionKey)

/// Defaults from Rectangle Pro (⌥⌘) and CleanShot X (⌘⇧); Paste's default ⌘⇧V.
let hotkeys: [Hotkey] = [
    Hotkey(id: "win.almostMax", defaultCombo: .init(key: 8, mods: cmdOpt), title: "Almost Maximize", module: .windowKeys) { run(WindowAction.almostMaximize) },
    Hotkey(id: "win.left", defaultCombo: .init(key: 4, mods: cmdOpt), title: "Left Half (Again: ⅔, ⅓)", module: .windowKeys) { runCycling(.leftHalf) },
    Hotkey(id: "win.right", defaultCombo: .init(key: 37, mods: cmdOpt), title: "Right Half (Again: ⅔, ⅓)", module: .windowKeys) { runCycling(.rightHalf) },
    Hotkey(id: "win.firstThird", defaultCombo: .init(key: 38, mods: cmdOpt), title: "First Third", module: .windowKeys) { run(WindowAction.firstThird) },
    Hotkey(id: "win.lastThird", defaultCombo: .init(key: 40, mods: cmdOpt), title: "Last Third", module: .windowKeys) { run(WindowAction.lastThird) },
    Hotkey(id: "win.max", defaultCombo: .init(key: 46, mods: cmdOpt), title: "Maximize", module: .windowKeys) { run(WindowAction.maximize) },
    Hotkey(id: "win.tidy", defaultCombo: .init(key: 17, mods: cmdOpt), title: "Tidy All Windows", module: .windowKeys) { run(WindowAction.tidy) },
    Hotkey(id: "win.tile", defaultCombo: .init(key: 7, mods: cmdOpt), title: "Tile Front 4 (2×2)", module: .windowKeys) { run(WindowAction.tile2x2) },
    Hotkey(id: "win.nextDisplay", defaultCombo: .init(key: 124, mods: UInt32(controlKey | optionKey | cmdKey)), title: "Move to Next Display", module: .windowKeys) { run(WindowAction.nextDisplay) },
    Hotkey(id: "win.prevDisplay", defaultCombo: .init(key: 123, mods: UInt32(controlKey | optionKey | cmdKey)), title: "Move to Previous Display", module: .windowKeys) { run(WindowAction.previousDisplay) },
    Hotkey(id: "cap.screen", defaultCombo: .init(key: 20, mods: cmdShift), title: "Capture Screen", module: .screenshots) { run(Capture.fullscreen) },
    Hotkey(id: "cap.area", defaultCombo: .init(key: 21, mods: cmdShift), title: "Capture Area", module: .screenshots) { run(Capture.area) },
    Hotkey(id: "cap.toolbar", defaultCombo: .init(key: 23, mods: cmdShift), title: "Capture Toolbar (incl. Recording)", module: .screenshots) { run(Capture.allInOne) },
    Hotkey(id: "cap.pin", defaultCombo: .init(key: 35, mods: ctrlOpt), title: "Pin Area to Screen", module: .scan) { Pin.captureAndPin() },
    Hotkey(id: "scan.text", defaultCombo: .init(key: 18, mods: cmdShift), title: "Copy Text from Screen", module: .scan) { ScreenScan.run(.text) },
    Hotkey(id: "scan.qr", defaultCombo: .init(key: 19, mods: cmdShift), title: "Scan QR Code", module: .scan) { ScreenScan.run(.qr) },
    Hotkey(id: "clip.history", defaultCombo: .init(key: 9, mods: cmdShift), title: "Show Clipboard History", module: .clipboard) { ClipboardPicker.shared.show() },
    Hotkey(id: "shelf.toggle", defaultCombo: .init(key: 2, mods: ctrlOpt), title: "Show or Hide the Shelf", module: .shelf) { ShelfPanel.shared.toggle() },
    Hotkey(id: "selection.actions", defaultCombo: .init(key: 0, mods: ctrlOpt), title: "Actions on Selected Text", module: .selectionBar) { SelectionBar.shared.showForCurrentSelection() },
    Hotkey(id: "mic.toggle", defaultCombo: .init(key: 46, mods: ctrlOpt), title: "Toggle Microphone Mute", module: .mic) { Mic.shared.toggle() },
    Hotkey(id: "desk.bringHere", defaultCombo: .init(key: 17, mods: ctrlOpt), title: "Bring Trackpad Here", module: .desk) { DeskHandoff.shared.bringHere() },
    // Appended last: a hotkey's registration id is its index here.
    Hotkey(id: "monitor.toggle", defaultCombo: .init(key: 7, mods: cmdShift), title: "Show or Hide System Monitor", module: .monitor) { MonitorPanel.shared.toggle() },
]

func hotkey(_ id: String) -> Hotkey? { hotkeys.first { $0.id == id } }

/// Other enabled hotkeys already using this combo.
func conflicts(for hk: Hotkey) -> [Hotkey] {
    guard let c = hk.combo else { return [] }
    return hotkeys.filter { $0.id != hk.id && $0.combo == c && $0.module.isOn }
}

private var registered: [Int: EventHotKeyRef] = [:]
private var registeredCombos: [Int: KeyCombo] = [:]
private(set) var failedHotkeys: Set<String> = []
private var handlerInstalled = false

private func installHandler() {
    guard !handlerInstalled else { return }
    handlerInstalled = true
    var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
        var id = EventHotKeyID()
        GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                          nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
        let i = Int(id.id)
        if hotkeys.indices.contains(i), active(hotkeys[i].module), !Recorder.isRecording,
           !MenuHotkeys.firedRecently(hotkeys[i].id) {
            log("hotkey \(hotkeys[i].label) \(hotkeys[i].id)")
            hotkeys[i].action()
        }
        return noErr
    }, 1, &spec, nil, nil)
}

/// Register hotkeys for modules that are on; unregister the rest. `force` re-registers changed combos.
func syncHotkeys(force: Bool = false) {
    installHandler()
    // While the recorder listens every hotkey stays unregistered; it re-syncs when recording ends.
    if Recorder.isRecording { return }
    failedHotkeys = []
    for (i, hk) in hotkeys.enumerated() {
        let want = active(hk.module) ? hk.combo : nil
        if let ref = registered[i], registeredCombos[i] != want {
            UnregisterEventHotKey(ref)
            registered[i] = nil; registeredCombos[i] = nil
        }
        guard let c = want, registered[i] == nil else { continue }
        var ref: EventHotKeyRef?
        let st = RegisterEventHotKey(c.key, c.mods, EventHotKeyID(signature: 0x53555052 /* SUPR */, id: UInt32(i)),
                                     GetApplicationEventTarget(), 0, &ref)
        if st == noErr, let ref { registered[i] = ref; registeredCombos[i] = c }
        else { failedHotkeys.insert(hk.id); log("hotkey \(c.label) \(hk.id) register failed: \(st)") }
    }
    log("hotkeys registered: \(registered.keys.sorted().map { hotkeys[$0].label }.joined(separator: " "))")
    NotificationCenter.default.post(name: .hotkeysChanged, object: nil)
}

extension Notification.Name {
    static let hotkeysChanged = Notification.Name("SuperApp.hotkeysChanged")
}

/// While the settings recorder listens, global hotkeys must not fire.
enum Recorder { static var isRecording = false }

/// Unregister everything while the recorder listens, so the combo being typed reaches it.
func suspendHotkeys(_ on: Bool) {
    if on {
        Recorder.isRecording = true
        for (i, ref) in registered { UnregisterEventHotKey(ref); registeredCombos[i] = nil }
        registered.removeAll()
    } else {
        Recorder.isRecording = false
        syncHotkeys()
    }
}

// MARK: - While the menu-bar menu is open

/// AppKit's menu tracking holds keyboard events, so registered hotkeys do not fire while Super App's
/// own menu is open. Capture shortcuts are wanted most exactly then (to screenshot the menu), so a
/// key-down tap runs them while the menu is open.
enum MenuHotkeys {
    static let ids: Set<String> = ["cap.screen", "cap.area", "cap.toolbar", "cap.pin", "scan.text", "scan.qr"]
    private static var tap: CFMachPort?
    private static var source: CFRunLoopSource?
    private static var fired: [String: Double] = [:]

    /// The hotkey whose combo matches this key-down, if it is one of `ids` and its feature is on.
    static func match(keyCode: Int64, flags: CGEventFlags) -> Hotkey? {
        hotkeys.first { hk in
            guard ids.contains(hk.id), active(hk.module), let c = hk.combo else { return false }
            return matches(c, keyCode: keyCode, flags: flags)
        }
    }

    /// Pure: does a key-down (code + flags, extra flags such as caps lock ignored) equal this combo?
    static func matches(_ c: KeyCombo, keyCode: Int64, flags: CGEventFlags) -> Bool {
        guard Int64(c.key) == keyCode else { return false }
        var want: CGEventFlags = []
        let m = c.menuMods
        if m.contains(.command) { want.insert(.maskCommand) }
        if m.contains(.shift) { want.insert(.maskShift) }
        if m.contains(.option) { want.insert(.maskAlternate) }
        if m.contains(.control) { want.insert(.maskControl) }
        return want == flags.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl])
    }

    /// The registered hotkey can still arrive once the menu closes: drop that duplicate.
    static func firedRecently(_ id: String) -> Bool {
        guard let t = fired[id] else { return false }
        return ProcessInfo.processInfo.systemUptime - t < 1.5
    }

    static func start() {
        guard tap == nil, AXIsProcessTrusted() else { return }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: mask, callback: { _, type, event, _ in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let t = MenuHotkeys.tap { CGEvent.tapEnable(tap: t, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            guard type == .keyDown, event.getIntegerValueField(.keyboardEventAutorepeat) == 0,
                  let hk = MenuHotkeys.match(keyCode: event.getIntegerValueField(.keyboardEventKeycode), flags: event.flags)
            else { return Unmanaged.passUnretained(event) }
            MenuHotkeys.fired[hk.id] = ProcessInfo.processInfo.systemUptime
            log("hotkey \(hk.label) \(hk.id) (menu open)")
            hk.action()
            return nil
        }, userInfo: nil) else { return log("menu hotkeys: event tap unavailable") }
        tap = t
        source = CFMachPortCreateRunLoopSource(nil, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
    }

    static func stop() {
        if let t = tap { CGEvent.tapEnable(tap: t, enable: false) }
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        tap = nil; source = nil
    }
}
