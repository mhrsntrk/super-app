// System Monitor: CPU, GPU, memory, network and disk, read from Mach, sysctl and IOKit (no root, no
// helper). The sampler runs on its own queue every 2 s while the feature is on, so the graphs
// already hold the last few minutes when the window opens. The process list (`ps`, which is setuid
// and so sees every user's processes) runs only while the window is visible.

import AppKit
import CoreWLAN
import Darwin
import IOKit
import SystemConfiguration

// MARK: - Values

struct MemoryBreakdown: Equatable {
    var total: UInt64 = 0
    var app: UInt64 = 0          // anonymous memory minus purgeable, as Activity Monitor's "App Memory"
    var wired: UInt64 = 0
    var compressed: UInt64 = 0
    var cached: UInt64 = 0       // file-backed plus purgeable: macOS gives it back on demand
    var used: UInt64 { app + wired + compressed }
    var usedFraction: Double { total == 0 ? 0 : min(1, Double(used) / Double(total)) }

    /// Activity Monitor's formula, from page counts.
    static func from(anonymous: UInt64, purgeable: UInt64, external: UInt64, wired: UInt64, compressor: UInt64,
                     pageSize: UInt64, total: UInt64) -> MemoryBreakdown {
        let app = anonymous > purgeable ? anonymous - purgeable : 0
        return MemoryBreakdown(total: total, app: app * pageSize, wired: wired * pageSize,
                               compressed: compressor * pageSize, cached: (external + purgeable) * pageSize)
    }
}

enum MemoryPressure: Int { case normal = 1, warning = 2, critical = 4
    var label: String { switch self { case .normal: "NORMAL"; case .warning: "WARNING"; case .critical: "CRITICAL" } }
}

struct GPUStats: Equatable {
    var device: Double = 0       // 0...1
    var renderer: Double = 0
    var tiler: Double = 0
    var memoryInUse: UInt64 = 0
}

struct NetStats: Equatable {
    var down: Double = 0         // bytes per second
    var up: Double = 0
    var totalIn: UInt64 = 0      // since boot, physical interfaces
    var totalOut: UInt64 = 0
    var interface = ""           // primary, e.g. en0
    var interfaceKind = ""       // Wi-Fi, Ethernet
    var address = ""
    var wifi: String?            // "-52 dBm · 866 Mbps · ch 149"
}

/// Space on the startup disk, counted like Finder: purgeable space is available space.
struct DiskSpace: Equatable {
    var name = ""
    var total: UInt64 = 0
    var free: UInt64 = 0         // empty right now
    var available: UInt64 = 0    // free plus what macOS clears when something needs the room
    var used: UInt64 { total > available ? total - available : 0 }
    var purgeable: UInt64 { available > free ? available - free : 0 }
    var usedFraction: Double { total == 0 ? 0 : Double(used) / Double(total) }
    /// Below a tenth and 20 GB: macOS updates and swap start to run out of room.
    var isLow: Bool { total > 0 && available < 20_000_000_000 && available < total / 10 }
}

struct DiskIO: Equatable {
    var read: Double = 0         // bytes per second, all physical drives
    var write: Double = 0
    var totalRead: UInt64 = 0    // since boot
    var totalWritten: UInt64 = 0
}

struct MonitorSample {
    var cores: [Double] = []     // busy fraction per logical core
    var user: Double = 0
    var system: Double = 0
    var total: Double { min(1, user + system) }
    var load: [Double] = [0, 0, 0]
    var memory = MemoryBreakdown()
    var pressure = MemoryPressure.normal
    var swapUsed: UInt64 = 0
    var gpu: GPUStats?
    var net = NetStats()
    var disk = DiskSpace()
    var io = DiskIO()
    var thermal = ProcessInfo.ThermalState.nominal
}

struct ProcRow: Identifiable, Equatable {
    var pid: Int32
    var uid: UInt32
    var cpu: Double              // percent of one core, as Activity Monitor
    var memory: UInt64           // bytes: footprint for own processes, resident size otherwise
    var path: String
    var name: String
    var id: Int32 { pid }
    var isOwn: Bool { uid == getuid() }
}

// MARK: - Pure helpers (tested)

enum MonitorMath {
    /// Per-core busy fraction from two `PROCESSOR_CPU_LOAD_INFO` tick arrays (user, system, idle,
    /// nice per core). Counters are 32-bit and wrap, so deltas use wrapping subtraction.
    static func coreUsage(prev: [UInt32], cur: [UInt32]) -> (cores: [Double], user: Double, system: Double) {
        let n = min(prev.count, cur.count) / 4
        guard n > 0 else { return ([], 0, 0) }
        var cores: [Double] = [], u = 0.0, s = 0.0, all = 0.0
        for i in 0..<n {
            let d = (0..<4).map { Double(cur[i * 4 + $0] &- prev[i * 4 + $0]) }
            let busy = d[0] + d[1] + d[3], t = busy + d[2]
            cores.append(t > 0 ? busy / t : 0)
            u += d[0] + d[3]; s += d[1]; all += t
        }
        return (cores, all > 0 ? u / all : 0, all > 0 ? s / all : 0)
    }

    /// Bytes per second from two counter readings. A counter that went backwards (interface reset
    /// or replaced) counts as no traffic rather than a huge or negative rate.
    static func rate(prev: UInt64, cur: UInt64, seconds: Double) -> Double {
        guard cur >= prev, seconds > 0 else { return 0 }
        return Double(cur - prev) / seconds
    }

    /// Interfaces whose traffic counts: physical Ethernet and Wi-Fi. Leaves out loopback, tunnels
    /// (Tailscale's utun would count every byte twice), AirDrop, bridges and VMs.
    static func countsTraffic(_ name: String) -> Bool { name.hasPrefix("en") }

    /// "1.2 MB/s", decimal units like Activity Monitor's network tab.
    static func rateText(_ bps: Double) -> String {
        if bps < 1000 { return "\(Int(bps.rounded())) B/s" }
        if bps < 1_000_000 { return "\(Int((bps / 1000).rounded())) KB/s" }
        if bps < 1_000_000_000 { return String(format: "%.1f MB/s", bps / 1_000_000) }
        return String(format: "%.2f GB/s", bps / 1_000_000_000)
    }

    /// "41.2 GB", binary units like Activity Monitor's memory tab.
    static func bytesText(_ b: UInt64) -> String {
        let d = Double(b)
        if d < 1024 * 1024 { return "\(Int((d / 1024).rounded())) KB" }
        if d < 1024 * 1024 * 1024 { return "\(Int((d / 1024 / 1024).rounded())) MB" }
        return String(format: "%.1f GB", d / 1024 / 1024 / 1024)
    }

    /// "446 GB", decimal units like Finder.
    static func diskText(_ b: UInt64) -> String {
        let d = Double(b)
        if d < 999_500_000 { return "\(Int((d / 1e6).rounded())) MB" }
        if d < 99_950_000_000 { return String(format: "%.1f GB", d / 1e9) }
        if d < 999_500_000_000 { return "\(Int((d / 1e9).rounded())) GB" }
        return String(format: "%.2f TB", d / 1e12)
    }

    /// Mounted disk images have their own counters, for bytes the real drive already counted.
    static func countsDisk(_ interconnect: String?) -> Bool { interconnect != "Virtual Interface" }

    static func percent(_ f: Double) -> String { "\(Int((max(0, f) * 100).rounded()))%" }

    /// Parses `ps -Axo pid=,uid=,pcpu=,rss=,comm=`. The command is the rest of the line, so paths
    /// with spaces survive. RSS is in KB.
    static func parsePS(_ s: String) -> [ProcRow] {
        s.split(separator: "\n").compactMap { line in
            let f = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true)
            guard f.count == 5, let pid = Int32(f[0]), let uid = UInt32(f[1]), let cpu = Double(f[2]),
                  let rss = UInt64(f[3]) else { return nil }
            let path = String(f[4])
            return ProcRow(pid: pid, uid: uid, cpu: cpu, memory: rss * 1024, path: path,
                           name: (path as NSString).lastPathComponent)
        }
    }

    static func uptimeText(_ s: TimeInterval) -> String {
        let m = Int(s) / 60, h = m / 60, d = h / 24
        if d > 0 { return "\(d)d \(h % 24)h" }
        if h > 0 { return "\(h)h \(m % 60)m" }
        return "\(m)m"
    }
}

// MARK: - Sampler

final class MonitorSampler {
    private let host = mach_host_self()
    private var prevTicks: [UInt32] = []
    private var prevNet: [String: (UInt64, UInt64)] = [:]
    private var prevDisk: [UInt64: (UInt64, UInt64)] = [:]
    private var space = DiskSpace()
    private var spaceTime: TimeInterval = 0
    private var prevTime: TimeInterval = 0

    /// `detail` adds the primary interface, its address and Wi-Fi signal. Only while the window is
    /// open: CoreWLAN queries wake airportd, which costs more than the rest of the sample together.
    func sample(detail: Bool = true) -> MonitorSample {
        var s = MonitorSample()
        let now = ProcessInfo.processInfo.systemUptime
        let dt = prevTime == 0 ? 0 : now - prevTime
        prevTime = now

        let ticks = cpuTicks()
        if !prevTicks.isEmpty { (s.cores, s.user, s.system) = MonitorMath.coreUsage(prev: prevTicks, cur: ticks) }
        else { s.cores = Array(repeating: 0, count: ticks.count / 4) }
        prevTicks = ticks
        var la = [Double](repeating: 0, count: 3)
        if getloadavg(&la, 3) == 3 { s.load = la }

        s.memory = memory()
        s.pressure = MemoryPressure(rawValue: Int(sysctlInt("kern.memorystatus_vm_pressure_level") ?? 1)) ?? .normal
        var sw = xsw_usage(), len = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &sw, &len, nil, 0) == 0 { s.swapUsed = sw.xsu_used }
        s.gpu = gpu()
        s.net = network(dt: dt, detail: detail)
        s.io = diskIO(dt: dt)
        // Working out purgeable space asks another process and changes slowly.
        if spaceTime == 0 || (detail && now - spaceTime > 20) { space = Self.diskSpace(); spaceTime = now }
        s.disk = space
        s.thermal = ProcessInfo.processInfo.thermalState
        return s
    }

    private func cpuTicks() -> [UInt32] {
        var count: natural_t = 0, n: mach_msg_type_number_t = 0
        var info: processor_info_array_t?
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &info, &n) == KERN_SUCCESS, let info else { return prevTicks }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(Int(n) * MemoryLayout<integer_t>.stride)) }
        return (0..<Int(count) * Int(CPU_STATE_MAX)).map { UInt32(bitPattern: info[$0]) }
    }

    private func memory() -> MemoryBreakdown {
        var vm = vm_statistics64()
        var n = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics64(host, HOST_VM_INFO64, $0, &n) }
        }
        guard r == KERN_SUCCESS else { return MemoryBreakdown(total: ProcessInfo.processInfo.physicalMemory) }
        return .from(anonymous: UInt64(vm.internal_page_count), purgeable: UInt64(vm.purgeable_count),
                     external: UInt64(vm.external_page_count), wired: UInt64(vm.wire_count),
                     compressor: UInt64(vm.compressor_page_count), pageSize: UInt64(vm_kernel_page_size),
                     total: ProcessInfo.processInfo.physicalMemory)
    }

    private var gpuEntry: io_registry_entry_t = 0

    /// Reads the cached accelerator entry; matching services each time costs most of a sample.
    private func gpu() -> GPUStats? {
        if gpuEntry != 0, let g = Self.gpuStats(gpuEntry) { return g }
        if gpuEntry != 0 { IOObjectRelease(gpuEntry); gpuEntry = 0 }
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &it) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(it) }
        var e = IOIteratorNext(it)
        while e != 0 {
            if let g = Self.gpuStats(e) { gpuEntry = e; return g }
            IOObjectRelease(e); e = IOIteratorNext(it)
        }
        return nil
    }

    private static func gpuStats(_ e: io_registry_entry_t) -> GPUStats? {
        guard let d = IORegistryEntryCreateCFProperty(e, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? [String: Any], let dev = d["Device Utilization %"] as? Int else { return nil }
        return GPUStats(device: Double(dev) / 100, renderer: Double(d["Renderer Utilization %"] as? Int ?? 0) / 100,
                        tiler: Double(d["Tiler Utilization %"] as? Int ?? 0) / 100,
                        memoryInUse: UInt64(d["In use system memory"] as? Int ?? 0))
    }

    private func network(dt: Double, detail: Bool) -> NetStats {
        var s = NetStats()
        let counters = Self.interfaceCounters()
        for (name, c) in counters where MonitorMath.countsTraffic(name) {
            s.totalIn += c.0; s.totalOut += c.1
            if let p = prevNet[name] {
                s.down += MonitorMath.rate(prev: p.0, cur: c.0, seconds: dt)
                s.up += MonitorMath.rate(prev: p.1, cur: c.1, seconds: dt)
            }
        }
        prevNet = counters
        if detail, let g = SCDynamicStoreCopyValue(nil, "State:/Network/Global/IPv4" as CFString) as? [String: Any],
           let name = g["PrimaryInterface"] as? String {
            s.interface = name
            s.address = Self.ipv4(of: name) ?? ""
            if let w = CWWiFiClient.shared().interface(), w.interfaceName == name {
                s.interfaceKind = "Wi-Fi"
                var parts = ["\(w.rssiValue()) dBm", "\(Int(w.transmitRate())) Mbps"]
                if let ch = w.wlanChannel() { parts.append("ch \(ch.channelNumber)") }
                s.wifi = parts.joined(separator: " · ")
            } else {
                s.interfaceKind = name.hasPrefix("utun") ? "VPN" : name.hasPrefix("en") ? "Ethernet" : name
            }
        }
        return s
    }

    private func diskIO(dt: Double) -> DiskIO {
        var s = DiskIO()
        let counters = Self.diskCounters()
        for (id, c) in counters {
            s.totalRead += c.0; s.totalWritten += c.1
            if let p = prevDisk[id] {
                s.read += MonitorMath.rate(prev: p.0, cur: c.0, seconds: dt)
                s.write += MonitorMath.rate(prev: p.1, cur: c.1, seconds: dt)
            }
        }
        prevDisk = counters
        return s
    }

    /// Bytes read and written per physical drive since it was attached.
    static func diskCounters() -> [UInt64: (UInt64, UInt64)] {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &it) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(it) }
        var out: [UInt64: (UInt64, UInt64)] = [:]
        var e = IOIteratorNext(it)
        while e != 0 {
            defer { IOObjectRelease(e); e = IOIteratorNext(it) }
            let up = IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
            let link = IORegistryEntrySearchCFProperty(e, kIOServicePlane, "Protocol Characteristics" as CFString, kCFAllocatorDefault, up) as? [String: Any]
            var id: UInt64 = 0
            guard MonitorMath.countsDisk(link?["Physical Interconnect"] as? String),
                  IORegistryEntryGetRegistryEntryID(e, &id) == KERN_SUCCESS,
                  let d = IORegistryEntryCreateCFProperty(e, "Statistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
                  let r = d["Bytes (Read)"] as? NSNumber, let w = d["Bytes (Write)"] as? NSNumber else { continue }
            out[id] = (r.uint64Value, w.uint64Value)
        }
        return out
    }

    static func diskSpace() -> DiskSpace {
        let keys: Set<URLResourceKey> = [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        guard let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys), let total = v.volumeTotalCapacity else { return DiskSpace() }
        let free = UInt64(max(0, v.volumeAvailableCapacity ?? 0))
        let available = UInt64(max(0, v.volumeAvailableCapacityForImportantUsage ?? 0))
        return DiskSpace(name: v.volumeName ?? "Startup disk", total: UInt64(total), free: free, available: max(free, available))
    }

    /// 64-bit byte counters per interface (`getifaddrs` gives 32-bit ones that wrap at 4 GB).
    static func interfaceCounters() -> [String: (UInt64, UInt64)] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var len = 0
        guard sysctl(&mib, 6, nil, &len, nil, 0) == 0, len > 0 else { return [:] }
        var buf = [UInt8](repeating: 0, count: len)
        guard sysctl(&mib, 6, &buf, &len, nil, 0) == 0 else { return [:] }
        var out: [String: (UInt64, UInt64)] = [:]
        buf.withUnsafeBytes { raw in
            var off = 0
            while off + MemoryLayout<if_msghdr>.size <= len {
                let h = raw.loadUnaligned(fromByteOffset: off, as: if_msghdr.self)
                guard h.ifm_msglen > 0 else { break }
                if Int32(h.ifm_type) == RTM_IFINFO2, off + MemoryLayout<if_msghdr2>.size <= len {
                    let h2 = raw.loadUnaligned(fromByteOffset: off, as: if_msghdr2.self)
                    var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    if if_indextoname(UInt32(h2.ifm_index), &name) != nil {
                        out[String(cString: name)] = (h2.ifm_data.ifi_ibytes, h2.ifm_data.ifi_obytes)
                    }
                }
                off += Int(h.ifm_msglen)
            }
        }
        return out
    }

    static func ipv4(of interface: String) -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let a = p.pointee.ifa_addr, a.pointee.sa_family == UInt8(AF_INET),
                  String(cString: p.pointee.ifa_name) == interface else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(a, socklen_t(a.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                return String(cString: host)
            }
        }
        return nil
    }

    // MARK: Processes

    /// Every process, from setuid `ps`. Own processes get their footprint (Activity Monitor's
    /// Memory column) instead of resident size.
    static func processes() -> [ProcRow] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-Axo", "pid=,uid=,pcpu=,rss=,comm="]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let me = getuid()
        return MonitorMath.parsePS(String(decoding: data, as: UTF8.self)).compactMap { r in
            guard r.pid != p.processIdentifier else { return nil }   // ps itself
            var row = r
            if r.uid == me {
                var ri = rusage_info_v4()
                let ok = withUnsafeMutablePointer(to: &ri) {
                    $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(r.pid, RUSAGE_INFO_V4, $0) }
                }
                if ok == 0, ri.ri_phys_footprint > 0 { row.memory = ri.ri_phys_footprint }
            }
            return row
        }
    }
}

// MARK: - Machine

enum Machine {
    static func sysctlString(_ name: String) -> String? {
        var len = 0
        guard sysctlbyname(name, nil, &len, nil, 0) == 0, len > 0 else { return nil }
        var b = [CChar](repeating: 0, count: len)
        guard sysctlbyname(name, &b, &len, nil, 0) == 0 else { return nil }
        return String(cString: b)
    }

    static let chip = sysctlString("machdep.cpu.brand_string") ?? "Mac"

    /// "E" or "P" per logical core, from the device tree; Apple Silicon only.
    static let coreKinds: [String] = {
        let n = Int(sysctlInt("hw.logicalcpu") ?? 0)
        var kinds = [String](repeating: "", count: n)
        let cpus = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus")
        if cpus != 0 {
            defer { IOObjectRelease(cpus) }
            var it: io_iterator_t = 0
            if IORegistryEntryGetChildIterator(cpus, kIODeviceTreePlane, &it) == KERN_SUCCESS {
                defer { IOObjectRelease(it) }
                var e = IOIteratorNext(it)
                while e != 0 {
                    defer { IOObjectRelease(e); e = IOIteratorNext(it) }
                    func data(_ k: String) -> Data? { IORegistryEntryCreateCFProperty(e, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data }
                    guard let t = data("cluster-type"), let first = t.first, let idData = data("logical-cpu-id"), idData.count >= 4 else { continue }
                    let id = Int(idData.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
                    if kinds.indices.contains(id) { kinds[id] = String(UnicodeScalar(first)) }
                }
            }
        }
        if kinds.contains("") {
            // Fallback: efficiency cores first, as on every Apple Silicon chip so far.
            let e = Int(sysctlInt("hw.perflevel1.logicalcpu") ?? 0)
            kinds = (0..<n).map { e > 0 ? ($0 < e ? "E" : "P") : "" }
        }
        return kinds
    }()

    static let gpuCores: Int? = {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &it) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(it) }
        var e = IOIteratorNext(it)
        while e != 0 {
            defer { IOObjectRelease(e); e = IOIteratorNext(it) }
            if let n = IORegistryEntryCreateCFProperty(e, "gpu-core-count" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int { return n }
        }
        return nil
    }()

    static var uptime: TimeInterval {
        var tv = timeval(), len = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &tv, &len, nil, 0) == 0 else { return ProcessInfo.processInfo.systemUptime }
        return Date().timeIntervalSince1970 - Double(tv.tv_sec)
    }
}

func sysctlInt(_ name: String) -> Int64? {
    var v: Int64 = 0, len = MemoryLayout<Int64>.size
    guard sysctlbyname(name, &v, &len, nil, 0) == 0 else { return nil }
    // 32-bit values fill only the low half.
    return len == 4 ? Int64(Int32(truncatingIfNeeded: v)) : v
}

// MARK: - Model

/// Samples and histories for the window. Published on the main thread.
final class MonitorModel: ObservableObject {
    static let shared = MonitorModel()
    static let historyLength = 90          // 3 minutes at one sample every 2 s

    @Published var sample = MonitorSample()
    @Published var cpuHistory: [Double] = []
    @Published var gpuHistory: [Double] = []
    @Published var memHistory: [Double] = []
    @Published var downHistory: [Double] = []
    @Published var upHistory: [Double] = []
    @Published var readHistory: [Double] = []
    @Published var writeHistory: [Double] = []
    @Published var processes: [ProcRow] = []
    @Published var sortByMemory = false { didSet { sortProcesses() } }
    @Published var backgrounded: Set<Int32> = []
    @Published var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @Published var busy: String?           // an admin action waiting on its password prompt
    @Published var pinned = defaults.bool(forKey: "Monitor.pinned") { didSet { defaults.set(pinned, forKey: "Monitor.pinned") } }

    private let queue = DispatchQueue(label: "SuperApp.monitor", qos: .utility)
    private let sampler = MonitorSampler()
    private var timer: DispatchSourceTimer?
    private var procTick = 0
    private var allProcs: [ProcRow] = []
    var visible = false { didSet { if visible { refreshProcesses() } } }
    /// While the pointer is over the list its order holds, so a click never lands on a row that moved.
    var holdOrder = false { didSet { if !holdOrder { sortProcesses() } } }
    /// Render only: the row drawn as hovered.
    var fixtureHover: Int32?

    init() {
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }

    func start() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: 2, leeway: .milliseconds(500))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
        log("monitor: sampling")
    }

    func stop() {
        guard let t = timer else { return }
        t.cancel(); timer = nil
        log("monitor: stopped")
    }

    /// Runs on the sampler queue on the timer's beat only: an extra sample in between would make a
    /// rate over a sliver of time and an off-beat history point.
    private func tick() {
        let shown = DispatchQueue.main.sync { visible }
        let s = sampler.sample(detail: shown)
        let procs: [ProcRow]? = shown ? MonitorSampler.processes() : nil
        DispatchQueue.main.async { self.publish(s, procs) }
    }

    /// The process list alone, right away (on open, after a quit).
    func refreshProcesses() {
        queue.async { [weak self] in
            let procs = MonitorSampler.processes()
            DispatchQueue.main.async { self?.setProcesses(procs) }
        }
    }

    private func setProcesses(_ procs: [ProcRow]) {
        allProcs = procs
        backgrounded.formIntersection(Set(procs.map(\.pid)))
        sortProcesses()
    }

    private func publish(_ s: MonitorSample, _ procs: [ProcRow]?) {
        func push(_ a: inout [Double], _ v: Double) { a.append(v); if a.count > Self.historyLength { a.removeFirst(a.count - Self.historyLength) } }
        var s = s
        // Hidden samples skip the interface details: keep the last ones rather than show "Offline".
        if procs == nil, s.net.interface.isEmpty, !sample.net.interface.isEmpty {
            (s.net.interface, s.net.interfaceKind, s.net.address, s.net.wifi) =
                (sample.net.interface, sample.net.interfaceKind, sample.net.address, sample.net.wifi)
        }
        sample = s
        push(&cpuHistory, s.total)
        push(&gpuHistory, s.gpu?.device ?? 0)
        push(&memHistory, s.memory.usedFraction)
        push(&downHistory, s.net.down)
        push(&upHistory, s.net.up)
        push(&readHistory, s.io.read)
        push(&writeHistory, s.io.write)
        if let procs { setProcesses(procs) }
    }

    private func sortProcesses() {
        let byPid = Dictionary(allProcs.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        if holdOrder, !processes.isEmpty {
            processes = Self.holdingOrder(processes, latest: byPid)
            return
        }
        processes = Array(allProcs.sorted { sortByMemory ? $0.memory > $1.memory : $0.cpu > $1.cpu }.prefix(14))
    }

    /// Same rows in the same order with fresh values; rows whose process ended drop out.
    static func holdingOrder(_ rows: [ProcRow], latest: [Int32: ProcRow]) -> [ProcRow] {
        rows.compactMap { latest[$0.pid] }
    }

    // MARK: Controls (explicit actions: they run in dry run too)

    func quit(_ p: ProcRow, force: Bool) {
        guard p.isOwn else { return }
        log("monitor: \(force ? "force quit" : "quit") pid \(p.pid)")
        if let app = NSRunningApplication(processIdentifier: p.pid) {
            _ = force ? app.forceTerminate() : app.terminate()
        } else {
            kill(p.pid, force ? SIGKILL : SIGTERM)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.refreshProcesses() }
    }

    /// Background priority: low CPU priority, throttled I/O, efficiency cores only (as `taskpolicy -b`).
    func toggleBackground(_ p: ProcRow) {
        guard p.isOwn else { return }
        let on = !backgrounded.contains(p.pid)
        let r = setpriority(PRIO_DARWIN_PROCESS, id_t(p.pid), on ? PRIO_DARWIN_BG : 0)
        log("monitor: background pid \(p.pid) \(on ? "on" : "off") result \(r == 0 ? "ok" : "errno \(errno)")")
        if r == 0 { if on { backgrounded.insert(p.pid) } else { backgrounded.remove(p.pid) } }
    }

    func setLowPower(_ on: Bool) {
        runAdmin(on ? "Turning on Low Power Mode" : "Turning off Low Power Mode",
                 "/usr/bin/pmset -a lowpowermode \(on ? 1 : 0)") { [weak self] _ in
            self?.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }

    func flushDNS() {
        runAdmin("Flushing DNS", "/usr/bin/dscacheutil -flushcache; /usr/bin/killall -HUP mDNSResponder") { ok in
            HUD.show(ok ? "DNS Cache Flushed" : "DNS Not Flushed", symbol: ok ? "checkmark.circle" : "xmark.circle")
        }
    }

    /// Runs a fixed shell command as root through macOS's own administrator prompt, in `osascript`
    /// so the prompt does not block Super App. Never pass it anything built from outside input.
    private func runAdmin(_ what: String, _ command: String, done: @escaping (Bool) -> Void) {
        guard busy == nil else { return }
        busy = what
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", "do shell script \"\(command)\" with administrator privileges"]
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { [weak self] p in
            DispatchQueue.main.async {
                log("monitor: \(what) exit \(p.terminationStatus)")
                self?.busy = nil
                done(p.terminationStatus == 0)
            }
        }
        do { try p.run() } catch { busy = nil; done(false) }
    }

    // MARK: Render fixture

    /// Fixed values for `--render-panels`, so the picture does not depend on this Mac's load.
    func loadFixture() {
        var s = MonitorSample()
        s.cores = [0.42, 0.31, 0.55, 0.18, 0.86, 0.64, 0.12, 0.08, 0.33, 0.05, 0.02, 0.21]
        s.user = 0.27; s.system = 0.09
        s.load = [3.12, 2.48, 2.01]
        s.memory = MemoryBreakdown(total: 64 << 30, app: 28 << 30, wired: 5 << 30, compressed: 3 << 30, cached: 19 << 30)
        s.pressure = .normal
        s.swapUsed = 0
        s.gpu = GPUStats(device: 0.38, renderer: 0.35, tiler: 0.12, memoryInUse: 2_400 << 20)
        s.net = NetStats(down: 4_250_000, up: 312_000, totalIn: 48 << 30, totalOut: 7 << 30, interface: "en0",
                         interfaceKind: "Wi-Fi", address: "192.168.8.24", wifi: "-54 dBm · 864 Mbps · ch 149")
        s.disk = DiskSpace(name: "Macintosh HD", total: 994_662_584_320, free: 440_800_000_000, available: 512_400_000_000)
        s.io = DiskIO(read: 38_400_000, write: 6_100_000, totalRead: 382_000_000_000, totalWritten: 676_000_000_000)
        s.thermal = .nominal
        sample = s
        let n = Self.historyLength
        // Small typed steps: older Swift (CI) gives up on these as single expressions.
        func wave(_ period: Double, _ f: (Double) -> Double) -> [Double] { (0..<n).map { (i: Int) -> Double in f(Double(i) / period) } }
        cpuHistory = wave(6) { (x: Double) -> Double in 0.2 + 0.15 * sin(x) }
        for i in stride(from: 0, to: n, by: 17) { cpuHistory[i] += 0.4 }
        gpuHistory = wave(9) { (x: Double) -> Double in 0.1 + 0.3 * max(0, sin(x)) }
        memHistory = (0..<n).map { (i: Int) -> Double in 0.55 + 0.01 * Double(i % 9) }
        downHistory = wave(5) { (x: Double) -> Double in 1_500_000 + 3_000_000 * max(0, sin(x)) }
        upHistory = wave(7) { (x: Double) -> Double in 200_000 + 150_000 * max(0, cos(x)) }
        readHistory = wave(4) { (x: Double) -> Double in 60_000_000 * max(0, sin(x)) }
        writeHistory = wave(8) { (x: Double) -> Double in 5_000_000 + 12_000_000 * max(0, cos(x)) }
        let me = getuid()
        processes = [
            ProcRow(pid: 99_901, uid: me, cpu: 84.2, memory: 3_100 << 20, path: "", name: "Zen"),
            ProcRow(pid: 99_902, uid: 88, cpu: 22.5, memory: 280 << 20, path: "", name: "WindowServer"),
            ProcRow(pid: 99_903, uid: me, cpu: 12.1, memory: 1_800 << 20, path: "", name: "Xcode"),
            ProcRow(pid: 99_904, uid: me, cpu: 4.4, memory: 220 << 20, path: "", name: "Ghostty"),
            ProcRow(pid: 99_905, uid: 0, cpu: 1.9, memory: 8 << 20, path: "", name: "mds_stores"),
            ProcRow(pid: 99_906, uid: me, cpu: 1.2, memory: 246 << 20, path: "", name: "Logi Options+"),
            ProcRow(pid: 99_907, uid: me, cpu: 0.9, memory: 347 << 20, path: "", name: "node"),
            ProcRow(pid: 99_908, uid: 0, cpu: 0.7, memory: 15 << 20, path: "", name: "launchservicesd"),
            ProcRow(pid: 99_909, uid: me, cpu: 0.5, memory: 96 << 20, path: "", name: "Finder"),
            ProcRow(pid: 99_910, uid: 0, cpu: 0.3, memory: 7 << 20, path: "", name: "clocksyncd"),
            ProcRow(pid: 99_911, uid: me, cpu: 0.2, memory: 64 << 20, path: "", name: "Notes"),
            ProcRow(pid: 99_912, uid: 0, cpu: 0.2, memory: 12 << 20, path: "", name: "bluetoothd"),
            ProcRow(pid: 99_913, uid: me, cpu: 0.1, memory: 41 << 20, path: "", name: "Calendar"),
            ProcRow(pid: 99_914, uid: 0, cpu: 0.1, memory: 9 << 20, path: "", name: "powerd"),
        ]
        backgrounded = [99_903]
        fixtureHover = 99_904
        lowPower = false
    }
}
