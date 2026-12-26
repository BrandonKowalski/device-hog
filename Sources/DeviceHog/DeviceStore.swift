import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class DeviceStore {
    private static let defaultsKey = "knownDevices"

    var connected: [ConnectedDevice] = []
    var known: [String: KnownDevice] = [:]
    var status: String?

    private var resolvedKeys: [String: String] = [:]
    private var batteries: [String: Battery] = [:]
    @ObservationIgnored private var pendingLookups: Set<String> = []
    @ObservationIgnored private var pendingBatteries: Set<String> = []
    @ObservationIgnored private var batteryTimer: Timer?
    @ObservationIgnored private var tracker: AdbTracker?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let lookupSerial: @Sendable (String) async -> String?
    @ObservationIgnored private let lookupBattery: @Sendable (String) async -> Battery?

    init(
        defaults: UserDefaults = .standard,
        tracksDevices: Bool = true,
        lookupSerial: @escaping @Sendable (String) async -> String? = HardwareSerial.read,
        lookupBattery: @escaping @Sendable (String) async -> Battery? = Battery.read
    ) {
        self.defaults = defaults
        self.lookupSerial = lookupSerial
        self.lookupBattery = lookupBattery
        load()
        guard tracksDevices else { return }
        let tracker = AdbTracker(
            onUpdate: { [weak self] devices in
                MainActor.assumeIsolated { self?.update(devices) }
            },
            onStatus: { [weak self] status in
                MainActor.assumeIsolated { self?.status = status }
            }
        )
        self.tracker = tracker
        tracker.start()
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshBatteries() }
        }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        batteryTimer = timer
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tracker?.stop()
                self?.update([])
            }
        }
    }

    var connectedKnown: [KnownDevice] {
        let keys = onlineKeys
        return known.values
            .filter { keys.contains($0.serial) }
            .sorted {
                let order = $0.displayName.localizedStandardCompare($1.displayName)
                return order == .orderedSame ? $0.serial < $1.serial : order == .orderedAscending
            }
    }

    var previouslySeen: [KnownDevice] {
        let keys = onlineKeys
        return known.values
            .filter { !keys.contains($0.serial) }
            .sorted { $0.lastSeen > $1.lastSeen }
    }

    func key(for device: ConnectedDevice) -> String {
        resolvedKeys[device.connectionID] ?? device.serial
    }

    func connections(for key: String) -> [ConnectedDevice] {
        let matches = connected.filter { $0.isOnline && self.key(for: $0) == key }
        let ready = matches.filter(\.isReady)
        let waiting = matches.filter { !$0.isReady }
        return [ready, waiting].flatMap { group in
            group.filter { !$0.isWireless } + group.filter(\.isWireless)
        }
    }

    func battery(for device: ConnectedDevice) -> Battery? {
        batteries[device.connectionID]
    }

    func battery(for key: String) -> Battery? {
        connections(for: key).compactMap { battery(for: $0) }.first
    }

    func refreshBatteries() {
        for device in connected where device.isReady {
            readBattery(device)
        }
    }

    func name(for device: ConnectedDevice) -> String {
        let entry = known[key(for: device)]
        if let alias = entry?.alias, !alias.isEmpty { return alias }
        return device.displayModel ?? entry?.model ?? device.serial
    }

    func setAlias(_ alias: String, for key: String) {
        if known[key] == nil, let device = connected.first(where: { self.key(for: $0) == key }) {
            record(device, at: Date())
        }
        guard known[key] != nil else { return }
        known[key]?.alias = alias
        save()
    }

    func forget(_ key: String) {
        known.removeValue(forKey: key)
        save()
    }

    func update(_ devices: [ConnectedDevice]) {
        let now = Date()
        let previousKeys = onlineKeys
        let connectionIDs = Set(devices.map(\.connectionID))
        connected = devices
        resolvedKeys = resolvedKeys.filter { connectionIDs.contains($0.key) }
        for device in devices where device.isOnline {
            if device.isWireless, device.isReady, resolvedKeys[device.connectionID] == nil {
                lookUp(device)
            } else {
                record(device, at: now)
            }
        }
        let readyIDs = Set(devices.filter(\.isReady).map(\.connectionID))
        batteries = batteries.filter { readyIDs.contains($0.key) }
        for device in devices where device.isReady && batteries[device.connectionID] == nil {
            readBattery(device)
        }
        let departed = previousKeys.subtracting(onlineKeys)
        for key in departed {
            known[key]?.lastSeen = now
        }
        if !devices.isEmpty || !departed.isEmpty { save() }
    }

    func resolve(_ device: ConnectedDevice, hardwareSerial: String?) {
        guard connected.contains(where: { $0.connectionID == device.connectionID }) else { return }
        let address = device.serial
        var key = hardwareSerial ?? address
        if let existing = known[key], !Self.modelsMatch(existing.model, device.displayModel) {
            key = address
        }
        if key != address, let old = known[address], Self.modelsMatch(old.model, device.displayModel) {
            let existing = known[key]
            let alias = existing?.alias ?? ""
            known[key] = KnownDevice(
                serial: key,
                model: existing?.model ?? old.model,
                alias: alias.isEmpty ? old.alias : alias,
                firstSeen: min(existing?.firstSeen ?? old.firstSeen, old.firstSeen),
                lastSeen: max(existing?.lastSeen ?? old.lastSeen, old.lastSeen)
            )
            known.removeValue(forKey: address)
        }
        resolvedKeys[device.connectionID] = key
        record(device, at: Date())
        save()
    }

    private var onlineKeys: Set<String> {
        Set(connected.filter(\.isOnline).map { key(for: $0) })
    }

    private static func modelsMatch(_ first: String?, _ second: String?) -> Bool {
        guard let first, let second else { return true }
        return first == second
    }

    private func lookUp(_ device: ConnectedDevice) {
        guard pendingLookups.insert(device.connectionID).inserted else { return }
        Task {
            let serial = await lookupSerial(device.serial)
            pendingLookups.remove(device.connectionID)
            resolve(device, hardwareSerial: serial)
        }
    }

    private func readBattery(_ device: ConnectedDevice) {
        let id = device.connectionID
        guard pendingBatteries.insert(id).inserted else { return }
        Task {
            let battery = await lookupBattery(device.serial)
            pendingBatteries.remove(id)
            guard connected.contains(where: { $0.connectionID == id && $0.isReady }) else { return }
            if batteries[id] != battery { batteries[id] = battery }
        }
    }

    private func record(_ device: ConnectedDevice, at now: Date) {
        let key = key(for: device)
        if var entry = known[key] {
            entry.lastSeen = now
            if let model = device.displayModel { entry.model = model }
            known[key] = entry
        } else {
            known[key] = KnownDevice(
                serial: key,
                model: device.displayModel,
                alias: "",
                firstSeen: now,
                lastSeen: now
            )
        }
    }

    private func load() {
        guard let data = defaults.data(forKey: Self.defaultsKey),
              let list = try? JSONDecoder().decode([KnownDevice].self, from: data) else { return }
        known = Dictionary(uniqueKeysWithValues: list.map { ($0.serial, $0) })
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(Array(known.values)) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }
}
