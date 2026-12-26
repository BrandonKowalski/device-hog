import Foundation

struct Battery: Equatable, Sendable {
    let level: Int
    let isCharging: Bool

    var isLow: Bool { level <= 20 && !isCharging }

    var summary: String { isCharging ? "\(level)% \u{26A1}\u{FE0E}" : "\(level)%" }

    var symbol: String {
        if isCharging { return "battery.100percent.bolt" }
        switch level {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    private static let command = """
        dumpsys battery 2>/dev/null; \
        for d in /sys/class/power_supply/*; do \
        echo "supply|$(cat $d/type)|$(cat $d/scope)|$(cat $d/capacity)|$(cat $d/status)"; \
        done 2>/dev/null; true
        """

    @Sendable
    static func read(serial: String) async -> Battery? {
        await AdbShell.run(command, serial: serial).flatMap(parse)
    }

    static func parse(_ output: String) -> Battery? {
        let lines = output
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        return parseService(lines) ?? parseSupplies(lines)
    }

    private static func parseService(_ lines: [String]) -> Battery? {
        var fields: [String: String] = [:]
        for line in lines where !line.hasPrefix("supply|") {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon])
            if fields[key] == nil {
                fields[key] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
        }
        guard fields["present"] != "false", let level = fields["level"].flatMap(Int.init) else { return nil }
        let scale = fields["scale"].flatMap(Int.init) ?? 100
        guard scale > 0 else { return nil }
        return Battery(percent: level * 100 / scale, isCharging: fields["status"] == "2")
    }

    private static func parseSupplies(_ lines: [String]) -> Battery? {
        for line in lines {
            let parts = line.split(separator: "|", omittingEmptySubsequences: false)
            guard parts.count == 5, parts[0] == "supply", parts[1] == "Battery", parts[2] != "Device",
                  let level = Int(parts[3]) else { continue }
            return Battery(percent: level, isCharging: parts[4] == "Charging")
        }
        return nil
    }

    private init(percent: Int, isCharging: Bool) {
        self.init(level: min(max(percent, 0), 100), isCharging: isCharging)
    }

    init(level: Int, isCharging: Bool) {
        self.level = level
        self.isCharging = isCharging
    }
}
