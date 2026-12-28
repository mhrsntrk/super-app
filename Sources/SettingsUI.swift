// Super App settings window: the manual's CONTROLS spread.

import AppKit
import ServiceManagement
import SwiftUI

// MARK: - Window

final class SettingsWindow: NSWindowController, NSWindowDelegate {
    static let shared = SettingsWindow()

    init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 620),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "Super App Settings"
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden   // the sidebar carries the name; a drawn title ran over the divider
        w.minSize = NSSize(width: 820, height: 560)
        w.isReleasedWhenClosed = false
        w.setFrameAutosaveName("SuperAppSettings")
        w.contentView = NSHostingView(rootView: SettingsRoot())
        super.init(window: w)
        w.delegate = self
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ page: SettingsPage? = nil) {
        if let page { SettingsModel.shared.page = page }
        if window?.isVisible != true { window?.center() }
        // After the status menu has finished closing, or the activation is lost to the app below.
        DispatchQueue.main.async { [weak self] in
            // A menu-bar-only app is not allowed to take focus; as a regular app (Dock icon while
            // Settings is open, like most menu-bar apps) it is.
            if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
            bringAppToFront()
            self?.showWindow(nil)
            self?.window?.orderFrontRegardless()
            self?.window?.makeKeyAndOrderFront(nil)
        }
    }

    func windowWillClose(_ notification: Notification) {
        RecorderState.shared.recordingID = nil
        DispatchQueue.main.async { refreshActivationPolicy() }   // menu bar only once no window is left
    }
    /// Switching away (another app, minimise) ends a recording, so hotkeys never stay off.
    func windowDidResignKey(_ notification: Notification) { RecorderState.shared.recordingID = nil }
    func windowDidMiniaturize(_ notification: Notification) { RecorderState.shared.recordingID = nil }
}

// MARK: - Model

enum SettingsPage: String, CaseIterable, Identifiable {
    case shortcuts = "Shortcuts", gestures = "Gestures", cheatSheet = "Cheat Sheet"
    case windows = "Windows & Layouts", capture = "Capture & Scan", clipboard = "Clipboard", shelf = "Shelf & Text", utilities = "Utilities", desk = "Desk Handoff"
    case permissions = "Permissions", sync = "iCloud Sync", updates = "Updates"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .shortcuts: "command"; case .gestures: "hand.draw"; case .cheatSheet: "list.bullet.rectangle"
        case .windows: "rectangle.split.2x1"; case .capture: "qrcode.viewfinder"; case .clipboard: "list.clipboard"; case .shelf: "tray.full"
        case .utilities: "mic"; case .desk: "display.2"; case .permissions: "lock.shield"; case .sync: "icloud"; case .updates: "arrow.down.circle"
        }
    }
    static let groups: [(String, [SettingsPage])] = [
        ("Controls", [.shortcuts, .gestures, .cheatSheet]),
        ("Features", [.windows, .capture, .clipboard, .shelf, .utilities, .desk]),
        ("System", [.permissions, .sync, .updates]),
    ]
}

/// Re-renders the window whenever settings or hotkeys change, from anywhere (menu, sync, recorder).
final class SettingsModel: ObservableObject {
    static let shared = SettingsModel()
    @Published var page: SettingsPage = .shortcuts { didSet { RecorderState.shared.recordingID = nil } }
    @Published var tick = 0
    private var observers: [Any] = []
    init() {
        for name in [UserDefaults.didChangeNotification, .hotkeysChanged, .updatesChanged] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.tick &+= 1
            })
        }
    }
    func module(_ m: Module) -> Binding<Bool> {
        Binding(get: { _ = self.tick; return m.isOn }, set: { m.isOn = $0; log("module \(m.rawValue): \($0 ? "on" : "off")"); appDelegate?.applyModules() })
    }
}

var appDelegate: AppDelegate? { NSApp.delegate as? AppDelegate }

// MARK: - Root

struct SettingsRoot: View {
    @ObservedObject var model = SettingsModel.shared
    var body: some View {
        HStack(spacing: 0) {
            Sidebar(model: model)
                .frame(width: 208)
            Rectangle().fill(Ink.ink).frame(width: 1)
            ScrollView {
                page.padding(.horizontal, 28).padding(.top, 40).padding(.bottom, 24)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Ink.paper)
        }
        .background(Ink.paper)
        .ignoresSafeArea()
        .tint(Ink.red)
    }

    @ViewBuilder private var page: some View {
        switch model.page {
        case .shortcuts: ShortcutsPage(model: model)
        case .gestures: GesturesPage(model: model)
        case .cheatSheet: CheatSheetPage(model: model)
        case .windows: WindowsPage(model: model)
        case .capture: CapturePage(model: model)
        case .clipboard: ClipboardPage(model: model)
        case .shelf: ShelfSettingsPage(model: model)
        case .utilities: UtilitiesPage(model: model)
        case .desk: DeskPage(model: model)
        case .permissions: PermissionsPage(model: model)
        case .sync: SyncPage(model: model)
        case .updates: UpdatesPage(model: model)
        }
    }
}

struct Sidebar: View {
    @ObservedObject var model: SettingsModel
    @FocusState private var focused: SettingsPage?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                BrandMark()
                VStack(alignment: .leading, spacing: 1) {
                    Text("Super App").font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.ink)
                    Text(statusLine).font(.system(size: 11)).foregroundStyle(Ink.soft)
                }
            }
            .padding(.horizontal, 20).padding(.top, 40).padding(.bottom, 12)

            ForEach(SettingsPage.groups, id: \.0) { group in
                Text(group.0)
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.soft)
                    .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 4)
                ForEach(group.1) { p in
                    let on = model.page == p
                    Button { model.page = p } label: {
                        HStack(spacing: 8) {
                            Image(systemName: p.symbol).frame(width: 16)
                            Text(p.rawValue)
                            Spacer(minLength: 4)
                            if let badge = badge(p) {
                                Text(badge).font(.system(size: 11, weight: .bold)).foregroundStyle(on ? Ink.litText : Ink.redText)
                            }
                        }
                        .font(.system(size: 13))
                        .foregroundStyle(on ? Ink.litText : Ink.ink)
                        .padding(.horizontal, 8).frame(height: 28)
                        .background(RoundedRectangle(cornerRadius: 4).fill(on ? Ink.lit : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focused($focused, equals: p)
                    .padding(.horizontal, 12)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            Spacer(minLength: 12)
            Rectangle().fill(Ink.rule).frame(height: 1)
            ModeControl().padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 14)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Ink.console)
        .onMoveCommand { dir in
            let all = SettingsPage.allCases
            guard let i = all.firstIndex(of: model.page) else { return }
            if dir == .down, i + 1 < all.count { model.page = all[i + 1]; focused = model.page }
            if dir == .up, i > 0 { model.page = all[i - 1]; focused = model.page }
        }
    }

    private var statusLine: String {
        _ = model.tick
        return !isEnabled ? "Paused" : isDryRun ? "Dry run" : "Live"
    }

    private func badge(_ p: SettingsPage) -> String? {
        _ = model.tick
        switch p {
        case .permissions:
            let missing = (AXIsProcessTrusted() ? 0 : 1) + (CGPreflightScreenCaptureAccess() ? 0 : 1)
            return missing > 0 ? "\(missing)" : nil
        case .shortcuts:
            let n = hotkeys.filter { !conflicts(for: $0).isEmpty || failedHotkeys.contains($0.id) }.count
            return n > 0 ? "!" : nil
        default: return nil
        }
    }
}

/// Live / dry run, and pause, at the foot of the sidebar. Same edges and selection fill as the nav rows.
struct ModeControl: View {
    @ObservedObject var model = SettingsModel.shared
    var body: some View {
        let _ = model.tick
        VStack(alignment: .leading, spacing: 6) {
            Text("Mode").font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.soft)
                .padding(.horizontal, 8)
            HStack(spacing: 0) {
                segment("Live", on: !isDryRun) { isDryRun = false }
                Rectangle().fill(Ink.ink).frame(width: 1)
                segment("Dry Run", on: isDryRun) { isDryRun = true }
            }
            .frame(height: 26)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Ink.ink, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .accessibilityElement(children: .contain).accessibilityLabel("Mode")

            Button { isEnabled.toggle(); appDelegate?.applyModules() } label: {
                HStack(spacing: 8) {
                    Image(systemName: isEnabled ? "pause.circle" : "play.circle").frame(width: 16)
                    Text(isEnabled ? "Pause Super App" : "Resume Super App")
                    Spacer(minLength: 0)
                }
                .font(.system(size: 13)).foregroundStyle(isEnabled ? Ink.ink : Ink.redText)
                .padding(.horizontal, 8).frame(height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
    }

    private func segment(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button {
            action(); appDelegate?.applyModules()
        } label: {
            Text(title).font(.system(size: 12, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? Ink.litText : Ink.ink)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(on ? Ink.lit : Ink.key)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? [.isSelected, .isButton] : .isButton)
    }
}

// MARK: - Shared page parts

struct PageHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: Trailing
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center) {
                Text(title).font(.system(size: 22, weight: .bold)).foregroundStyle(Ink.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                trailing
            }
            Text(subtitle).font(.system(size: 13)).foregroundStyle(Ink.soft)
        }
        .padding(.bottom, 12)
        .overlay(alignment: .bottom) { Rectangle().fill(Ink.ink).frame(height: 2) }
        .padding(.bottom, 16)
    }
}

extension PageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String) { self.init(title: title, subtitle: subtitle) { EmptyView() } }
}

/// One feature line: name, what it does, what it replaces, and its switch.
struct FeatureRow: View {
    let module: Module
    let detail: String
    @ObservedObject var model: SettingsModel
    /// Compact: a section line above a group of bindings (ink rule below).
    var compact = false
    var body: some View {
        HStack(alignment: compact ? .firstTextBaseline : .top, spacing: compact ? 10 : 16) {
            if compact {
                // One line, so the bindings below stay in view; full text on hover.
                Text(module.rawValue).font(.system(size: 13, weight: .bold)).foregroundStyle(Ink.ink).fixedSize()
                Text(module.replaces ?? detail).font(.system(size: 12)).foregroundStyle(Ink.soft)
                    .lineLimit(1).truncationMode(.tail)
                    .help(detail + (module.replaces.map { " " + $0 } ?? ""))
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    Text(module.rawValue).font(.system(size: 14, weight: .bold)).foregroundStyle(Ink.ink)
                    Text(detail + (module.replaces.map { " " + $0 } ?? ""))
                        .font(.system(size: 12)).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            InkToggle(title: module.rawValue, isOn: model.module(module)).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
        }
        .padding(.top, compact ? 10 : 12).padding(.bottom, compact ? 6 : 12)
        .overlay(alignment: .bottom) { Rectangle().fill(compact ? Ink.ink : Ink.rule).frame(height: 1) }
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 13, weight: .bold)).foregroundStyle(Ink.ink)
            .padding(.top, 20).padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottom) { Rectangle().fill(Ink.ink).frame(height: 1) }
    }
}

struct Note: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Bindings (keyboard drawing + numbered rows), shared by Shortcuts and feature pages

extension Module {
    /// Where the default binding came from, shown on each row.
    var source: String? {
        switch self {
        case .windowKeys, .snapping: "From Rectangle Pro"
        case .screenshots: "From CleanShot X"
        case .clipboard: "From Paste"
        case .gestures: "From BetterTouchTool"
        default: nil
        }
    }
}

struct BindingsBlock: View {
    /// Each module with a one-line description of what it does.
    let modules: [(Module, String)]
    var showDiagram = true
    @ObservedObject var model: SettingsModel
    @ObservedObject private var recorder = RecorderState.shared
    @State private var hovered: String?
    @State private var selected: String?
    @FocusState private var focused: String?

    private var items: [Hotkey] { modules.flatMap { m in hotkeys.filter { $0.module == m.0 } } }

    var body: some View {
        let _ = model.tick
        let numbered = Array(items.enumerated())
        let focus = recorder.recordingID ?? focused ?? selected ?? hovered
        VStack(alignment: .leading, spacing: 0) {
            if showDiagram {
                KeyboardDiagram(
                    callouts: numbered.compactMap { i, hk in hk.combo.map { KeyCallout(number: i + 1, combo: $0) } },
                    highlight: focus.flatMap { hotkey($0)?.combo },
                    recording: recorder.recordingID != nil,
                    recordingNumber: numbered.first { $0.element.id == recorder.recordingID }.map { $0.offset + 1 })
                    .padding(.bottom, 4)
            }
            ForEach(modules, id: \.0) { m, detail in
                FeatureRow(module: m, detail: detail, model: model, compact: true)
                ForEach(numbered.filter { $0.element.module == m }, id: \.element.id) { i, hk in
                    ShortcutRow(number: i + 1, hotkey: hk, selected: focus == hk.id, recording: recorder.recordingID == hk.id,
                                focused: $focused)
                        .onHover { hovered = $0 ? hk.id : (hovered == hk.id ? nil : hovered) }
                        .onTapGesture { selected = hk.id }
                }
            }
        }
    }
}

struct ShortcutRow: View {
    let number: Int
    let hotkey: Hotkey
    var selected = false
    var recording = false
    var focused: FocusState<String?>.Binding

    var body: some View {
        let clash = conflicts(for: hotkey)
        let failed = failedHotkeys.contains(hotkey.id)
        let problem: String? = !clash.isEmpty ? "Same keys as \(clash.map(\.title).joined(separator: ", "))"
            : failed ? "Another app already uses these keys" : nil
        let off = !hotkey.module.isOn
        HStack(spacing: 12) {
            CalloutMarker(number: number, size: 18, recording: recording).frame(width: 26, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(hotkey.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.ink)
                if let problem {
                    Text(problem).font(.system(size: 12)).foregroundStyle(Ink.redText)
                } else if !hotkey.isDefault {
                    Text("Changed · default \(hotkey.defaultCombo.label)").font(.system(size: 12)).foregroundStyle(Ink.soft)
                } else if let src = hotkey.module.source {
                    Text(src).font(.system(size: 12)).foregroundStyle(Ink.soft)
                }
            }
            .accessibilityHidden(true)
            Spacer(minLength: 8)
            if !hotkey.isDefault {
                Button { hotkey.set(hotkey.defaultCombo) } label: { Image(systemName: "arrow.uturn.backward") }
                    .buttonStyle(.borderless).foregroundStyle(Ink.soft).help("Reset to \(hotkey.defaultCombo.label)")
                    .accessibilityLabel("Reset \(hotkey.title) to \(hotkey.defaultCombo.label)")
            }
            KeycapCell(id: hotkey.id, title: hotkey.title, combo: hotkey.combo,
                       status: problem.map { "conflict: \($0)" } ?? (off ? "feature off" : nil), inactive: off) { hotkey.set($0) }
                .focused(focused, equals: hotkey.id)
            Group {
                if problem != nil { Stamp(kind: .conflict) } else if hotkey.combo == nil { Stamp(kind: .unbound) }
            }
            .frame(width: 80, alignment: .trailing)
        }
        .frame(height: 36)
        .padding(.horizontal, 4)
        .background(selected ? Ink.key : .clear)
        .overlay(alignment: .bottom) { Rectangle().fill(Ink.rule).frame(height: 1) }
        .contentShape(Rectangle())
    }
}

// MARK: - Shortcuts

enum ShortcutGroup: String, CaseIterable {
    case windows = "Windows", capture = "Capture", utilities = "Clipboard, Shelf & Mic"
    var modules: [(Module, String)] {
        switch self {
        case .windows: [(.windowKeys, "Halves, thirds, maximize, tidy and tile, with a 5 pt gap.")]
        case .capture: [(.scan, "Text and QR codes from a dragged area."),
                        (.screenshots, "Screenshots go to the clipboard.")]
        case .utilities: [(.clipboard, "History picker with preview and transforms."),
                          (.shelf, "Holds files while you switch apps."),
                          (.selectionBar, "Actions for selected text."),
                          (.mic, "Mutes the microphone in every app.")]
        }
    }
}

struct ShortcutsPage: View {
    @ObservedObject var model: SettingsModel
    @State private var group: ShortcutGroup = .windows

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Shortcuts", subtitle: "Click a key cell, then press the new combo. ⎋ cancels, ⌫ clears.") {
                Picker("Group", selection: $group) {
                    ForEach(ShortcutGroup.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            BindingsBlock(modules: group.modules, model: model).id(group)
        }
    }
}

// MARK: - Gestures

struct GesturesPage: View {
    @ObservedObject var model: SettingsModel
    var body: some View {
        let _ = model.tick
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Gestures", subtitle: "Each gesture sends a shortcut you can change.") {
                InkToggle(title: "Gestures", isOn: model.module(.gestures))
            }
            Note(text: deviceLine)
            ForEach([("Trackpad", false), ("Magic Mouse", true)], id: \.0) { title, mouse in
                SectionTitle(text: title)
                ForEach(Gesture.allCases.filter { $0.isMouse == mouse }, id: \.self) { g in
                    GestureRow(gesture: g)
                }
                if !mouse { SlidersSection(model: model) }
            }
        }
    }
    private var deviceLine: String {
        let pads = deviceInfo.filter { !$0.isMouse }.count, mice = deviceInfo.filter(\.isMouse).count
        return "From BetterTouchTool. Connected: \(pads) trackpad\(pads == 1 ? "" : "s"), \(mice == 0 ? "no Magic Mouse" : "Magic Mouse"). macOS's own 3-finger gestures must stay off."
    }
}

struct SlidersSection: View {
    @ObservedObject var model: SettingsModel
    private func bind<T>(_ get: @escaping () -> T, _ set: @escaping (T) -> Void) -> Binding<T> {
        Binding(get: { _ = model.tick; return get() }, set: { set($0); model.tick += 1 })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(Module.sliders.rawValue).font(.system(size: 13, weight: .bold)).foregroundStyle(Ink.ink)
                Spacer()
                InkToggle(title: Module.sliders.rawValue, isOn: model.module(.sliders))
            }
            .padding(.top, 20).padding(.bottom, 6)
            .overlay(alignment: .bottom) { Rectangle().fill(Ink.ink).frame(height: 1) }
            Note(text: "Hold \(SliderSettings.key.inline) and slide one finger up or down. The pointer stays where it is. Brightness is for the display the pointer is on.")
                .padding(.vertical, 10)
            ForEach(SliderSide.allCases, id: \.self) { side in
                row {
                    SliderGlyph(side: side, share: CGFloat(SliderSettings.zone.share))
                    Text("\(side.rawValue) side").font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.ink).accessibilityHidden(true)
                    Spacer()
                    picker("\(side.rawValue) side", SliderAction.allCases, bind({ SliderSettings.action(side) }, { SliderSettings.setAction(side, $0) }), width: 230)
                }
            }
            row {
                Text("Hold").font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.ink).accessibilityHidden(true)
                Spacer()
                picker("Hold", SliderKey.allCases, bind({ SliderSettings.key }, { SliderSettings.key = $0 }), width: 230)
            }
            row {
                Text("Slider width").font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.ink).accessibilityHidden(true)
                Spacer()
                picker("Slider width", SliderZone.allCases, bind({ SliderSettings.zone }, { SliderSettings.zone = $0 }), width: 230)
            }
        }
    }
    private func row<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 14, content: content).frame(height: 52)
            .overlay(alignment: .bottom) { Rectangle().fill(Ink.rule).frame(height: 1) }
    }
    private func picker<T: RawRepresentable & Hashable>(_ title: String, _ all: [T], _ sel: Binding<T>, width: CGFloat) -> some View where T.RawValue == String {
        Picker(title, selection: sel) { ForEach(all, id: \.self) { Text($0.rawValue).tag($0) } }
            .pickerStyle(.segmented).labelsHidden().frame(width: width, alignment: .trailing)
    }
}

struct GestureRow: View {
    let gesture: Gesture
    var body: some View {
        let name = gesture.shortName.prefix(1).uppercased() + gesture.shortName.dropFirst()
        HStack(spacing: 14) {
            GestureGlyph(mouse: gesture.isMouse, fingers: gesture.fingers, motion: gesture.motion)
            Text(name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.ink).accessibilityHidden(true)
            Spacer()
            if gesture.motion == .tap {
                Text("⌘-Click").font(.system(size: 13, weight: .semibold)).tracking(1).foregroundStyle(Ink.ink)
                    .frame(width: 124, height: 26)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Ink.rule, lineWidth: 1.25))
                    .help("Taps always ⌘-click at the pointer")
                    .accessibilityLabel("\(name): command click, fixed")
            } else {
                KeycapCell(id: "gesture.\(gesture.id)", title: name, combo: gestureCombo(gesture), inactive: !Module.gestures.isOn) { setGestureOutput(gesture, $0) }
            }
            Group { if gesture.motion != .tap && gestureCombo(gesture) == nil { Stamp(kind: .unbound) } }
                .frame(width: 80, alignment: .trailing)
        }
        .frame(height: 52)
        .overlay(alignment: .bottom) { Rectangle().fill(Ink.rule).frame(height: 1) }
    }
}

// MARK: - Cheat sheet

struct CheatSheetPage: View {
    @ObservedObject var model: SettingsModel
    var body: some View {
        let _ = model.tick
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Cheat Sheet", subtitle: "Hold ⌘ on its own to see every shortcut and gesture.") {
                InkToggle(title: "Cheat Sheet", isOn: model.module(.cheatSheet))
            }
            HStack {
                Text("Hold for").font(.system(size: 13)).foregroundStyle(Ink.ink)
                Picker("Hold for", selection: Binding(get: { CheatSheet.holdDelay }, set: { CheatSheet.holdDelay = $0 })) {
                    Text("0.6 s").tag(0.6); Text("0.9 s").tag(0.9); Text("1.2 s").tag(1.2)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 200)
                Spacer()
                Button("Show Now") { CheatSheet.shared.show(pinned: true) }
            }
            .padding(.bottom, 16)
            CheatSheetContent(compact: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 6).fill(Ink.key))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Ink.ink, lineWidth: 1.5))
        }
    }
}

// MARK: - Features

struct WindowsPage: View {
    @ObservedObject var model: SettingsModel
    var body: some View {
        let _ = model.tick
        let l = Layouts.shared
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Windows & Layouts", subtitle: "Snap, tile and remember where windows go on each display setup.")
            FeatureRow(module: .windowKeys, detail: "Halves, thirds, maximize, tidy and tile on ⌥⌘ keys, with your 5 pt gap.", model: model)
            FeatureRow(module: .snapping, detail: "Drag a window to the left, top or right edge to snap it.", model: model)
            FeatureRow(module: .layouts, detail: "Remembers window positions per display setup and restores them when that setup reconnects.", model: model)
            SectionTitle(text: "This display setup")
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(l.shortName(l.currentKey)).font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.ink)
                    Text(l.currentLayout.map { "\($0.windows.count) windows, \($0.pinned ? "saved" : "remembered") \($0.savedAt.formatted(.relative(presentation: .named)))" } ?? "No layout yet")
                        .font(.system(size: 12)).foregroundStyle(Ink.soft)
                }
                Spacer()
                Button("Restore") { l.restore() }.disabled(l.currentLayout == nil)
                Button("Save Now") { l.save(pinned: true); model.tick += 1 }
            }
            .padding(.vertical, 10)
            Toggle("Remember automatically every few minutes", isOn: Binding(get: { l.autoRemember }, set: { l.autoRemember = $0 }))
                .font(.system(size: 13)).foregroundStyle(Ink.ink)
            let others = l.allSetups.filter { $0.0 != l.currentKey }
            if !others.isEmpty {
                SectionTitle(text: "Other setups")
                ForEach(others, id: \.0) { k, v in
                    HStack {
                        Text(l.shortName(k)).font(.system(size: 13)).foregroundStyle(Ink.ink)
                        Spacer()
                        Text("\(v.windows.count) windows").font(.system(size: 12)).foregroundStyle(Ink.soft)
                        Button("Forget") { l.forget(k); model.tick += 1 }.buttonStyle(.borderless).foregroundStyle(Ink.redText)
                    }
                    .padding(.vertical, 6)
                }
            }
        }
    }
}

struct CapturePage: View {
    @ObservedObject var model: SettingsModel
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Capture & Scan", subtitle: "Screenshots to the clipboard, text and QR codes straight off the screen.")
            BindingsBlock(modules: ShortcutGroup.capture.modules, model: model)
            Note(text: "Both need Screen Recording permission. QR codes decode OpenID4VP requests, credential offers and JWTs. Text recognition runs on this Mac and cannot read Turkish.").padding(.top, 12)
        }
    }
}

struct ClipboardPage: View {
    @ObservedObject var model: SettingsModel
    var body: some View {
        let _ = model.tick
        let c = Clipboard.shared
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Clipboard", subtitle: "History, pins, preview and transforms.")
            BindingsBlock(modules: [(.clipboard, "↩ pastes, ⌘T transforms, ⌘P pins, ⌘1 to ⌘9 paste quickly.")], showDiagram: false, model: model)
            SectionTitle(text: "Stored on this Mac")
            HStack {
                Text("\(c.items.count) items, \(c.items.filter(\.pinned).count) pinned").font(.system(size: 13)).foregroundStyle(Ink.ink)
                Spacer()
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([c.dir]) }
                Button("Clear History") { c.clear(); model.tick += 1 }
            }
            .padding(.vertical, 10)
            Note(text: "Up to 300 items. Pinned items are kept. Password-manager copies are never stored, and clipboard contents never leave this Mac or reach the log.")
            SectionTitle(text: "Transforms (⌘T in the picker)")
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 6) {
                ForEach(Transform.allCases, id: \.self) { t in
                    Text(t.rawValue).font(.system(size: 13)).foregroundStyle(Ink.ink)
                }
            }
            .padding(.top, 10)
        }
    }
}

struct UtilitiesPage: View {
    @ObservedObject var model: SettingsModel
    var body: some View {
        let _ = model.tick
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Utilities", subtitle: "Microphone, system monitor, Keep Awake and the colour picker.")
            BindingsBlock(modules: [(.mic, "Mutes every app. Input: \(Mic.shared.deviceDescription)."),
                                    (.monitor, "CPU, GPU, memory, network and disk, with the busiest processes and power controls.")],
                          showDiagram: false, model: model)
            SectionTitle(text: "Keep Awake")
            HStack {
                Text(KeepAwake.shared.statusText).font(.system(size: 13)).foregroundStyle(Ink.ink)
                Spacer()
                if KeepAwake.shared.isOn { Button("Turn Off") { KeepAwake.shared.stop(); model.tick += 1 } }
                Menu("Turn On For") {
                    ForEach(Array(KeepAwake.durations.enumerated()), id: \.offset) { _, d in
                        Button(d.0) { KeepAwake.shared.start(for: d.1); model.tick += 1 }
                    }
                }
                .fixedSize()
            }
            .padding(.vertical, 10)
            Toggle("Keep the display on too", isOn: Binding(get: { KeepAwake.shared.keepDisplayOn }, set: { KeepAwake.shared.keepDisplayOn = $0 }))
                .font(.system(size: 13)).foregroundStyle(Ink.ink)
            SectionTitle(text: "Colour picker")
            HStack {
                Text("Copy as").font(.system(size: 13)).foregroundStyle(Ink.ink)
                Picker("Copy as", selection: Binding(get: { ColorPicker.shared.format }, set: { ColorPicker.shared.format = $0 })) {
                    ForEach(ColorFormat.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden().fixedSize()
                Spacer()
                ForEach(ColorPicker.shared.recent.prefix(6), id: \.self) { hex in
                    RoundedRectangle(cornerRadius: 3).fill(Color(nsColor: ColorPicker.shared.color(hex: hex) ?? .clear))
                        .frame(width: 18, height: 18).overlay(RoundedRectangle(cornerRadius: 3).stroke(Ink.ink, lineWidth: 1))
                        .help(hex)
                }
                Button("Pick Colour") { ColorPicker.shared.pick() }
            }
            .padding(.vertical, 10)
            SectionTitle(text: "Menu bar")
            PillSettings(model: model)
        }
    }
}

struct PillSettings: View {
    @ObservedObject var model: SettingsModel
    var body: some View {
        let _ = model.tick
        FeatureRow(module: .pill, detail: "macOS 27.3 counts the apps that can control this Mac in a pill below the menu bar. This hides it for all of them, including apps you add later. Their access stays the same; review it in System Settings, Privacy & Security.", model: model)
            .disabled(!OverridePill.supported)
        if !OverridePill.supported {
            Note(text: "Needs macOS 27.3 or later.").padding(.top, 8)
        } else if Module.pill.isOn {
            HStack(alignment: .center, spacing: 12) {
                Note(text: line)
                Spacer(minLength: 12)
                if OverridePill.shared.status == .needsAccess { Button("Allow Access…") { OverridePill.shared.requestAccess() } }
            }
            .padding(.top, 10)
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Remove the leftover icon too").font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.ink)
                    Note(text: "macOS then shows a plain icon that cannot be dragged away. It returns after login, wake or unlock, so you may see it for a few seconds before it goes. With both on, only System Settings shows which apps can control this Mac.")
                }
                Spacer(minLength: 12)
                InkToggle(title: "Remove the leftover icon too", isOn: Binding(get: { _ = model.tick; return OverrideIcon.wanted },
                                                                               set: { OverrideIcon.wanted = $0; appDelegate?.applyModules(); model.tick += 1 }))
            }
            .padding(.top, 14)
            if OverrideIcon.wanted {
                HStack(alignment: .center, spacing: 12) {
                    Note(text: iconLine)
                    Spacer(minLength: 12)
                    if OverrideIcon.shared.status == .needsAccess {
                        Button("Allow Access…") { if FileGrant.controlCenter.request() { OverrideIcon.shared.sync() } }
                    }
                }
                .padding(.top, 8)
            }
        }
    }

    private var iconLine: String {
        if isDryRun { return "Dry Run is on, so the icon stays." }
        if !AXIsProcessTrusted() { return "Needs Accessibility, to see whether the icon is there." }
        switch OverrideIcon.shared.status {
        case .off: return "Paused."
        case .watching: return "Watching for the icon."
        case .removed: return "Removed. It is taken out again whenever macOS brings it back."
        case .needsAccess: return "macOS protects Control Center's settings. Allow Super App to edit that one folder."
        case .stuck: return "macOS kept the icon. Super App tries again later."
        }
    }

    private var line: String {
        if isDryRun { return "Dry Run is on, so nothing is hidden." }
        switch OverridePill.shared.status {
        case .off: return "Paused."
        case .working: return "Checking…"
        case .needsAccess: return "macOS protects the settings file this changes. Allow Super App to edit that one file."
        case .unreadable: return "The macOS settings file could not be read, so nothing was changed."
        case .saved(let n): return "Hidden for \(n) \(n == 1 ? "app" : "apps"). macOS shows a plain icon instead."
        }
    }
}

// MARK: - System

struct PermissionsPage: View {
    @ObservedObject var model: SettingsModel
    var body: some View {
        let _ = model.tick
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Permissions", subtitle: "What macOS has to allow, and which features need it.")
            row("Accessibility", "Gestures, trackpad sliders, window shortcuts, snapping, layouts, paste-back, cheat sheet.", AXIsProcessTrusted(),
                "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
            row("Screen Recording", "Screenshots, copy text from screen, scan QR codes.", CGPreflightScreenCaptureAccess(),
                "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
            HStack {
                Toggle("Launch at login", isOn: Binding(get: { SMAppService.mainApp.status == .enabled }, set: { on in
                    do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
                    catch { log("launch at login failed: \(error)") }
                    model.tick += 1
                }))
                .font(.system(size: 13)).foregroundStyle(Ink.ink)
            }
            .padding(.top, 20)
            Button("Check Again") { model.tick += 1 }.buttonStyle(.borderless).foregroundStyle(Ink.redText).padding(.top, 8)
        }
    }
    private func row(_ title: String, _ detail: String, _ ok: Bool, _ url: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Ink.ink)
                Text(detail).font(.system(size: 13)).foregroundStyle(Ink.soft)
            }
            Spacer()
            Stamp(kind: ok ? .granted : .needed)
            Button(ok ? "Open" : "Grant…") {
                if title == "Screen Recording", !ok { _ = CGRequestScreenCaptureAccess() }
                NSWorkspace.shared.open(URL(string: url)!)
            }
        }
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { Rectangle().fill(Ink.rule).frame(height: 1) }
    }
}

struct UpdatesPage: View {
    @ObservedObject var model: SettingsModel
    var body: some View {
        let _ = model.tick
        let u = Updates.shared
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Updates", subtitle: "New versions come from GitHub and install in place.")
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(headline(u)).font(.system(size: 14, weight: .semibold))
                        .foregroundStyle({ if case .failed = u.state { return Ink.redText } else { return Ink.ink } }())
                    Text("Version \(u.current)" + (u.lastChecked.map { " · checked \($0.formatted(.relative(presentation: .named)))" } ?? ""))
                        .font(.system(size: 12)).foregroundStyle(Ink.soft)
                }
                Spacer()
                switch u.state {
                case .ready(let v): Button("Install \(v) and Relaunch") { u.installAndRelaunch() }.keyboardShortcut(.defaultAction)
                case .downloading: ProgressView().controlSize(.small)
                case .failed:
                    Button("Try Again") { u.check(userInitiated: true) }
                    Button("Download from GitHub") { if let a = u.available { NSWorkspace.shared.open(a.dmg ?? a.page) } }
                case .idle: Button("Check Now") { u.check(userInitiated: true) }
                }
            }
            .padding(.vertical, 12)
            SectionTitle(text: "Automatically")
            switchRow("Check for updates daily", "Reads the latest release from github.com/mhrsntrk/super-app once a day and downloads it when it is newer.",
                      Binding(get: { _ = model.tick; return u.enabled }, set: { u.enabled = $0; model.tick += 1 }))
            switchRow("Install when Super App quits", "A downloaded update goes in the next time you quit, instead of waiting for you to choose Install.",
                      Binding(get: { _ = model.tick; return u.installOnQuit }, set: { u.installOnQuit = $0; model.tick += 1 }))
            SectionTitle(text: "What is checked")
            Note(text: "An update is installed only if it is signed by the same Developer ID team as this copy, the signature is valid and Gatekeeper accepts it. Anything else is discarded and you get a download link instead. Permissions carry over. If another account on this Mac installed Super App, macOS asks for an administrator password once.")
                .padding(.top, 8)
            HStack {
                Button("Release Notes") { NSWorkspace.shared.open(URL(string: "https://github.com/\(Updates.repo)/releases")!) }
                Spacer()
            }
            .padding(.top, 12)
        }
    }

    private func headline(_ u: Updates) -> String {
        switch u.state {
        case .ready(let v): return "Super App \(v) is ready to install"
        case .downloading(let v): return "Downloading Super App \(v)…"
        case .failed(let v): return "Super App \(v) could not be installed automatically"
        case .idle: return u.lastChecked == nil ? "Not checked yet" : "Super App is up to date"
        }
    }

    private func switchRow(_ title: String, _ detail: String, _ on: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.ink)
                Text(detail).font(.system(size: 12)).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            InkToggle(title: title, isOn: on)
        }
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(Ink.rule).frame(height: 1) }
    }
}

struct SyncPage: View {
    @ObservedObject var model: SettingsModel
    var body: some View {
        let _ = model.tick
        let s = SettingsSync.shared
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "iCloud Sync", subtitle: "Keep this Mac and your other Macs set up the same way.") {
                InkToggle(title: "iCloud Sync", isOn: Binding(get: { s.isEnabled }, set: { s.isEnabled = $0; model.tick += 1 }))
            }
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(status(s)).font(.system(size: 14, weight: .semibold)).foregroundStyle(s.lastError == nil ? Ink.ink : Ink.redText)
                    Text("iCloud Drive › Super App › settings.json").font(.system(size: 12)).foregroundStyle(Ink.soft)
                }
                Spacer()
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([s.fileURL]) }.disabled(!s.isEnabled)
                Button("Sync Now") { s.syncNow(); model.tick += 1 }.disabled(!s.isEnabled)
            }
            .padding(.vertical, 12)
            SectionTitle(text: "What syncs")
            Note(text: "Feature switches, every shortcut and gesture binding, trackpad sliders, cheat sheet timing, colour format, Keep Awake display option, selection bar trigger. The drag shelf's items sync too when it is kept in iCloud Drive (only what you drop there).").padding(.top, 8)
            SectionTitle(text: "What stays on this Mac")
            Note(text: "Clipboard history and pins, originals of shrunk images, display layouts, dry run and pause, permissions, logs.").padding(.top, 8)
        }
    }
    private func status(_ s: SettingsSync) -> String {
        if !s.isEnabled { return "Sync is off" }
        if let e = s.lastError { return e }
        guard let d = s.lastSynced else { return "Waiting for iCloud Drive" }
        let me = Host.current().localizedName
        return "Synced \(d.formatted(.relative(presentation: .named)))" + (s.lastSource.map { $0 == me ? " from this Mac" : " from \($0)" } ?? "")
    }
}

// MARK: - Shelf & Text

struct ShelfSettingsPage: View {
    @ObservedObject var model: SettingsModel
    var body: some View {
        let _ = model.tick
        let store = ShelfStore.shared
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Shelf & Text", subtitle: "Hold files while you switch apps, act on selected text, shrink copied images.")
            BindingsBlock(modules: [(.shelf, "Shake the pointer while dragging, or use the shortcut.")], showDiagram: false, model: model)
            HStack {
                Toggle("Keep the shelf in iCloud Drive, shared with my other Macs",
                       isOn: Binding(get: { ShelfStore.useICloud }, set: { ShelfStore.useICloud = $0; model.tick += 1 }))
                    .font(.system(size: 13)).foregroundStyle(Ink.ink)
                Spacer()
                Button("Show Shelf") { ShelfPanel.shared.show(near: nil) }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([store.dir]) }
            }
            .padding(.vertical, 10)
            Note(text: "\(store.items.count) items. Only what you drop on the shelf goes to iCloud; clipboard history never does. Large drops ask first. Removing an item moves it to the Trash.")

            BindingsBlock(modules: [(.selectionBar, "Copy, search, decode, format and clean selected text.")], showDiagram: false, model: model)
                .padding(.top, 12)
            HStack {
                Text("Show the bar on").font(.system(size: 13)).foregroundStyle(Ink.ink)
                Picker("Show the bar on", selection: Binding(get: { SelectionBar.trigger }, set: { SelectionBar.trigger = $0; model.tick += 1 })) {
                    ForEach(SelectionTrigger.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden().fixedSize()
                Spacer()
            }
            .padding(.vertical, 10)
            Note(text: "Text is read through Accessibility, never by copying. Password fields are skipped. ⇧-click an action to replace the selection where the app allows it.")

            FeatureRow(module: .shrinkImages, detail: "Copied screenshots and images are re-encoded smaller before you paste. The last 10 originals are kept on this Mac.", model: model)
                .padding(.top, 12)
            HStack {
                Spacer()
                Button("Put Last Original Back on the Clipboard") { ImageShrink.restoreLastOriginal() }
            }
            .padding(.top, 4)
        }
    }
}
