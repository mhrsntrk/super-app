// First-run setup: welcome, permissions, features, mode. Shown once on a fresh install,
// and again from the menu (Setup Guide…). Handheld Manual look, like Settings.

import AppKit
import ServiceManagement
import SwiftUI

enum SetupStep: Int, CaseIterable {
    case welcome, permissions, features, ready
    var title: String {
        switch self { case .welcome: "Welcome"; case .permissions: "Permissions"; case .features: "Features"; case .ready: "Ready" }
    }
}

final class SetupModel: ObservableObject {
    static let shared = SetupModel()
    /// Persisted so a relaunch (Screen Recording asks for one) comes back to the same step.
    @Published var step: SetupStep = SetupStep(rawValue: defaults.integer(forKey: "Setup.step")) ?? .welcome {
        didSet { defaults.set(step.rawValue, forKey: "Setup.step") }
    }
    @Published var tick = 0
}

final class SetupWindow: NSWindowController, NSWindowDelegate {
    static let shared = SetupWindow()

    /// A fresh install: no setup finished and nothing chosen yet. Existing installs are marked done quietly.
    static var shouldShowOnLaunch: Bool {
        if defaults.bool(forKey: "Setup.done") { return false }
        let used = defaults.dictionaryRepresentation().keys.contains { $0.hasPrefix("Module.") || $0 == "DryRun" || $0.hasPrefix("Hotkey.") }
        if used { defaults.set(true, forKey: "Setup.done"); return false }
        return true
    }

    init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 660),
                         styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = "Set Up Super App"
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: SetupRoot())
        super.init(window: w)
        w.delegate = self
    }
    required init?(coder: NSCoder) { fatalError() }

    func show() {
        if window?.isVisible != true { window?.center() }
        DispatchQueue.main.async { [weak self] in
            NSApp.setActivationPolicy(.regular)
            bringAppToFront()
            self?.showWindow(nil)
            self?.window?.orderFrontRegardless()
            self?.window?.makeKeyAndOrderFront(nil)
        }
    }

    func finish() {
        defaults.set(true, forKey: "Setup.done")
        defaults.removeObject(forKey: "Setup.step")
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        // Closing early still counts: never nag on every launch. The menu reopens it.
        defaults.set(true, forKey: "Setup.done")
        DispatchQueue.main.async { refreshActivationPolicy() }
    }
}

/// Regular (Dock icon, can take focus) while Settings or Setup is open; menu bar only otherwise.
func refreshActivationPolicy() {
    let open = [SettingsWindow.shared.window, SetupWindow.shared.window].contains { $0?.isVisible == true }
    NSApp.setActivationPolicy(open ? .regular : .accessory)
}

// MARK: - Root

struct SetupRoot: View {
    @ObservedObject var model = SetupModel.shared
    private let poll = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 0) {
            stepStrip
            ScrollView {
                page.padding(.horizontal, 36).padding(.top, 26).padding(.bottom, 20)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            footer
        }
        .background(Ink.paper)
        .ignoresSafeArea()
        .tint(Ink.red)
        .onReceive(poll) { _ in model.tick &+= 1 }   // permissions and running apps change outside the app
    }

    /// Numbered steps in the console band, the current one inked.
    private var stepStrip: some View {
        HStack(spacing: 0) {
            ForEach(SetupStep.allCases, id: \.rawValue) { s in
                let on = s == model.step, done = s.rawValue < model.step.rawValue
                HStack(spacing: 8) {
                    Text("\(s.rawValue + 1)")
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(on ? Ink.litText : Ink.ink)
                        .frame(width: 20, height: 20)
                        .background(RoundedRectangle(cornerRadius: 3).fill(on ? Ink.lit : (done ? Ink.key : .clear)))
                        .overlay(RoundedRectangle(cornerRadius: 3).stroke(Ink.ink, lineWidth: 1.25))
                    Text(s.title).font(.system(size: 13, weight: on ? .semibold : .regular))
                        .foregroundStyle(on ? Ink.ink : Ink.soft)
                        .lineLimit(1).fixedSize()
                }
                if s != SetupStep.allCases.last {
                    Rectangle().fill(Ink.rule).frame(height: 1).frame(maxWidth: .infinity).padding(.horizontal, 12)
                }
            }
        }
        .padding(.horizontal, 36).padding(.top, 44).padding(.bottom, 16)
        .background(Ink.console)
        .overlay(alignment: .bottom) { Rectangle().fill(Ink.ink).frame(height: 1.5) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(model.step.rawValue + 1) of \(SetupStep.allCases.count): \(model.step.title)")
    }

    @ViewBuilder private var page: some View {
        switch model.step {
        case .welcome: WelcomeStep()
        case .permissions: PermissionsStep(model: model)
        case .features: FeaturesStep(model: model)
        case .ready: ReadyStep(model: model)
        }
    }

    private var footer: some View {
        HStack {
            if model.step != .welcome {
                Button("Back") { model.step = SetupStep(rawValue: model.step.rawValue - 1) ?? .welcome }
            }
            Spacer()
            if model.step == .ready {
                Button("Done") { SetupWindow.shared.finish() }.keyboardShortcut(.defaultAction)
            } else {
                if model.step == .permissions, !(AXIsProcessTrusted() && CGPreflightScreenCaptureAccess()) {
                    Button("Skip for Now") { next() }
                }
                Button(model.step == .welcome ? "Get Started" : "Continue") { next() }.keyboardShortcut(.defaultAction)
            }
        }
        .controlSize(.large)
        .padding(.horizontal, 36).padding(.vertical, 14)
        .background(Ink.console)
        .overlay(alignment: .top) { Rectangle().fill(Ink.ink).frame(height: 1.5) }
    }

    private func next() { model.step = SetupStep(rawValue: model.step.rawValue + 1) ?? .ready }
}

// MARK: - Steps

private struct WelcomeStep: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 16) {
                Image(nsImage: NSImage(named: "AppIcon") ?? NSImage())
                    .resizable().interpolation(.none).frame(width: 72, height: 72).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Super App").font(.system(size: 28, weight: .bold)).foregroundStyle(Ink.ink).accessibilityAddTraits(.isHeader)
                    Text("Gestures, windows, screenshots and clipboard in one menu-bar app.")
                        .font(.system(size: 14)).foregroundStyle(Ink.soft)
                }
            }
            SectionTitle(text: "What it covers")
            VStack(alignment: .leading, spacing: 10) {
                covers("hand.draw", "Trackpad and Magic Mouse gestures", "BetterTouchTool")
                covers("rectangle.split.2x1", "Window shortcuts, edge snapping, display layouts", "Rectangle Pro")
                covers("camera.viewfinder", "Screenshots, pin to screen, text and QR capture", "CleanShot X")
                covers("list.clipboard", "Clipboard history with search and edit", "Paste")
                covers("tray.full", "Drag shelf, mic mute, keep awake, colour picker", nil)
            }
            Note(text: "Everything runs on this Mac. The next steps ask macOS for the two permissions it needs and let you pick which parts to turn on. You can change all of it later in Settings.")
                .padding(.top, 4)
        }
    }

    private func covers(_ symbol: String, _ what: String, _ app: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol).frame(width: 20).foregroundStyle(Ink.ink).accessibilityHidden(true)
            Text(what).font(.system(size: 13)).foregroundStyle(Ink.ink)
            Spacer(minLength: 8)
            if let app { Text("replaces \(app)").font(.system(size: 12)).foregroundStyle(Ink.soft) }
        }
    }
}

private struct PermissionsStep: View {
    @ObservedObject var model: SetupModel
    var body: some View {
        let _ = model.tick
        let ax = AXIsProcessTrusted(), sr = CGPreflightScreenCaptureAccess()
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Permissions", subtitle: "Two switches in System Settings. Super App never sends anything off this Mac.")
            permission(number: 1, title: "Accessibility", ok: ax,
                       detail: "Needed for gestures, window shortcuts, snapping, layouts, paste from history and the cheat sheet.",
                       action: {
                           let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                           _ = AXIsProcessTrustedWithOptions(opts)
                           NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                       })
            permission(number: 2, title: "Screen Recording", ok: sr,
                       detail: "Needed for screenshots, copying text from the screen and scanning QR codes.",
                       action: {
                           _ = CGRequestScreenCaptureAccess()
                           NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                       })
            if !sr {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Note(text: "macOS only applies Screen Recording after Super App restarts. Switch it on, then reopen here; setup continues where you left off.")
                    Spacer(minLength: 8)
                    Button("Reopen Super App") { relaunch() }
                }
                .padding(.top, 14)
            }
            if ax && sr {
                Text("All set. Both permissions are on.").font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.green)
                    .padding(.top, 16)
            }
        }
    }

    private func permission(number: Int, title: String, ok: Bool, detail: String, action: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 14) {
            CalloutMarker(number: number, size: 22, recording: false).padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Ink.ink)
                Text(detail).font(.system(size: 13)).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 8) {
                Stamp(kind: ok ? .granted : .needed)
                if !ok { Button("Open System Settings", action: action) }
            }
        }
        .padding(.vertical, 14)
        .overlay(alignment: .bottom) { Rectangle().fill(Ink.rule).frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(title), \(ok ? "granted" : "needed")")
    }

    private func relaunch() {
        let path = Bundle.main.bundlePath
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", path]
        try? p.run()
        NSApp.terminate(nil)
    }
}

/// Apps a module replaces, by the name macOS shows for them.
private let replacedApps: [(Module, String)] = [
    (.gestures, "BetterTouchTool"), (.windowKeys, "Rectangle Pro"), (.snapping, "Rectangle Pro"),
    (.screenshots, "CleanShot X"), (.clipboard, "Paste"),
]

private func runningApp(named name: String) -> NSRunningApplication? {
    NSWorkspace.shared.runningApplications.first { $0.localizedName == name }
}

private struct FeaturesStep: View {
    @ObservedObject var model: SetupModel
    var body: some View {
        let _ = model.tick
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Features", subtitle: "Turn on what you want. Parts that replace another app start off until that app is quit.")
            group("Replaces another app", [.gestures, .windowKeys, .snapping, .screenshots, .clipboard])
            group("Extras", [.scan, .mic, .shelf, .selectionBar, .shrinkImages, .layouts, .cheatSheet, .monitor, .sliders] + (OverridePill.supported ? [.pill] : []))
            group("Two Macs, one desk", [.desk])
            if Module.desk.isOn {
                DeskDevicesForm(compact: true).padding(.leading, 16)
            }
        }
    }

    private func group(_ title: String, _ modules: [Module]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(text: title)
            ForEach(modules, id: \.rawValue) { m in row(m) }
        }
    }

    private func row(_ m: Module) -> some View {
        let other = replacedApps.first { $0.0 == m }.flatMap { runningApp(named: $0.1) }
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(m.rawValue).font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.ink)
                if let other {
                    Text("\(other.localizedName ?? "It") is running. Quit it first, or both will act on the same keys.")
                        .font(.system(size: 12)).foregroundStyle(Ink.redText)
                } else if let r = m.replaces {
                    Text(r).font(.system(size: 12)).foregroundStyle(Ink.soft)
                }
            }
            Spacer(minLength: 12)
            if let other {
                Button("Quit \(other.localizedName ?? "App")") { other.terminate(); model.tick &+= 1 }.controlSize(.small)
            }
            InkToggle(title: m.rawValue, isOn: Binding(get: { _ = model.tick; return m.isOn },
                                                       set: { m.isOn = $0; model.tick &+= 1; appDelegate?.applyModules() }))
        }
        .padding(.vertical, 5)
        .overlay(alignment: .bottom) { Rectangle().fill(Ink.rule).frame(height: 1) }
    }
}

private struct ReadyStep: View {
    @ObservedObject var model: SetupModel
    var body: some View {
        let _ = model.tick
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Ready", subtitle: "Pick how it starts. Super App lives in the menu bar, look for the S.")
            SectionTitle(text: "Mode")
            HStack(spacing: 12) {
                modeCard(title: "Live", detail: "Gestures and shortcuts act right away.", on: !isDryRun) { isDryRun = false }
                modeCard(title: "Dry Run", detail: "Everything is recognised and logged, nothing is pressed. Good for a first look.", on: isDryRun) { isDryRun = true }
            }
            .padding(.top, 10)
            SectionTitle(text: "Start up")
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Launch at login").font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.ink)
                    Text("Recommended: gestures and shortcuts only work while it runs.").font(.system(size: 12)).foregroundStyle(Ink.soft)
                }
                Spacer()
                InkToggle(title: "Launch at login", isOn: Binding(get: { _ = model.tick; return SMAppService.mainApp.status == .enabled }, set: { on in
                    do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
                    catch { log("launch at login failed: \(error)") }
                    model.tick &+= 1
                }))
            }
            .padding(.vertical, 10)
            SectionTitle(text: "Worth knowing")
            SwiftUI.Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
                GridRow { tip("⇧⌘V", "clipboard history"); tip("⇧⌘4", "capture an area") }
                GridRow { tip("⌃⌥D", "drag shelf"); tip("⌃⌥M", "mute the microphone") }
            }
            .padding(.top, 10)
        }
    }

    private func modeCard(title: String, detail: String, on: Bool, _ pick: @escaping () -> Void) -> some View {
        Button { pick(); appDelegate?.applyModules(); model.tick &+= 1 } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(title).font(.system(size: 14, weight: .bold))
                    Spacer()
                    Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 14))
                }
                Text(detail).font(.system(size: 12)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    .opacity(0.85)
            }
            .foregroundStyle(on ? Ink.litText : Ink.ink)
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 86, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 6).fill(on ? Ink.lit : Ink.key))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Ink.ink, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? [.isSelected, .isButton] : .isButton)
    }

    private func tip(_ keys: String, _ what: String) -> some View {
        HStack(spacing: 12) {
            Text(keys).font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.ink)
                .frame(minWidth: 44).padding(.horizontal, 6).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 4).fill(Ink.key))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Ink.ink, lineWidth: 1.25))
            Text(what).font(.system(size: 13)).foregroundStyle(Ink.ink)
        }
    }
}
