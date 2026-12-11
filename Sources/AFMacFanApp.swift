import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { Monitor.shared.restoreAuto() }
    }
}

@main
struct AFMacFanApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var monitor = Monitor.shared

    var body: some Scene {
        Window("AFMacFan", id: "main") {
            ContentView()
                .environmentObject(monitor)
        }
        .windowResizability(.contentSize)

        MenuBarExtra {
            MenuBarView().environmentObject(monitor)
        } label: {
            let cpu = monitor.cpuTemp.map { "\(Int($0.rounded()))°" } ?? "–"
            Label(cpu, systemImage: monitor.mode == .auto ? "fan" : "fan.fill")
                .labelStyle(.titleAndIcon)
        }
        .menuBarExtraStyle(.window)
    }
}
