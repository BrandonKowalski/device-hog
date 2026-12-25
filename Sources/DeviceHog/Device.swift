import Foundation

struct ConnectedDevice: Identifiable, Equatable {
    let serial: String
    let state: String
    let model: String?
    let product: String?
    let transport: String?
    let transportID: String?

    var id: String { serial }

    var connectionID: String { "\(serial)#\(transportID ?? "")" }

    var isReady: Bool { state == "device" }

    var isOnline: Bool { state != "offline" }

    var isWireless: Bool { Self.isAddress(serial) }

    var ipAddress: String? {
        guard !serial.contains("._adb-tls-connect."),
              let colon = serial.lastIndex(of: ":") else { return nil }
        return String(serial[..<colon])
    }

    static func isAddress(_ serial: String) -> Bool {
        serial.contains(":") || serial.contains("._adb-tls-connect.")
    }

    var displayModel: String? {
        model?.replacingOccurrences(of: "_", with: " ")
    }

    static func parse(line: String) -> ConnectedDevice? {
        let tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard tokens.count >= 2 else { return nil }
        var fields: [String: String] = [:]
        for token in tokens.dropFirst(2) {
            guard let sep = token.firstIndex(of: ":") else { continue }
            fields[String(token[..<sep])] = String(token[token.index(after: sep)...])
        }
        return ConnectedDevice(
            serial: tokens[0],
            state: tokens[1],
            model: fields["model"],
            product: fields["product"],
            transport: fields["usb"].map { "usb:\($0)" },
            transportID: fields["transport_id"]
        )
    }
}

struct KnownDevice: Codable, Identifiable, Equatable {
    let serial: String
    var model: String?
    var alias: String
    var firstSeen: Date
    var lastSeen: Date

    var id: String { serial }

    var displayName: String {
        alias.isEmpty ? model ?? serial : alias
    }
}

enum LastSeen {
    static func text(for date: Date, now: Date, calendar: Calendar = .current) -> String {
        let minutes = Int(now.timeIntervalSince(date) / 60)
        if minutes < 1 { return "Just now" }
        if minutes < 60 { return minutes == 1 ? "1 minute ago" : "\(minutes) minutes ago" }
        if calendar.isDate(date, inSameDayAs: now) {
            let hours = minutes / 60
            return hours == 1 ? "1 hour ago" : "\(hours) hours ago"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        if calendar.isDate(date, equalTo: now, toGranularity: .year) {
            return date.formatted(.dateTime.month(.abbreviated).day())
        }
        return date.formatted(.dateTime.month(.abbreviated).day().year())
    }
}
