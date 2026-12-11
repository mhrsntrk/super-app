// Desk Handoff settings: which monitor marks "the desk", which trackpad and headphones follow it.
// The same form appears in Settings and, once the feature is switched on, in the setup guide.

import AppKit
import IOKit
import IOKit.hid
import IOKit.usb
import SwiftUI

/// A USB device that can mark the desk: the monitor's own hub or controls device.
struct DeskUSBDevice: Hashable, Identifiable {
    var name: String
    var vendor: Int
    var product: Int
    var id: String { String(format: "%04x:%04x", vendor, product) }

    /// USB devices plugged in now, named, without duplicates. Apple's own internal devices are left out.
    static func connected() -> [DeskUSBDevice] {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iter) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iter) }
        var out: [DeskUSBDevice] = []
        var s = IOIteratorNext(iter)
        while s != 0 {
            func prop(_ k: String) -> Any? { IORegistryEntryCreateCFProperty(s, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
            if let v = prop("idVendor") as? Int, let p = prop("idProduct") as? Int, v != 0x05ac {
                let name = (prop("USB Product Name") as? String) ?? (prop("kUSBProductString") as? String) ?? "USB device"
                let d = DeskUSBDevice(name: name, vendor: v, product: p)
                if !out.contains(d) { out.append(d) }
            }
            IOObjectRelease(s); s = IOIteratorNext(iter)
        }
        return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

extension DeskWatcher {
    var monitorID: String { String(format: "%04x:%04x", vendorID, productID) }

    /// Picks the USB device that marks the desk and restarts the watcher on it.
    func setMonitor(_ d: DeskUSBDevice) {
        defaults.set(d.vendor, forKey: "Desk.usbVendor")
        defaults.set(d.product, forKey: "Desk.usbProduct")
        defaults.set(d.name, forKey: "Desk.usbName")
        log("desk: monitor set to \(d.name) \(d.id)")
        stop()
        appDelegate?.applyModules()
    }

    var monitorName: String { defaults.string(forKey: "Desk.usbName") ?? "LG Monitor Controls" }
}

/// Logitech devices connected now (any transport), for Easy-Switch.
struct LogiDevice: Hashable, Identifiable {
    var name: String
    var id: String   // "vvvv:pppp"
    static func connected() -> [LogiDevice] {
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(mgr, [kIOHIDVendorIDKey: 0x046d] as CFDictionary)
        let devs = (IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice>) ?? []
        var out: [LogiDevice] = []
        for d in devs {
            guard let p = IOHIDDeviceGetProperty(d, kIOHIDProductIDKey as CFString) as? Int else { continue }
            let name = IOHIDDeviceGetProperty(d, kIOHIDProductKey as CFString) as? String ?? "Logitech device"
            let item = LogiDevice(name: name, id: String(format: "046d:%04x", p))
            if !out.contains(item) { out.append(item) }
        }
        return out.sorted { $0.name < $1.name }
    }
}

/// Bluetooth class of device, major: 5 = peripheral (trackpads, mice, keyboards), 4 = audio.
enum BTMajor { static let peripheral: UInt32 = 5, audio: UInt32 = 4 }

/// Paired Bluetooth devices, read through the worker (so the Bluetooth grant is Super App's).
final class DeskDeviceList: ObservableObject {
    @Published var bluetooth: [BTDevice] = []
    @Published var usb: [DeskUSBDevice] = []
    @Published var logi: [LogiDevice] = []
    @Published var loading = false
    @Published var error: String?

    func reload() {
        usb = DeskUSBDevice.connected()
        logi = LogiDevice.connected()
        loading = true
        BTWorkerClient.run("list", "", timeout: 10) { [weak self] r in
            guard let self else { return }
            self.loading = false
            self.error = r.ok ? nil : r.detail
            self.bluetooth = (r.devices ?? []).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    /// Devices of one kind first; if none are classed that way, every paired device.
    func candidates(_ major: UInt32) -> [BTDevice] {
        let kind = bluetooth.filter { $0.major == major }
        return kind.isEmpty ? bluetooth : kind
    }
}

/// Monitor, trackpad and headphones pickers.
struct DeskDevicesForm: View {
    @StateObject private var list = DeskDeviceList()
    @State private var tick = 0
    /// Smaller type for the setup guide.
    var compact = false

    var body: some View {
        let _ = tick
        VStack(alignment: .leading, spacing: 0) {
            row(title: "Desk monitor",
                detail: DeskWatcher.shared.monitorPresent ? "Plugged into this Mac now." : "Not plugged into this Mac now.") {
                Menu(DeskWatcher.shared.monitorName) {
                    if list.usb.isEmpty { Text("No USB devices") }
                    ForEach(list.usb) { d in
                        Button { DeskWatcher.shared.setMonitor(d); tick += 1 } label: {
                            if d.id == DeskWatcher.shared.monitorID { Label(d.name, systemImage: "checkmark") } else { Text(d.name) }
                        }
                    }
                }
                .fixedSize()
            }
            row(title: "Trackpad", detail: "Connects when you touch it after switching.") {
                devicePicker(selection: DeskHandoff.shared.device, nameKey: "Desk.deviceName", major: BTMajor.peripheral) { DeskHandoff.shared.device = $0 }
            }
            row(title: "Headphones", detail: "Optional. Connect on arrival, disconnect when you leave.") {
                devicePicker(selection: DeskHandoff.shared.audio, nameKey: "Desk.audioName", major: BTMajor.audio) { DeskHandoff.shared.audio = $0 }
            }
            row(title: "Logitech mouse", detail: mouseDetail) {
                HStack(spacing: 8) {
                    Menu(mouseLabel) {
                        Button { DeskHandoff.shared.mouse = nil; tick += 1 } label: {
                            if DeskHandoff.shared.mouse == nil { Label("None", systemImage: "checkmark") } else { Text("None") }
                        }
                        Divider()
                        ForEach(list.logi) { d in
                            Button { DeskHandoff.shared.mouse = d.id; defaults.set(d.name, forKey: "Desk.mouseName")
                                     DeskHandoff.shared.learnMouseChannel(); tick += 1 } label: {
                                if d.id == DeskHandoff.shared.mouse { Label(d.name, systemImage: "checkmark") } else { Text(d.name) }
                            }
                        }
                    }
                    .fixedSize()
                    if DeskHandoff.shared.mouse != nil {
                        Picker("Hand to channel", selection: Binding(get: { DeskHandoff.shared.mouseLeaveTo },
                                                                     set: { DeskHandoff.shared.mouseLeaveTo = $0; tick += 1 })) {
                            ForEach(1...3, id: \.self) { Text("Channel \($0)").tag($0) }
                        }
                        .labelsHidden().fixedSize()
                        .help("The Easy-Switch channel of the other Mac")
                    }
                }
            }
            HStack(spacing: 10) {
                if list.loading { ProgressView().controlSize(.small) }
                if let e = list.error { Text(e).font(.system(size: 12)).foregroundStyle(Ink.redText) }
                Spacer()
                Button("Refresh") { list.reload(); tick += 1 }.buttonStyle(.borderless).foregroundStyle(Ink.redText)
            }
            .padding(.top, 8)
        }
        .onAppear { list.reload() }
    }

    private var mouseLabel: String {
        guard let m = DeskHandoff.shared.mouse else { return "None" }
        return list.logi.first { $0.id == m }?.name ?? defaults.string(forKey: "Desk.mouseName") ?? "Logitech mouse"
    }
    private var mouseDetail: String {
        guard DeskHandoff.shared.mouse != nil else { return "Optional. Easy-Switch mice and keyboards over Bluetooth." }
        let here = DeskHandoff.shared.mouseHere.map { "This Mac is channel \($0). " } ?? ""
        return here + "On leaving, it moves to the other Mac's channel."
    }

    /// The chosen device's name is kept too, so the label is right before the paired list has loaded.
    private func devicePicker(selection: String?, nameKey: String, major: UInt32, set: @escaping (String?) -> Void) -> some View {
        let current = list.bluetooth.first { $0.address == selection }
        let missing = selection != nil && !list.loading && !list.bluetooth.isEmpty && current == nil
        let label = selection == nil ? "None"
            : missing ? "Not paired with this Mac"
            : current?.name ?? defaults.string(forKey: nameKey) ?? "Trackpad"
        return Menu(label) {
            Button { set(nil); defaults.removeObject(forKey: nameKey); tick += 1 } label: {
                if selection == nil { Label("None", systemImage: "checkmark") } else { Text("None") }
            }
            Divider()
            ForEach(list.candidates(major), id: \.address) { d in
                Button { set(d.address); defaults.set(d.name, forKey: nameKey); tick += 1 } label: {
                    if d.address == selection { Label(d.name, systemImage: "checkmark") } else { Text(d.name) }
                }
            }
        }
        .fixedSize()
    }

    private func row<Trailing: View>(title: String, detail: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.ink)
                Text(detail).font(.system(size: 12)).foregroundStyle(Ink.soft)
            }
            Spacer(minLength: 12)
            trailing()
        }
        .padding(.vertical, compact ? 5 : 9)
        .overlay(alignment: .bottom) { Rectangle().fill(Ink.rule).frame(height: 1) }
    }
}

struct DeskPage: View {
    @ObservedObject var model: SettingsModel
    var body: some View {
        let _ = model.tick
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Desk Handoff", subtitle: "Your Bluetooth trackpad, mouse and headphones follow the desk monitor between Macs.")
            BindingsBlock(modules: [(.desk, "Moves the trackpad, mouse and headphones to the Mac the desk monitor is on.")], showDiagram: false, model: model)
            if Module.desk.isOn {
                SectionTitle(text: "Devices")
                DeskDevicesForm()
            }
            SectionTitle(text: "How it works")
            VStack(alignment: .leading, spacing: 6) {
                Text("Turn this on and pick the same devices on each Mac at the desk.")
                Text("When the monitor's USB arrives on a Mac, that Mac connects the headphones and waits for a touch on the trackpad. The Mac you leave hands the mouse to the other Mac's channel and lets the rest go before it sleeps.")
                Text("Plug your keyboard and webcam into the monitor, so they switch with it.")
            }
            .font(.system(size: 13)).foregroundStyle(Ink.ink).fixedSize(horizontal: false, vertical: true)
            .padding(.top, 10)
        }
    }
}
