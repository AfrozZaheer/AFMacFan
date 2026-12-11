import AppKit
import Darwin

/// One app (or standalone program) with all of its processes, ranked by power.
struct ProcGroup: Identifiable {
    enum Kind {
        case leftover    // executable no longer exists on disk (its app was deleted)
        case app         // a normal app in the Dock
        case background  // third-party helper / agent with no window
        case terminal    // started from a Terminal window
        case simulator   // runs inside the iOS Simulator: quit Simulator instead
        case system      // part of macOS, or runs as another user: never offered for stopping

        var canStop: Bool { self != .system && self != .simulator }
    }

    let id: String          // grouping key: outermost .app bundle, else executable path
    let name: String
    let path: String
    let kind: Kind
    var pids: [pid_t]
    var watts: Double       // CPU energy over the last sample, in watts
    var cpu: Double         // % of one core (300% = three cores fully busy)
    var started: Date?      // oldest process in the group
    var detail: String?     // e.g. names of the processes in a leftover group
}

/// Samples per-process energy and CPU time from the kernel and groups processes by app.
final class ProcessSampler {
    private struct Meta {
        let start: UInt64
        let path: String
        let exists: Bool
        let uid: uid_t
        let ppid: pid_t
        let hasTTY: Bool
        let argv0: String
        let groupKey: String
    }

    static let leftoverKey = "leftover:"
    static let simulatorKey = "simulator:"

    private static func isSimulator(_ path: String) -> Bool {
        path.contains("/CoreSimulator/") || path.contains("SimulatorRuntime")
    }


    private var meta: [pid_t: Meta] = [:]
    private var prev: [pid_t: (start: UInt64, energy: UInt64, cpu: UInt64)] = [:]
    private var prevTime: UInt64 = 0
    private let ticksToNs: Double
    private let myUID = getuid()
    private let myBundle = Bundle.main.bundlePath

    init() {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        ticksToNs = Double(tb.numer) / Double(tb.denom)
    }

    // MARK: Kernel queries

    private func usage(_ pid: pid_t) -> rusage_info_v6? {
        var info = rusage_info_v6()
        let r = withUnsafeMutableBytes(of: &info) { raw in
            proc_pid_rusage(pid, RUSAGE_INFO_V6, raw.baseAddress!.assumingMemoryBound(to: rusage_info_t?.self))
        }
        return r == 0 ? info : nil
    }

    private func bsdInfo(_ pid: pid_t) -> proc_bsdinfo? {
        var bi = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bi, size) == size ? bi : nil
    }

    private func path(_ pid: pid_t) -> String? {
        var buf = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : nil
    }

    private func allPIDs() -> [pid_t] {
        let n = proc_listallpids(nil, 0)
        guard n > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(n) + 64)
        let got = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return Array(pids.prefix(Int(max(0, got)))).filter { $0 > 0 }
    }

    /// The name the process was launched with (argv[0]). Works even after its file is deleted.
    private func argv0(_ pid: pid_t) -> String? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return nil }
        // Layout: argc (int32), exec path, NULs, argv[0], ...
        var i = 4
        while i < size, buf[i] != 0 { i += 1 }
        while i < size, buf[i] == 0 { i += 1 }
        var j = i
        while j < size, buf[j] != 0 { j += 1 }
        return i < j ? String(decoding: buf[i..<j], as: UTF8.self) : nil
    }

    private static func bundleKey(_ path: String) -> String? {
        guard let r = path.range(of: ".app/") else { return path.hasSuffix(".app") ? path : nil }
        return String(path[..<r.lowerBound]) + ".app"
    }

    /// Last component of a Unix or Windows (Wine) path.
    static func baseName(_ path: String) -> String {
        path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? path
    }

    private func loadMeta(_ pid: pid_t, start: UInt64, bi: proc_bsdinfo) -> Meta {
        let p = path(pid)
        let exists = p.map { FileManager.default.fileExists(atPath: $0) } ?? false
        let a0 = argv0(pid) ?? withUnsafeBytes(of: bi.pbi_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let resolved = p ?? a0
        let key: String
        if Self.isSimulator(resolved) {
            key = Self.simulatorKey
        } else if exists {
            key = Self.bundleKey(resolved) ?? resolved
        } else {
            // Deleted: group by the old app bundle if we can tell, else lump all leftovers together.
            key = Self.bundleKey(resolved) ?? Self.bundleKey(a0) ?? Self.leftoverKey
        }
        return Meta(start: start, path: resolved, exists: exists, uid: bi.pbi_uid,
                    ppid: pid_t(bi.pbi_ppid), hasTTY: bi.e_tdev != UInt32.max,
                    argv0: a0, groupKey: key)
    }

    /// True if the process, or anything that launched it, is attached to a terminal.
    private func fromTerminal(_ pid: pid_t) -> Bool {
        var cur = pid
        for _ in 0..<32 {
            guard cur > 1, let m = meta[cur] else { return false }
            if m.hasTTY { return true }
            cur = m.ppid
        }
        return false
    }

    /// Friendlier names for executables named after a version, e.g. ~/.local/share/claude/versions/2.1.3.
    private static func displayName(forExecutable path: String) -> String {
        let parts = path.split(separator: "/").map(String.init)
        if let last = parts.last, last.first?.isNumber == true,
           parts.count >= 3, parts[parts.count - 2] == "versions" {
            return parts[parts.count - 3].capitalized
        }
        return baseName(path)
    }

    // MARK: Sampling

    func sample() -> [ProcGroup] {
        let now = mach_absolute_time()
        let elapsedNs = Double(now &- prevTime) * ticksToNs
        let firstSample = prevTime == 0
        prevTime = now

        let running = NSWorkspace.shared.runningApplications
        let regularApps = Set(running.filter { $0.activationPolicy == .regular }.map(\.processIdentifier))
        // macOS knows which bundle each app came from, even when it runs from a
        // temporary clone (Chrome does this), so prefer that over the executable path.
        let appBundles = Dictionary(
            running.compactMap { a in a.bundleURL.map { (a.processIdentifier, $0.path) } },
            uniquingKeysWith: { a, _ in a })

        struct Acc { var pids: [pid_t] = []; var watts = 0.0; var cpu = 0.0; var start = UInt64.max
                     var exists = true; var foreign = false; var path = ""; var names: [String] = [] }
        var groups: [String: Acc] = [:]
        var seen = Set<pid_t>()

        for pid in allPIDs() where pid != 1 {
            guard let bi = bsdInfo(pid), let u = usage(pid) else { continue }
            let start = bi.pbi_start_tvsec * 1_000_000 + bi.pbi_start_tvusec
            seen.insert(pid)
            if meta[pid]?.start != start { meta[pid] = loadMeta(pid, start: start, bi: bi) }
            let m = meta[pid]!

            let cpuTicks = u.ri_user_time + u.ri_system_time
            var watts = 0.0, cpu = 0.0
            if let p = prev[pid], p.start == start, !firstSample, elapsedNs > 0 {
                if u.ri_energy_nj >= p.energy { watts = Double(u.ri_energy_nj - p.energy) / elapsedNs }
                if cpuTicks >= p.cpu { cpu = Double(cpuTicks - p.cpu) * ticksToNs / elapsedNs * 100 }
            }
            prev[pid] = (start, u.ri_energy_nj, cpuTicks)

            let key = m.groupKey == Self.simulatorKey ? m.groupKey : (appBundles[pid] ?? m.groupKey)
            if key == myBundle { continue }
            var g = groups[key, default: Acc()]
            g.pids.append(pid)
            g.watts += watts
            g.cpu += cpu
            g.start = min(g.start, start)
            g.exists = g.exists && m.exists
            g.foreign = g.foreign || m.uid != myUID
            g.names.append(Self.baseName(m.argv0))
            if g.path.isEmpty || m.path.count < g.path.count { g.path = m.path }
            groups[key] = g
        }

        meta = meta.filter { seen.contains($0.key) }
        prev = prev.filter { seen.contains($0.key) }
        if firstSample { return [] }

        return groups.compactMap { key, g -> ProcGroup? in
            guard g.watts >= 0.1 || g.cpu >= 2 else { return nil }
            let isApp = key.hasSuffix(".app")
            let bundle = isApp && g.exists ? Bundle(path: key) : nil
            var name = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? (isApp ? (key as NSString).lastPathComponent.replacingOccurrences(of: ".app", with: "")
                          : Self.displayName(forExecutable: key))
            var detail: String?
            if key == Self.leftoverKey { name = "Leftovers from deleted apps" }
            if key == Self.simulatorKey { name = "iOS Simulator" }
            if !g.exists {
                var seen = Set<String>()
                let unique = g.names.filter { seen.insert($0).inserted }
                detail = unique.prefix(4).joined(separator: ", ") + (unique.count > 4 ? ", …" : "")
            }
            let guiApp = g.pids.contains { regularApps.contains($0) }
            let terminal = g.pids.contains { fromTerminal($0) }
            let kind = key == Self.simulatorKey && !g.foreign ? .simulator : Self.classify(path: key, bundleID: bundle?.bundleIdentifier, exists: g.exists,
                                     foreign: g.foreign, guiApp: guiApp, terminal: terminal)
            return ProcGroup(id: key, name: name, path: g.exists ? key : "/", kind: kind, pids: g.pids,
                             watts: g.watts, cpu: g.cpu,
                             started: g.start == .max ? nil
                                 : Date(timeIntervalSince1970: Double(g.start) / 1_000_000),
                             detail: detail)
        }
        .sorted { ($0.watts, $0.cpu) > ($1.watts, $1.cpu) }
    }

    private static let systemPrefixes = ["/System/", "/usr/", "/bin/", "/sbin/", "/Library/Apple/", "/Library/Developer/"]

    /// Decides whether a group is safe to offer for stopping. Order matters:
    /// anything owned by another user (root daemons) or shipped with macOS is never offered.
    static func classify(path: String, bundleID: String?, exists: Bool,
                         foreign: Bool, guiApp: Bool, terminal: Bool) -> ProcGroup.Kind {
        if foreign { return .system }
        if !exists { return .leftover }
        if guiApp && bundleID != "com.apple.finder" { return .app }
        if terminal { return .terminal }   // even Apple tools (clang, git) are just commands you ran
        let isMacOS = (systemPrefixes.contains { path.hasPrefix($0) } && !path.hasPrefix("/usr/local/"))
            || (bundleID?.hasPrefix("com.apple.") ?? false)
        if isMacOS { return .system }
        return .background
    }

    // MARK: Stopping

    /// Apps get a normal Quit (they can ask to save). Everything else gets SIGTERM,
    /// then SIGKILL after 3 s for whatever ignored it (Wine leftovers usually do).
    func stop(_ group: ProcGroup) {
        guard group.kind.canStop else { return }
        if group.kind == .app {
            for pid in group.pids { NSRunningApplication(processIdentifier: pid)?.terminate() }
            return
        }
        let targets = group.pids.compactMap { pid in meta[pid].map { (pid, $0.start) } }
        for (pid, _) in targets { kill(pid, SIGTERM) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            for (pid, start) in targets {
                // Only kill if the pid still belongs to the same process (pids get reused).
                guard let bi = self?.bsdInfo(pid),
                      bi.pbi_start_tvsec * 1_000_000 + bi.pbi_start_tvusec == start else { continue }
                kill(pid, SIGKILL)
            }
        }
    }
}
