import XCTest
@testable import DeviceHog

@MainActor
final class DeviceStoreTests: XCTestCase {
    private let suite = "devicehog-tests"
    private let address = "192.168.1.141:5555"
    private let old = Date(timeIntervalSince1970: 1_700_000_000)

    override func setUp() async throws {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    private func makeStore(_ entries: [KnownDevice] = [], serial: String? = nil, battery: Battery? = nil) -> DeviceStore {
        let store = DeviceStore(
            defaults: UserDefaults(suiteName: suite)!,
            tracksDevices: false,
            lookupSerial: { _ in serial },
            lookupBattery: { _ in battery }
        )
        for entry in entries { store.known[entry.serial] = entry }
        return store
    }

    private func entry(_ serial: String, model: String? = "GT78 VN", alias: String = "") -> KnownDevice {
        KnownDevice(serial: serial, model: model, alias: alias, firstSeen: old, lastSeen: old)
    }

    private func device(_ serial: String, state: String = "device", transport: Int = 1) -> ConnectedDevice {
        ConnectedDevice.parse(line: "\(serial) \(state) product:x model:GT78_VN transport_id:\(transport)")!
    }

    func testLookupMergesAddressEntryIntoHardwareSerial() async throws {
        let store = makeStore([entry(address, alias: "Wifi"), entry("BW03", alias: "Konkr")], serial: "BW03")
        store.update([device(address)])
        for _ in 0..<100 where store.known[address] != nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(Array(store.known.keys), ["BW03"])
        XCTAssertEqual(store.known["BW03"]?.alias, "Konkr")
        XCTAssertEqual(store.connectedKnown.map(\.serial), ["BW03"])
        XCTAssertEqual(store.connections(for: "BW03").first?.ipAddress, "192.168.1.141")
    }

    func testMergeKeepsAddressAliasWhenHardwareEntryHasNone() {
        let store = makeStore([entry(address, alias: "Wifi"), entry("BW03")])
        store.update([device(address)])
        store.resolve(device(address), hardwareSerial: "BW03")
        XCTAssertEqual(store.known["BW03"]?.alias, "Wifi")
    }

    func testDifferentModelsDoNotMerge() {
        let store = makeStore([entry("BW03", model: "Other", alias: "Other")])
        store.update([device(address)])
        store.resolve(device(address), hardwareSerial: "BW03")
        XCTAssertEqual(Set(store.known.keys), ["BW03", address])
        XCTAssertEqual(store.connectedKnown.map(\.serial), [address])
    }

    func testReusedAddressKeepsOtherDevicesEntry() {
        let store = makeStore([entry(address, model: "Other", alias: "Other")])
        store.update([device(address)])
        store.resolve(device(address), hardwareSerial: "BW03")
        XCTAssertEqual(store.known[address]?.alias, "Other")
        XCTAssertEqual(store.known["BW03"]?.alias, "")
    }

    func testLateLookupForGoneConnectionIsIgnored() {
        let store = makeStore()
        store.update([device(address, transport: 1)])
        store.update([device(address, transport: 2)])
        store.resolve(device(address, transport: 1), hardwareSerial: "BW03")
        XCTAssertNil(store.known["BW03"])
    }

    func testUsbIsPreferredWhenConnectedBothWays() {
        let store = makeStore()
        store.update([device(address, transport: 1), device("BW03", transport: 2)])
        store.resolve(device(address, transport: 1), hardwareSerial: "BW03")
        XCTAssertEqual(store.connectedKnown.count, 1)
        XCTAssertEqual(store.connections(for: "BW03").map(\.serial), ["BW03", address])
    }

    func testDisconnectRecordsLastSeen() {
        let store = makeStore()
        store.update([device("BW03")])
        store.known["BW03"]?.lastSeen = old
        store.update([])
        XCTAssertLessThan(Date().timeIntervalSince(store.known["BW03"]!.lastSeen), 5)
        XCTAssertEqual(store.previouslySeen.map(\.serial), ["BW03"])
    }

    func testOfflineDeviceIsNotConnectedAndKeepsLastSeen() {
        let store = makeStore([entry("BW03")])
        store.update([device("BW03", state: "offline")])
        XCTAssertTrue(store.connectedKnown.isEmpty)
        XCTAssertEqual(store.known["BW03"]?.lastSeen, old)
    }

    func testBatteryIsReadOnConnectAndDroppedOnDisconnect() async throws {
        let store = makeStore(battery: Battery(level: 56, isCharging: false))
        store.update([device("BW03")])
        for _ in 0..<100 where store.battery(for: "BW03") == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(store.battery(for: "BW03")?.level, 56)
        store.update([device("BW03", state: "offline")])
        XCTAssertNil(store.battery(for: device("BW03")))
    }

    func testSerialParsing() {
        XCTAssertEqual(HardwareSerial.parse("BW03\r\n"), "BW03")
        XCTAssertNil(HardwareSerial.parse("\n"))
        XCTAssertNil(HardwareSerial.parse("unknown\n"))
    }

    func testLastSeenText() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 15))!
        func text(_ seconds: TimeInterval) -> String {
            LastSeen.text(for: now.addingTimeInterval(-seconds), now: now, calendar: calendar)
        }
        XCTAssertEqual(text(-30), "Just now")
        XCTAssertEqual(text(60), "1 minute ago")
        XCTAssertEqual(text(300), "5 minutes ago")
        XCTAssertEqual(text(7200), "2 hours ago")
        XCTAssertEqual(text(20 * 3600), "Yesterday")
        XCTAssertFalse(text(42 * 86400).contains("2026"))
        XCTAssertTrue(text(400 * 86400).contains("2025"))
    }
}
