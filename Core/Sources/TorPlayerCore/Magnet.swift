import Foundation

public let defaultTrackers: [String] = [
    "udp://tracker.opentrackr.org:1337/announce",
    "udp://open.demonii.com:1337/announce",
    "udp://tracker.openbittorrent.com:6969/announce",
    "udp://tracker.torrent.eu.org:451/announce",
    "udp://exodus.desync.com:6969/announce",
    "udp://open.stealth.si:80/announce",
    "udp://tracker.dler.org:6969/announce",
    // HTTP(S) endpoints keep peer discovery working where UDP is blocked.
    "http://tracker.opentrackr.org:1337/announce",
    "http://tracker.openbittorrent.com:80/announce",
    "http://tracker.dler.org:6969/announce",
    "https://tracker.tamersunion.org:443/announce",
]

public func buildMagnet(_ infoHash: String, name: String, extraTrackers: [String] = []) -> String {
    var seen = Set<String>()
    let trackers = (extraTrackers + defaultTrackers)
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty && seen.insert($0).inserted }
    let tr = trackers.map { "&tr=\(percentEncode($0))" }.joined()
    return "magnet:?xt=urn:btih:\(infoHash)&dn=\(percentEncode(name))\(tr)"
}

public struct ParsedMagnet: Equatable, Sendable {
    public let infoHash: String
    public let name: String
    public let magnet: String
}

private let magnetPattern = Pattern("xt=urn:btih:([a-f0-9]{40}|[a-z2-7]{32})", ignoreCase: true)
private let infoHashPattern = Pattern("^([a-f0-9]{40}|[a-z2-7]{32})$", ignoreCase: true)
private let base32Alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")

public func isInfoHash(_ input: String) -> Bool {
    infoHashPattern.matches(input.trimmingCharacters(in: .whitespacesAndNewlines))
}

public func normalizeInfoHash(_ raw: String) -> String {
    raw.count == 32 ? base32ToHex(raw) ?? raw.lowercased() : raw.lowercased()
}

private func isMagnet(_ text: String) -> Bool {
    text.lowercased().hasPrefix("magnet:?")
}

public func parseMagnet(_ input: String) -> ParsedMagnet? {
    let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard isMagnet(text), let match = magnetPattern.first(in: text) else { return nil }
    let infoHash = normalizeInfoHash(match.groups[1])
    let name = queryParams(text).first { $0.0 == "dn" }.map { percentDecode($0.1) }
    let usable = name.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
    return ParsedMagnet(infoHash: infoHash, name: usable ?? infoHash, magnet: text)
}

/// A magnet link, or a bare info hash.
public func parseInput(_ input: String) -> ParsedMagnet? {
    let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
    if let parsed = parseMagnet(text) { return parsed }
    guard isInfoHash(text) else { return nil }
    let hash = normalizeInfoHash(text)
    return ParsedMagnet(infoHash: hash, name: hash, magnet: buildMagnet(hash, name: hash))
}

public func trackersOf(_ magnet: String) -> [String] {
    guard isMagnet(magnet.trimmingCharacters(in: .whitespacesAndNewlines)) else { return [] }
    return queryParams(magnet)
        .filter { $0.0 == "tr" }
        .map { percentDecode($0.1).trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
}

/// The same info hash often arrives from several sources. Keep the winner's URI
/// byte for byte and append only the announce URLs it is missing.
public func mergeMagnetTrackers(_ primary: String, others: [String]) -> String {
    let own = trackersOf(primary)
    if own.isEmpty && !isMagnet(primary.trimmingCharacters(in: .whitespacesAndNewlines)) {
        return primary
    }
    var seen = Set(own)
    var extra: [String] = []
    for other in others {
        for url in trackersOf(other) where seen.insert(url).inserted {
            extra.append(url)
        }
    }
    if extra.isEmpty { return primary }
    return primary.trimmingCharacters(in: .whitespacesAndNewlines)
        + extra.map { "&tr=\(percentEncode($0))" }.joined()
}

private func queryParams(_ uri: String) -> [(String, String)] {
    guard let mark = uri.firstIndex(of: "?") else { return [] }
    return uri[uri.index(after: mark)...].split(separator: "&").compactMap { part in
        guard let equals = part.firstIndex(of: "="), equals != part.startIndex else { return nil }
        return (String(part[..<equals]), String(part[part.index(after: equals)...]))
    }
}

private func base32ToHex(_ text: String) -> String? {
    var bits = 0
    var value = 0
    var out = ""
    for character in text.uppercased() {
        guard let index = base32Alphabet.firstIndex(of: character) else { return nil }
        value = (value << 5) | index
        bits += 5
        if bits >= 8 {
            bits -= 8
            let byte = (value >> bits) & 0xff
            if byte < 16 { out += "0" }
            out += String(byte, radix: 16)
            value &= (1 << bits) - 1
        }
    }
    return out.count == 40 ? out : nil
}
