// Copy text from the screen and scan QR codes, both from a dragged area.
// Uses `screencapture -i` to a temp file and Apple's on-device Vision.

import AppKit
import Vision

enum ScreenScan {
    enum Kind { case text, qr }

    static func run(_ kind: Kind) {
        guard CGPreflightScreenCaptureAccess() else {
            HUD.show("Screen Recording Needed", symbol: "exclamationmark.triangle.fill", tint: .systemOrange,
                     detail: "Allow Super App in System Settings, then try again")
            _ = CGRequestScreenCaptureAccess()
            return
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("superapp-scan-\(UUID().uuidString).png")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-i", "-x", url.path]   // drag an area; space picks a window; esc cancels
        p.terminationHandler = { _ in
            DispatchQueue.global(qos: .userInitiated).async {
                defer { try? FileManager.default.removeItem(at: url) }
                guard let img = NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                    return  // cancelled
                }
                kind == .text ? recognizeText(img) : detectCodes(img)
            }
        }
        do { try p.run() } catch { log("scan: screencapture failed \(error)") }
    }

    // MARK: Text

    private static func recognizeText(_ img: CGImage) {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = true
        req.automaticallyDetectsLanguage = true
        try? VNImageRequestHandler(cgImage: img).perform([req])
        let lines = linesInReadingOrder(req.results ?? [])
        DispatchQueue.main.async {
            guard !lines.isEmpty else {
                return HUD.show("No Text Found", symbol: "text.viewfinder", detail: "Turkish text cannot be read by macOS")
            }
            let text = lines.joined(separator: "\n")
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            log("scan: copied text, \(lines.count) lines")
            HUD.show("Text Copied", symbol: "text.viewfinder", detail: "\(lines.count) line\(lines.count == 1 ? "" : "s"), \(text.count) characters")
        }
    }

    /// Top-to-bottom, then left-to-right within a line.
    static func linesInReadingOrder(_ obs: [VNRecognizedTextObservation]) -> [String] {
        obs.sorted { a, b in
            abs(a.boundingBox.midY - b.boundingBox.midY) > min(a.boundingBox.height, b.boundingBox.height) / 2
                ? a.boundingBox.midY > b.boundingBox.midY : a.boundingBox.minX < b.boundingBox.minX
        }.compactMap { $0.topCandidates(1).first?.string }
    }

    // MARK: QR

    private static func detectCodes(_ img: CGImage) {
        let req = VNDetectBarcodesRequest()
        req.symbologies = [.qr, .aztec, .dataMatrix, .pdf417, .microQR]
        try? VNImageRequestHandler(cgImage: img).perform([req])
        let payloads = (req.results ?? []).compactMap(\.payloadStringValue)
        DispatchQueue.main.async {
            guard let first = payloads.first else {
                return HUD.show("No QR Code Found", symbol: "qrcode.viewfinder", detail: "Drag closer around the code")
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(first, forType: .string)
            let d = decodePayload(first)
            log("scan: QR \(d.kind), \(first.count) chars\(payloads.count > 1 ? ", \(payloads.count) codes" : "")")
            QRResultPanel.shared.show(raw: first, decoded: d, extra: payloads.count - 1)
        }
    }
}
