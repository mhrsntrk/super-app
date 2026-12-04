// Super App: one lightweight menu-bar app for the bits of BetterTouchTool,
// Rectangle Pro and CleanShot X actually in use.

import AppKit
import ApplicationServices
import ServiceManagement
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let menu = NSMenu()
    let snapper = Snapper()

    func applicationDidFinishLaunching(_ note: Notification) {
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        item.button?.toolTip = "Super App"
        let firstRun = SetupWindow.shouldShowOnLaunch
        if !AXIsProcessTrusted(), !firstRun {   // on a first run the setup window asks instead
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
        }
        startDevices()
        watchDevices()
        KeepAwake.shared.onChange = { [weak self] in self?.updateIcon() }
        Mic.shared.onChange = { [weak self] in self?.updateIcon() }
        SettingsSync.shared.onApply = { [weak self] in self?.applyModules() }
        SettingsSync.shared.start()
        Updates.shared.onChange = { [weak self] in self?.updateIcon() }
        Updates.shared.schedule()
        if !CrashReports.unseen().isEmpty { log("crash report found from an earlier run") }
        CheatSheet.shared.start()
        SelectionBar.shared.start()
        Shaker.shared.start()
        _ = ShelfStore.shared
        _ = Layouts.shared
        applyModules()
        log("launched\(isDryRun ? " (dry run)" : "")")
        if CommandLine.arguments.contains("--selftest") { selfTest() }
        if let i = CommandLine.arguments.firstIndex(of: "--render-settings"), i + 1 < CommandLine.arguments.count {
            renderSettings(to: CommandLine.arguments[i + 1])
        }
        if let i = CommandLine.arguments.firstIndex(of: "--finish-capture"), i + 1 < CommandLine.arguments.count {
            // Runs the screenshot hand-off on an existing PNG (copied into the screenshots folder), for checking.
            let src = URL(fileURLWithPath: CommandLine.arguments[i + 1])
            let dst = screenshotsFolder.appendingPathComponent("Screenshot check.png")
            try? FileManager.default.createDirectory(at: screenshotsFolder, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: dst); try? FileManager.default.copyItem(at: src, to: dst)
            DispatchQueue.global().async { finishCapture(dst) }
        }
        if firstRun, !CommandLine.arguments.contains("--run-tests"), !CommandLine.arguments.contains(where: { $0.hasPrefix("--render") }) {
            SetupWindow.shared.show()
        }
        if let i = CommandLine.arguments.firstIndex(of: "--render-setup"), i + 1 < CommandLine.arguments.count {
            renderSetup(to: CommandLine.arguments[i + 1])
        }
        if CommandLine.arguments.contains("--open-setup") { SetupWindow.shared.show() }
        if CommandLine.arguments.contains("--open-settings") { SettingsWindow.shared.show() }
        if let i = CommandLine.arguments.firstIndex(of: "--test-shelf"), i + 1 < CommandLine.arguments.count {
            Task { await shelfSelfTest(renderTo: CommandLine.arguments[i + 1]) }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--render-panels"), i + 1 < CommandLine.arguments.count {
            let dir = CommandLine.arguments[i + 1]
            for dark in [false, true] {
                let sfx = dark ? "dark" : "light"
                ClipboardPicker.shared.renderPreview(to: URL(fileURLWithPath: "\(dir)/picker-\(sfx).png"))
                ClipboardPicker.shared.renderPreview(to: URL(fileURLWithPath: "\(dir)/picker-edit-\(sfx).png"))
                ClipboardPicker.shared.renderPreview(to: URL(fileURLWithPath: "\(dir)/picker-image-\(sfx).png"))
                QRResultPanel.renderPreview(to: URL(fileURLWithPath: "\(dir)/qr-\(sfx).png"), dark: dark)
                HUD.render("Microphone Muted", symbol: "mic.slash.fill", tint: .systemRed, detail: "MacBook Pro Microphone",
                           appearance: dark ? .darkAqua : .aqua, to: URL(fileURLWithPath: "\(dir)/hud-muted-\(sfx).png"))
                HUD.render("Microphone On", symbol: "mic.fill", tint: nil, detail: "MacBook Pro Microphone",
                           appearance: dark ? .darkAqua : .aqua, to: URL(fileURLWithPath: "\(dir)/hud-on-\(sfx).png"))
            }
            if let f = try? FileManager.default.contentsOfDirectory(atPath: "\(NSHomeDirectory())/Developer/super-app/docs/media").first(where: { $0.hasSuffix(".png") }),
               let d = FileManager.default.contents(atPath: "\(NSHomeDirectory())/Developer/super-app/docs/media/\(f)") {
                for a in [NSAppearance.Name.aqua, .darkAqua] { ScreenshotToast.shared.render(data: d, appearance: a, to: dir) }
            }
            log("rendered panels to \(dir)")
        }
        if CommandLine.arguments.contains("--test-mic") {
            // Mute, read back the device, unmute, read back: about one second of real mute.
            let m = Mic.shared
            log("testmic device: \(m.deviceDescription), muted=\(m.isMuted)")
            m.set(true)
            log("testmic after mute: muted=\(m.isMuted) wantMuted=\(m.wantMuted) flag=\(defaults.bool(forKey: "Mic.muted"))")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                m.set(false)
                log("testmic after unmute: muted=\(m.isMuted) wantMuted=\(m.wantMuted) flag=\(defaults.bool(forKey: "Mic.muted"))")
            }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--render-picker"), i + 1 < CommandLine.arguments.count {
            ClipboardPicker.shared.renderPreview(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
            log("rendered picker preview")
        }
    }

    /// Renders every settings page (light and dark) and the cheat sheet to PNGs in `dir`.
    func renderSetup(to dir: String) {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let saved = SetupModel.shared.step
        for step in SetupStep.allCases {
            SetupModel.shared.step = step
            for (suffix, a) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let host = NSHostingView(rootView: SetupRoot())
                host.frame = NSRect(x: 0, y: 0, width: 720, height: 660)
                let w = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                w.contentView = host
                host.appearance = NSAppearance(named: a)
                host.layoutSubtreeIfNeeded()
                guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/setup-\(step.rawValue + 1)-\(step.title)-\(suffix).png"))
            }
        }
        SetupModel.shared.step = saved
    }

    func renderSettings(to dir: String) {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        func snap(_ view: NSView, _ name: String, _ appearance: NSAppearance.Name) {
            view.appearance = NSAppearance(named: appearance)
            view.layoutSubtreeIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
        for page in SettingsPage.allCases {
            SettingsModel.shared.page = page
            for (suffix, a) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let host = NSHostingView(rootView: SettingsRoot())
                host.frame = NSRect(x: 0, y: 0, width: 880, height: 620)
                let w = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                w.contentView = host
                snap(host, "\(page.rawValue.replacingOccurrences(of: " ", with: "-").replacingOccurrences(of: "&", with: "and"))-\(suffix)", a)
            }
        }
        for (suffix, a) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let host = NSHostingView(rootView: CheatSheetCard())
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            let w = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            w.contentView = host
            snap(host, "cheatsheet-\(suffix)", a)
        }
        SettingsModel.shared.page = .shortcuts
        log("rendered settings to \(dir)")
    }

    /// Logs what every action would do, without changing anything.
    func selfTest() {
        for s in NSScreen.screens {
            log("selftest screen \(s.localizedName) cocoa=\(s.frame) visible=\(s.visibleFrame) ax-work=\(workArea(s))"
                + " windows=\(visibleWindows(on: s).count)")
            for a in WindowAction.allCases where a != .tidy && a != .tile2x2 {
                log("selftest   \(a.rawValue): \(target(a, area: workArea(s)))")
            }
            let fake = Array(repeating: AXUIElementCreateSystemWide(), count: 5)
            log("selftest   grid of 5: " + grid(fake, in: workArea(s)).map { "\($0.1)" }.joined(separator: " "))
        }
        // Force dry run for these, then put back exactly what was stored (not the --dry-run flag's value).
        let stored = defaults.object(forKey: "DryRun")
        isDryRun = true
        WindowAction.allCases.forEach { run($0) }
        Capture.allCases.forEach { run($0) }
        if let stored { defaults.set(stored, forKey: "DryRun") } else { defaults.removeObject(forKey: "DryRun") }

        // Clipboard capture rules, on a private pasteboard (the real one is untouched).
        let pb = NSPasteboard(name: .init("SuperApp.selftest"))
        func check(_ name: String, _ write: () -> Void) {
            pb.clearContents(); write()
            let c = capture(from: pb, app: "Test")
            log("selftest clipboard \(name): " + (c.map { "\($0.item.kind.rawValue) title=\"\($0.item.title)\" rtf=\($0.item.rtf != nil) app=\($0.item.app ?? "-")" } ?? "skipped"))
        }
        check("plain text") { pb.setString("  hello\nworld", forType: .string) }
        check("password (concealed)") { pb.setString("secret", forType: .string); pb.setData(Data(), forType: .init("org.nspasteboard.ConcealedType")) }
        check("transient") { pb.setString("x", forType: .string); pb.setData(Data(), forType: .init("org.nspasteboard.TransientType")) }
        check("rich text") { pb.writeObjects([NSAttributedString(string: "bold", attributes: [.font: NSFont.boldSystemFont(ofSize: 12)])]) }
        check("image") { pb.writeObjects([NSImage(size: NSSize(width: 40, height: 20), flipped: false) { r in NSColor.red.setFill(); r.fill(); return true }]) }
        check("file") { pb.writeObjects([URL(fileURLWithPath: "/Applications/Safari.app") as NSURL]) }
        check("whitespace only") { pb.setString("   \n ", forType: .string) }
        check("from iPhone (Universal Clipboard)") { pb.setString("https://example.com/from-phone", forType: .string); pb.setData(Data(), forType: .init(remoteClipboardType)) }
        pb.releaseGlobally()

        // Colour formatting on known colours, including a Display P3 input.
        let samples: [(String, NSColor)] = [
            ("sRGB red", NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)),
            ("sRGB #336699", NSColor(srgbRed: 0.2, green: 0.4, blue: 0.6, alpha: 1)),
            ("P3 pure red", NSColor(displayP3Red: 1, green: 0, blue: 0, alpha: 1)),
            ("P3 mid grey", NSColor(displayP3Red: 0.5, green: 0.5, blue: 0.5, alpha: 1)),
        ]
        for (n, c) in samples {
            log("selftest colour \(n): " + ColorFormat.allCases.map { $0.string(c) }.joined(separator: " | "))
        }

        // Transforms and QR payload decoding.
        let sdjwt = "eyJhbGciOiJFUzI1NiIsInR5cCI6ImRjK3NkLWp3dCJ9.eyJpc3MiOiJodHRwczovL2lzc3Vlci5leGFtcGxlIiwiX3NkIjpbImFiYyJdfQ.c2ln~WyJzYWx0MSIsImdpdmVuX25hbWUiLCJBbGV4Il0~"
        log("selftest transform sd-jwt: " + (decodeJWTString(sdjwt)?.replacingOccurrences(of: "\n", with: " ") ?? "FAILED"))
        log("selftest transform strip: " + (Transform.stripTracking.apply("see https://ex.com/a?id=7&utm_source=x&fbclid=y now") ?? "unchanged"))
        log("selftest transform applicable to JSON: " + Transform.applicable(to: "{\"b\":1,\"a\":[1,2]}").map(\.rawValue).joined(separator: ", "))
        let vp = decodePayload("openid4vp://?client_id=x509_san_dns%3Averifier.example&request_uri=https%3A%2F%2Fverifier.example%2Freq%2F42")
        log("selftest qr openid4vp: \(vp.kind) " + vp.fields.map { "\($0.0)=\($0.1)" }.joined(separator: " "))
        let offer = decodePayload("openid-credential-offer://?credential_offer=%7B%22credential_issuer%22%3A%22https%3A%2F%2Fissuer.example%22%7D")
        log("selftest qr offer: \(offer.kind) " + offer.fields.map { "\($0.0)=\($0.1.replacingOccurrences(of: "\n", with: " "))" }.joined(separator: " "))
        log("selftest hotkeys: " + hotkeys.map { "\($0.id)=\($0.label)" }.joined(separator: " "))
        log("selftest layouts key: \(Layouts.shared.currentKey)")
        log("selftest sync: icloud=\(SettingsSync.shared.iCloudDriveAvailable) file=\(SettingsSync.shared.fileURL.path)")

        // Keep Awake: on now, off after 8 s (check `pmset -g assertions` in between).
        KeepAwake.shared.start(for: 60)
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { KeepAwake.shared.stop() }
    }

    func applicationWillTerminate(_ notification: Notification) { Mic.shared.releaseOnQuit() }

    func applyModules() {
        syncHotkeys()
        if active(.snapping) { snapper.start() } else { snapper.stop() }
        Clipboard.shared.sync()
        Layouts.shared.sync()
        ScrollGuard.start()   // idempotent; picks up Accessibility granted after launch
        ShelfStore.shared.relocateIfNeeded()
        updateIcon()
    }

    /// Solid pixel badge = live, outlined badge = dry run, dimmed = paused,
    /// pixel dot in the corner = Keep Awake is on.
    func updateIcon() {
        var img = NSImage(named: (isDryRun ? "MenuIconDry" : "MenuIcon") + (KeepAwake.shared.isOn ? "Awake" : ""))
        img?.isTemplate = true
        // Muted microphone: the badge turns red, readable on light and dark bars.
        if Mic.shared.wantMuted, let base = img {
            img = NSImage(size: base.size, flipped: false) { r in
                base.draw(in: r)
                NSColor.systemRed.set()
                r.fill(using: .sourceAtop)
                return true
            }
        }
        img?.accessibilityDescription = Mic.shared.wantMuted ? "Super App, microphone muted" : "Super App"
        item.button?.image = img
        item.button?.appearsDisabled = !isEnabled
        item.button?.toolTip = "Super App" + (KeepAwake.shared.isOn ? ", Keep Awake: \(KeepAwake.shared.statusText)" : "")
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        // Status
        menu.addItem(.sectionHeader(title: "Super App"))
        let status: (String, String) = !isEnabled ? ("Paused", "pause.circle")
            : isDryRun ? ("Dry run: gestures and shortcuts are only logged", "eye")
            : ("Live", "bolt.fill")
        menu.addItem(info(status.0, symbol: status.1))
        if Mic.shared.wantMuted {
            let m = action("Microphone Muted. Click to Unmute", #selector(toggleMic), symbol: "mic.slash.fill")
            menu.addItem(m)
        }
        if !AXIsProcessTrusted() {
            menu.addItem(action("Grant Accessibility…", #selector(openAccessibility), symbol: "exclamationmark.triangle"))
        }
        if Module.screenshots.isOn && !CGPreflightScreenCaptureAccess() {
            menu.addItem(action("Grant Screen Recording…", #selector(requestScreen), symbol: "exclamationmark.triangle"))
        }

        // Input
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "Input"))
        menu.addItem(moduleItem(.gestures, symbol: "hand.draw", build: gesturesMenu))

        // Windows
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "Windows"))
        menu.addItem(moduleItem(.windowKeys, symbol: "rectangle.split.2x1", build: { self.hotkeyMenu(.windowKeys, into: $0) }))
        menu.addItem(moduleItem(.snapping, symbol: "rectangle.inset.filled.and.cursorarrow", build: snapMenu))
        menu.addItem(moduleItem(.layouts, symbol: "rectangle.3.group", build: layoutsMenu))

        // Capture
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "Capture"))
        menu.addItem(moduleItem(.screenshots, symbol: "camera.viewfinder", build: { self.hotkeyMenu(.screenshots, into: $0) }))
        menu.addItem(moduleItem(.scan, symbol: "qrcode.viewfinder", build: { self.hotkeyMenu(.scan, into: $0) }))
        menu.addItem(moduleItem(.clipboard, symbol: "list.clipboard", build: clipboardMenu))

        // Utilities
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "Utilities"))
        let shelf = action("Drag Shelf", #selector(toggleShelf), symbol: "tray.full")
        if let c = hotkey("shelf.toggle")?.combo { shelf.keyEquivalent = c.menuKey; shelf.keyEquivalentModifierMask = c.menuMods }
        shelf.isEnabled = Module.shelf.isOn
        menu.addItem(shelf)
        menu.addItem(micItem())
        menu.addItem(keepAwakeItem())
        menu.addItem(colorItem())

        // Mode
        menu.addItem(.separator())
        let dry = action("Dry Run", #selector(toggleDryRun), symbol: "eye")
        dry.state = isDryRun ? .on : .off
        menu.addItem(dry)
        menu.addItem(action(isEnabled ? "Pause Super App" : "Resume Super App", #selector(toggleEnabled),
                            symbol: isEnabled ? "pause" : "play"))

        // App
        menu.addItem(.separator())
        menu.addItem(action("Settings…", #selector(openSettings), symbol: "gearshape", key: ","))
        menu.addItem(action("Setup Guide…", #selector(openSetup), symbol: "checklist", key: ""))
        let more = NSMenuItem(title: "Quick Settings", action: nil, keyEquivalent: "")
        more.submenu = settingsMenu()
        menu.addItem(more)
        if let a = Updates.shared.available {
            menu.addItem(action("Download Super App \(a.version)…", #selector(downloadUpdate), symbol: "arrow.down.circle"))
        } else {
            menu.addItem(action("Check for Updates…", #selector(checkUpdates)))
        }
        if !CrashReports.unseen().isEmpty {
            menu.addItem(action("Super App Quit Unexpectedly. Show Report", #selector(showCrash), symbol: "exclamationmark.triangle"))
        }
        menu.addItem(action("About Super App", #selector(about)))
        menu.addItem(action("Quit Super App", #selector(NSApplication.terminate(_:)), key: "q", target: NSApp))
    }

    /// A module row: checkmark shows on/off, submenu holds the switch and its contents.
    private func moduleItem(_ m: Module, symbol: String, build: (NSMenu) -> Void) -> NSMenuItem {
        let it = NSMenuItem(title: m.rawValue, action: nil, keyEquivalent: "")
        it.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        it.state = m.isOn ? .on : .off
        let sub = NSMenu()
        sub.autoenablesItems = false
        let toggle = action(m.isOn ? "Turn Off" : "Turn On", #selector(toggleModule(_:)))
        toggle.representedObject = m.rawValue
        sub.addItem(toggle)
        if let note = m.replaces {
            sub.addItem(info(note, symbol: "info.circle", small: true))
        }
        sub.addItem(.separator())
        build(sub)
        it.submenu = sub
        return it
    }

    private func gesturesMenu(_ sub: NSMenu) {
        for (title, prefix) in [("Trackpad", "Trackpad: "), ("Magic Mouse", "Mouse: ")] {
            sub.addItem(.sectionHeader(title: title))
            for g in Gesture.allCases where g.rawValue.hasPrefix(prefix) {
                let name = g.rawValue.dropFirst(prefix.count).capitalizedFirst
                sub.addItem(info("\(name)  →  \(gestureOutput(g)?.label ?? "")"))
            }
        }
        sub.addItem(.separator())
        let devs = deviceInfo.map { $0.isMouse ? "Magic Mouse" : "Trackpad" }
        sub.addItem(info("Connected: \(devs.isEmpty ? "none" : devs.joined(separator: ", "))", small: true))
        sub.addItem(info("\(touchFrames) touch frames received", small: true))
    }

    private func hotkeyMenu(_ m: Module, into sub: NSMenu) {
        for (i, hk) in hotkeys.enumerated() where hk.module == m {
            let it = action(hk.title, #selector(runHotkey(_:)))
            it.tag = i
            if let c = hk.combo { it.keyEquivalent = c.menuKey; it.keyEquivalentModifierMask = c.menuMods }
            sub.addItem(it)
        }
    }

    private func clipboardMenu(_ sub: NSMenu) {
        if let hk = hotkeys.firstIndex(where: { $0.module == .clipboard }) {
            let it = action(hotkeys[hk].title, #selector(runHotkey(_:)))
            it.tag = hk
            if let c = hotkeys[hk].combo { it.keyEquivalent = c.menuKey; it.keyEquivalentModifierMask = c.menuMods }
            it.isEnabled = Module.clipboard.isOn
            sub.addItem(it)
        }
        let list = Clipboard.shared.ordered()
        let pinned = list.filter(\.pinned).prefix(5), recent = list.filter { !$0.pinned }.prefix(8)
        for (title, group) in [("Pinned", Array(pinned)), ("Recent", Array(recent))] where !group.isEmpty {
            sub.addItem(.separator())
            sub.addItem(.sectionHeader(title: title))
            for c in group {
                let t = c.title.count > 48 ? String(c.title.prefix(47)) + "…" : c.title
                let it = action(t, #selector(copyClip(_:)))
                it.representedObject = c.id.uuidString
                it.toolTip = "Click to copy"
                sub.addItem(it)
            }
        }
        sub.addItem(.separator())
        sub.addItem(info("\(Clipboard.shared.items.count) items · images and text, stored on this Mac only", small: true))
        let edit = action("Edit Current Clipboard…", #selector(editClipboard))
        edit.isEnabled = active(.clipboard) && !Clipboard.shared.items.isEmpty
        sub.addItem(edit)
        sub.addItem(action("Restore Last Original Image", #selector(restoreOriginal)))
        sub.addItem(action("Clear History (Keeps Pinned)", #selector(clearClipboard)))
    }

    private func micItem() -> NSMenuItem {
        let mic = Mic.shared
        let it = NSMenuItem(title: "Microphone", action: nil, keyEquivalent: "")
        it.image = NSImage(systemSymbolName: mic.wantMuted ? "mic.slash.fill" : "mic", accessibilityDescription: nil)
        it.state = mic.wantMuted ? .on : .off
        let sub = NSMenu()
        sub.autoenablesItems = false
        let t = action(mic.wantMuted ? "Unmute" : "Mute", #selector(toggleMic))
        if let c = hotkey("mic.toggle")?.combo { t.keyEquivalent = c.menuKey; t.keyEquivalentModifierMask = c.menuMods }
        sub.addItem(t)
        sub.addItem(info(mic.deviceDescription, symbol: "waveform", small: true))
        sub.addItem(.separator())
        let sc = action("Shortcut \(hotkey("mic.toggle")?.label ?? "") Works Everywhere", #selector(toggleModule(_:)))
        sc.representedObject = Module.mic.rawValue
        sc.state = Module.mic.isOn ? .on : .off
        sub.addItem(sc)
        sub.addItem(info("Mutes every app. New headsets are muted too while on.", small: true))
        it.submenu = sub
        return it
    }

    private func keepAwakeItem() -> NSMenuItem {
        let ka = KeepAwake.shared
        let it = NSMenuItem(title: "Keep Awake", action: nil, keyEquivalent: "")
        it.image = NSImage(systemSymbolName: ka.isOn ? "cup.and.heat.waves.fill" : "cup.and.saucer", accessibilityDescription: nil)
        it.state = ka.isOn ? .on : .off
        let sub = NSMenu()
        sub.autoenablesItems = false
        sub.addItem(info(ka.statusText, symbol: ka.isOn ? "bolt.fill" : "moon.zzz"))
        sub.addItem(.separator())
        if ka.isOn { sub.addItem(action("Turn Off", #selector(awakeOff))) }
        sub.addItem(.sectionHeader(title: ka.isOn ? "Change to" : "Turn On For"))
        for (i, d) in KeepAwake.durations.enumerated() {
            let title = d.1 == KeepAwake.defaultDuration ? "\(d.0) (Default)" : d.0
            let a = action(title, #selector(awakeFor(_:)))
            a.tag = i
            sub.addItem(a)
        }
        sub.addItem(.separator())
        let disp = action("Keep Display On Too", #selector(toggleAwakeDisplay))
        disp.state = ka.keepDisplayOn ? .on : .off
        sub.addItem(disp)
        sub.addItem(info("Blocks idle sleep, so Tailscale and downloads keep running.", small: true))
        sub.addItem(info("Closing the lid without an external display still sleeps.", small: true))
        it.submenu = sub
        return it
    }

    private func colorItem() -> NSMenuItem {
        let cp = ColorPicker.shared
        let it = NSMenuItem(title: "Colour Picker", action: nil, keyEquivalent: "")
        it.image = NSImage(systemSymbolName: "eyedropper", accessibilityDescription: nil)
        let sub = NSMenu()
        sub.autoenablesItems = false
        sub.addItem(action("Pick Colour from Screen", #selector(pickColor), symbol: "eyedropper.halffull"))
        if !cp.recent.isEmpty {
            sub.addItem(.separator())
            sub.addItem(.sectionHeader(title: "Recent"))
            for hex in cp.recent {
                guard let c = cp.color(hex: hex) else { continue }
                let a = action(cp.format.string(c), #selector(copyColor(_:)))
                a.image = cp.swatch(c)
                a.representedObject = hex
                sub.addItem(a)
            }
        }
        sub.addItem(.separator())
        sub.addItem(.sectionHeader(title: "Copy As"))
        for f in ColorFormat.allCases {
            let a = action(f.rawValue, #selector(setColorFormat(_:)))
            a.representedObject = f.rawValue
            a.state = cp.format == f ? .on : .off
            sub.addItem(a)
        }
        it.submenu = sub
        return it
    }

    private func layoutsMenu(_ sub: NSMenu) {
        let l = Layouts.shared
        sub.addItem(.sectionHeader(title: "This Display Setup"))
        sub.addItem(info(l.shortName(l.currentKey), symbol: "display.2", small: true))
        if let cur = l.currentLayout {
            sub.addItem(info("\(cur.windows.count) windows \(cur.pinned ? "saved" : "remembered") \(cur.savedAt.formatted(.relative(presentation: .named)))", small: true))
        } else {
            sub.addItem(info("No layout yet", small: true))
        }
        sub.addItem(action("Save Layout Now", #selector(saveLayout)))
        let r = action("Restore Layout", #selector(restoreLayout)); r.isEnabled = l.currentLayout != nil
        sub.addItem(r)
        let auto = action("Remember Automatically", #selector(toggleAutoRemember))
        auto.state = l.autoRemember ? .on : .off
        sub.addItem(auto)
        let others = l.allSetups.filter { $0.0 != l.currentKey }
        if !others.isEmpty {
            sub.addItem(.separator())
            sub.addItem(.sectionHeader(title: "Other Setups"))
            for (k, v) in others { sub.addItem(info("\(l.shortName(k)) · \(v.windows.count) windows", small: true)) }
        }
        sub.addItem(.separator())
        sub.addItem(info("Restores when this setup reconnects.", small: true))
    }

    private func snapMenu(_ sub: NSMenu) {
        sub.addItem(info("Drag a window to the left edge  →  Left half"))
        sub.addItem(info("Drag a window to the top edge  →  Maximize"))
        sub.addItem(info("Drag a window to the right edge  →  Right half"))
    }

    private func settingsMenu() -> NSMenu {
        let sub = NSMenu()
        sub.autoenablesItems = false
        let sync = SettingsSync.shared
        let syncItem = action("Sync Settings via iCloud", #selector(toggleSync))
        syncItem.state = sync.isEnabled ? .on : .off
        sub.addItem(syncItem)
        let syncStatus = !sync.isEnabled ? "Off" : sync.lastError ?? (sync.lastSynced.map {
            "Synced \($0.formatted(.relative(presentation: .named)))\(sync.lastSource.map { " · \($0)" } ?? "")" } ?? "Waiting for iCloud Drive")
        sub.addItem(info(syncStatus, small: true))
        sub.addItem(.separator())
        let upd = action("Check for Updates Daily", #selector(toggleUpdates))
        upd.state = Updates.shared.enabled ? .on : .off
        sub.addItem(upd)
        let login = action("Launch at Login", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        sub.addItem(login)
        sub.addItem(.separator())
        sub.addItem(.sectionHeader(title: "Permissions"))
        let ax = AXIsProcessTrusted(), sc = CGPreflightScreenCaptureAccess()
        let axItem = action("Accessibility: \(ax ? "granted" : "not granted")", #selector(openAccessibility))
        axItem.state = ax ? .on : .off
        sub.addItem(axItem)
        let scItem = action("Screen Recording: \(sc ? "granted" : "not granted")", #selector(requestScreen))
        scItem.state = sc ? .on : .off
        sub.addItem(scItem)
        sub.addItem(.separator())
        sub.addItem(.sectionHeader(title: "Troubleshooting"))
        sub.addItem(action("Rescan Devices", #selector(rescan)))
        sub.addItem(action("Open Log", #selector(openLog)))
        return sub
    }

    private func info(_ title: String, symbol: String? = nil, small: Bool = false) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        it.isEnabled = false
        if let symbol { it.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        if small {
            it.attributedTitle = NSAttributedString(string: title, attributes: [
                .font: NSFont.menuFont(ofSize: NSFont.smallSystemFontSize),
                .foregroundColor: NSColor.secondaryLabelColor])
        }
        return it
    }

    private func action(_ title: String, _ sel: Selector, symbol: String? = nil, key: String = "",
                        target: AnyObject? = nil) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        it.target = target ?? self
        if let symbol { it.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        return it
    }

    // MARK: - Actions

    @objc func toggleModule(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let m = Module(rawValue: raw) else { return }
        m.isOn.toggle()
        log("module \(m.rawValue): \(m.isOn ? "on" : "off")")
        applyModules()
    }
    @objc func runHotkey(_ sender: NSMenuItem) {
        // Run after the menu closes, so the target window has focus again.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { hotkeys[sender.tag].action() }
    }
    @objc func copyClip(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let c = Clipboard.shared.items.first(where: { $0.id.uuidString == id }) else { return }
        Clipboard.shared.copy(c)
    }
    @objc func toggleMic() { Mic.shared.toggle() }
    @objc func toggleShelf() { ShelfPanel.shared.toggle() }
    @objc func checkUpdates() { Updates.shared.check(userInitiated: true) }
    @objc func toggleUpdates() { Updates.shared.enabled.toggle() }
    @objc func downloadUpdate() { Updates.shared.download() }
    @objc func showCrash() { CrashReports.showLatest() }
    @objc func pinArea() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { Pin.captureAndPin() } }
    @objc func restoreOriginal() { ImageShrink.restoreLastOriginal() }
    @objc func editClipboard() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { ClipboardPicker.shared.showEditingNewest() } }
    @objc func openSettings() { SettingsWindow.shared.show() }
    @objc func openSetup() { SetupModel.shared.step = .welcome; SetupWindow.shared.show() }
    @objc func saveLayout() { Layouts.shared.save(pinned: true) }
    @objc func restoreLayout() { Layouts.shared.restore() }
    @objc func toggleAutoRemember() { Layouts.shared.autoRemember.toggle() }
    @objc func toggleSync() { SettingsSync.shared.isEnabled.toggle() }
    @objc func clearClipboard() { Clipboard.shared.clear() }
    @objc func awakeFor(_ sender: NSMenuItem) { KeepAwake.shared.start(for: KeepAwake.durations[sender.tag].1) }
    @objc func awakeOff() { KeepAwake.shared.stop() }
    @objc func toggleAwakeDisplay() { KeepAwake.shared.keepDisplayOn.toggle() }
    @objc func pickColor() { ColorPicker.shared.pick() }
    @objc func copyColor(_ sender: NSMenuItem) { (sender.representedObject as? String).map(ColorPicker.shared.copy(hex:)) }
    @objc func setColorFormat(_ sender: NSMenuItem) {
        if let f = (sender.representedObject as? String).flatMap(ColorFormat.init) { ColorPicker.shared.format = f }
    }
    @objc func toggleEnabled() { isEnabled.toggle(); applyModules() }
    @objc func toggleDryRun() { isDryRun.toggle(); applyModules() }
    @objc func rescan() { startDevices() }
    @objc func openLog() { NSWorkspace.shared.open(logURL) }
    @objc func about() {
        bringAppToFront()
        NSApp.orderFrontStandardAboutPanel(nil)
    }
    @objc func openAccessibility() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    @objc func requestScreen() {
        if !CGRequestScreenCaptureAccess() {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        }
    }
    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch { log("launch at login failed: \(error)") }
    }
}

extension Substring {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// Settings from before the bundle ID changed (com.mhrsntrk.swipes → com.mhrsntrk.superapp) move over once.
func migrateDefaultsFromOldBundleID() {
    guard !defaults.bool(forKey: "Migrated.fromSwipes"), let old = UserDefaults(suiteName: "com.mhrsntrk.swipes") else { return }
    var moved = 0
    for (k, v) in old.dictionaryRepresentation() where defaults.object(forKey: k) == nil {
        // Only our own keys; the suite also returns global ones.
        guard k.contains(".") || ["Enabled", "DryRun"].contains(k), !k.hasPrefix("NS"), !k.hasPrefix("Apple"), !k.hasPrefix("com.apple") else { continue }
        defaults.set(v, forKey: k); moved += 1
    }
    defaults.set(true, forKey: "Migrated.fromSwipes")
    if moved > 0 { log("migrated \(moved) setting(s) from the old bundle ID") }
}

let app = NSApplication.shared

if CommandLine.arguments.contains("--run-tests") {
    // Headless test run: no menu-bar item, no monitors, no real data. Exit code = failures > 0.
    logEnabled = false
    app.setActivationPolicy(.prohibited)
    Task { @MainActor in
        let code = await TestRunner.run()
        exit(code)
    }
    app.run()
}

migrateDefaultsFromOldBundleID()
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
