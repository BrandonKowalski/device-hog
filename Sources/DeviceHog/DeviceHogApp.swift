import AppKit
import SwiftUI

@main
struct DeviceHogApp: App {
    @State private var store = DeviceStore()

    init() {
        NSApplication.shared.setActivationPolicy(.accessory)
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContent(store: store)
        } label: {
            MenuBarLabel(count: store.connected.count)
        }
        .menuBarExtraStyle(.menu)

        Window("Device Log", id: "device-log") {
            DeviceLogView(store: store)
                .frame(minWidth: 520, minHeight: 320)
        }
        .defaultSize(width: 560, height: 520)
        .windowResizability(.contentMinSize)
    }
}

struct MenuBarLabel: View {
    let count: Int

    var body: some View {
        Image(nsImage: count > 0 ? HogIcon.connected : HogIcon.idle)
        if count > 0 {
            Text("\(count)")
        }
    }
}

struct MenuContent: View {
    let store: DeviceStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if let status = store.status {
            Text(status)
            Divider()
        }

        if store.connected.isEmpty {
            Text("No devices connected")
        } else {
            Section("Connected Devices") {
                ForEach(store.connected) { device in
                    Menu {
                        actions(for: device)
                    } label: {
                        Image(systemName: icon(for: device))
                        Text(store.name(for: device))
                        Text(subtitle(for: device))
                    }
                }
            }
        }

        Divider()

        Button("Device Log") {
            openWindow(id: "device-log")
            NSApp.activate()
        }
        .keyboardShortcut(",")

        Button("Quit DeviceHog") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }

    @ViewBuilder
    private func actions(for device: ConnectedDevice) -> some View {
        Button("Copy Serial") { DeviceActions.copySerial(device.serial) }
        Button("Rename...") { DeviceActions.rename(serial: store.key(for: device), store: store) }
        ConnectionActions(device: device, name: store.name(for: device))
    }

    private func icon(for device: ConnectedDevice) -> String {
        if device.state != "device" { return "exclamationmark.triangle" }
        return device.isWireless ? "wifi" : "cable.connector"
    }

    private func subtitle(for device: ConnectedDevice) -> String {
        var parts = [device.serial]
        if device.state != "device" { parts.append(device.state) }
        if let battery = store.battery(for: device) { parts.append("\(battery.level)%") }
        return parts.joined(separator: "  ")
    }
}

struct ConnectionActions: View {
    let device: ConnectedDevice
    let name: String

    var body: some View {
        if device.isReady {
            Divider()
            Button("Take Screenshot") { DeviceActions.screenshot(serial: device.serial, name: name) }
            Button("Open Shell") { DeviceActions.openShell(serial: device.serial) }
            if DeviceActions.scrcpyPath != nil {
                Button("Mirror Screen") { DeviceActions.mirror(serial: device.serial, name: name) }
            }
            Divider()
            Button("Reboot") { DeviceActions.reboot(serial: device.serial) }
        }

        if device.isWireless {
            Button("Disconnect") { DeviceActions.disconnect(serial: device.serial) }
        }
    }
}
