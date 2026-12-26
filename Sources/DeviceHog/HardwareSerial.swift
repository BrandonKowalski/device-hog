import Foundation

enum HardwareSerial {
    @Sendable
    static func read(address: String) async -> String? {
        for attempt in 0..<3 {
            if attempt > 0 { try? await Task.sleep(for: .seconds(2)) }
            if let output = await AdbShell.run("getprop ro.serialno", serial: address),
               let serial = parse(output) { return serial }
        }
        return nil
    }

    static func parse(_ output: String) -> String? {
        let serial = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !serial.isEmpty, serial.lowercased() != "unknown" else { return nil }
        return serial
    }
}
