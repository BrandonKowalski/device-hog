import Foundation

enum HardwareSerial {
    @Sendable
    static func read(address: String) async -> String? {
        for attempt in 0..<3 {
            if attempt > 0 { try? await Task.sleep(for: .seconds(2)) }
            if let serial = await query(address) { return serial }
        }
        return nil
    }

    static func parse(_ output: String) -> String? {
        let serial = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !serial.isEmpty, serial.lowercased() != "unknown" else { return nil }
        return serial
    }

    private static func query(_ address: String) async -> String? {
        guard let adb = AdbTracker.locateAdb() else { return nil }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let proc = Process()
                proc.executableURL = adb
                proc.arguments = ["-s", address, "shell", "getprop", "ro.serialno"]
                let pipe = Pipe()
                proc.standardInput = FileHandle.nullDevice
                proc.standardOutput = pipe
                proc.standardError = FileHandle.nullDevice
                do {
                    try proc.run()
                } catch {
                    continuation.resume(returning: nil)
                    return
                }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5) {
                    if proc.isRunning { proc.terminate() }
                }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                proc.waitUntilExit()
                let output = String(decoding: data, as: UTF8.self)
                continuation.resume(returning: proc.terminationStatus == 0 ? parse(output) : nil)
            }
        }
    }
}
