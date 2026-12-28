// System Monitor window: a manual-style spec sheet of the Mac, opened with ⌃⌥I.
// Paper sheet with an ink outline, console strips top and bottom, ink line graphs, red as the
// only spot colour (upload line, warnings, force quit).

import AppKit
import SwiftUI

final class MonitorPanel: NSObject, NSWindowDelegate {
    static let shared = MonitorPanel()
    static let size = NSSize(width: 940, height: 650)
    private var panel: PickerPanel?

    var isVisible: Bool { panel?.isVisible == true }

    func toggle() { isVisible ? hide() : show() }

    func show() {
        guard active(.monitor) else { return }
        let p = panel ?? make()
        panel = p
        MonitorModel.shared.visible = true
        let m = NSEvent.mouseLocation
        guard let s = screen(at: m) else { return }
        let f = s.visibleFrame
        p.setFrameOrigin(NSPoint(x: f.midX - p.frame.width / 2, y: f.midY - p.frame.height / 2 + f.height * 0.06))
        p.makeKeyAndOrderFront(nil)
    }

    func hide() {
        panel?.orderOut(nil)
        MonitorModel.shared.visible = false
    }

    private func make() -> PickerPanel {
        let p = PickerPanel(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.nonactivatingPanel, .borderless],
                            backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isMovableByWindowBackground = true
        p.level = .floating
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.delegate = self
        p.onCancel = { [weak self] in self?.hide(); return true }
        p.contentView = NSHostingView(rootView: MonitorView(close: { [weak self] in self?.hide() }))
        return p
    }

    /// Clicking another app's window closes it, unless pinned or a password prompt is up.
    func windowDidResignKey(_ notification: Notification) {
        let m = MonitorModel.shared
        if !m.pinned, m.busy == nil { hide() }
    }

    static func render(to url: URL, dark: Bool) {
        MonitorModel.shared.loadFixture()
        let host = NSHostingView(rootView: MonitorView(close: {}))
        host.frame = NSRect(origin: .zero, size: size)
        let w = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        w.contentView = host
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}

// MARK: - Root

struct MonitorView: View {
    @ObservedObject var model = MonitorModel.shared
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Ink.ink).frame(height: 1.5)
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 12) {
                    HStack(alignment: .top, spacing: 12) { CPUCard(model: model); GPUCard(model: model) }
                    HStack(alignment: .top, spacing: 12) { MemoryCard(model: model); NetworkCard(model: model) }
                    DiskCard(model: model).frame(height: 118)
                }
                ProcessesCard(model: model).frame(width: 300)
            }
            .padding(12)
            .frame(maxHeight: .infinity, alignment: .top)
            Rectangle().fill(Ink.ink).frame(height: 1)
            footer
        }
        .frame(width: MonitorPanel.size.width, height: MonitorPanel.size.height)
        .background(Ink.paper)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Ink.ink, lineWidth: 2))
        .tint(Ink.red)
    }

    private var header: some View {
        let s = model.sample
        return HStack(spacing: 10) {
            Text("System Monitor").font(.system(size: 14, weight: .bold)).foregroundStyle(Ink.ink)
            Text("\(Machine.chip) · \(s.cores.count) cores · \(MonitorMath.bytesText(s.memory.total)) · up \(MonitorMath.uptimeText(Machine.uptime))")
                .font(.system(size: 12)).foregroundStyle(Ink.soft).monospacedDigit()
            Spacer()
            MonitorStamp(text: "THERMAL " + thermalText(s.thermal), alarm: s.thermal == .serious || s.thermal == .critical)
                .help("Above NOMINAL, macOS is slowing the chip down to cool it.")
            Button { model.pinned.toggle() } label: {
                Image(systemName: model.pinned ? "pin.fill" : "pin").foregroundStyle(model.pinned ? Ink.redText : Ink.ink)
            }
            .buttonStyle(.plain)
            .help(model.pinned ? "Pinned: stays open when you click elsewhere" : "Pin: keep open while you work")
            Button(action: close) { Image(systemName: "xmark").foregroundStyle(Ink.ink) }
                .buttonStyle(.plain).help("Close (Esc)")
        }
        .padding(.horizontal, 16).frame(height: 44)
        .background(Ink.console)
    }

    private var footer: some View {
        HStack(spacing: 18) {
            Toggle("Low Power Mode", isOn: Binding(get: { model.lowPower }, set: { model.setLowPower($0) }))
                .toggleStyle(.switch).controlSize(.small)
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.ink)
                .disabled(model.busy != nil)
                .help("Off for full speed. Asks for your password.")
            Menu(KeepAwake.shared.isOn ? "Keep Awake: \(KeepAwake.shared.statusText)" : "Keep Awake") {
                if KeepAwake.shared.isOn { Button("Turn Off") { KeepAwake.shared.stop(); model.objectWillChange.send() } }
                ForEach(Array(KeepAwake.durations.enumerated()), id: \.offset) { _, d in
                    Button(d.0) { KeepAwake.shared.start(for: d.1); model.objectWillChange.send() }
                }
            }
            .menuStyle(.borderlessButton).fixedSize().tint(Ink.ink)
            .font(.system(size: 12, weight: .semibold))
            Button("Flush DNS") { model.flushDNS() }
                .controlSize(.small).disabled(model.busy != nil)
                .help("Clears cached name lookups when sites will not load. Asks for your password.")
            if let b = model.busy {
                Text("\(b), waiting for your password").font(.system(size: 12)).foregroundStyle(Ink.soft)
            }
            Spacer()
            Text(hotkey("monitor.toggle")?.combo.map { "\($0.label) or Esc to close" } ?? "Esc to close")
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.soft)
        }
        .padding(.horizontal, 16).frame(height: 44)
        .background(Ink.console)
    }

    private func thermalText(_ t: ProcessInfo.ThermalState) -> String {
        switch t { case .nominal: "NOMINAL"; case .fair: "FAIR"; case .serious: "SERIOUS"; case .critical: "CRITICAL"; @unknown default: "?" }
    }
}

// MARK: - Parts

struct MonitorStamp: View {
    let text: String
    var alarm = false
    var body: some View {
        let c = alarm ? Ink.redText : Ink.soft
        Text(text)
            .font(.system(size: 10, weight: .heavy).width(.condensed)).tracking(0.8)
            .foregroundStyle(c)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .overlay(RoundedRectangle(cornerRadius: 2).stroke(c, lineWidth: 1.5))
            .rotationEffect(.degrees(alarm ? -3 : 0))
    }
}

struct Card<Content: View>: View {
    let title: String
    var trailing: String = ""
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title.uppercased()).font(.system(size: 11, weight: .heavy)).tracking(1).foregroundStyle(Ink.ink)
                Spacer()
                Text(trailing).font(.system(size: 11)).foregroundStyle(Ink.soft).monospacedDigit()
            }
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Ink.key)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Ink.ink, lineWidth: 1.5))
    }
}

struct BigValue: View {
    let value: String
    var sub: String = ""
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(value).font(.system(size: 26, weight: .bold)).monospacedDigit().foregroundStyle(Ink.ink)
            Text(sub).font(.system(size: 12)).foregroundStyle(Ink.soft).monospacedDigit().lineLimit(1)
        }
    }
}

struct DetailRow: View {
    let label: String
    let value: String
    var body: some View {
        HStack {
            Text(label).foregroundStyle(Ink.soft)
            Spacer()
            Text(value).foregroundStyle(Ink.ink).monospacedDigit().lineLimit(1)
        }
        .font(.system(size: 12))
    }
}

/// Ink line graph, newest on the right, with a light ink wash under the first series.
/// `scale` nil means 0...1; otherwise values are divided by it.
struct LineGraph: View {
    let series: [[Double]]
    var scale: Double?
    var colors: [Color] = [Ink.ink, Ink.red]
    var body: some View {
        Canvas { ctx, sz in
            let r = CGRect(origin: .zero, size: sz)
            for f in [0.5] {
                var g = Path(); g.move(to: CGPoint(x: 0, y: sz.height * f)); g.addLine(to: CGPoint(x: sz.width, y: sz.height * f))
                ctx.stroke(g, with: .color(Ink.rule), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
            }
            let n = MonitorModel.historyLength
            let step = sz.width / CGFloat(n - 1)
            for (k, values) in series.enumerated() where values.count > 1 {
                let pts = values.enumerated().map { i, v -> CGPoint in
                    let y = min(1, max(0, scale.map { $0 > 0 ? v / $0 : 0 } ?? v))
                    return CGPoint(x: sz.width - CGFloat(values.count - 1 - i) * step, y: sz.height - 1 - CGFloat(y) * (sz.height - 2))
                }
                var line = Path(); line.addLines(pts)
                if k == 0 {
                    var fill = line
                    fill.addLine(to: CGPoint(x: pts.last!.x, y: sz.height)); fill.addLine(to: CGPoint(x: pts.first!.x, y: sz.height)); fill.closeSubpath()
                    ctx.fill(fill, with: .color(colors[0].opacity(0.1)))
                }
                ctx.stroke(line, with: .color(colors[k % colors.count]), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            }
            ctx.stroke(Path(r.insetBy(dx: 0.5, dy: 0.5)), with: .color(Ink.rule), lineWidth: 1)
        }
        .frame(height: 52)
        .accessibilityHidden(true)
    }
}

// MARK: - Cards

struct CPUCard: View {
    @ObservedObject var model: MonitorModel
    var body: some View {
        let s = model.sample
        Card(title: "CPU", trailing: "Load " + s.load.map { String(format: "%.2f", $0) }.joined(separator: "  ")) {
            BigValue(value: MonitorMath.percent(s.total), sub: "user \(MonitorMath.percent(s.user)) · system \(MonitorMath.percent(s.system))")
            LineGraph(series: [model.cpuHistory])
            CoreBars(cores: s.cores, kinds: Machine.coreKinds)
        }
    }
}

/// One bar per core, grouped E then P, with the group letter under each run.
struct CoreBars: View {
    let cores: [Double]
    let kinds: [String]
    var body: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(Array(cores.enumerated()), id: \.offset) { i, v in
                VStack(spacing: 2) {
                    ZStack(alignment: .bottom) {
                        Rectangle().fill(Ink.paper)
                        Rectangle().fill(v > 0.9 ? Ink.red : Ink.ink).frame(height: max(1, 30 * CGFloat(min(1, v))))
                    }
                    .frame(height: 30)
                    .overlay(Rectangle().stroke(Ink.ink, lineWidth: 1))
                    Text(label(i)).font(.system(size: 9, weight: .bold)).foregroundStyle(Ink.soft)
                }
            }
        }
        .help("Each bar is one core. E: efficiency, P: performance.")
    }
    private func label(_ i: Int) -> String {
        guard kinds.indices.contains(i), !kinds[i].isEmpty else { return " " }
        return i == 0 || kinds[i - 1] != kinds[i] ? kinds[i] : " "
    }
}

struct GPUCard: View {
    @ObservedObject var model: MonitorModel
    var body: some View {
        let g = model.sample.gpu
        Card(title: "GPU", trailing: Machine.gpuCores.map { "\($0) cores" } ?? "") {
            BigValue(value: g.map { MonitorMath.percent($0.device) } ?? "n/a", sub: "busy")
            LineGraph(series: [model.gpuHistory])
            DetailRow(label: "Rendering", value: g.map { MonitorMath.percent($0.renderer) } ?? "n/a")
            DetailRow(label: "Geometry", value: g.map { MonitorMath.percent($0.tiler) } ?? "n/a")
            DetailRow(label: "Memory in use", value: g.map { MonitorMath.bytesText($0.memoryInUse) } ?? "n/a")
        }
    }
}

struct MemoryCard: View {
    @ObservedObject var model: MonitorModel
    var body: some View {
        let s = model.sample, m = s.memory
        Card(title: "Memory", trailing: "of \(MonitorMath.bytesText(m.total))") {
            HStack(alignment: .firstTextBaseline) {
                BigValue(value: MonitorMath.bytesText(m.used), sub: "used")
                Spacer()
                MonitorStamp(text: "PRESSURE " + s.pressure.label, alarm: s.pressure != .normal)
                    .help("Pressure, not used memory, says whether you are short of RAM.")
            }
            MemoryBar(m: m)
            DetailRow(label: "Apps", value: MonitorMath.bytesText(m.app))
            DetailRow(label: "Wired and compressed", value: "\(MonitorMath.bytesText(m.wired)) · \(MonitorMath.bytesText(m.compressed))")
            DetailRow(label: "Cached files", value: MonitorMath.bytesText(m.cached))
            DetailRow(label: "Swap", value: MonitorMath.bytesText(s.swapUsed))
        }
    }
}

/// Apps in ink, wired in soft ink, compressed hatched red, cached as an outline, free as paper.
struct MemoryBar: View {
    let m: MemoryBreakdown
    var body: some View {
        Canvas { ctx, sz in
            let t = Double(max(1, m.total))
            var x: CGFloat = 0
            func seg(_ b: UInt64, _ draw: (CGRect) -> Void) {
                let w = sz.width * CGFloat(Double(b) / t)
                draw(CGRect(x: x, y: 0, width: w, height: sz.height)); x += w
            }
            seg(m.app) { ctx.fill(Path($0), with: .color(Ink.ink)) }
            seg(m.wired) { ctx.fill(Path($0), with: .color(Ink.soft)) }
            seg(m.compressed) { r in
                ctx.fill(Path(r), with: .color(Ink.red.opacity(0.85)))
            }
            seg(m.cached) { r in
                ctx.fill(Path(r), with: .color(Ink.rule))
            }
            ctx.stroke(Path(CGRect(origin: .zero, size: sz).insetBy(dx: 0.5, dy: 0.5)), with: .color(Ink.ink), lineWidth: 1)
        }
        .frame(height: 14)
        .padding(.vertical, 6)
        .help("Apps, wired, compressed (red), cached files (grey), free.")
    }
}

struct NetworkCard: View {
    @ObservedObject var model: MonitorModel
    var body: some View {
        let n = model.sample.net
        let peak = max(64_000, (model.downHistory + model.upHistory).max() ?? 0)
        Card(title: "Network", trailing: "peak \(MonitorMath.rateText(peak))") {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Image(systemName: "arrow.down").font(.system(size: 12, weight: .bold)).foregroundStyle(Ink.ink)
                    Text(MonitorMath.rateText(n.down)).font(.system(size: 20, weight: .bold)).monospacedDigit().foregroundStyle(Ink.ink)
                }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Image(systemName: "arrow.up").font(.system(size: 12, weight: .bold)).foregroundStyle(Ink.redText)
                    Text(MonitorMath.rateText(n.up)).font(.system(size: 20, weight: .bold)).monospacedDigit().foregroundStyle(Ink.redText)
                }
            }
            LineGraph(series: [model.downHistory, model.upHistory], scale: peak)
            DetailRow(label: n.interfaceKind.isEmpty ? "Offline" : "\(n.interfaceKind) \(n.interface)", value: n.address)
            if let w = n.wifi { DetailRow(label: "Signal", value: w) }
            DetailRow(label: "Since startup", value: "↓ \(MonitorMath.bytesText(n.totalIn))  ↑ \(MonitorMath.bytesText(n.totalOut))")
        }
    }
}

/// Space on the left, traffic on the right. Full width, so the four cards above keep their size.
struct DiskCard: View {
    @ObservedObject var model: MonitorModel
    var body: some View {
        let d = model.sample.disk, io = model.sample.io
        let peak = max(1_000_000, (model.readHistory + model.writeHistory).max() ?? 0)
        Card(title: "Disk", trailing: "\(d.name) · \(MonitorMath.diskText(d.total))") {
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline) {
                        BigValue(value: MonitorMath.diskText(d.available), sub: "available")
                        Spacer()
                        if d.isLow { MonitorStamp(text: "ALMOST FULL", alarm: true) }
                    }
                    DiskBar(d: d)
                    DetailRow(label: "Used \(MonitorMath.diskText(d.used))", value: "Purgeable \(MonitorMath.diskText(d.purgeable))")
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 14) {
                        Text("Read \(MonitorMath.rateText(io.read))").foregroundStyle(Ink.ink)
                        Text("Write \(MonitorMath.rateText(io.write))").foregroundStyle(Ink.redText)
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 13, weight: .bold)).monospacedDigit().lineLimit(1)
                    LineGraph(series: [model.readHistory, model.writeHistory], scale: peak)
                }
                .help("All drives. Since startup: read \(MonitorMath.diskText(io.totalRead)), written \(MonitorMath.diskText(io.totalWritten)).")
            }
        }
    }
}

/// Used in ink, purgeable in grey, free as paper.
struct DiskBar: View {
    let d: DiskSpace
    var body: some View {
        Canvas { ctx, sz in
            let t = Double(max(1, d.total))
            let used = sz.width * CGFloat(Double(d.used) / t), purgeable = sz.width * CGFloat(Double(d.purgeable) / t)
            ctx.fill(Path(CGRect(x: 0, y: 0, width: used, height: sz.height)), with: .color(d.isLow ? Ink.red : Ink.ink))
            ctx.fill(Path(CGRect(x: used, y: 0, width: purgeable, height: sz.height)), with: .color(Ink.rule))
            ctx.stroke(Path(CGRect(origin: .zero, size: sz).insetBy(dx: 0.5, dy: 0.5)), with: .color(Ink.ink), lineWidth: 1)
        }
        .frame(height: 14)
        .padding(.vertical, 6)
        .help("Used, purgeable (grey: macOS clears it when needed), free.")
    }
}

// MARK: - Processes

struct ProcessesCard: View {
    @ObservedObject var model: MonitorModel
    @State private var hovered: Int32?
    @State private var confirmKill: Int32?

    var body: some View {
        Card(title: "Processes") {
            Picker("Sort", selection: $model.sortByMemory) {
                Text("CPU").tag(false); Text("Memory").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.small)
            VStack(spacing: 0) {
                ForEach(model.processes) { p in row(p) }
            }
            .onHover { model.holdOrder = $0 }
            Spacer(minLength: 0)
            Text("Hover a row to quit it or move it to the background (efficiency cores, low priority).")
                .font(.system(size: 11)).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ p: ProcRow) -> some View {
        let bg = model.backgrounded.contains(p.pid)
        let hovered = self.hovered ?? model.fixtureHover
        return HStack(spacing: 6) {
            icon(p).frame(width: 16, height: 16)
            Text(displayName(p)).font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.ink).lineLimit(1).truncationMode(.middle)
            if bg { MonitorStamp(text: "BG") }
            Spacer(minLength: 4)
            if hovered == p.pid, p.isOwn {
                actionButton(bg ? "tortoise.fill" : "tortoise", bg ? "Back to normal priority" : "Background: efficiency cores, low priority") { model.toggleBackground(p) }
                actionButton("xmark.circle", "Quit") { model.quit(p, force: false) }
                if confirmKill == p.pid {
                    Button("Force") { confirmKill = nil; model.quit(p, force: true) }
                        .buttonStyle(.plain).font(.system(size: 11, weight: .heavy)).foregroundStyle(Ink.redText)
                        .help("Click to force quit. Unsaved work is lost.")
                } else {
                    actionButton("bolt.horizontal.circle", "Force Quit") {
                        confirmKill = p.pid
                        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if confirmKill == p.pid { confirmKill = nil } }
                    }
                }
            } else {
                Text(model.sortByMemory ? MonitorMath.bytesText(p.memory) : String(format: "%.1f%%", p.cpu))
                    .font(.system(size: 12)).monospacedDigit().foregroundStyle(Ink.ink)
                if !p.isOwn { Text("system").font(.system(size: 10)).foregroundStyle(Ink.soft) }
            }
        }
        .frame(height: 30)
        .padding(.horizontal, 4)
        .background(hovered == p.pid ? Ink.paper : .clear)
        .overlay(alignment: .bottom) { Rectangle().fill(Ink.rule).frame(height: 1) }
        .contentShape(Rectangle())
        .onHover { on in self.hovered = on ? p.pid : (self.hovered == p.pid ? nil : self.hovered) }
        .help(p.path)
    }

    private func actionButton(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(Ink.ink) }
            .buttonStyle(.plain).help(help)
    }

    private func displayName(_ p: ProcRow) -> String {
        NSRunningApplication(processIdentifier: p.pid)?.localizedName ?? p.name
    }

    @ViewBuilder private func icon(_ p: ProcRow) -> some View {
        if let img = NSRunningApplication(processIdentifier: p.pid)?.icon {
            Image(nsImage: img).resizable()
        } else {
            Image(systemName: p.isOwn ? "gearshape" : "lock").font(.system(size: 11)).foregroundStyle(Ink.soft)
        }
    }
}
