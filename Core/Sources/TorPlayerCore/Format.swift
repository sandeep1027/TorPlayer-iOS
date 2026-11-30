import Foundation

public func formatBytes(_ bytes: Int64?) -> String {
    guard let bytes, bytes > 0 else { return "0 B" }
    let units = ["B", "KB", "MB", "GB", "TB"]
    var n = Double(bytes)
    var i = 0
    while n >= 1024 && i < units.count - 1 {
        n /= 1024
        i += 1
    }
    return i == 0 ? "\(Int64(n)) \(units[i])" : String(format: "%.2f", n) + " " + units[i]
}

public func formatCount(_ n: Int) -> String {
    if n <= 0 { return "0" }
    if n < 10_000 { return String(n) }
    let k = n / 1000
    if k < 1000 { return "\(k)k" }
    let m = Double(n) / 1_000_000
    if m >= 10 { return "\(Int(m))m" }
    let text = String(format: "%.1f", m)
    return (text.hasSuffix(".0") ? String(text.dropLast(2)) : text) + "m"
}

public func formatRelative(_ unixSeconds: Int64?, now: Int64) -> String {
    guard let unixSeconds, unixSeconds > 0 else { return "" }
    let diff = now - unixSeconds
    if diff < 60 { return "now" }
    let minutes = diff / 60
    if minutes < 60 { return "\(minutes)m ago" }
    let hours = minutes / 60
    if hours < 24 {
        let rest = minutes % 60
        return rest > 0 ? "\(hours)hr \(rest)m ago" : "\(hours)hr ago"
    }
    let days = hours / 24
    if days < 30 {
        let rest = hours % 24
        return rest > 0 ? "\(days)d \(rest)hr ago" : "\(days)d ago"
    }
    let months = days / 30
    if months < 12 { return "\(months)mo ago" }
    return "\(months / 12)y ago"
}

private let sizeUnits: [String: Int64] = [
    "B": 1,
    "KIB": 1024,
    "MIB": 1024 * 1024,
    "GIB": 1024 * 1024 * 1024,
    "TIB": 1024 * 1024 * 1024 * 1024,
    "KB": 1000,
    "MB": 1_000_000,
    "GB": 1_000_000_000,
    "TB": 1_000_000_000_000,
]
private let sizePattern = Pattern("([\\d.]+)\\s*([KMGT]?I?B)", ignoreCase: true)

public func parseSize(_ text: String) -> Int64 {
    guard let match = sizePattern.first(in: text), let value = Double(match.groups[1]) else { return 0 }
    let bytes = value * Double(sizeUnits[match.groups[2].uppercased()] ?? 1)
    // A nonsense size in a feed must not stop the app.
    return bytes < Double(Int64.max) ? Int64(bytes) : 0
}

public func parseUnixSeconds(_ value: String?) -> Int64? {
    guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
        return nil
    }
    return Int64(trimmed) ?? parseRfc822Seconds(trimmed) ?? parseIso8601Seconds(trimmed)
}

private let months = [
    "jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6,
    "jul": 7, "aug": 8, "sep": 9, "oct": 10, "nov": 11, "dec": 12,
]
private let rfc822Pattern = Pattern(
    "^(?:[A-Za-z]{3},\\s*)?(\\d{1,2})\\s+([A-Za-z]{3})\\s+(\\d{4})\\s+"
        + "(\\d{1,2}):(\\d{2})(?::(\\d{2}))?\\s*(?:(GMT|UTC)|([+-]\\d{4}))?$"
)

/// RSS and Atom feeds use dates such as "Mon, 01 Jan 2024 00:00:00 +0000".
public func parseRfc822Seconds(_ value: String) -> Int64? {
    guard let match = rfc822Pattern.first(in: value.trimmingCharacters(in: .whitespaces)),
          let day = Int(match.groups[1]),
          let month = months[match.groups[2].lowercased()],
          let year = Int(match.groups[3])
    else { return nil }
    let time = (Int(match.groups[4]) ?? 0) * 3600 + (Int(match.groups[5]) ?? 0) * 60 + (Int(match.groups[6]) ?? 0)
    return daysFromCivil(year, month, day) * 86_400 + Int64(time) - zoneOffset(match.groups[8])
}

private let iso8601Pattern = Pattern(
    "^(\\d{4})-(\\d{2})-(\\d{2})(?:[T ](\\d{2}):(\\d{2})(?::(\\d{2}))?)?"
        + "(?:\\.\\d+)?(Z|[+-]\\d{2}:?\\d{2})?$"
)

public func parseIso8601Seconds(_ value: String) -> Int64? {
    guard let match = iso8601Pattern.first(in: value.trimmingCharacters(in: .whitespaces)),
          let year = Int(match.groups[1]),
          let month = Int(match.groups[2]),
          let day = Int(match.groups[3])
    else { return nil }
    let time = (Int(match.groups[4]) ?? 0) * 3600 + (Int(match.groups[5]) ?? 0) * 60 + (Int(match.groups[6]) ?? 0)
    return daysFromCivil(year, month, day) * 86_400 + Int64(time) - zoneOffset(match.groups[7])
}

/// Seconds east of UTC for "+0530" or "-08:00"; zero for anything else.
private func zoneOffset(_ zone: String) -> Int64 {
    guard zone.hasPrefix("+") || zone.hasPrefix("-") else { return 0 }
    let digits = zone.dropFirst().replacingOccurrences(of: ":", with: "")
    let hours = Int64(digits.prefix(2)) ?? 0
    let minutes = Int64(digits.dropFirst(2).prefix(2)) ?? 0
    let seconds = hours * 3600 + minutes * 60
    return zone.hasPrefix("-") ? -seconds : seconds
}

// Howard Hinnant's days-from-civil algorithm, valid for the Gregorian calendar.
private func daysFromCivil(_ year: Int, _ month: Int, _ day: Int) -> Int64 {
    let y = month <= 2 ? year - 1 : year
    let era = (y >= 0 ? y : y - 399) / 400
    let yearOfEra = y - era * 400
    let monthFromMarch = (month + 9) % 12
    let dayOfYear = (153 * monthFromMarch + 2) / 5 + day - 1
    let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
    return Int64(era) * 146_097 + Int64(dayOfEra) - 719_468
}

public func truncate(_ value: String, to max: Int) -> String {
    if max <= 1 { return String(value.prefix(Swift.max(max, 0))) }
    return value.count <= max ? value : String(value.prefix(max - 1)) + "…"
}

private let spaces = Pattern("\\s+")

/// A name fit to show: no control, direction or emoji characters.
public func cleanText(_ value: String) -> String {
    var out = String.UnicodeScalarView()
    for scalar in value.unicodeScalars {
        let code = scalar.value
        if code < 0x20 || code == 0x7f || (0x200b...0x200f).contains(code)
            || (0x2028...0x202e).contains(code) || code == 0xfeff || (0x1f000...0x1ffff).contains(code) {
            continue
        }
        out.append(scalar)
    }
    let text = spaces.replacing(String(out), with: " ").trimmingCharacters(in: .whitespaces)
    return text.isEmpty ? "Untitled" : text
}
