// The keycap cell that records a new shortcut.
// Click (or press Space/Return on it) to record; press a combo with ⌘, ⌥ or ⌃;
// ⎋ cancels, ⌫ clears.

import AppKit
import SwiftUI

final class RecorderState: ObservableObject {
    static let shared = RecorderState()
    @Published var recordingID: String? {
        didSet { if (oldValue == nil) != (recordingID == nil) { suspendHotkeys(recordingID != nil) } }
    }
    @Published var liveMods: UInt32 = 0
}

struct KeycapCell: View {
    let id: String
    /// The action this shortcut runs, for VoiceOver.
    let title: String
    let combo: KeyCombo?
    var status: String? = nil
    /// Its feature is off: still editable, drawn with a dashed outline.
    var inactive = false
    let onSet: (KeyCombo?) -> Void
    var placeholder = "None"
    @ObservedObject private var state = RecorderState.shared
    @State private var hover = false

    private var recording: Bool { state.recordingID == id }

    var body: some View {
        let text = recording ? (state.liveMods == 0 ? "Press keys…" : modifierSymbols(state.liveMods) + "…")
                             : (combo?.label ?? placeholder)
        Button { state.recordingID = recording ? nil : id } label: {
            Text(text)
                .font(.system(size: 13, weight: .semibold))
                .tracking(1)
                .foregroundStyle(recording ? Ink.redText : (combo == nil ? Ink.soft : Ink.ink))
                .frame(width: 124, height: 26)
                .background(RoundedRectangle(cornerRadius: 4).fill(Ink.key))
                .overlay(RoundedRectangle(cornerRadius: 4)
                    .stroke(recording ? Ink.red : Ink.ink,
                            style: StrokeStyle(lineWidth: recording ? 2 : (hover ? 1.75 : 1.25), dash: inactive && !recording ? [4, 3] : [])))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Ink.red.opacity(recording ? 0.25 : 0), lineWidth: 4).padding(-3))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .background(KeyCatcher(active: recording) { result in
            switch result {
            case .combo(let c): onSet(c); state.recordingID = nil
            case .clear: onSet(nil); state.recordingID = nil
            case .cancel: state.recordingID = nil
            case .mods(let m): state.liveMods = m
            }
        })
        .accessibilityLabel("\(title) shortcut")
        .accessibilityValue((combo?.label ?? "none") + (status.map { ", \($0)" } ?? ""))
        .accessibilityHint(recording ? "Press the new shortcut. Escape cancels, Delete clears." : "Activate to record a new shortcut")
        .help(recording ? "Press the new shortcut. ⎋ cancels, ⌫ clears." : "Click to record a new shortcut")
    }
}

enum CatchResult { case combo(KeyCombo), clear, cancel, mods(UInt32) }

/// An invisible first responder that receives keys while recording.
struct KeyCatcher: NSViewRepresentable {
    let active: Bool
    let onResult: (CatchResult) -> Void

    func makeNSView(context: Context) -> CatcherView { CatcherView() }
    func updateNSView(_ v: CatcherView, context: Context) {
        v.onResult = onResult
        v.active = active
        if active {
            DispatchQueue.main.async { v.window?.makeFirstResponder(v) }
        } else if v.window?.firstResponder === v {
            v.window?.makeFirstResponder(nil)
        }
    }

    final class CatcherView: NSView {
        var active = false
        var onResult: ((CatchResult) -> Void)?
        override var acceptsFirstResponder: Bool { active }

        override func keyDown(with e: NSEvent) {
            guard active else { return super.keyDown(with: e) }
            handle(e)
        }
        override func performKeyEquivalent(with e: NSEvent) -> Bool {
            guard active, window?.firstResponder === self else { return false }
            handle(e); return true
        }
        override func flagsChanged(with e: NSEvent) {
            guard active else { return }
            onResult?(.mods(KeyCombo(event: e)?.mods ?? carbonMods(e.modifierFlags)))
        }
        override func resignFirstResponder() -> Bool {
            if active { DispatchQueue.main.async { self.onResult?(.cancel) } }
            return true
        }
        private func handle(_ e: NSEvent) {
            let plain = e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
            if e.keyCode == 53 && plain { return onResult?(.cancel) ?? () }
            if (e.keyCode == 51 || e.keyCode == 117) && plain { return onResult?(.clear) ?? () }
            if let c = KeyCombo(event: e) { onResult?(.combo(c)) } else { NSSound.beep() }
        }
        private func carbonMods(_ f: NSEvent.ModifierFlags) -> UInt32 {
            var m: UInt32 = 0
            if f.contains(.command) { m |= 256 }
            if f.contains(.shift) { m |= 512 }
            if f.contains(.option) { m |= 2048 }
            if f.contains(.control) { m |= 4096 }
            return m
        }
    }
}
