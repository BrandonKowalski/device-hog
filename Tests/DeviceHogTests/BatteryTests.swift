import XCTest
@testable import DeviceHog

final class BatteryTests: XCTestCase {
    func testServiceOutput() {
        let output = "Current Battery Service state:\r\n  USB powered: true\r\n  status: 2\r\n  present: true\r\n  level: 56\r\n  scale: 100\r\n"
        XCTAssertEqual(Battery.parse(output), Battery(level: 56, isCharging: true))
    }

    func testServiceScale() {
        XCTAssertEqual(Battery.parse("status: 3\nlevel: 100\nscale: 200"), Battery(level: 50, isCharging: false))
    }

    func testServiceWinsOverSupplies() {
        let output = "status: 3\nlevel: 56\nsupply|Battery||80|Charging"
        XCTAssertEqual(Battery.parse(output), Battery(level: 56, isCharging: false))
    }

    func testSuppliesFallback() {
        let output = "supply|USB|||\nsupply|Battery|Device|10|Discharging\nsupply|Battery||80|Charging\n"
        XCTAssertEqual(Battery.parse(output), Battery(level: 80, isCharging: true))
    }

    func testNoBattery() {
        XCTAssertNil(Battery.parse("  present: false\nsupply||||\n"))
        XCTAssertNil(Battery.parse(""))
    }

    func testSummary() {
        XCTAssertEqual(Battery(level: 80, isCharging: true).summary, "80% \u{26A1}\u{FE0E}")
        XCTAssertEqual(Battery(level: 80, isCharging: false).summary, "80%")
    }

    func testLowOnlyWhenNotCharging() {
        XCTAssertTrue(Battery(level: 20, isCharging: false).isLow)
        XCTAssertFalse(Battery(level: 20, isCharging: true).isLow)
        XCTAssertFalse(Battery(level: 21, isCharging: false).isLow)
    }
}
