import SwiftUI

// MARK: - Shared helpers

func tempColor(_ t: Double) -> Color {
    switch t {
    case ..<55: return .green
    case ..<75: return .yellow
    case ..<90: return .orange
    default: return .red
    }
}

func fmtTemp(_ t: Double?) -> String { t.map { String(format: "%.0f°C", $0) } ?? "–" }

func fmtAge(_ d: Date?) -> String? {
    guard let d else { return nil }
    let s = Date().timeIntervalSince(d)
    switch s {
    case ..<3600: return "\(Int(s / 60)) min"
    case ..<86400: return "\(Int(s / 3600)) h"
    default: return "\(Int(s / 86400)) d \(Int(s.truncatingRemainder(dividingBy: 86400) / 3600)) h"
    }
}

/// Shows content as-is when it fits; only scrolls as a last resort (e.g. a huge sensor group).
struct FitOrScroll<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
    }
}

struct Card<Content: View>: View {
    var title: String
    var icon: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon).font(.headline)
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - Window

enum AppTab: String, Hashable { case home, sensors, apps }

struct ContentView: View {
    @EnvironmentObject var m: Monitor
    @AppStorage("lastTab") private var tab: AppTab = .home

    var body: some View {
        TabView(selection: $tab) {
            Tab("Home", systemImage: "house", value: AppTab.home) {
                HomeTab(tab: $tab)
            }
            Tab("Sensors", systemImage: "thermometer.medium", value: AppTab.sensors) {
                SensorsTab()
            }
            Tab("Hot Apps", systemImage: "flame", value: AppTab.apps) {
                HotAppsTab()
            }
            .badge(m.processes.filter { $0.kind == .leftover }.count)
        }
        .frame(width: 880, height: 580)
    }
}

// MARK: - Home

struct HomeTab: View {
    @EnvironmentObject var m: Monitor
    @Binding var tab: AppTab

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 16) {
                SummaryGrid()
                TopAppsCard(tab: $tab)
            }
            .frame(width: 400)
            VStack(spacing: 16) {
                FanCard()
                SystemCard()
            }
        }
        .padding(20)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

struct SummaryGrid: View {
    @EnvironmentObject var m: Monitor

    private var cards: [(String, String, Double?)] {
        [("CPU", "cpu", m.cpuTemp),
         ("GPU", "square.grid.3x3.fill", m.group("gpu")?.maxValue),
         ("Memory", "memorychip", m.group("mem")?.maxValue),
         ("SSD", "internaldrive", m.group("ssd")?.maxValue),
         ("Battery", "battery.75percent", m.group("battery")?.maxValue),
         ("Wi-Fi", "wifi", m.group("wifi")?.maxValue)]
            .filter { $0.2 != nil }
    }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
            ForEach(cards, id: \.0) { title, icon, value in
                VStack(alignment: .leading, spacing: 4) {
                    Label(title, systemImage: icon).font(.caption).foregroundStyle(.secondary)
                    Text(fmtTemp(value))
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                        .foregroundStyle(tempColor(value ?? 0))
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }
}

struct TopAppsCard: View {
    @EnvironmentObject var m: Monitor
    @Binding var tab: AppTab

    var body: some View {
        Card(title: "Heating Up Your Mac", icon: "flame") {
            let leftovers = m.processes.filter { $0.kind == .leftover }
            if !leftovers.isEmpty {
                Label("\(leftovers.count) leftover from a deleted app is still running",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange)
            }
            if m.processes.isEmpty {
                Text("Nothing is using noticeable power.").foregroundStyle(.secondary)
            }
            ForEach(Array(m.processes.prefix(5))) { g in
                HStack(spacing: 8) {
                    AppIcon(group: g, size: 20)
                    Text(g.name).lineLimit(1)
                    KindBadge(kind: g.kind)
                    Spacer()
                    Text(String(format: "%.1f W", g.watts)).monospacedDigit().fontWeight(.medium)
                }
            }
            HStack {
                Spacer()
                Button("See all hot apps") { tab = .apps }
                    .buttonStyle(.link)
            }
        }
    }
}

struct SystemCard: View {
    @EnvironmentObject var m: Monitor

    private var thermal: (String, String, Color) {
        switch m.thermalState {
        case .nominal: return ("Normal", "Running at full speed.", .green)
        case .fair: return ("Warm", "Slight slowdown possible.", .yellow)
        case .serious: return ("Hot", "macOS is slowing the chip to cool it.", .orange)
        case .critical: return ("Critical", "Heavily slowed down to prevent damage.", .red)
        @unknown default: return ("Unknown", "", .gray)
        }
    }

    private var hottest: (String, Double)? {
        m.groups.filter { $0.id != "other" }
            .max { $0.maxValue < $1.maxValue }
            .map { ($0.title, $0.maxValue) }
    }

    var body: some View {
        Card(title: "System", icon: "gauge.with.dots.needle.67percent") {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                GridRow {
                    Text("Heat status").foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        Circle().fill(thermal.2).frame(width: 8, height: 8)
                        Text(thermal.0).fontWeight(.medium)
                        Text(thermal.1).font(.caption).foregroundStyle(.secondary)
                    }
                }
                GridRow {
                    Text("Apps' power").foregroundStyle(.secondary)
                    Text(String(format: "%.1f W", m.processes.reduce(0) { $0 + $1.watts })).monospacedDigit()
                }
                if let h = hottest {
                    GridRow {
                        Text("Hottest part").foregroundStyle(.secondary)
                        HStack(spacing: 4) {
                            Text(h.0)
                            Text(fmtTemp(h.1)).monospacedDigit().foregroundStyle(tempColor(h.1))
                        }
                    }
                }
            }
            .font(.callout)
        }
    }
}

struct FanCard: View {
    @EnvironmentObject var m: Monitor

    var body: some View {
        Card(title: "Fans", icon: "fan") {
            if !m.helperInstalled {
                HStack {
                    Image(systemName: "lock.shield").foregroundStyle(.orange)
                    Text("Changing fan speed needs a small root helper. You'll be asked for your password once.")
                        .font(.callout)
                    Button("Install Helper") { m.installHelper() }
                }
            }

            ForEach(m.fans) { FanRow(fan: $0) }
            if m.fans.isEmpty { Text("No fans reported by the SMC.").foregroundStyle(.secondary) }

            Picker("Mode", selection: Binding(get: { m.mode }, set: { m.setMode($0) })) {
                ForEach(Monitor.Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .disabled(!m.helperInstalled)
            .padding(.top, 4)

            ModeControls()

            if let err = m.lastError {
                Label(err, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.red)
            }
        }
    }
}

struct FanRow: View {
    let fan: Fan

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(fan.name).fontWeight(.medium)
                if fan.isManual {
                    Text("forced").font(.caption2).padding(.horizontal, 5).padding(.vertical, 1)
                        .background(.blue.opacity(0.2), in: Capsule())
                }
                Spacer()
                Text("\(Int(fan.actual)) rpm").monospacedDigit().fontWeight(.semibold)
            }
            ProgressView(value: fan.fraction)
            HStack {
                Text("\(Int(fan.minRPM))")
                Spacer()
                Text("target \(Int(fan.target))")
                Spacer()
                Text("\(Int(fan.maxRPM))")
            }
            .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
        }
    }
}

struct ModeControls: View {
    @EnvironmentObject var m: Monitor

    private var rpmRange: String {
        m.fans.map { "\(Int(m.desiredRPM(for: $0)))" }.joined(separator: " / ") + " rpm"
    }

    var body: some View {
        switch m.mode {
        case .auto:
            Text("macOS controls the fans.").font(.caption).foregroundStyle(.secondary)
        case .max:
            Text("Fans pinned at maximum speed.").font(.caption).foregroundStyle(.secondary)
        case .manual:
            VStack(alignment: .leading) {
                HStack {
                    Text("Speed \(Int(m.manualPercent))%")
                    Spacer()
                    Text(rpmRange).foregroundStyle(.secondary).monospacedDigit()
                }
                .font(.callout)
                Slider(value: $m.manualPercent, in: 0...100, step: 1) { editing in
                    if !editing { m.enforce(force: true) }
                }
            }
        case .curve:
            VStack(alignment: .leading, spacing: 6) {
                Text("Follows the hottest CPU core (\(fmtTemp(m.cpuTemp))): minimum speed below Start, full speed at Full.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text("Start").frame(width: 40, alignment: .leading)
                    Slider(value: $m.curveLow, in: 30...90, step: 1)
                    Text("\(Int(m.curveLow))°C").monospacedDigit().frame(width: 44)
                }
                HStack {
                    Text("Full").frame(width: 40, alignment: .leading)
                    Slider(value: $m.curveHigh, in: 40...105, step: 1)
                    Text("\(Int(m.curveHigh))°C").monospacedDigit().frame(width: 44)
                }
                Text("Now: \(rpmRange)").font(.caption).foregroundStyle(.secondary)
            }
            .onChange(of: m.curveLow) { _, v in if m.curveHigh <= v { m.curveHigh = v + 1 } }
            .onChange(of: m.curveHigh) { _, v in if m.curveLow >= v { m.curveLow = v - 1 } }
        }
    }
}

// MARK: - Sensors

struct SensorsTab: View {
    @EnvironmentObject var m: Monitor
    @AppStorage("sensorGroup") private var selected: String = "cpu"

    private var current: SensorGroup? { m.groups.first { $0.id == selected } ?? m.groups.first }

    var body: some View {
        HStack(spacing: 0) {
            List(m.groups, selection: Binding<String?>(get: { selected }, set: { if let v = $0 { selected = v } })) { g in
                HStack {
                    Label(g.title, systemImage: g.icon).lineLimit(1)
                    Spacer()
                    Text(fmtTemp(g.maxValue)).monospacedDigit().foregroundStyle(tempColor(g.maxValue))
                }
                .tag(g.id)
            }
            .listStyle(.sidebar)
            .frame(width: 250)

            Divider()

            if let g = current {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        Label(g.title, systemImage: g.icon).font(.title2.weight(.semibold))
                        Spacer()
                        Stat(label: "Average", value: g.avgValue)
                        Stat(label: "Hottest", value: g.maxValue)
                        Text("\(g.sensors.count) sensors").font(.caption).foregroundStyle(.secondary)
                    }
                    FitOrScroll {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 6)], spacing: 6) {
                            ForEach(g.sensors) { SensorTile(sensor: $0) }
                        }
                    }
                    Spacer(minLength: 0)
                    if g.id == "other" {
                        Text("Apple doesn't document these keys. Some may be limits rather than live temperatures.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                Text("No sensors found.").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

struct Stat: View {
    let label: String
    let value: Double
    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(fmtTemp(value)).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(tempColor(value))
        }
        .padding(.trailing, 8)
    }
}

struct SensorTile: View {
    let sensor: Sensor
    var body: some View {
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 0) {
                Text(sensor.name.replacingOccurrences(of: "Sensor ", with: "#"))
                    .font(.caption).lineLimit(1).minimumScaleFactor(0.8)
                Text(sensor.id).font(.caption2.monospaced()).foregroundStyle(.tertiary)
            }
            Spacer(minLength: 2)
            Text(String(format: "%.0f°", sensor.value))
                .font(.callout.weight(.semibold)).monospacedDigit()
                .foregroundStyle(tempColor(sensor.value))
        }
        .padding(.horizontal, 7).padding(.vertical, 4)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 7))
        .help("\(sensor.name) (\(sensor.id)): \(String(format: "%.1f°C", sensor.value))")
    }
}

// MARK: - Hot apps

extension ProcGroup.Kind {
    var label: String {
        switch self {
        case .leftover: return "Its app was deleted. Leftover process, safe to stop."
        case .app: return "Open app. Quits normally and asks to save unsaved work."
        case .background: return "Background helper, not part of macOS. Safe to stop; its app may restart it."
        case .terminal: return "Started from Terminal. Stopping ends that command."
        case .system: return "Part of macOS or runs as admin. Leave it running."
        case .simulator: return "Runs inside the iOS Simulator. Quit the Simulator app to stop it."
        }
    }
    var badge: String {
        switch self {
        case .leftover: return "Leftover"
        case .app: return "App"
        case .background: return "Background"
        case .terminal: return "Terminal"
        case .system: return "macOS"
        case .simulator: return "Simulator"
        }
    }
    var color: Color {
        switch self {
        case .leftover: return .green
        case .app: return .blue
        case .background: return .teal
        case .terminal: return .orange
        case .system: return .gray
        case .simulator: return .purple
        }
    }
    var action: String { self == .app ? "Quit" : "Stop" }
}

struct KindBadge: View {
    let kind: ProcGroup.Kind
    var body: some View {
        Text(kind.badge)
            .font(.caption2).padding(.horizontal, 5).padding(.vertical, 1)
            .background(kind.color.opacity(0.2), in: Capsule())
            .foregroundStyle(kind.color)
    }
}

struct AppIcon: View {
    let group: ProcGroup
    var size: CGFloat = 28
    var body: some View {
        if group.path.hasSuffix(".app") && group.kind != .leftover {
            Image(nsImage: NSWorkspace.shared.icon(forFile: group.path))
                .resizable().frame(width: size, height: size)
        } else {
            let symbol = switch group.kind {
                case .leftover: "trash"
                case .terminal: "terminal"
                case .system: "gearshape.2"
                case .simulator: "iphone"
                default: "gearshape"
            }
            Image(systemName: symbol)
                .font(.system(size: size * 0.5))
                .foregroundStyle(group.kind.color)
                .frame(width: size, height: size)
                .background(group.kind.color.opacity(0.15), in: RoundedRectangle(cornerRadius: size * 0.22))
        }
    }
}

struct HotAppsTab: View {
    @EnvironmentObject var m: Monitor
    @AppStorage("onlyStoppable") private var onlyStoppable = false
    @State private var pending: ProcGroup?
    @State private var confirmLeftovers = false

    private var shown: [ProcGroup] {
        Array(m.processes.filter { !onlyStoppable || $0.kind.canStop }.prefix(7))
    }
    private var leftovers: [ProcGroup] { m.processes.filter { $0.kind == .leftover } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Apps Heating Up Your Mac").font(.title2.weight(.semibold))
                    Text(String(format: "Top apps by power right now · %.1f W in total · CPU %@",
                                m.processes.reduce(0) { $0 + $1.watts }, fmtTemp(m.cpuTemp)))
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Only show ones I can stop", isOn: $onlyStoppable).toggleStyle(.checkbox)
                if !leftovers.isEmpty {
                    Button("Stop All Leftovers") { confirmLeftovers = true }
                        .buttonStyle(.borderedProminent).tint(.green)
                }
            }

            if shown.isEmpty {
                ContentUnavailableView("Nothing is heating up your Mac",
                                       systemImage: "snowflake",
                                       description: Text("No app is using noticeable power right now."))
            } else {
                FitOrScroll {
                    VStack(spacing: 0) {
                        ForEach(shown) { g in
                            ProcRow(group: g) { pending = g }
                            if g.id != shown.last?.id { Divider() }
                        }
                    }
                    .padding(.horizontal, 12)
                    .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
                }
            }
            Spacer(minLength: 0)
            Text("Quit closes an app normally. Stop asks a process to exit, then force-stops it after 3 seconds if it ignores that. macOS processes can't be stopped from here.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .confirmationDialog(pending.map { "\($0.kind.action) \($0.name)?" } ?? "",
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            presenting: pending) { g in
            Button(g.kind.action, role: .destructive) { m.stop(g) }
            Button("Cancel", role: .cancel) {}
        } message: { g in
            Text("\(g.pids.count == 1 ? "1 process" : "\(g.pids.count) processes") using \(String(format: "%.1f W", g.watts)).\n\(g.kind.label)")
        }
        .confirmationDialog("Stop all leftovers?", isPresented: $confirmLeftovers) {
            Button("Stop All", role: .destructive) { leftovers.forEach(m.stop) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("These processes belong to apps you've already deleted: \(leftovers.map(\.name).joined(separator: ", ")).")
        }
    }
}

struct ProcRow: View {
    let group: ProcGroup
    let onStop: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            AppIcon(group: group, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(group.name).fontWeight(.medium).lineLimit(1)
                    KindBadge(kind: group.kind)
                    Text([group.pids.count > 1 ? "\(group.pids.count) processes" : nil,
                          fmtAge(group.started).map { "running \($0)" }]
                            .compactMap { $0 }.joined(separator: " · "))
                        .font(.caption2).foregroundStyle(.tertiary)
                }
                Text(group.detail.map { "\(group.kind.label)  \($0)" } ?? group.kind.label)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(String(format: "%.1f W", group.watts)).monospacedDigit().fontWeight(.semibold)
                Text(String(format: "%.0f%% CPU", group.cpu)).font(.caption).monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .frame(width: 80, alignment: .trailing)
            Group {
                if group.kind.canStop {
                    Button(group.kind.action, action: onStop)
                } else {
                    Text("—").foregroundStyle(.tertiary)
                }
            }
            .frame(width: 56)
        }
        .padding(.vertical, 8)
        .help(group.path)
    }
}

// MARK: - Menu bar

struct MenuBarView: View {
    @EnvironmentObject var m: Monitor
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                row("CPU", m.cpuTemp)
                row("GPU", m.group("gpu")?.maxValue)
                row("Memory", m.group("mem")?.maxValue)
                row("SSD", m.group("ssd")?.maxValue)
                row("Battery", m.group("battery")?.maxValue)
            }
            if !m.processes.isEmpty {
                Divider()
                Text("Using the most power").font(.caption).foregroundStyle(.secondary)
                ForEach(Array(m.processes.prefix(3))) { g in
                    HStack {
                        Text(g.name).lineLimit(1)
                        if g.kind == .leftover {
                            Text("leftover").font(.caption2).foregroundStyle(.green)
                        }
                        Spacer()
                        Text(String(format: "%.1f W", g.watts)).monospacedDigit()
                    }
                }
            }
            Divider()
            ForEach(m.fans) { f in
                HStack {
                    Text(f.name)
                    Spacer()
                    Text("\(Int(f.actual)) rpm").monospacedDigit()
                }
            }
            Picker("", selection: Binding(get: { m.mode }, set: { m.setMode($0) })) {
                ForEach(Monitor.Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(!m.helperInstalled)
            Divider()
            HStack {
                Button("Open AFMacFan") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 260)
    }

    @ViewBuilder private func row(_ name: String, _ v: Double?) -> some View {
        if let v {
            GridRow {
                Text(name).foregroundStyle(.secondary)
                Text(fmtTemp(v)).monospacedDigit().foregroundStyle(tempColor(v))
            }
        }
    }
}
