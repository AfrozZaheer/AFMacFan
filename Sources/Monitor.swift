import AppKit
import Foundation

@MainActor
final class Monitor: ObservableObject {
    static let shared = Monitor()

    enum Mode: String, CaseIterable, Identifiable {
        case auto = "Auto", manual = "Manual", curve = "Curve", max = "Max"
        var id: String { rawValue }
    }

    static let helperPath = "/usr/local/libexec/afmacfan-smcfan"

    @Published private(set) var groups: [SensorGroup] = []
    @Published private(set) var fans: [Fan] = []
    @Published private(set) var mode: Mode = .auto
    @Published private(set) var helperInstalled = false
    @Published private(set) var processes: [ProcGroup] = []
    @Published private(set) var thermalState: ProcessInfo.ThermalState = .nominal
    @Published var lastError: String?

    @Published var manualPercent: Double { didSet { defaults.set(manualPercent, forKey: "manualPercent") } }
    @Published var curveLow: Double { didSet { defaults.set(curveLow, forKey: "curveLow") } }
    @Published var curveHigh: Double { didSet { defaults.set(curveHigh, forKey: "curveHigh") } }

    private let defaults = UserDefaults.standard
    private let smc = SMCReader()
    private let sampler = ProcessSampler()
    private var timer: Timer?
    private var lastApplied: [Int: Double] = [:]
    private var lastApplyTime = Date.distantPast

    private init() {
        manualPercent = defaults.object(forKey: "manualPercent") as? Double ?? 50
        curveLow = defaults.object(forKey: "curveLow") as? Double ?? 50
        curveHigh = defaults.object(forKey: "curveHigh") as? Double ?? 85
        if !smc.isOpen { lastError = "Could not open the AppleSMC." }
        checkHelper()
        // The app always starts in Auto; if a previous run crashed with fans forced, release them.
        if helperInstalled, smc.readFans().contains(where: \.isManual) { runHelper(["auto-all"]) }
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            Task { @MainActor in Monitor.shared.tick() }
        }
    }

    // MARK: Readings

    func group(_ id: String) -> SensorGroup? { groups.first { $0.id == id } }

    /// The temperature the curve follows: hottest CPU core.
    var cpuTemp: Double? {
        [group("cpu"), group("cpuE")].compactMap { $0?.maxValue }.max()
    }

    func tick() {
        groups = SensorCatalog.group(smc.readTemperatures())
        fans = smc.readFans()
        processes = sampler.sample()
        thermalState = ProcessInfo.processInfo.thermalState
        enforce()
    }

    /// Stops every process of the group, then refreshes once they're gone.
    func stop(_ group: ProcGroup) {
        sampler.stop(group)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [weak self] in self?.tick() }
    }

    // MARK: Control

    func setMode(_ m: Mode) {
        guard helperInstalled || m == .auto else { lastError = "Install the helper first."; return }
        mode = m
        lastApplied = [:]
        lastError = nil
        if m == .auto {
            runHelper(["auto-all"])
        } else {
            enforce(force: true)
        }
        fans = smc.readFans()
    }

    func desiredRPM(for fan: Fan) -> Double {
        let span = fan.maxRPM - fan.minRPM
        let fraction: Double
        switch mode {
        case .auto: return fan.target
        case .max: fraction = 1
        case .manual: fraction = manualPercent / 100
        case .curve:
            let t = cpuTemp ?? curveLow
            fraction = curveHigh > curveLow ? (t - curveLow) / (curveHigh - curveLow) : 1
        }
        let rpm = fan.minRPM + span * min(1, max(0, fraction))
        return (rpm / 50).rounded() * 50
    }

    /// Pushes the desired speed to each fan when it changes, and re-asserts it
    /// if macOS has taken the fan back into automatic mode.
    func enforce(force: Bool = false) {
        guard mode != .auto, helperInstalled else { return }
        let now = Date()
        for fan in fans {
            let desired = desiredRPM(for: fan)
            let changed = abs((lastApplied[fan.id] ?? -1) - desired) >= 100
            let drifted = !fan.isManual || abs(fan.target - desired) > 60
            if force || changed || (drifted && now.timeIntervalSince(lastApplyTime) > 5) {
                runHelper(["set", "\(fan.id)", "\(Int(desired))"])
                lastApplied[fan.id] = desired
                lastApplyTime = now
            }
        }
    }

    /// Called on quit: never leave fans pinned.
    func restoreAuto() {
        if mode != .auto, helperInstalled { runHelper(["auto-all"]) }
    }

    @discardableResult
    private func runHelper(_ args: [String]) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: Self.helperPath)
        p.arguments = args
        let err = Pipe()
        p.standardError = err
        p.standardOutput = FileHandle.nullDevice
        do {
            try p.run()
            p.waitUntilExit()
        } catch {
            lastError = "Helper failed to launch: \(error.localizedDescription)"
            return false
        }
        if p.terminationStatus != 0 {
            let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            lastError = "Helper error (\(p.terminationStatus)): \(msg.trimmingCharacters(in: .whitespacesAndNewlines))"
            return false
        }
        return true
    }

    // MARK: Helper install

    private var bundledHelper: String? { Bundle.main.path(forResource: "smcfan", ofType: nil) }

    func checkHelper() {
        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: Self.helperPath),
              (attrs[.ownerAccountID] as? NSNumber)?.intValue == 0,
              let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue, perms & 0o4000 != 0
        else { helperInstalled = false; return }
        // Treat an outdated copy as not installed so the user gets the new one.
        if let src = bundledHelper, !fm.contentsEqual(atPath: src, andPath: Self.helperPath) {
            helperInstalled = false
            return
        }
        helperInstalled = true
    }

    func installHelper() {
        guard let src = bundledHelper else { lastError = "Bundled helper not found."; return }
        let dst = Self.helperPath
        let shell = "mkdir -p /usr/local/libexec && cp '\(src)' '\(dst)' && xattr -c '\(dst)' && chown root:wheel '\(dst)' && chmod 4755 '\(dst)'"
        let escaped = shell.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        var error: NSDictionary?
        NSAppleScript(source: "do shell script \"\(escaped)\" with administrator privileges")?
            .executeAndReturnError(&error)
        if let error, (error[NSAppleScript.errorNumber] as? Int) != -128 {
            lastError = "Install failed: \(error[NSAppleScript.errorMessage] ?? "unknown error")"
        }
        checkHelper()
        if helperInstalled { lastError = nil }
    }
}
