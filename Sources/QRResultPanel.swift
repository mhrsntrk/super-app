// Shows what a scanned QR code contains, decoded field by field, in the Handheld Manual look.

import AppKit
import SwiftUI

struct QRResultView: View {
    let raw: String
    let decoded: DecodedPayload
    let extra: Int
    var onCopy: () -> Void = {}
    var onOpen: (() -> Void)? = nil
    var onDone: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header strip
            HStack(spacing: 12) {
                Image(systemName: "qrcode.viewfinder").font(.system(size: 20, weight: .semibold)).foregroundStyle(Ink.ink)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(decoded.kind).font(.system(size: 15, weight: .bold)).foregroundStyle(Ink.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("Copied to the clipboard" + (extra > 0 ? " · \(extra) more code\(extra == 1 ? "" : "s") in the area" : ""))
                        .font(.system(size: 12)).foregroundStyle(Ink.soft)
                }
                Spacer()
            }
            .padding(.horizontal, 18).padding(.top, 34).padding(.bottom, 14)
            .background(Ink.console)
            .overlay(alignment: .bottom) { Rectangle().fill(Ink.ink).frame(height: 1.5) }

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    field("Raw", raw)
                    ForEach(Array(decoded.fields.enumerated()), id: \.offset) { _, f in field(f.0, f.1) }
                }
                .padding(.horizontal, 18).padding(.bottom, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Footer strip with native buttons
            HStack(spacing: 10) {
                Button("Copy", action: onCopy)
                if let onOpen { Button("Open Link", action: onOpen) }
                Spacer()
                Button("Done", action: onDone).keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
            .background(Ink.console)
            .overlay(alignment: .top) { Rectangle().fill(Ink.ink).frame(height: 1.5) }
        }
        .background(Ink.paper)
        .tint(Ink.red)
    }

    /// One labelled value: section title with an ink rule, then the value in a keycap cell.
    private func field(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: name)
            Text(value.isEmpty ? "(empty)" : value)
                .font(.system(size: 12, design: .monospaced))   // data, not decoration
                .foregroundStyle(value.isEmpty ? Ink.soft : Ink.ink)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 4).fill(Ink.key))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Ink.ink, lineWidth: 1.25))
        }
        .accessibilityElement(children: .combine)
    }
}

final class QRResultPanel: NSObject, NSWindowDelegate {
    static let shared = QRResultPanel()

    private var panel: NSPanel?
    private var raw = ""
    private var url: URL?

    func show(raw: String, decoded d: DecodedPayload, extra: Int) {
        self.raw = raw
        self.url = d.url
        panel?.close()

        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 540, height: 460),
                        styleMask: [.titled, .closable, .resizable, .utilityWindow, .fullSizeContentView],
                        backing: .buffered, defer: false)
        p.title = "QR Code"
        p.titlebarAppearsTransparent = true
        p.titleVisibility = .hidden
        p.isFloatingPanel = true
        p.level = .floating
        p.delegate = self
        p.isReleasedWhenClosed = false
        p.minSize = NSSize(width: 420, height: 300)
        let isWeb = ["http", "https"].contains(d.url?.scheme?.lowercased() ?? "")
        p.contentView = NSHostingView(rootView: QRResultView(
            raw: raw, decoded: d, extra: extra,
            onCopy: { [weak self] in self?.copyRaw() },
            onOpen: isWeb ? { [weak self] in self?.openURL() } : nil,
            onDone: { [weak self] in self?.close() }))
        p.center()
        panel = p
        bringAppToFront()
        p.makeKeyAndOrderFront(nil)
    }

    /// Draws the panel with a sample OpenID4VP request to a PNG (for checking the look).
    static func renderPreview(to url: URL, dark: Bool) {
        let sample = "openid4vp://?client_id=x509_san_dns%3Averifier.example&request_uri=https%3A%2F%2Fverifier.example%2Freq%2F42&response_type=vp_token"
        let host = NSHostingView(rootView: QRResultView(raw: sample, decoded: decodePayload(sample), extra: 0, onOpen: nil))
        host.frame = NSRect(x: 0, y: 0, width: 540, height: 460)
        let w = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        w.contentView = host
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.layoutSubtreeIfNeeded()
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
    }

    private func copyRaw() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(raw, forType: .string)
        HUD.show("Copied", symbol: "doc.on.doc")
    }
    private func openURL() { if let url { NSWorkspace.shared.open(url) }; close() }
    private func close() { panel?.close() }
}
