import Foundation

enum AdbShell {
    static func run(_ command: String, serial: String) async -> String? {
        guard let adb = AdbTracker.locateAdb() else { return nil }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let proc = Process()
                proc.executableURL = adb
                proc.arguments = ["-s", serial, "shell", command]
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
                continuation.resume(returning: proc.terminationStatus == 0 ? output : nil)
            }
        }
    }
}
