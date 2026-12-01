import Foundation

// When downloads may run, when finished ones stop being shared or are cleared
// away, and what may appear in a report.

/// Whether [now] falls in the hours from [from] to [to], all in minutes after
/// midnight. The hours may run past midnight; equal ends mean all day.
public func scheduleAllows(_ now: Int, from: Int, to: Int) -> Bool {
    if from == to { return true }
    return from < to ? now >= from && now < to : now >= from || now < to
}

/// Whether a finished torrent has been shared as much as was asked. A limit of 0
/// means none. The ratio is given in tenths: 15 stands for 1.5.
public func sharingDone(
    uploaded: Int64, size: Int64, seedingSeconds: Int64, ratioTenths: Int, minutes: Int
) -> Bool {
    if ratioTenths > 0, size > 0, Double(uploaded) * 10 >= Double(size) * Double(ratioTenths) { return true }
    return minutes > 0 && seedingSeconds >= Int64(minutes) * 60
}

/// Whether a download finished [days] or more ago. 0 days means never.
public func olderThan(_ finished: Int64?, days: Int, now: Int64) -> Bool {
    guard let finished, days > 0 else { return false }
    return now - finished >= Int64(days) * 86400
}

/// The interface of a VPN among those that carry the system's network settings.
public func vpnDevice(_ interfaces: [String]) -> String? {
    interfaces.sorted().first { name in
        ["utun", "ipsec", "ppp", "tap", "tun"].contains { name.hasPrefix($0) }
    }
}

private let reportRules: [(Pattern, String)] = [
    (Pattern("magnet:\\?\\S+", ignoreCase: true), "magnet:<removed>"),
    // The host helps to find a fault; the path and query can name what was
    // searched for or carry a key.
    (Pattern("(?:file)://[^\\n]*?(?=: |$|\\n)", ignoreCase: true), "<uri removed>"),
    (Pattern("/(?:var|private|Users|storage)/[^\\n]*?(?=: |\\n|$)"), "<path removed>"),
    (Pattern("[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}"), "<email removed>"),
    // Keys, tokens and info hashes. A digit is required so that long names survive.
    (Pattern("(?<![A-Za-z0-9_-])(?=[A-Za-z_-]*[0-9])[A-Za-z0-9_-]{24,}"), "<removed>"),
    (Pattern("(?<![\\d.])(?:\\d{1,3}\\.){3}\\d{1,3}(?![\\d.])"), "<address removed>"),
]

private let webAddress = Pattern(
    "\\b(https?|udp|wss?)://(?:[^/\\s\"']*@)?([^/\\s\"'?#]+)[^\\s\"']*", ignoreCase: true
)

/// Removes what could identify the person or their downloads.
public func redactReport(_ text: String) -> String {
    var out = text
    for match in webAddress.all(in: text) {
        out = out.replacingOccurrences(
            of: match.groups[0], with: "\(match.groups[1])://\(match.groups[2])/<removed>"
        )
    }
    // Names of downloads appear first on the engine's lines.
    for rule in reportRules { out = rule.0.replacing(out, with: rule.1) }
    return out
}

/// The line of the engine's log without the torrent's name, which it starts with.
public func withoutName(_ line: String) -> String {
    guard let colon = line.range(of: ": ") else { return line }
    return "torrent" + line[colon.lowerBound...]
}

/// The media type of a video, so that a browser plays it.
public func videoContentType(_ name: String) -> String {
    switch name.split(separator: ".").last?.lowercased() ?? "" {
    case "mp4", "m4v": return "video/mp4"
    case "mov": return "video/quicktime"
    case "mkv": return "video/x-matroska"
    case "webm": return "video/webm"
    case "avi": return "video/x-msvideo"
    case "ts", "m2ts": return "video/mp2t"
    default: return "application/octet-stream"
    }
}
