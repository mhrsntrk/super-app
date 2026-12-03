// Actions on selected text, anywhere (PopClip-style).
//
// Automatic trigger: after a drag-select or double-click, the selection is read through
// Accessibility only (never a synthetic ⌘C). The ⌃⌥A hotkey may fall back to ⌘C, and
// then restores the clipboard. Secure text fields are skipped and text is never logged.

import AppKit
import ApplicationServices
import SwiftUI

enum SelectionTrigger: String, CaseIterable {
    case auto = "Every Selection", option = "Hold ⌥ While Selecting", hotkey = "Shortcut Only"
}

final class SelectionBar {
    static let shared = SelectionBar()

    static var trigger: SelectionTrigger {
        get { SelectionTrigger(rawValue: defaults.string(forKey: "Selection.trigger") ?? "") ?? .auto }
        set { defaults.set(newValue.rawValue, forKey: "Selection.trigger") }
    }
    static let maxLength = 20_000

    private var panel: NSPanel?
    private var monitors: [Any] = []
    private var downPoint = NSPoint.zero
    private var downOption = false
    private var hideWork: DispatchWorkItem?
    private let axQueue = DispatchQueue(label: "superapp.selection", qos: .userInitiated)

    /// What the bar acts on.
    struct Selection { let text: String; let element: AXUIElement?; let replaceable: Bool }
    private(set) var current: Selection?

    // MARK: Triggering

    func start() {
        guard monitors.isEmpty else { return }
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] e in
                self?.downPoint = NSEvent.mouseLocation
                self?.downOption = e.modifierFlags.contains(.option)
                self?.hideIfOutside()
            } as Any,
            NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] e in self?.mouseUp(e) } as Any,
            NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .scrollWheel, .rightMouseDown]) { [weak self] _ in self?.hide() } as Any,
        ]
    }

    private func mouseUp(_ e: NSEvent) {
        guard active(.selectionBar), AXIsProcessTrusted() else { return }
        let m = NSEvent.mouseLocation
        let dragged = hypot(m.x - downPoint.x, m.y - downPoint.y) > 6
        guard dragged || e.clickCount >= 2 else { return }
        switch SelectionBar.trigger {
        case .hotkey: return
        case .option: guard downOption || e.modifierFlags.contains(.option) else { return }
        case .auto: break
        }
        if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Bundle.main.bundleIdentifier { return }
        axQueue.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let sel = Self.readSelection() else { return }
            DispatchQueue.main.async { self?.show(sel, at: m) }
        }
    }

    /// ⌃⌥A: act on the current selection now, with a ⌘C fallback for apps that hide it from Accessibility.
    func showForCurrentSelection() {
        guard active(.selectionBar) else { return }
        let m = NSEvent.mouseLocation
        axQueue.async { [weak self] in
            if let sel = Self.readSelection() {
                DispatchQueue.main.async { self?.show(sel, at: m) }
            } else {
                DispatchQueue.main.async { self?.copyFallback(at: m) }
            }
        }
    }

    /// Accessibility read of the focused element's selected text, with a short timeout.
    static func readSelection() -> Selection? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.25)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let f = focused, CFGetTypeID(f) == AXUIElementGetTypeID() else { return nil }
        let el = f as! AXUIElement
        AXUIElementSetMessagingTimeout(el, 0.25)
        var sub: CFTypeRef?
        AXUIElementCopyAttributeValue(el, kAXSubroleAttribute as CFString, &sub)
        if (sub as? String) == kAXSecureTextFieldSubrole { return nil }
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXSelectedTextAttribute as CFString, &v) == .success,
              let text = v as? String else { return nil }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, text.count <= maxLength else { return nil }
        var settable: DarwinBoolean = false
        AXUIElementIsAttributeSettable(el, kAXSelectedTextAttribute as CFString, &settable)
        return Selection(text: text, element: el, replaceable: settable.boolValue)
    }

    private func copyFallback(at point: NSPoint) {
        guard AXIsProcessTrusted() else { return }
        let pb = NSPasteboard.general
        // Save only common types: cheap to read, and enough to give the user back their clipboard.
        let keep: [NSPasteboard.PasteboardType] = [.string, .rtf, .html, .png, .tiff, .fileURL, .URL, .init("public.jpeg")]
        let saved = (pb.pasteboardItems ?? []).map { item in keep.compactMap { t in item.data(forType: t).map { (t, $0) } } }
        let before = pb.changeCount
        Clipboard.shared.ignoreChanges(for: 2)   // neither the synthetic copy nor the restore goes to history
        let src = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: 8, keyDown: down)
            e?.flags = .maskCommand
            e?.post(tap: .cghidEventTap)
        }
        // Wait for the copy to land (up to 1 s) instead of guessing a delay.
        var waited = 0.0
        func check() {
            if pb.changeCount == before {
                waited += 0.05
                if waited < 1 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: check) } else { NSSound.beep() }
                return   // nothing was copied: the user's clipboard was never touched
            }
            let copied = pb.string(forType: .string)
            pb.clearContents()
            let items = saved.filter { !$0.isEmpty }.map { pairs -> NSPasteboardItem in
                let it = NSPasteboardItem()
                for (t, d) in pairs { it.setData(d, forType: t) }
                return it
            }
            if !items.isEmpty { pb.writeObjects(items) }
            Clipboard.shared.markOwnChange(pb.changeCount)
            guard let text = copied, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  text.count <= SelectionBar.maxLength else { return NSSound.beep() }
            show(Selection(text: text, element: nil, replaceable: false), at: point)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: check)
    }

    // MARK: Bar

    private func show(_ sel: Selection, at point: NSPoint) {
        current = sel
        let host = FirstMouseHostingView(rootView: SelectionBarView(selection: sel, onAction: { [weak self] a, replace in
            self?.perform(a, replace: replace)
        }))
        host.frame.size = host.fittingSize
        let p = panel ?? {
            let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
            p.level = .popUpMenu
            p.becomesKeyOnlyIfNeeded = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            return p
        }()
        panel = p
        p.contentView = host
        let size = host.frame.size
        guard let screen = screen(at: point) else { return }
        var origin = NSPoint(x: point.x - size.width / 2, y: point.y + 14)
        origin.x = min(max(origin.x, screen.visibleFrame.minX + 6), screen.visibleFrame.maxX - size.width - 6)
        if origin.y + size.height > screen.visibleFrame.maxY { origin.y = point.y - size.height - 14 }
        p.setFrame(NSRect(origin: origin, size: size), display: true)
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.12; p.animator().alphaValue = 1 }
        log("selection bar: \(sel.text.count) chars, replace \(sel.replaceable ? "possible" : "not possible")")
        scheduleHide(after: 6)
    }

    private func scheduleHide(after s: Double) {
        hideWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.hide() }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: w)
    }

    private func hideIfOutside() {
        guard let p = panel, p.isVisible, !NSMouseInRect(NSEvent.mouseLocation, p.frame, false) else { return }
        hide()
    }

    func hide() {
        hideWork?.cancel()
        panel?.orderOut(nil)
    }

    // MARK: Actions

    enum Action: Equatable {
        case copy, search, open(URL), transform(Transform), more
    }

    private func perform(_ a: Action, replace: Bool) {
        guard let sel = current else { return }
        switch a {
        case .copy:
            copy(sel.text, note: "Selection Copied")
        case .search:
            var c = URLComponents(string: "https://www.google.com/search")!
            c.queryItems = [URLQueryItem(name: "q", value: String(sel.text.prefix(500)))]
            if let u = c.url { NSWorkspace.shared.open(u) }
        case .open(let u):
            NSWorkspace.shared.open(u)
        case .transform(let t):
            guard let out = t.apply(sel.text) else { return NSSound.beep() }
            log("selection bar: \(t.rawValue)")
            if replace, sel.replaceable, let el = sel.element,
               AXUIElementSetAttributeValue(el, kAXSelectedTextAttribute as CFString, out as CFString) == .success {
                HUD.show("Replaced", symbol: "text.insert", detail: t.rawValue)
            } else {
                copy(out, note: "\(t.rawValue): Copied")
            }
        case .more:
            showMoreMenu(sel)
            return
        }
        hide()
    }

    private func copy(_ s: String, note: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        HUD.show(note, symbol: "doc.on.doc", detail: "\(s.count) characters")
    }

    private func showMoreMenu(_ sel: Selection) {
        guard let p = panel, let v = p.contentView else { return }
        let menu = NSMenu()
        for t in Transform.applicable(to: sel.text) where !SelectionBarView.primary(for: sel.text).contains(t) {
            let mi = NSMenuItem(title: t.rawValue, action: #selector(MenuTarget.run(_:)), keyEquivalent: "")
            mi.target = MenuTarget.shared
            mi.representedObject = t.rawValue
            menu.addItem(mi)
        }
        if menu.items.isEmpty { menu.addItem(NSMenuItem(title: "No other actions", action: nil, keyEquivalent: "")) }
        hideWork?.cancel()
        menu.popUp(positioning: nil, at: NSPoint(x: v.bounds.maxX - 30, y: 0), in: v)
        scheduleHide(after: 1)
    }

    final class MenuTarget: NSObject {
        static let shared = MenuTarget()
        @objc func run(_ sender: NSMenuItem) {
            guard let raw = sender.representedObject as? String, let t = Transform(rawValue: raw) else { return }
            let replace = NSEvent.modifierFlags.contains(.shift)
            SelectionBar.shared.perform(.transform(t), replace: replace)
        }
    }

    /// Renders the bar with sample text to a PNG (for checking the look).
    static func renderPreview(to url: URL, dark: Bool) {
        let jwt = "eyJhbGciOiJFUzI1NiJ9.eyJpc3MiOiJodHRwczovL2lzc3Vlci5leGFtcGxlIn0.c2ln"
        let host = NSHostingView(rootView: SelectionBarView(selection: Selection(text: jwt, element: nil, replaceable: true), onAction: { _, _ in })
            .padding(20).background(dark ? Color(white: 0.12) : Color(white: 0.92)))
        host.frame.size = host.fittingSize
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: host.frame.size), styleMask: [.borderless], backing: .buffered, defer: false)
        w.contentView = host
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.layoutSubtreeIfNeeded()
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
    }
}

/// Clicks register on the first click even though the panel never becomes key.
final class FirstMouseHostingView<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct SelectionBarView: View {
    let selection: SelectionBar.Selection
    let onAction: (SelectionBar.Action, Bool) -> Void

    /// The transforms worth a button of their own, most specific first.
    static func primary(for text: String) -> [Transform] {
        let order: [Transform] = [.decodeJWT, .prettyJSON, .base64Decode, .urlDecode, .stripTracking]
        let ok = Set(Transform.applicable(to: text))
        return Array(order.filter { ok.contains($0) }.prefix(3))
    }

    private var link: URL? {
        let t = selection.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.contains(" "), let u = URL(string: t), let s = u.scheme, ["http", "https"].contains(s) else { return nil }
        return u
    }

    var body: some View {
        HStack(spacing: 0) {
            button("Copy", symbol: "doc.on.doc") { onAction(.copy, false) }
            divider
            if let link {
                button("Open", symbol: "safari") { onAction(.open(link), false) }
            } else {
                button("Search", symbol: "magnifyingglass") { onAction(.search, false) }
            }
            ForEach(SelectionBarView.primary(for: selection.text), id: \.self) { t in
                divider
                button(short(t), symbol: nil) { onAction(.transform(t), NSEvent.modifierFlags.contains(.shift)) }
                    .help(selection.replaceable ? "\(t.rawValue). Click copies the result; ⇧-click replaces the selection." : "\(t.rawValue). Copies the result.")
            }
            divider
            button("More", symbol: "ellipsis") { onAction(.more, false) }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 6).fill(Ink.paper))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Ink.ink, lineWidth: 1.5))
        .fixedSize()
    }

    private var divider: some View { Rectangle().fill(Ink.rule).frame(width: 1, height: 18) }

    private func short(_ t: Transform) -> String {
        switch t {
        case .decodeJWT: "Decode JWT"; case .prettyJSON: "Format JSON"; case .base64Decode: "Base64"
        case .urlDecode: "URL Decode"; case .stripTracking: "Clean Link"; default: t.rawValue
        }
    }

    private func button(_ title: String, symbol: String?, action: @escaping () -> Void) -> some View {
        BarButton(title: title, symbol: symbol, action: action)
    }
}

private struct BarButton: View {
    let title: String
    let symbol: String?
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).font(.system(size: 11, weight: .semibold)) }
                Text(title).font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(hover ? Ink.litText : Ink.ink)
            .padding(.horizontal, 9).frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 4).fill(hover ? Ink.lit : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityLabel(title)
    }
}
