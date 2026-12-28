// `--run-tests`: a small, self-contained test runner. Prints one line per check and exits
// non-zero on any failure, so CI can run the built binary. Never touches the user's
// clipboard, shelf, settings file or iCloud Drive: everything runs on private pasteboards,
// temp folders and in-memory values.

import AppKit
import Carbon.HIToolbox
import ImageIO
import PDFKit
import UniformTypeIdentifiers

@MainActor
enum TestRunner {
    private static var failures = 0
    private static var passes = 0

    static func check(_ name: String, _ ok: @autoclosure () -> Bool, _ detail: @autoclosure () -> String = "") {
        if ok() { passes += 1; print("  ok   \(name)") }
        else { failures += 1; print("  FAIL \(name) \(detail())") }
    }

    static func section(_ s: String) { print("\n\(s)") }

    static func run() async -> Int32 {
        print("Super App tests")
        transforms()
        payloads()
        captureRules()
        shrinking()
        syncMerge()
        syncObserver()
        screenshotNames()
        menuHotkeys()
        updater()
        windowsMath()
        loginSession()
        gestureRecognizer()
        trackpadSliders()
        await shelfActions()
        pillTests()
        pillIconTests()
        extraTests()
        monitorTests()
        print("\n\(passes) passed, \(failures) failed")
        return failures == 0 ? 0 : 1
    }

    // MARK: Updater

    static func updater() {
        section("Updater")
        let doc: [String: Any] = ["tag_name": "v1.10", "html_url": "https://github.com/mhrsntrk/super-app/releases/tag/v1.10", "body": "Notes",
                                  "assets": [["name": "checksums.txt", "browser_download_url": "https://example.com/c.txt"],
                                             ["name": "Super-App-1.10.dmg", "browser_download_url": "https://example.com/Super-App-1.10.dmg"]]]
        let r = Updates.parse(doc)
        check("release parses, v prefix dropped", r?.version == "1.10")
        check("the DMG asset is picked, not the first asset", r?.dmg?.lastPathComponent == "Super-App-1.10.dmg")
        check("no tag means no release", Updates.parse(["html_url": "https://example.com"]) == nil)
        check("1.10 is newer than 1.9", Updates.isNewer("1.10", than: "1.9") && !Updates.isNewer("1.9", than: "1.10"))
        // An app signed by someone else (Apple) must never pass as ours.
        let calc = URL(fileURLWithPath: "/System/Applications/Calculator.app")
        check("an app from another signer is refused", !Updates.isTrusted(calc, team: "H5CZC3MTXP"))
        // The swap script, in temp folders: success replaces, a failed copy rolls back.
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("superapp-swap-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let dest = root.appendingPathComponent("Apps/Super App.app"), new = root.appendingPathComponent("Staged/1.0/Super App.app")
        try? fm.createDirectory(at: dest, withIntermediateDirectories: true)
        try? fm.createDirectory(at: new, withIntermediateDirectories: true)
        try? "old".write(to: dest.appendingPathComponent("v"), atomically: true, encoding: .utf8)
        try? "new".write(to: new.appendingPathComponent("v"), atomically: true, encoding: .utf8)
        func swap(_ newPath: String) {
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", Updates.installScript, "999999", newPath, dest.path, "0"]   // pid already gone
            try? p.run(); p.waitUntilExit()
        }
        swap(new.path)
        check("update swap installs the new app", (try? String(contentsOf: dest.appendingPathComponent("v"), encoding: .utf8)) == "new")
        check("update swap leaves no backup behind", !fm.fileExists(atPath: dest.path + ".updating"))
        swap(root.appendingPathComponent("missing/Super App.app").path)
        check("a failed update keeps the installed app", (try? String(contentsOf: dest.appendingPathComponent("v"), encoding: .utf8)) == "new")
        // The administrator version checks its own copy, so an unsigned app never replaces the installed one.
        let fake = root.appendingPathComponent("Fake/Super App.app")
        try? fm.createDirectory(at: fake, withIntermediateDirectories: true)
        let admin = Process(); admin.executableURL = URL(fileURLWithPath: "/bin/sh")
        admin.arguments = ["-c", Updates.adminScript, fake.path, dest.path, "H5CZC3MTXP", "com.mhrsntrk.superapp", "1.0"]
        admin.standardError = FileHandle.nullDevice
        try? admin.run(); admin.waitUntilExit()
        check("administrator swap refuses an app from another signer", admin.terminationStatus == 2
              && (try? String(contentsOf: dest.appendingPathComponent("v"), encoding: .utf8)) == "new"
              && (try? fm.contentsOfDirectory(atPath: dest.deletingLastPathComponent().path)) == ["Super App.app"])
        // Group write is added only where admins can already replace the app.
        func shared(_ mode: String, _ group: String) -> Bool {
            let dir = root.appendingPathComponent("share-\(group)-\(mode)"), app = dir.appendingPathComponent("A.app")
            try? fm.createDirectory(at: app, withIntermediateDirectories: true)
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", "chmod 755 \"$0\"; chgrp \(group) \"$1\"; chmod \(mode) \"$1\"\n" + Updates.shareWithAdmins + "\nshare \"$1\" \"$0\"", app.path, dir.path]
            try? p.run(); p.waitUntilExit()
            let m = (try? fm.attributesOfItem(atPath: app.path))?[.posixPermissions] as? Int ?? 0
            return m & 0o020 != 0
        }
        check("app stays closed to the group outside admin folders", !shared("755", "admin") && !shared("775", "staff"))
        if getgrouplistContainsAdmin() { check("admins share the app in an admin folder", shared("775", "admin")) }
        check("a missing app is refused", !Updates.isTrusted(URL(fileURLWithPath: "/nonexistent/X.app"), team: "H5CZC3MTXP"))
    }

    // MARK: Hotkeys while the menu is open

    static func menuHotkeys() {
        section("Hotkeys while the menu is open")
        let shot = KeyCombo(key: 20, mods: UInt32(cmdKey | shiftKey))   // ⇧⌘3
        check("⇧⌘3 matches", MenuHotkeys.matches(shot, keyCode: 20, flags: [.maskCommand, .maskShift]))
        check("caps lock does not stop a match", MenuHotkeys.matches(shot, keyCode: 20, flags: [.maskCommand, .maskShift, .maskAlphaShift]))
        check("⌘3 alone does not match ⇧⌘3", !MenuHotkeys.matches(shot, keyCode: 20, flags: [.maskCommand]))
        check("⌥⇧⌘3 does not match ⇧⌘3", !MenuHotkeys.matches(shot, keyCode: 20, flags: [.maskCommand, .maskShift, .maskAlternate]))
        check("another key does not match", !MenuHotkeys.matches(shot, keyCode: 21, flags: [.maskCommand, .maskShift]))
        check("capture shortcuts are the ones handled", MenuHotkeys.ids.isSuperset(of: ["cap.screen", "cap.area", "cap.toolbar"]))
    }

    // MARK: Screenshot save names

    static func screenshotNames() {
        section("Screenshot save names")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("superapp-test-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = ScreenshotToast.freeName(in: dir, base: "Shot", ext: "png")
        check("first save keeps the name", a.lastPathComponent == "Shot.png")
        FileManager.default.createFile(atPath: a.path, contents: Data())
        let b = ScreenshotToast.freeName(in: dir, base: "Shot", ext: "png")
        check("second save never overwrites", b.lastPathComponent == "Shot 2.png", b.lastPathComponent)

        // The card's blurred backdrop keeps the thumbnail's size, so it fills the card like the image.
        let img = NSImage(size: NSSize(width: 64, height: 40), flipped: false) { r in
            NSColor.systemRed.setFill(); r.fill(); return true
        }
        let blur = ScreenshotToast.blurred(img)
        check("toast backdrop is made", blur != nil)
        check("toast backdrop keeps the thumbnail size", blur?.size == img.size, "\(String(describing: blur?.size))")

        section("Desk Handoff")
        check("losing the monitor releases before sleep",
              DeskPolicy.beforeSleep(monitorPresent: false, hasDevice: true, dryRun: false) == .release)
        check("night-time sleep at the desk keeps the trackpad",
              DeskPolicy.beforeSleep(monitorPresent: true, hasDevice: true, dryRun: false) == .nothing)
        check("dry run only logs the release",
              DeskPolicy.beforeSleep(monitorPresent: false, hasDevice: true, dryRun: true) == .logOnly)
        check("no trackpad chosen, nothing happens",
              DeskPolicy.beforeSleep(monitorPresent: false, hasDevice: false, dryRun: false) == .nothing)
        let now = Date()
        check("claim retries inside the window", DeskPolicy.shouldRetry(now: now, deadline: now.addingTimeInterval(1)))
        check("claim stops after the window", !DeskPolicy.shouldRetry(now: now, deadline: now.addingTimeInterval(-1)))
        check("Bluetooth address with dashes is valid", BTAddress.isValid("34-b1-eb-ed-3b-0e"))
        check("Bluetooth address with colons is valid", BTAddress.isValid("34:B1:EB:ED:3B:0E"))
        check("a short or non-hex address is refused", !BTAddress.isValid("34-b1-eb") && !BTAddress.isValid("zz-b1-eb-ed-3b-0e"))
        check("addresses normalise to lower case with dashes", BTAddress.normalized("34:B1:EB:ED:3B:0E") == "34-b1-eb-ed-3b-0e")
        check("Desk Handoff HUD symbols exist", ["hand.tap", "checkmark.circle", "exclamationmark.triangle"].allSatisfy {
            NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil })
        check("Desk Handoff is off by default", !Module.desk.defaultOn)
        check("Desk Handoff has a settings page in Features", SettingsPage.groups.contains { $0.0 == "Features" && $0.1.contains(.desk) })
        check("Desk Handoff copy has no em-dash", !(Module.desk.replaces ?? "").contains("\u{2014}"))
        check("BT classes: trackpad peripheral, headphones audio", BTMajor.peripheral == 5 && BTMajor.audio == 4)
        check("Headphone retry window matches the trackpad's", DeskPolicy.claimWindow == 45)
        check("Mouse leaves to the other channel", DeskPolicy.otherChannel(here: 1) == 2 && DeskPolicy.otherChannel(here: 2) == 1 && DeskPolicy.otherChannel(here: nil) == 2)
        check("Desk devices and mouse channel stay per Mac (not synced)", !SettingsSync.shared.isSynced("Desk.mouseHere") && !SettingsSync.shared.isSynced("Desk.device") && !SettingsSync.shared.isSynced("Desk.mouseLeaveTo"))
        check("Desk Handoff on/off syncs", SettingsSync.shared.isSynced("Module.Desk Handoff"))
        check("Leaving waits out a USB blip, but less than sleep takes", DeskPolicy.leaveDebounce >= 1 && DeskPolicy.leaveDebounce < 5)
        check("Logitech id parses", LogiHost.parse("046d:b042").map { $0 == (0x046d, 0xb042) } == true && LogiHost.parse("nope") == nil)
        check("Bring Trackpad Here has a shortcut that clashes with nothing",
              hotkey("desk.bringHere").map { hk in !hotkeys.contains { $0.id != hk.id && $0.combo == hk.combo } } == true)
    }

    // MARK: Sync observer

    /// Regression: stamping a change wrote to the same defaults, re-posted the change
    /// notification and recursed until the stack overflowed (every toggle crashed).
    static func syncObserver() {
        section("Sync observer")
        let suite = "superapp.tests.\(UUID().uuidString)"
        guard let store = UserDefaults(suiteName: suite) else { return check("private defaults suite", false) }
        defer { store.removePersistentDomain(forName: suite) }
        let sync = SettingsSync(store: store)
        sync.observeChanges()
        store.set(true, forKey: "Module.gestures")
        check("toggling a synced key returns (no recursion)", true)
        check("change is stamped", sync.changeTimes["Module.gestures"] != nil)
        store.removeObject(forKey: "Module.gestures")
        check("reset keeps a tombstone stamp", sync.changeTimes["Module.gestures"] != nil)
        store.set("x", forKey: "Unsynced.key")
        check("unsynced keys are not stamped", sync.changeTimes["Unsynced.key"] == nil)
        NotificationCenter.default.removeObserver(sync)
    }

    // MARK: Transforms

    static func transforms() {
        section("Transforms")
        let jwt = "eyJhbGciOiJFUzI1NiJ9.eyJpc3MiOiJodHRwczovL2lzc3Vlci5leGFtcGxlIn0.c2ln"
        check("JWT decodes", decodeJWTString(jwt)?.contains("issuer.example") == true)
        let sd = jwt + "~WyJzYWx0MSIsImdpdmVuX25hbWUiLCJBbGV4Il0~"
        check("SD-JWT disclosure decodes", decodeJWTString(sd)?.contains("given_name") == true)
        // Regression: an empty-array disclosure (base64url "W10") used to crash.
        check("SD-JWT with empty disclosure does not crash", decodeJWTString(jwt + "~W10~") != nil)
        check("SD-JWT with one-element disclosure does not crash", decodeJWTString(jwt + "~WyJ4Il0~") != nil)
        check("looksLikeJWT rejects prose", !looksLikeJWT("hello world"))
        check("strip tracking", Transform.stripTracking.apply("see https://ex.com/a?id=7&utm_source=x&fbclid=y now") == "see https://ex.com/a?id=7 now")
        check("pretty JSON sorts keys", Transform.prettyJSON.apply("{\"b\":1,\"a\":2}")?.hasPrefix("{\n  \"a\"") == true)
        check("base64 decode", Transform.base64Decode.apply("aGVsbG8") == "hello")
        check("no-op transform returns nil", Transform.trim.apply("x") == nil)
    }

    static func payloads() {
        section("QR payloads")
        let vp = decodePayload("openid4vp://?client_id=x509_san_dns%3Averifier.example&request_uri=https%3A%2F%2Fv.example%2Fr")
        check("OpenID4VP kind", vp.kind == "OpenID4VP presentation request")
        check("OpenID4VP client_id decoded", vp.fields.contains { $0.0 == "client_id" && $0.1 == "x509_san_dns:verifier.example" })
        let offer = decodePayload("openid-credential-offer://?credential_offer=%7B%22credential_issuer%22%3A%22https%3A%2F%2Fi.example%22%7D")
        check("credential offer pretty-printed", offer.fields.first?.1.contains("\"credential_issuer\"") == true)
        check("plain text kind", decodePayload("just words").kind == "Text")
    }

    // MARK: Clipboard capture rules

    static func captureRules() {
        section("Clipboard capture")
        let pb = NSPasteboard(name: .init("SuperApp.tests.\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }
        func cap(_ write: () -> Void) -> Captured? { pb.clearContents(); write(); return capture(from: pb, app: "Test") }
        check("plain text captured", cap { pb.setString("hello", forType: .string) }?.item.kind == .text)
        check("concealed skipped", cap { pb.setString("pw", forType: .string); pb.setData(Data(), forType: .init("org.nspasteboard.ConcealedType")) } == nil)
        check("transient skipped", cap { pb.setString("x", forType: .string); pb.setData(Data(), forType: .init("org.nspasteboard.TransientType")) } == nil)
        check("whitespace skipped", cap { pb.setString("  \n", forType: .string) } == nil)
        let remote = cap { pb.setString("from phone", forType: .string); pb.setData(Data(), forType: .init(remoteClipboardType)) }
        check("Universal Clipboard captured and labelled", remote?.item.app == "Universal Clipboard")
        check("own shrunk image skipped", cap { pb.setData(Data([1]), forType: .png); pb.setData(Data(), forType: ImageShrink.ownType) } == nil)
    }

    // MARK: Image shrinking

    static func bitmap(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> CGImage {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        draw(ctx); return ctx.makeImage()!
    }
    static func png(_ img: CGImage) -> Data { ImageShrink.encode(img, .png, [:])! }

    static func textScreenshot() -> CGImage {
        bitmap(1600, 1000) { c in
            c.setFillColor(.white); c.fill(CGRect(x: 0, y: 0, width: 1600, height: 1000))
            NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
            for row in 0..<40 {
                NSAttributedString(string: "Line \(row): The quick brown fox jumps over the lazy dog 0123456789",
                                   attributes: [.font: NSFont.systemFont(ofSize: 18)]).draw(at: NSPoint(x: 20, y: 20 + row * 24))
            }
            NSGraphicsContext.current = nil
        }
    }

    static func shrinking() {
        section("Image shrinking")
        let shot = png(textScreenshot())
        let r = ImageShrink.shrink(shot)
        check("text screenshot shrinks at least 30%", (r?.after ?? .max) < Int(Double(shot.count) * 0.7), "\(shot.count) -> \(r?.after ?? -1)")
        check("text screenshot stays PNG (no JPEG text blur)", r?.utType == .png)
        let tiny = bitmap(2000, 2000) { c in
            c.setFillColor(.white); c.fill(CGRect(x: 0, y: 0, width: 2000, height: 2000))
            c.clear(CGRect(x: 1000, y: 1000, width: 3, height: 3))       // a 3 px transparent hole
        }
        check("tiny transparent area detected at full resolution", ImageShrink.usesAlpha(tiny))
        check("opaque image is opaque", !ImageShrink.usesAlpha(textScreenshot()))
        if let q = ImageShrink.quantize(textScreenshot()) {
            check("quantized image is 8-bit indexed", q.bitsPerPixel == 8 && q.colorSpace?.model == .indexed)
        } else { check("quantize returns an image", false) }
    }

    // MARK: Sync merge (two simulated Macs, never the real file)

    static func syncMerge() {
        section("Settings sync merge")
        typealias E = SettingsSync.Entry
        // A new Mac with no local changes must not overwrite the other Mac's settings.
        let remote: [String: E] = ["Module.gestures": E(v: "bool:0", t: 100, d: "MBP"), "Hotkey.win.left": E(v: "str:4,2304", t: 100, d: "MBP")]
        let fresh: [String: E] = ["Module.gestures": E(v: "bool:1", t: 0, d: "Air")]   // t 0 = default, never changed here
        let m1 = SettingsSync.merge(local: fresh, remote: remote)
        check("fresh Mac takes remote values", m1.merged["Module.gestures"]?.v == "bool:0" && m1.merged["Hotkey.win.left"] != nil)
        check("fresh Mac applies remote locally", m1.applyLocally["Module.gestures"] != nil)
        check("fresh Mac has nothing to push", !m1.needsPush)
        // Per-key: a change on each Mac to different keys keeps both.
        let a: [String: E] = ["Module.mic": E(v: "bool:0", t: 200, d: "Air"), "Module.gestures": E(v: "bool:0", t: 100, d: "MBP")]
        let b: [String: E] = ["Module.mic": E(v: "bool:1", t: 150, d: "MBP"), "Module.gestures": E(v: "bool:1", t: 300, d: "MBP")]
        let m2 = SettingsSync.merge(local: a, remote: b)
        check("newer local key wins", m2.merged["Module.mic"]?.v == "bool:0")
        check("newer remote key wins", m2.merged["Module.gestures"]?.v == "bool:1")
        check("push needed when local is newer for some key", m2.needsPush)
        // Tombstones: a reset on one Mac removes the key on the other.
        let tomb: [String: E] = ["Hotkey.win.left": E(v: nil, t: 500, d: "MBP")]
        let local: [String: E] = ["Hotkey.win.left": E(v: "str:4,2304", t: 400, d: "Air")]
        let m3 = SettingsSync.merge(local: local, remote: tomb)
        check("newer tombstone removes the key locally", m3.applyLocally.keys.contains("Hotkey.win.left") && m3.applyLocally["Hotkey.win.left"]! == nil)
        // A key missing remotely is never treated as deleted.
        let m4 = SettingsSync.merge(local: ["Module.mic": E(v: "bool:0", t: 10, d: "Air")], remote: [:])
        check("missing remote key is not a deletion", m4.applyLocally.isEmpty && m4.needsPush)
        // Old v1 file format still reads.
        let v1: [String: Any] = ["updatedAt": 1000.0, "device": "MBP", "values": ["Module.mic": "bool:1"]]
        let parsed = SettingsSync.parse(v1)
        check("v1 file reads with its timestamp", parsed?["Module.mic"]?.t == 1000 && parsed?["Module.mic"]?.v == "bool:1")
    }

    // MARK: Windows

    static func windowsMath() {
        section("Window maths")
        let area = CGRect(x: 0, y: 0, width: 1000, height: 600)
        let left = target(.leftHalf, area: area), right = target(.rightHalf, area: area)
        check("halves meet with one gap between", abs((right.minX - left.maxX) - windowGap) < 0.01)
        check("almost maximize is centred", abs(target(.almostMaximize, area: area).midX - area.midX) < 0.01)
        check("cycle: half → two thirds → third", nextCycle(after: .leftHalf) == .leftTwoThirds && nextCycle(after: .leftTwoThirds) == .leftThird)
    }

    // MARK: Login session (fast user switching)

    static func loginSession() {
        section("Login session")
        let key = kCGSessionOnConsoleKey as String
        check("the account on screen listens to the trackpad", isOnScreen([key: true]))
        check("an account switched away does not", !isOnScreen([key: false]))
        check("a session without the key does not", !isOnScreen(["kCGSSessionUserIDKey": 501]))
        check("no window session does not", !isOnScreen(nil))
    }

    // MARK: Gestures (synthetic touch frames)

    static func gestureRecognizer() {
        section("Gesture recognizer")
        func frame(_ pts: [(Float, Float, Int32)]) -> [MTFinger] {
            pts.map { p in var f = MTFinger(); f.normalized.pos.x = p.0; f.normalized.pos.y = p.1; f.state = p.2; f.size = 1; return f }
        }
        func feed(_ r: inout Recognizer, _ frames: [[MTFinger]], dt: Double = 0.01) -> [Gesture] {
            var out: [Gesture] = [], t = 1.0
            for var f in frames {
                let hit = f.withUnsafeMutableBufferPointer { r.frame($0.baseAddress, count: $0.count, time: t) }
                if let g = hit?.0 { out.append(g) }
                t += dt
            }
            return out
        }
        // Fingers at the given x positions, all at height y, in the given contact states.
        func row(_ xs: [Float], _ y: Float, _ states: [Int32]) -> [MTFinger] {
            var pts: [(Float, Float, Int32)] = []
            for (i, x) in xs.enumerated() { pts.append((x, y, states[i])) }
            return frame(pts)
        }
        func y(_ k: Int) -> Float { 0.6 - Float(k) * 0.01 }
        // Three touching fingers moving down = swipe down.
        var r = Recognizer(profile: trackpadProfile)
        let down: [[MTFinger]] = (0..<20).map { k in row([0.4, 0.5, 0.6], y(k), [4, 4, 4]) }
        check("3-finger swipe down recognized", feed(&r, down + [[]]) == [.tpSwipeDown])
        // Two fingers scrolling + a resting thumb in hover/linger state must NOT become a 3-finger swipe.
        r = Recognizer(profile: trackpadProfile)
        var scroll: [[MTFinger]] = []
        for k in 0..<20 { scroll.append(row([0.4, 0.5], y(k), [4, 4]) + row([0.2], 0.1, [6])) }
        check("2-finger scroll with resting thumb is not a swipe", feed(&r, scroll + [[]]).isEmpty)
        // A fourth finger landing cancels.
        r = Recognizer(profile: trackpadProfile)
        var four: [[MTFinger]] = []
        for k in 0..<20 { let s4: Int32 = k > 2 ? 4 : 1; four.append(row([0.3, 0.4, 0.5, 0.6], y(k), [4, 4, 4, s4])) }
        check("4-finger swipe never fires a 3-finger gesture", feed(&r, four + [[]]).isEmpty)
        // A quick flick with a count wobble is not a tap.
        r = Recognizer(profile: trackpadProfile)
        var flick: [[MTFinger]] = []
        for k in 0..<5 { let dx = Float(k) * 0.008; flick.append(row([0.4 + dx, 0.5 + dx, 0.6 + dx], 0.5, [4, 4, 4])) }
        flick.insert(row([0.42, 0.52], 0.5, [4, 4]), at: 2)
        check("flick with a dropped contact is not a tap", feed(&r, flick + [[]]).isEmpty)
        // Scroll hold: three fingers down on a trackpad holds page scrolling; two fingers, four, or a mouse never do.
        func holds(_ profile: Profile, _ frames: [[MTFinger]]) -> Bool {
            var r = Recognizer(profile: profile); var any = false
            for var f in frames {
                _ = f.withUnsafeMutableBufferPointer { r.frame($0.baseAddress, count: $0.count, time: 1) }
                any = any || r.holdsScroll
            }
            return any
        }
        check("3 fingers hold page scroll", holds(trackpadProfile, [row([0.4, 0.5, 0.6], 0.5, [4, 4, 4])]))
        check("2-finger scroll is left alone", !holds(trackpadProfile, [row([0.4, 0.5], 0.5, [4, 4])]))
        check("4 fingers are left to macOS", !holds(trackpadProfile, [row([0.3, 0.4, 0.5, 0.6], 0.5, [4, 4, 4, 4]),
                                                                     row([0.4, 0.5, 0.6], 0.5, [4, 4, 4])]))
        check("Magic Mouse scroll is left alone", !holds(mouseProfile, [row([0.4, 0.5], 0.5, [4, 4])]))
        var lifted = Recognizer(profile: trackpadProfile)
        var f3 = row([0.4, 0.5, 0.6], 0.5, [4, 4, 4])
        _ = f3.withUnsafeMutableBufferPointer { lifted.frame($0.baseAddress, count: $0.count, time: 1) }
        var none: [MTFinger] = []
        _ = none.withUnsafeMutableBufferPointer { lifted.frame($0.baseAddress, count: 0, time: 1.1) }
        check("lifting releases the hold", !lifted.holdsScroll)
    }

    // MARK: Trackpad sliders (synthetic touch frames)

    static func trackpadSliders() {
        section("Trackpad sliders")
        typealias E = SliderTracker.Event
        func finger(_ x: Float, _ y: Float, id: Int32 = 1, state: Int32 = 4) -> MTFinger {
            var f = MTFinger(); f.normalized.pos.x = x; f.normalized.pos.y = y; f.identifier = id; f.state = state; return f
        }
        // Key held from frame `from` up to `until`; the surface is a MacBook's.
        func run(_ frames: [[MTFinger]], share: Float = 1.0 / 3, from: Int = 0, until: Int = .max, canStart: Bool = true) -> [E] {
            var t = SliderTracker(width: 125, height: 77), out: [E] = []
            for (i, f) in frames.enumerated() {
                let held = i >= from && i < until
                if let e = t.frame(f, share: share, keyHeld: { held }, canStart: { _ in held && canStart }) { out.append(e) }
            }
            return out
        }
        func up(_ x: Float, n: Int = 20) -> [[MTFinger]] { (0..<n).map { [finger(x, 0.3 + Float($0) * 0.02)] } }
        func travel(_ es: [E]) -> Float { es.reduce(0) { if case .moved(let d) = $1 { return $0 + d }; return $0 } }

        let left = run(up(0.1) + [[]])
        check("slide up on the left starts the left slider", left.first == .began(.left) && left.last == .ended("lifted"))
        check("up is more, and travel is in millimetres", travel(left) > 20 && travel(left) < 30, "\(travel(left))")
        check("slide down on the right is less", { let e = run(up(0.9).reversed() + [[]]); return e.first == .began(.right) && travel(e) < 0 }())
        check("the zone is a third of the width", run(up(0.32)).first == .began(.left) && run(up(0.5) + [[]]).isEmpty)
        check("halves leave no gap", run(up(0.45), share: 0.5).first == .began(.left) && run(up(0.55), share: 0.5).first == .began(.right))
        check("nothing happens without the key", run(up(0.1) + [[]], from: .max).isEmpty)
        check("a pointer move already under way is not taken over", run(up(0.1) + [[]], from: 10).isEmpty)
        check("releasing the key ends the slide at once", { let e = run(up(0.1) + [[]], until: 10); return e.last == .ended("key released") }())
        check("a tap or resting finger is left alone", run(Array(repeating: [finger(0.1, 0.5)], count: 30) + [[]]).isEmpty)
        let across = (0..<20).map { [finger(0.05 + Float($0) * 0.02, 0.5)] }
        check("moving sideways is ignored", run(across + [[]]) == [.rejected(.left, "sideways")])
        check("starting in the middle and drifting to a side is ignored", run((0..<20).map { [finger(0.5 + Float($0) * 0.02, 0.3 + Float($0) * 0.03)] } + [[]]).isEmpty)
        let two = (0..<20).map { [finger(0.1, 0.3 + Float($0) * 0.02), finger(0.2, 0.3 + Float($0) * 0.02, id: 2)] }
        check("two-finger scroll stays macOS's", run(two + [[]]).isEmpty)
        check("a hovering thumb does not block a slide", run(up(0.1).map { $0 + [finger(0.5, 0.1, id: 2, state: 1)] }).first == .began(.left))
        let palm = up(0.1).enumerated().map { i, f in i > 8 ? [finger(0.6, 0.1, id: 2)] + f : f }
        check("a palm landing during a slide does not disturb it", abs(travel(run(palm + [[]])) - travel(left)) < 0.01)
        check("⌥-drag or another modifier is not a slide", run(up(0.1) + [[]], canStart: false).allSatisfy { if case .rejected = $0 { return true }; return false })

        check("typing just before a slide blocks it", TrackpadSliders.typing(since: 0.2) && !TrackpadSliders.typing(since: 2))
        check("level stops at both ends", SliderMath.level(0.9, movedBy: 60) == 1 && SliderMath.level(0.1, movedBy: -60) == 0)
        check("a full slide fits a MacBook trackpad", SliderMath.fullTravel + SliderTracker.startTravel < 77)
        check("sliders are off until turned on", !Module.sliders.defaultOn)
        check("slider settings sync", SettingsSync.shared.isSynced("Sliders.key") && SettingsSync.shared.isSynced("Module.Trackpad Sliders"))
        check("slider symbols exist", SliderAction.allCases.allSatisfy { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: nil) != nil })
    }

    // MARK: Shelf (temp folder)

    static func shelfActions() async {
        section("Shelf actions")
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("superapp-tests-\(UUID().uuidString.prefix(6))")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        let store = ShelfStore(testDir: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let shotURL = tmp.appendingPathComponent("shot.png")
        try? png(textScreenshot()).write(to: shotURL)
        let photoURL = tmp.appendingPathComponent("photo.jpg")
        let gps: [CFString: Any] = [kCGImagePropertyGPSLatitude: 41.39, kCGImagePropertyGPSLatitudeRef: "N"]
        ShelfAction.write(bitmap(400, 300) { $0.setFillColor(.black); $0.fill(CGRect(x: 0, y: 0, width: 400, height: 300)) }, to: photoURL, type: .jpeg,
                          props: [kCGImagePropertyGPSDictionary: gps, kCGImagePropertyOrientation: 6,
                                  kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "TestCam"]])
        store.reloadNow()
        func item(_ n: String) -> ShelfItem? { store.items.first { $0.name == n } }
        guard let shot = item("shot.png"), let photo = item("photo.jpg") else { return check("shelf lists dropped files", false) }

        _ = ShelfAction.clean([photo], in: store); store.reloadNow()
        if let c = store.items.first(where: { $0.name.hasPrefix("photo-clean") }), let src = CGImageSourceCreateWithURL(c.url as CFURL, nil),
           let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
            check("clean removes GPS", p[kCGImagePropertyGPSDictionary] == nil)
            check("clean removes camera make", (p[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFMake] == nil)
            check("clean keeps orientation", p[kCGImagePropertyOrientation] as? Int == 6)
        } else { check("clean writes a file", false) }

        let mine = ShelfAction.sha256(shotURL)
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/shasum"); p.arguments = ["-a", "256", shotURL.path]; p.standardOutput = pipe
        try? p.run(); p.waitUntilExit()
        let theirs = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.split(separator: " ").first.map(String.init)
        check("sha256 matches shasum", mine != nil && mine == theirs)

        _ = ShelfAction.zip([shot, photo], in: store); store.reloadNow()
        check("zip creates an archive", store.items.contains(where: \.isZip))
        _ = ShelfAction.rename([shot], pattern: "..{name}", in: store); store.reloadNow()
        check("rename never hides an item (leading dots stripped)", store.items.contains { $0.name.hasPrefix("shot") })
        let pdfMsg = ShelfAction.imagesToPDF(store.items.filter(\.isImage), in: store); store.reloadNow()
        check("images to PDF", pdfMsg.contains("PDF"))
        if let pdf = store.items.first(where: \.isPDF), let doc = PDFDocument(url: pdf.url) {
            // Plant identifying metadata, then check Clean removes it.
            doc.documentAttributes = [PDFDocumentAttribute.authorAttribute: "Alice Example", PDFDocumentAttribute.titleAttribute: "Secret Plan"]
            doc.write(to: pdf.url)
            _ = ShelfAction.clean([pdf], in: store); store.reloadNow()
            if let c = store.items.first(where: { $0.isPDF && $0.name.contains("-clean") }), let cleaned = PDFDocument(url: c.url) {
                let attrs = cleaned.documentAttributes ?? [:]
                check("clean PDF drops author and title", attrs[PDFDocumentAttribute.authorAttribute] == nil && attrs[PDFDocumentAttribute.titleAttribute] == nil)
                let raw = (try? Data(contentsOf: c.url)) ?? Data()
                check("clean PDF has no XMP packet", raw.range(of: Data("<x:xmpmeta".utf8)) == nil && raw.range(of: Data("Alice Example".utf8)) == nil)
                check("clean PDF keeps pages", cleaned.pageCount >= 1)
            } else { check("clean PDF written", false) }
        }
        // PDF shrink: a page with text and a large lossless photo-like image.
        let bigPDF = tmp.appendingPathComponent("scan.pdf"), smallPDF = tmp.appendingPathComponent("scan-small.pdf")
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        if let ctx = CGContext(bigPDF as CFURL, mediaBox: &box, nil),
           let noise = CGContext(data: nil, width: 1600, height: 1200, bitsPerComponent: 8, bytesPerRow: 0,
                                 space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) {
            var seed: UInt32 = 7
            let px = noise.data!.bindMemory(to: UInt8.self, capacity: noise.bytesPerRow * 1200)
            for y in 0..<1200 { for x in 0..<(1600 * 4) {
                seed = seed &* 1103515245 &+ 12345
                px[y * noise.bytesPerRow + x] = UInt8(truncatingIfNeeded: (x / 4 + y) / 12 + Int(seed >> 28))
            } }
            ctx.beginPage(mediaBox: &box)
            ctx.draw(noise.makeImage()!, in: CGRect(x: 40, y: 300, width: 515, height: 386))
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Invoice 4711", attributes: [.font: NSFont.systemFont(ofSize: 18)]))
            ctx.textPosition = CGPoint(x: 40, y: 760); CTLineDraw(line, ctx)
            ctx.endPage(); ctx.closePDF()
        }
        let before = (try? FileManager.default.attributesOfItem(atPath: bigPDF.path)[.size] as? Int) ?? 0
        let ok = ShelfAction.shrinkPDF(bigPDF, to: smallPDF)
        let after = (try? FileManager.default.attributesOfItem(atPath: smallPDF.path)[.size] as? Int) ?? .max
        check("PDF shrink makes an image-heavy PDF at least 2x smaller", ok && after * 2 < before, "\(before) → \(after)")
        check("PDF shrink keeps the text as text", PDFDocument(url: smallPDF)?.string?.contains("Invoice 4711") == true)
        check("uniqueURL never reuses a name", store.uniqueURL("shot.png") != store.uniqueURL("shot.png") || !FileManager.default.fileExists(atPath: store.uniqueURL("shot.png").path))
    }

    /// Filled in by later groups (mic bookkeeping, layouts, defaults migration).
    static func monitorTests() {
        section("System Monitor")
        // Two cores: (user, system, idle, nice). Core 0 half busy, core 1 idle.
        let a: [UInt32] = [100, 50, 1000, 0, 10, 10, 500, 0]
        let b: [UInt32] = [150, 100, 1100, 0, 10, 10, 600, 0]
        let u = MonitorMath.coreUsage(prev: a, cur: b)
        check("core usage per core", u.cores.count == 2 && abs(u.cores[0] - 0.5) < 1e-9 && u.cores[1] == 0, "\(u.cores)")
        check("user and system share of all cores", abs(u.user - 1.0 / 6) < 1e-9 && abs(u.system - 1.0 / 6) < 1e-9, "\(u.user) \(u.system)")
        // A 32-bit tick counter that wrapped between samples still gives a small, positive delta.
        let w = MonitorMath.coreUsage(prev: [UInt32.max - 9, 0, UInt32.max - 9, 0], cur: [10, 0, 10, 0])
        check("tick counter wrap", abs(w.cores[0] - 0.5) < 1e-9, "\(w.cores)")
        check("empty ticks give no cores", MonitorMath.coreUsage(prev: [], cur: b).cores.isEmpty)

        check("network rate", MonitorMath.rate(prev: 1000, cur: 5000, seconds: 2) == 2000)
        check("counter reset is zero traffic, not negative", MonitorMath.rate(prev: 5000, cur: 100, seconds: 2) == 0)
        check("first sample has no rate", MonitorMath.rate(prev: 0, cur: 5000, seconds: 0) == 0)
        check("Wi-Fi and Ethernet count", MonitorMath.countsTraffic("en0") && MonitorMath.countsTraffic("en7"))
        check("tunnels, loopback, AirDrop and bridges do not",
              !["utun3", "lo0", "awdl0", "llw0", "bridge0", "ap1", "anpi0"].contains(where: MonitorMath.countsTraffic))

        let m = MemoryBreakdown.from(anonymous: 100, purgeable: 10, external: 50, wired: 20, compressor: 5, pageSize: 16384, total: 1 << 30)
        check("app memory leaves out purgeable", m.app == 90 * 16384)
        check("used = app + wired + compressed", m.used == (90 + 20 + 5) * 16384)
        check("cached = file-backed + purgeable", m.cached == 60 * 16384)
        check("purgeable above anonymous does not underflow",
              MemoryBreakdown.from(anonymous: 5, purgeable: 10, external: 0, wired: 0, compressor: 0, pageSize: 4096, total: 1).app == 0)

        check("rate text", MonitorMath.rateText(512) == "512 B/s" && MonitorMath.rateText(12_400) == "12 KB/s"
              && MonitorMath.rateText(4_250_000) == "4.2 MB/s", MonitorMath.rateText(4_250_000))
        check("bytes text", MonitorMath.bytesText(36 << 30) == "36.0 GB" && MonitorMath.bytesText(677 << 20) == "677 MB")
        check("percent clamps below zero", MonitorMath.percent(-0.2) == "0%" && MonitorMath.percent(0.376) == "38%")
        check("uptime text", MonitorMath.uptimeText(2 * 86400 + 18 * 3600 + 120) == "2d 18h" && MonitorMath.uptimeText(3700) == "1h 1m")

        let disk = DiskSpace(name: "D", total: 1000, free: 400, available: 450)
        check("disk used leaves out purgeable", disk.used == 550 && disk.purgeable == 50)
        check("disk never underflows", DiskSpace(name: "", total: 10, free: 20, available: 15).used == 0 && DiskSpace(name: "", total: 10, free: 20, available: 15).purgeable == 0)
        let gb: UInt64 = 1_000_000_000
        check("disk is low only when short in both share and size", DiskSpace(name: "", total: 1000 * gb, free: 5 * gb, available: 15 * gb).isLow
              && !DiskSpace(name: "", total: 4000 * gb, free: 100 * gb, available: 100 * gb).isLow && !DiskSpace().isLow)
        check("disk text", MonitorMath.diskText(446_488_173_859) == "446 GB" && MonitorMath.diskText(994_662_584_320) == "995 GB"
              && MonitorMath.diskText(12_340_000_000) == "12.3 GB" && MonitorMath.diskText(2_000_000_000_000) == "2.00 TB" && MonitorMath.diskText(0) == "0 MB")
        check("disk images do not count twice", !MonitorMath.countsDisk("Virtual Interface") && MonitorMath.countsDisk("Apple Fabric") && MonitorMath.countsDisk(nil))

        let ps = """
          678    88  14.8 278240 /System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer
         2441   501  34.1 6408432 /Applications/Zen.app/Contents/MacOS/plugin-container.app/Contents/MacOS/plugin-container
         1076   501   1.0 246560 /Library/Application Support/Logi/agent
        garbage line
        """
        let rows = MonitorMath.parsePS(ps)
        check("ps rows parse, junk skipped", rows.count == 3, "\(rows.count)")
        check("ps path with spaces kept whole", rows.last?.path == "/Library/Application Support/Logi/agent" && rows.last?.name == "agent")
        check("ps RSS is KB", rows.first?.memory == 278240 * 1024 && rows.first?.uid == 88 && rows.first?.cpu == 14.8)

        let held = MonitorModel.holdingOrder(
            [ProcRow(pid: 1, uid: 0, cpu: 90, memory: 0, path: "", name: "a"), ProcRow(pid: 2, uid: 0, cpu: 10, memory: 0, path: "", name: "b")],
            latest: [2: ProcRow(pid: 2, uid: 0, cpu: 95, memory: 0, path: "", name: "b")])
        check("held list keeps order, updates values, drops ended processes", held.map(\.pid) == [2] && held[0].cpu == 95)
        check("System Monitor is on by default", Module.monitor.defaultOn)
        check("System Monitor has a hotkey with no default conflict",
              hotkey("monitor.toggle").map { hk in !hotkeys.contains { $0.id != hk.id && $0.defaultCombo == hk.defaultCombo } } == true)
        check("System Monitor copy has no em-dash", !(Module.monitor.replaces ?? "").contains("\u{2014}"))

        // Live read-only sanity: values exist and are in range (no assertion on load).
        let sampler = MonitorSampler()
        _ = sampler.sample()
        let s = sampler.sample()
        check("live: one bar per logical core", s.cores.count == ProcessInfo.processInfo.processorCount, "\(s.cores.count)")
        check("live: usage within 0...1", s.cores.allSatisfy { (0...1).contains($0) } && (0...1).contains(s.total))
        check("live: memory total is physical memory, used below it",
              s.memory.total == ProcessInfo.processInfo.physicalMemory && s.memory.used > 0 && s.memory.used <= s.memory.total)
        check("live: disk space read", s.disk.total > 0 && s.disk.available > 0 && s.disk.available <= s.disk.total)
        check("live: interface counters read", !MonitorSampler.interfaceCounters().isEmpty)
        check("live: ps sees processes of other users", MonitorSampler.processes().contains { $0.uid != getuid() })
    }

    static func pillTests() {
        section("Protection Override pill")
        check("off until turned on", !Module.pill.defaultOn)
        let pillKey = "Module.\(Module.pill.rawValue)"
        check("chosen on each Mac, never synced", !SettingsSync.shared.isSynced(pillKey))
        let fromFile = SettingsSync.shared.accepted([pillKey: "bool:1", "Pill.added": "str:x", "DryRun": "bool:0", "Module.Gestures": "bool:0"])
        check("the iCloud file cannot change settings that are not shared", Set(fromFile.keys) == ["Module.Gestures"])
        check("identity keys become list entries", PillList.clientID("bundle:com.a.b") == "com.a.b"
              && PillList.clientID("path:/usr/local/bin/x") == "/usr/local/bin/x" && PillList.clientID("com.a.b") == "com.a.b")
        let entries: [[String: Any]] = [["client": ["identityKey": "bundle:com.a"]], ["client": ["displayName": "no key"]], ["client": ["identityKey": "path:/bin/b"]]]
        let state = try? PropertyListSerialization.data(fromPropertyList: ["clients": entries], format: .binary, options: 0)
        check("apps read from macOS's state", PillList.clients(inState: state) == ["com.a", "/bin/b"])
        check("missing or broken state is no apps", PillList.clients(inState: nil).isEmpty && PillList.clients(inState: Data([1, 2])).isEmpty)
        check("a failed or odd read is never an empty list", PillList.hidden(in: nil) == nil && PillList.hidden(in: [OverridePill.listKey: "x"]) == nil)
        check("no list yet is an empty list", PillList.hidden(in: [:]) == [])
        check("adding keeps order and existing entries", PillList.adding(["b", "c", "c"], to: ["a", "b"]) == ["a", "b", "c"])
        check("removing leaves other entries", PillList.removing(["b"], from: ["a", "b", "c"]) == ["a", "c"])
        // Round trip through `defaults` on a throwaway domain, never macOS's own.
        let domain = "com.mhrsntrk.superapp.pilltest.\(getpid())"
        defer { try? FileManager.default.removeItem(at: OverridePill.file.deletingLastPathComponent().appendingPathComponent("\(domain).plist")) }
        let list = ["com.a", "/Library/Application Support/Some App/agent", "/opt/(x) {y} & <z>"]
        check("list survives saving, spaces and brackets included", OverridePill.save(list, domain: domain) == list, "\(OverridePill.save(list, domain: domain) ?? [])")
        check("emptying the list works", OverridePill.save([], domain: domain) == [])
    }

    static func pillIconTests() {
        section("Protection Override icon")
        func key(_ id: String) -> [String: Any] { ["bundle": ["_0": id]] }
        let list: [Any] = [key("com.a"), ["isAllowed": true, "extra": 7] as [String: Any], key("com.b"), ["isAllowed": false] as [String: Any]]
        func same(_ a: [Any]?, _ b: [Any]) -> Bool { a.map { ($0 as NSArray).isEqual(b as NSArray) } ?? false }
        let off = MenuBarList.setting(false, for: "com.a", in: list)
        check("flag changes for one app only", off.flatMap { MenuBarList.isAllowed("com.a", in: $0) } == false
              && (off?[1] as? [String: Any])?["extra"] as? Int == 7 && off.flatMap { MenuBarList.isAllowed("com.b", in: $0) } == false)
        check("and back gives the same list", same(off.flatMap { MenuBarList.setting(true, for: "com.a", in: $0) }, list))
        let added = MenuBarList.setting(true, for: "com.c", in: list)
        check("a missing app is added and can be taken out again", added?.count == 6 && same(added.map { MenuBarList.removing("com.c", from: $0) }, list))
        check("an unfamiliar entry is left alone", MenuBarList.setting(true, for: "com.a", in: [key("com.a"), "odd"]) == nil)
        check("an unreadable list is never an empty one", MenuBarList.entries(nil) == nil && MenuBarList.entries(Data([1])) == nil)
        check("icon switch is off and stays per Mac", !SettingsSync.shared.isSynced("Pill.icon"))
    }

    static func extraTests() {
        section("Mic bookkeeping")
        var book = MicBook()
        book.recordMuted(uid: "A", savedVolume: nil)
        book.recordMuted(uid: "B", savedVolume: 0.6)
        check("tracks every muted device", Set(book.entries.keys) == ["A", "B"])
        check("restores saved volume, never a made-up one", book.entries["B"] == 0.6 && book.entries["A"] == MicBook.hardwareMute)
        section("Layouts")
        let s1 = SavedWindow(bundleID: "a", title: "Doc", index: 1, frame: .zero)
        let s2 = SavedWindow(bundleID: "a", title: "", index: 0, frame: .zero)
        let assign = Layouts.match(saved: [s2, s1], liveTitles: ["Doc", "Other"])
        check("title match wins over index match", assign[1] == 0 && assign[0] == 1)
        check("layout key includes display arrangement", Layouts.key(for: [("LG", CGRect(x: 0, y: 0, width: 2560, height: 1440)), ("Built-in", CGRect(x: 2560, y: 0, width: 1512, height: 982))])
              != Layouts.key(for: [("LG", CGRect(x: 0, y: 0, width: 2560, height: 1440)), ("Built-in", CGRect(x: -1512, y: 0, width: 1512, height: 982))]))
    }
}

/// chgrp to admin works only for admins, so the test that needs it is skipped for other accounts.
private func getgrouplistContainsAdmin() -> Bool {
    var groups = [gid_t](repeating: 0, count: 64)
    let n = getgroups(64, &groups)
    return n > 0 && groups.prefix(Int(n)).contains(80)
}
