import Foundation

struct Sensor: Identifiable {
    let id: String      // SMC key, e.g. "Tp00"
    let name: String
    var value: Double
}

struct SensorGroup: Identifiable {
    let id: String
    let title: String
    let icon: String
    var sensors: [Sensor]
    var maxValue: Double { sensors.map(\.value).max() ?? 0 }
    var avgValue: Double { sensors.isEmpty ? 0 : sensors.map(\.value).reduce(0, +) / Double(sensors.count) }
}

struct Fan: Identifiable {
    let id: Int
    var actual: Double
    var minRPM: Double
    var maxRPM: Double
    var target: Double
    var isManual: Bool
    var name: String { "Fan \(id + 1)" }
    var fraction: Double { maxRPM > minRPM ? min(1, max(0, (actual - minRPM) / (maxRPM - minRPM))) : 0 }
}

/// Reads fans and temperature sensors straight from the AppleSMC (no root needed for reads).
final class SMCReader {
    private(set) var tempKeys: [String] = []
    let isOpen: Bool

    init() {
        isOpen = smc_open() == 0
        if isOpen { discoverTemperatureKeys() }
    }

    deinit { smc_close() }

    private func discoverTemperatureKeys() {
        let count = smc_key_count()
        var key = [CChar](repeating: 0, count: 5)
        var type = [CChar](repeating: 0, count: 5)
        var bytes = [UInt8](repeating: 0, count: 32)
        var size: UInt32 = 0
        for i in 0..<count {
            guard smc_key_at(i, &key) == 0, key[0] == CChar(UInt8(ascii: "T")) else { continue }
            let k = String(cString: key)
            if smc_read(k, &type, &size, &bytes) == 0, String(cString: type) == "flt ", size == 4 {
                tempKeys.append(k)
            }
        }
    }

    func float(_ key: String) -> Double? {
        var f: Float = 0
        return smc_read_float(key, &f) == 0 ? Double(f) : nil
    }

    private func byte(_ key: String) -> UInt8? {
        var type = [CChar](repeating: 0, count: 5)
        var bytes = [UInt8](repeating: 0, count: 32)
        var size: UInt32 = 0
        return smc_read(key, &type, &size, &bytes) == 0 ? bytes[0] : nil
    }

    /// Raw temperature readings, with obviously bogus values (unused sensors, limits) dropped.
    func readTemperatures() -> [String: Double] {
        var out: [String: Double] = [:]
        var bytes = [UInt8](repeating: 0, count: 32)
        for k in tempKeys where smc_read_sized(k, 4, &bytes) == 0 {
            let v = Double(bytes.withUnsafeBytes { $0.load(as: Float.self) })
            if v > 5, v < 130 { out[k] = v }
        }
        return out
    }

    func readFans() -> [Fan] {
        let n = Int(byte("FNum") ?? 0)
        return (0..<n).map { i in
            let mode = byte("F\(i)md") ?? byte("F\(i)Md") ?? 0
            return Fan(id: i,
                       actual: float("F\(i)Ac") ?? 0,
                       minRPM: float("F\(i)Mn") ?? 0,
                       maxRPM: float("F\(i)Mx") ?? 0,
                       target: float("F\(i)Tg") ?? 0,
                       isManual: mode == 1)
        }
    }
}

/// Maps SMC keys to human-readable groups. Apple doesn't document these; the
/// labels follow community conventions for Apple Silicon. Anything unknown
/// lands in "Other" with its raw key so nothing is hidden.
enum SensorCatalog {
    struct GroupDef { let id, title, icon: String }

    static let groups: [GroupDef] = [
        .init(id: "cpu", title: "CPU Cores", icon: "cpu"),
        .init(id: "cpuE", title: "CPU Efficiency Cores", icon: "cpu"),
        .init(id: "gpu", title: "GPU", icon: "square.grid.3x3.fill"),
        .init(id: "mem", title: "Memory", icon: "memorychip"),
        .init(id: "soc", title: "SoC", icon: "square.stack.3d.up"),
        .init(id: "pmu", title: "Power Management", icon: "bolt"),
        .init(id: "ssd", title: "SSD", icon: "internaldrive"),
        .init(id: "battery", title: "Battery", icon: "battery.75percent"),
        .init(id: "wifi", title: "Wi-Fi / Bluetooth", icon: "wifi"),
        .init(id: "air", title: "Airflow", icon: "wind"),
        .init(id: "skin", title: "Palm Rest / Chassis", icon: "hand.raised"),
        .init(id: "other", title: "Other (undocumented)", icon: "questionmark.circle"),
    ]

    private static let exact: [String: (group: String, name: String)] = [
        "TB0T": ("battery", "Battery sensor 1"), "TB1T": ("battery", "Battery sensor 2"),
        "TB2T": ("battery", "Battery sensor 3"),
        "TW0P": ("wifi", "Wireless module"),
        "TH0a": ("ssd", "SSD sensor A"), "TH0b": ("ssd", "SSD sensor B"), "TH0x": ("ssd", "SSD (hottest)"),
        "TaLP": ("air", "Left, proximity"), "TaRF": ("air", "Right, fins"),
        "TaLT": ("air", "Left, top"), "TaRT": ("air", "Right, top"),
        "TaLW": ("air", "Left, wall"), "TaRW": ("air", "Right, wall"), "TaTP": ("air", "Top, proximity"),
        "Ts0P": ("skin", "Palm rest 1"), "Ts1P": ("skin", "Palm rest 2"),
        "TCHP": ("pmu", "Charger proximity"),
    ]

    // Checked in order, longest prefixes first.
    private static let prefixes: [(String, String)] = [
        ("TPD", "pmu"), ("TRD", "pmu"), ("TUD", "pmu"),
        ("Tp", "cpu"), ("Te", "cpuE"), ("Tg", "gpu"), ("Tm", "mem"), ("Ts", "soc"),
        ("TB", "battery"), ("TH", "ssd"), ("Ta", "air"),
    ]

    static func classify(_ key: String) -> (group: String, name: String?) {
        if let e = exact[key] { return (e.group, e.name) }
        for (p, g) in prefixes where key.hasPrefix(p) { return (g, nil) }
        return ("other", nil)
    }

    static func group(_ temps: [String: Double]) -> [SensorGroup] {
        var buckets: [String: [(String, String?, Double)]] = [:]
        for (k, v) in temps {
            let c = classify(k)
            buckets[c.group, default: []].append((k, c.name, v))
        }
        return groups.compactMap { def in
            guard let items = buckets[def.id], !items.isEmpty else { return nil }
            let sorted = items.sorted { $0.0 < $1.0 }
            let sensors = sorted.enumerated().map { idx, item in
                Sensor(id: item.0, name: item.1 ?? "Sensor \(idx + 1)", value: item.2)
            }
            return SensorGroup(id: def.id, title: def.title, icon: def.icon, sensors: sensors)
        }
    }
}
