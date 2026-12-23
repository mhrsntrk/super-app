// Hold ⌘ on its own to see every Super App shortcut and gesture, like a manual's
// quick-reference card. Release to dismiss.

import AppKit
import SwiftUI

/// The card's content, shared by the overlay and the settings preview.
struct CheatSheetContent: View {
    var compact = false

    private var groups: [(String, [Hotkey])] {
        [("Windows", [Module.windowKeys]), ("Capture & Scan", [.screenshots, .scan]), ("Clipboard, Shelf & Mic", [.clipboard, .shelf, .selectionBar, .mic]), ("Utilities", [.monitor])]
            .map { g in (g.0, hotkeys.filter { hk in g.1.contains(hk.module) && hk.module.isOn && hk.combo != nil }) }
            .filter { !$0.1.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 24) {
                ForEach(groups, id: \.0) { title, items in
                    VStack(alignment: .leading, spacing: 0) {
                        heading(title)
                        ForEach(items, id: \.id) { hk in
                            HStack(spacing: 10) {
                                Text(hk.title).font(.system(size: 12)).foregroundStyle(Ink.ink)
                                    .lineLimit(1).minimumScaleFactor(0.85)
                                Spacer(minLength: 8)
                                Text(hk.label).font(.system(size: 12, weight: .bold)).tracking(0.8).foregroundStyle(Ink.ink)
                            }
                            .frame(height: 24)
                            .overlay(alignment: .bottom) { Rectangle().fill(Ink.rule).frame(height: 1) }
                        }
                    }
                    .frame(minWidth: compact ? 150 : 214, maxWidth: compact ? .infinity : 214)
                }
            }
            if Module.sliders.isOn {
                VStack(alignment: .leading, spacing: 0) {
                    heading("Trackpad Sliders: hold \(SliderSettings.key.inline)")
                    HStack(spacing: 24) {
                        ForEach(SliderSide.allCases.filter { SliderSettings.action($0) != .off }, id: \.self) { side in
                            HStack(spacing: 8) {
                                SliderGlyph(side: side, share: CGFloat(SliderSettings.zone.share), width: 44, height: 30)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("\(side.rawValue) side").font(.system(size: 11)).foregroundStyle(Ink.soft)
                                    Text(SliderSettings.action(side).rawValue).font(.system(size: 12, weight: .bold)).foregroundStyle(Ink.ink)
                                }
                            }
                        }
                    }
                    .padding(.top, 6)
                }
            }
            if Module.gestures.isOn {
                VStack(alignment: .leading, spacing: 0) {
                    heading("Gestures")
                    LazyVGrid(columns: Array(repeating: compact ? GridItem(.flexible(minimum: 120), spacing: 10, alignment: .leading)
                                                          : GridItem(.fixed(166), spacing: 12, alignment: .leading), count: compact ? 3 : 4),
                              alignment: .leading, spacing: 8) {
                        ForEach(Gesture.allCases, id: \.self) { g in
                            HStack(spacing: 8) {
                                GestureGlyph(mouse: g.isMouse, fingers: g.fingers, motion: g.motion, width: 44, height: 30)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(gestureName(g)).font(.system(size: 11)).foregroundStyle(Ink.soft).lineLimit(1)
                                    Text(gestureOutput(g)?.label ?? "").font(.system(size: 12, weight: .bold)).tracking(0.8).foregroundStyle(Ink.ink)
                                }
                            }
                        }
                    }
                    .padding(.top, 6)
                }
            }
        }
    }

    private func gestureName(_ g: Gesture) -> String {
        let n = g.shortName.replacingOccurrences(of: "-finger", with: "F")
        return (g.isMouse ? "Mouse " : "") + n.replacingOccurrences(of: "swipe ", with: "")
    }

    private func heading(_ t: String) -> some View {
        Text(t).font(.system(size: 12, weight: .bold)).foregroundStyle(Ink.ink)
            .padding(.bottom, 4).frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottom) { Rectangle().fill(Ink.ink).frame(height: 1.5) }
            .padding(.bottom, 4)
    }
}

struct CheatSheetCard: View {
    var pinned = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                BrandMark()
                Text("Super App").font(.system(size: 15, weight: .bold)).foregroundStyle(Ink.ink)
                Spacer()
                Text((isDryRun ? "Dry run · " : "") + (pinned ? "Click or press any key to close" : "Release ⌘ to close"))
                    .font(.system(size: 12)).foregroundStyle(Ink.soft)
            }
            CheatSheetContent()
        }
        .padding(22)
        .background(RoundedRectangle(cornerRadius: 8).fill(Ink.paper))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Ink.ink, lineWidth: 2))
        .shadow(color: .black.opacity(0.25), radius: 24, y: 10)
        .padding(30)
        .fixedSize()
    }
}

final class CheatSheet {
    static let shared = CheatSheet()

    static var holdDelay: Double {
        get { defaults.object(forKey: "CheatSheet.hold") as? Double ?? 0.9 }
        set { defaults.set(newValue, forKey: "CheatSheet.hold") }
    }

    private var panel: NSPanel?
    private var timer: DispatchWorkItem?
    private var monitors: [Any] = []
    private var pinned = false

    func start() {
        guard monitors.isEmpty else { return }
        let flags: (NSEvent) -> Void = { [weak self] e in self?.flagsChanged(e) }
        let other: (NSEvent) -> Void = { [weak self] _ in self?.cancel() }
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: flags) as Any,
            NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel], handler: other) as Any,
            NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { flags($0); return $0 } as Any,
            NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { e in other(e); return e } as Any,
        ]
    }

    private func flagsChanged(_ e: NSEvent) {
        let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .function, .numericPad])
        if f == .command, active(.cheatSheet), !Recorder.isRecording {
            timer?.cancel()
            let w = DispatchWorkItem { [weak self] in self?.show(pinned: false) }
            timer = w
            DispatchQueue.main.asyncAfter(deadline: .now() + CheatSheet.holdDelay, execute: w)
        } else {
            timer?.cancel()
            if !pinned { hide() }
        }
    }

    private func cancel() {
        timer?.cancel()
        if pinned { pinned = false; hide() } else if panel?.isVisible == true { hide() }
    }

    /// `pinned`: opened from settings, stays until the next click or key.
    private var generation = 0

    func show(pinned: Bool) {
        self.pinned = pinned
        generation += 1
        let host = NSHostingView(rootView: CheatSheetCard(pinned: pinned))
        host.frame.size = host.fittingSize
        let p = panel ?? {
            let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
            p.level = .statusBar; p.ignoresMouseEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            return p
        }()
        panel = p
        p.contentView = host
        let m = NSEvent.mouseLocation
        guard let s = screen(at: m) else { return }
        p.setFrame(NSRect(x: s.visibleFrame.midX - host.frame.width / 2, y: s.visibleFrame.midY - host.frame.height / 2,
                          width: host.frame.width, height: host.frame.height), display: true)
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; p.animator().alphaValue = 1 }
        log("cheat sheet shown")
    }

    func hide() {
        guard let p = panel, p.isVisible else { return }
        let gen = generation
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.12; p.animator().alphaValue = 0 },
                                             completionHandler: { [weak self] in if self?.generation == gen { p.orderOut(nil) } })
    }
}
