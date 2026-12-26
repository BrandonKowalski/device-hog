import SwiftUI

struct DeviceLogView: View {
    let store: DeviceStore
    @State private var forgetting: KnownDevice?

    var body: some View {
        if store.known.isEmpty {
            ContentUnavailableView(
                "No devices seen yet",
                systemImage: "gamecontroller",
                description: Text("Connect a device over adb and it will appear here.")
            )
        } else {
            Form {
                section("Connected", devices: store.connectedKnown)
                section("Previously Seen", devices: store.previouslySeen)
            }
            .formStyle(.grouped)
            .confirmationDialog(
                "Forget \(forgetting?.displayName ?? "this device")?",
                isPresented: Binding(
                    get: { forgetting != nil },
                    set: { if !$0 { forgetting = nil } }
                ),
                presenting: forgetting
            ) { device in
                Button("Forget", role: .destructive) { store.forget(device.serial) }
            } message: { _ in
                Text("Its alias and history will be removed. It will be added again the next time it connects.")
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String, devices: [KnownDevice]) -> some View {
        if !devices.isEmpty {
            Section(title) {
                ForEach(devices) { device in
                    DeviceRow(
                        store: store,
                        device: device,
                        connections: store.connections(for: device.serial),
                        onForget: { forgetting = device }
                    )
                }
            }
        }
    }
}

private struct DeviceRow: View {
    let store: DeviceStore
    let device: KnownDevice
    let connections: [ConnectedDevice]
    let onForget: () -> Void
    @State private var renaming = false

    private var connection: ConnectedDevice? { connections.first }

    var body: some View {
        HStack(spacing: 12) {
            if let connection {
                ConnectionIcon(connection: connection)
            }

            VStack(alignment: .leading, spacing: 2) {
                if renaming {
                    AliasField(store: store, device: device, isEditing: $renaming)
                } else {
                    Text(device.displayName)
                        .fontWeight(.medium)
                        .lineLimit(1)
                        .onTapGesture { renaming = true }
                        .help("Click to rename")
                }
                details
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(hasSerial ? "Serial number \(device.serial)" : "The serial number could not be read")
            }

            Spacer(minLength: 8)

            if let connection {
                if !connection.isReady {
                    Text(connection.state.capitalized)
                        .font(.callout)
                        .foregroundStyle(.orange)
                } else if hasSerial, let ipAddress {
                    Text(ipAddress)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .help("IP address")
                }
            } else {
                TimelineView(.everyMinute) { context in
                    Text(LastSeen.text(for: device.lastSeen, now: context.date))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .help(device.lastSeen.formatted(date: .long, time: .shortened))
                }
            }

            if let battery = store.battery(for: device.serial) {
                BatteryLabel(battery: battery)
            }

            Menu {
                menuItems
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Actions for \(device.displayName)")
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .contextMenu { menuItems }
    }

    @ViewBuilder
    private var menuItems: some View {
        Button(hasSerial ? "Copy Serial" : "Copy Address") {
            DeviceActions.copySerial(device.serial)
        }
        if hasSerial, let ipAddress {
            Button("Copy IP Address") { DeviceActions.copySerial(ipAddress) }
        }
        Button("Rename...") { renaming = true }
        if let connection {
            ConnectionActions(device: connection, name: device.displayName)
        }
        Divider()
        Button("Forget...", role: .destructive, action: onForget)
            .disabled(connection != nil)
    }

    private var hasSerial: Bool { !ConnectedDevice.isAddress(device.serial) }

    private var ipAddress: String? {
        connections.compactMap(\.ipAddress).first
    }

    private var details: Text {
        let serial = Text(device.serial).font(.system(.caption, design: .monospaced))
        let identifier = hasSerial ? serial : Text("Address \(serial)")
        guard !device.alias.isEmpty, let model = device.model, model != device.alias else { return identifier }
        return Text("\(model) · \(identifier)")
    }
}

private struct ConnectionIcon: View {
    let connection: ConnectedDevice

    private var tint: Color { connection.isReady ? .green : .orange }

    private var label: String {
        connection.isWireless ? "Connected over Wi-Fi" : "Connected over USB"
    }

    var body: some View {
        Image(systemName: connection.isWireless ? "wifi" : "cable.connector")
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: 32, height: 32)
            .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityLabel(label)
            .help(label)
    }
}

private struct BatteryLabel: View {
    let battery: Battery

    private var label: String {
        "Battery \(battery.level)%" + (battery.isCharging ? ", charging" : "")
    }

    var body: some View {
        HStack(spacing: 4) {
            Text("\(battery.level)%").monospacedDigit()
            Image(systemName: battery.symbol)
        }
        .font(.callout)
        .foregroundStyle(battery.isLow ? Color.red : Color.secondary)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .help(label)
    }
}

private struct AliasField: View {
    let store: DeviceStore
    let device: KnownDevice
    @Binding var isEditing: Bool
    @State private var text = ""
    @State private var cancelled = false
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Alias", text: $text, prompt: Text(device.model ?? "Alias"))
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: 240)
            .focused($focused)
            .onAppear {
                text = device.alias
                DispatchQueue.main.async { focused = true }
            }
            .onSubmit { finish() }
            .onExitCommand {
                cancelled = true
                isEditing = false
            }
            .onChange(of: focused) { _, isFocused in
                if !isFocused { finish() }
            }
    }

    private func finish() {
        guard !cancelled, isEditing else { return }
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed != device.alias {
            store.setAlias(trimmed, for: device.serial)
        }
        isEditing = false
    }
}
