// The drag shelf: a floating sheet that holds files, images, text and links while you
// switch apps. The shelf IS a folder (iCloud Drive › Super App › Shelf by default, so the
// Air sees the same items); its contents are the folder listing, with no shared manifest
// to conflict. Items are copied in, never moved; removing sends them to the Trash.

import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct ShelfItem: Identifiable, Hashable {
    let url: URL            // real path once downloaded
    let name: String
    let added: Date
    let size: Int
    let pending: Bool       // iCloud placeholder not on this Mac yet
    var id: URL { url }

    var ext: String { url.pathExtension.lowercased() }
    var isImage: Bool { UTType(filenameExtension: ext)?.conforms(to: .image) == true }
    var isPDF: Bool { ext == "pdf" }
    var isVideo: Bool { UTType(filenameExtension: ext)?.conforms(to: .movie) == true }
    var isZip: Bool { ext == "zip" }
    var isText: Bool { ext == "txt" }
    var isLink: Bool { ext == "webloc" }
}

final class ShelfStore: ObservableObject {
    static let shared = ShelfStore()

    @Published private(set) var items: [ShelfItem] = []
    @Published var selection: Set<URL> = []
    @Published var busy: String?

    /// Ask before copying more than this into iCloud in one drop.
    static let largeDrop = 250_000_000

    static var useICloud: Bool {
        get { defaults.object(forKey: "Shelf.iCloud") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "Shelf.iCloud"); shared.relocate() }
    }

    /// Overridden by the self-test so it never touches the real shelf.
    var overrideDir: URL?

    var dir: URL {
        if let overrideDir { return overrideDir }
        if Self.useICloud, SettingsSync.shared.iCloudDriveAvailable {
            return SettingsSync.shared.folder.appendingPathComponent("Shelf", isDirectory: true)
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Super App/Shelf", isDirectory: true)
    }
    var inICloud: Bool { overrideDir == nil && Self.useICloud && SettingsSync.shared.iCloudDriveAvailable }

    private var source: DispatchSourceFileSystemObject?
    private var timer: Timer?

    private var watchedDir: URL?
    private let addQueue = DispatchQueue(label: "superapp.shelf.add", qos: .userInitiated)   // drops one at a time
    private let scanQueue = DispatchQueue(label: "superapp.shelf.scan", qos: .utility)

    init() { relocate() }

    /// A shelf on a private folder, for tests.
    init(testDir: URL) { overrideDir = testDir; relocate() }

    /// Moves the watcher when the iCloud/local setting changed (e.g. synced from the other Mac).
    func relocateIfNeeded() { if watchedDir != dir { relocate() } }

    /// (Re)watches the shelf folder. The folder may be in iCloud Drive, where even `open()` can
    /// block (downloads, or a privacy prompt), so all file work happens on the scan queue.
    func relocate() {
        source?.cancel(); source = nil
        let d = dir
        watchedDir = d
        scanQueue.async { [weak self] in
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            let fd = open(d.path, O_EVTONLY)
            DispatchQueue.main.async {
                guard let self, self.watchedDir == d else { if fd >= 0 { close(fd) }; return }
                if fd >= 0 {
                    let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
                    s.setEventHandler { [weak self] in self?.reload() }
                    s.setCancelHandler { close(fd) }
                    s.resume()
                    self.source = s
                }
                self.reload()
            }
        }
        timer?.invalidate()
        // iCloud changes from the other Mac don't always fire a directory event.
        timer = Timer.scheduledTimer(withTimeInterval: 8, repeats: true) { [weak self] _ in self?.reload() }
    }

    /// Lists the folder off the main thread (folder sizes can be slow), then publishes on main.
    func reload() {
        let d = dir
        scanQueue.async { [weak self] in
            guard let self else { return }
            let list = self.scan(d)
            DispatchQueue.main.async { self.publish(list) }
        }
    }

    /// Synchronous reload, for tests and right after an action.
    func reloadNow() { publish(scan(dir)) }

    private func publish(_ list: [ShelfItem]) {
        if list != items { items = list }
        selection = selection.filter { s in list.contains { $0.url == s } }
    }

    private func scan(_ dir: URL) -> [ShelfItem] {
        let keys: [URLResourceKey] = [.creationDateKey, .fileSizeKey, .totalFileAllocatedSizeKey, .isDirectoryKey,
                                      .ubiquitousItemDownloadingStatusKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: [])) ?? []
        var list: [ShelfItem] = []
        for u in urls {
            var name = u.lastPathComponent
            var real = u
            var pending = false
            if name.hasPrefix("."), name.hasSuffix(".icloud") {          // older placeholder form
                name = String(name.dropFirst().dropLast(7))
                real = dir.appendingPathComponent(name)
                pending = true
            } else if name.hasPrefix(".") { continue }
            let v = try? u.resourceValues(forKeys: Set(keys))
            if let st = v?.ubiquitousItemDownloadingStatus, st == .notDownloaded { pending = true }
            if pending { try? FileManager.default.startDownloadingUbiquitousItem(at: real) }
            let size = v?.isDirectory == true ? (folderSize(u) ?? 0) : (v?.fileSize ?? 0)
            list.append(ShelfItem(url: real, name: name, added: v?.creationDate ?? .distantPast, size: size, pending: pending))
        }
        list.sort { $0.added > $1.added }
        return list
    }

    private func folderSize(_ u: URL) -> Int? {
        let e = FileManager.default.enumerator(at: u, includingPropertiesForKeys: [.fileSizeKey])
        var n = 0
        while let f = e?.nextObject() as? URL { n += (try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
        return n
    }

    /// The items an action works on: the selection, or everything when nothing is selected.
    var targets: [ShelfItem] {
        let sel = items.filter { selection.contains($0.url) && !$0.pending }
        return sel.isEmpty ? items.filter { !$0.pending } : sel
    }

    // MARK: Adding

    func uniqueURL(_ name: String) -> URL {
        var u = dir.appendingPathComponent(name)
        let base = u.deletingPathExtension().lastPathComponent, ext = u.pathExtension
        var n = 2
        while FileManager.default.fileExists(atPath: u.path) {
            u = dir.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        return u
    }

    /// Copies files in (never moves). Asks first when a big drop would go to iCloud.
    func add(files: [URL]) {
        let total = files.reduce(0) { $0 + (sizeOf($1) ?? 0) }
        if inICloud, total > Self.largeDrop {
            let a = NSAlert()
            a.messageText = "Copy \(ImageShrink.size(total)) to the iCloud shelf?"
            a.informativeText = "Everything on the shelf syncs to your other Macs through iCloud Drive."
            a.addButton(withTitle: "Copy"); a.addButton(withTitle: "Cancel")
            bringAppToFront()
            guard a.runModal() == .alertFirstButtonReturn else { return }
        }
        addQueue.async { [self] in
            var failed = 0
            for f in files {
                let dst = uniqueURL(f.lastPathComponent)
                do { try FileManager.default.copyItem(at: f, to: dst) } catch { failed += 1 }
            }
            log("shelf: added \(files.count - failed) item(s), \(ImageShrink.size(total))\(failed > 0 ? ", \(failed) failed" : "")")
            DispatchQueue.main.async {
                self.reload()
                if failed > 0 { HUD.show("\(failed) Item\(failed == 1 ? "" : "s") Not Added", symbol: "exclamationmark.triangle.fill", tint: .systemOrange) }
            }
        }
    }

    private func sizeOf(_ u: URL) -> Int? {
        let v = try? u.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
        return v?.isDirectory == true ? folderSize(u) : v?.fileSize
    }

    func add(text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.contains(" "), !t.contains("\n"), let u = URL(string: t), let s = u.scheme, ["http", "https"].contains(s) {
            return add(link: u)
        }
        let name = "Text \(stamp()).txt"
        try? text.write(to: uniqueURL(name), atomically: true, encoding: .utf8)
        log("shelf: added text, \(text.count) chars")
        reload()
    }

    func add(link: URL) {
        let host = link.host ?? "Link"
        let plist: [String: Any] = ["URL": link.absoluteString]
        if let d = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
            try? d.write(to: uniqueURL("\(host).webloc"))
        }
        log("shelf: added link")
        reload()
    }

    func add(image: NSImage) {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: uniqueURL("Image \(stamp()).png"))
        log("shelf: added image, \(png.count) bytes")
        reload()
    }

    func stamp() -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH-mm-ss"
        return f.string(from: Date())
    }

    // MARK: Removing (always to the Trash)

    func trash(_ list: [ShelfItem]) {
        for i in list { try? FileManager.default.trashItem(at: i.url, resultingItemURL: nil) }
        log("shelf: moved \(list.count) item(s) to the Trash")
        reload()
    }

    /// Asks first: on the iCloud shelf this also removes the items from the other Mac.
    func clear() {
        guard !items.isEmpty else { return }
        let a = NSAlert()
        a.messageText = "Move all \(items.count) shelf items to the Trash?"
        a.informativeText = inICloud ? "They are removed from the shelf on your other Macs too. You can get them back from the Trash." : "You can get them back from the Trash."
        a.addButton(withTitle: "Move to Trash"); a.addButton(withTitle: "Cancel")
        bringAppToFront()
        guard a.runModal() == .alertFirstButtonReturn else { return }
        trash(items)
    }
}

// MARK: - Shake to open

/// Opens the shelf when the cursor is shaken during a real drag (not a selection or window move).
final class Shaker {
    static let shared = Shaker()
    private var monitors: [Any] = []
    private var dragStart = 0
    private var armed = false
    private var lastX: CGFloat = 0, lastDir = 0, runStart: CGFloat = 0
    private var flips: [TimeInterval] = []

    func start() {
        guard monitors.isEmpty else { return }
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in self?.reset() } as Any,
            NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { [weak self] _ in self?.dragged() } as Any,
            NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in self?.armed = false } as Any,
        ]
    }

    private func reset() {
        dragStart = NSPasteboard(name: .drag).changeCount
        armed = false; flips = []; lastDir = 0
        lastX = NSEvent.mouseLocation.x; runStart = lastX
    }

    private func dragged() {
        guard active(.shelf) else { return }
        // A drag session writes to the drag pasteboard; selections and window moves do not.
        if !armed { armed = NSPasteboard(name: .drag).changeCount != dragStart; if !armed { return } }
        let x = NSEvent.mouseLocation.x
        let dir = x > lastX ? 1 : (x < lastX ? -1 : 0)
        if dir != 0, dir != lastDir {
            if lastDir != 0, abs(x - runStart) > 28 {
                let now = ProcessInfo.processInfo.systemUptime
                flips = flips.filter { now - $0 < 0.75 } + [now]
                if flips.count >= 4 {
                    flips = []
                    DispatchQueue.main.async { ShelfPanel.shared.show(near: NSEvent.mouseLocation) }
                }
            }
            lastDir = dir; runStart = x
        }
        lastX = x
    }
}

// MARK: - Panel

final class ShelfPanel: NSObject, NSWindowDelegate {
    static let shared = ShelfPanel()
    private var panel: NSPanel?

    var isVisible: Bool { panel?.isVisible == true }

    func toggle() { isVisible ? hide() : show(near: NSEvent.mouseLocation) }

    func show(near point: NSPoint? = nil) {
        guard active(.shelf) else { return }
        let p = panel ?? make()
        panel = p
        ShelfStore.shared.reload()
        if let point, !p.isVisible {
            guard let s = screen(at: point) else { return }
            var o = NSPoint(x: point.x + 24, y: point.y - p.frame.height / 2)
            o.x = min(max(o.x, s.visibleFrame.minX + 8), s.visibleFrame.maxX - p.frame.width - 8)
            o.y = min(max(o.y, s.visibleFrame.minY + 8), s.visibleFrame.maxY - p.frame.height - 8)
            p.setFrameOrigin(o)
        }
        p.orderFrontRegardless()
    }

    func hide() { panel?.orderOut(nil) }

    private func make() -> NSPanel {
        let p = ShelfWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 400),
                            styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .floating
        p.isMovableByWindowBackground = true
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.minSize = NSSize(width: 480, height: 320)
        p.contentView = FirstMouseHostingView(rootView: ShelfView(store: ShelfStore.shared))
        p.setFrameAutosaveName("SuperAppShelf")
        p.delegate = self
        return p
    }
}

/// Can take keys (Space, ⌘A, ⌫) without activating Super App.
final class ShelfWindow: NSPanel {
    override var canBecomeKey: Bool { true }
}

// MARK: - Thumbnails

final class Thumbs: ObservableObject {
    static let shared = Thumbs()
    @Published private(set) var cache: [URL: NSImage] = [:]
    private var requested: Set<URL> = []

    func image(for item: ShelfItem) -> NSImage {
        if let i = cache[item.url] { return i }
        if !item.pending, !requested.contains(item.url) {
            requested.insert(item.url)
            if item.isImage {
                // Image thumbnails via ImageIO; everything else shows its Finder icon.
                DispatchQueue.global(qos: .utility).async {
                    let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                 kCGImageSourceThumbnailMaxPixelSize: 192,
                                                 kCGImageSourceCreateThumbnailWithTransform: true]
                    guard let src = CGImageSourceCreateWithURL(item.url as CFURL, nil),
                          let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return }
                    let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                    DispatchQueue.main.async { self.cache[item.url] = img }
                }
            }
        }
        return NSWorkspace.shared.icon(forFile: item.pending ? "/System/Library/CoreServices/Finder.app" : item.url.path)
    }
}

// MARK: - View

struct ShelfView: View {
    @ObservedObject var store: ShelfStore
    @ObservedObject private var thumbs = Thumbs.shared
    @State private var targeted = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Group {
                if store.items.isEmpty { emptyState } else { grid }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            ShelfActionBar(store: store)
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(Ink.paper))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(targeted ? Ink.red : Ink.ink, lineWidth: targeted ? 3 : 2))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .onDrop(of: [.fileURL, .url, .image, .plainText], isTargeted: $targeted) { providers in
            ShelfDrop.accept(providers); return true
        }
        .tint(Ink.red)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("Shelf").font(.system(size: 15, weight: .bold)).foregroundStyle(Ink.ink)
            Text(summary).font(.system(size: 12)).foregroundStyle(Ink.soft)
            Spacer()
            Image(systemName: store.inICloud ? "icloud" : "laptopcomputer")
                .foregroundStyle(Ink.soft)
                .help(store.inICloud ? "Kept in iCloud Drive, shared with your other Macs" : "Kept on this Mac only")
                .accessibilityLabel(store.inICloud ? "In iCloud" : "On this Mac")
            Menu {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([store.dir]) }
                Button("Select All") { store.selection = Set(store.items.map(\.url)) }
                Divider()
                Button("Move All to Trash") { store.clear() }.disabled(store.items.isEmpty)
            } label: { Image(systemName: "ellipsis.circle").foregroundStyle(Ink.ink) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(Ink.ink)
                .accessibilityLabel("Shelf menu")
            Button { ShelfPanel.shared.hide() } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless).foregroundStyle(Ink.ink).keyboardShortcut(.cancelAction)
                .accessibilityLabel("Close shelf")
        }
        .padding(.horizontal, 14).frame(height: 44)
        .background(Ink.console)
        .overlay(alignment: .bottom) { Rectangle().fill(Ink.ink).frame(height: 1.5) }
    }

    private var summary: String {
        let n = store.items.count
        guard n > 0 else { return "" }
        let size = store.items.reduce(0) { $0 + $1.size }
        let sel = store.selection.count
        return "\(n) item\(n == 1 ? "" : "s") · \(ImageShrink.size(size))" + (sel > 0 ? " · \(sel) selected" : "")
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "tray.and.arrow.down").font(.system(size: 28, weight: .semibold)).foregroundStyle(Ink.ink)
            Text("Drop files, images, text or links").font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.ink)
            Text("Shake the pointer while dragging to open the shelf,\nor press \(hotkey("shelf.toggle")?.label ?? "the shortcut").")
                .font(.system(size: 12)).foregroundStyle(Ink.soft).multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Ink.rule, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])).padding(14))
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 92, maximum: 110), spacing: 10)], spacing: 10) {
                ForEach(store.items) { item in
                    ShelfTile(item: item, image: thumbs.image(for: item), selected: store.selection.contains(item.url))
                        .onTapGesture(count: 2) { if !item.pending { NSWorkspace.shared.open(item.url) } }
                        .onTapGesture {
                            if NSEvent.modifierFlags.contains(.command) {
                                if store.selection.contains(item.url) { store.selection.remove(item.url) } else { store.selection.insert(item.url) }
                            } else { store.selection = [item.url] }
                        }
                        .onDrag { item.pending ? NSItemProvider() : (NSItemProvider(contentsOf: item.url) ?? NSItemProvider()) }
                        .contextMenu {
                            Button("Open") { NSWorkspace.shared.open(item.url) }.disabled(item.pending)
                            Button("Quick Look") { shelfQuickLook([item]) }.disabled(item.pending)
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                            Divider()
                            Button("Move to Trash") { store.trash([item]) }
                        }
                }
            }
            .padding(12)
        }
        .background(KeyCatcherForShelf(store: store))
    }
}

struct ShelfTile: View {
    let item: ShelfItem
    let image: NSImage
    let selected: Bool
    var body: some View {
        VStack(spacing: 5) {
            ZStack {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).frame(width: 64, height: 64)
                    .opacity(item.pending ? 0.35 : 1)
                if item.pending { ProgressView().controlSize(.small) }
            }
            .frame(width: 76, height: 70)
            Text(item.name).font(.system(size: 11, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Ink.litText : Ink.ink)
                .lineLimit(2).multilineTextAlignment(.center).truncationMode(.middle)
                .padding(.horizontal, 4).padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 3).fill(selected ? Ink.lit : .clear))
        }
        .frame(width: 96)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 4).stroke(selected ? Ink.ink : .clear, lineWidth: 1.5))
        .contentShape(Rectangle())
        .help(item.pending ? "Downloading from iCloud" : "\(item.name) · \(ImageShrink.size(item.size))")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.name)\(item.pending ? ", downloading" : "")")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

func shelfQuickLook(_ items: [ShelfItem]) {
    let urls = items.filter { !$0.pending }.map(\.url.path)
    guard !urls.isEmpty else { return }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/qlmanage")
    p.arguments = ["-p"] + urls
    p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
    try? p.run()
}

/// Space = Quick Look, ⌘A = select all, ⌫ = move to Trash, while the shelf is key.
struct KeyCatcherForShelf: NSViewRepresentable {
    let store: ShelfStore
    func makeNSView(context: Context) -> NSView { V(store: store) }
    func updateNSView(_ nsView: NSView, context: Context) {}
    final class V: NSView {
        let store: ShelfStore
        init(store: ShelfStore) { self.store = store; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }
        override var acceptsFirstResponder: Bool { true }
        override func viewDidMoveToWindow() { window?.makeFirstResponder(self) }
        override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self); super.mouseDown(with: event) }
        override func keyDown(with e: NSEvent) {
            let cmd = e.modifierFlags.contains(.command)
            switch (e.keyCode, cmd) {
            case (49, false): shelfQuickLook(store.targets)
            case (0, true): store.selection = Set(store.items.map(\.url))
            case (51, _), (117, _): if !store.selection.isEmpty { store.trash(store.items.filter { store.selection.contains($0.url) }) }
            default: super.keyDown(with: e)
            }
        }
    }
}

// MARK: - Drops

enum ShelfDrop {
    static func accept(_ providers: [NSItemProvider]) {
        var files: [URL] = []
        let group = DispatchGroup()
        for p in providers {
            if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                group.enter()
                _ = p.loadObject(ofClass: URL.self) { u, _ in
                    if let u, u.isFileURL { DispatchQueue.main.async { files.append(u) } }
                    group.leave()
                }
            } else if p.canLoadObject(ofClass: NSImage.self) {
                group.enter()
                _ = p.loadObject(ofClass: NSImage.self) { img, _ in
                    if let img = img as? NSImage { DispatchQueue.main.async { ShelfStore.shared.add(image: img) } }
                    group.leave()
                }
            } else if p.canLoadObject(ofClass: URL.self) {
                group.enter()
                _ = p.loadObject(ofClass: URL.self) { u, _ in
                    if let u { DispatchQueue.main.async { ShelfStore.shared.add(link: u) } }
                    group.leave()
                }
            } else if p.canLoadObject(ofClass: String.self) {
                group.enter()
                _ = p.loadObject(ofClass: String.self) { s, _ in
                    if let s { DispatchQueue.main.async { ShelfStore.shared.add(text: s) } }
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) { if !files.isEmpty { ShelfStore.shared.add(files: files) } }
    }
}
