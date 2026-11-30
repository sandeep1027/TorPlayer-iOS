import Foundation

/// A site that is not searched by the app itself. The person browses it, passes
/// any check it has, and hands a magnet link or torrent file back.
public enum BrowseSite: String, CaseIterable, Identifiable, Sendable {
    case leet = "1337x"
    case ext

    public var id: String { rawValue }

    public var label: String { self == .leet ? "1337x" : "ext.to" }

    public var host: String { self == .leet ? "1337x.st" : "ext.to" }

    public func searchAddress(_ query: String) -> String {
        let words = percentEncode(query.trimmingCharacters(in: .whitespacesAndNewlines))
        switch self {
        case .leet: return words.isEmpty ? "https://\(host)/" : "https://\(host)/search/\(words)/1/"
        case .ext: return "https://\(host)/browse/?q=\(words)"
        }
    }
}

/// The host of a web address, or nil for anything that is not one.
public func webHost(_ address: String) -> String? {
    guard let colon = address.firstIndex(of: ":") else { return nil }
    let scheme = address[..<colon].lowercased()
    guard scheme == "https" || scheme == "http", let slashes = address.range(of: "//") else { return nil }
    // Read by hand: addresses on these sites are not always valid URLs.
    var authority = address[slashes.upperBound...].prefix { !"/?#\\".contains($0) }
    if let at = authority.lastIndex(of: "@") { authority = authority[authority.index(after: at)...] }
    let host = authority.prefix { $0 != ":" }.lowercased()
    return host.isEmpty ? nil : host
}

/// Whether [address] is on one of [hosts] or a subdomain of one.
public func isOnHosts(_ address: String, _ hosts: Set<String>) -> Bool {
    guard let host = webHost(address) else { return false }
    return hosts.contains { host == $0 || host.hasSuffix("." + $0) }
}

public func isTorrentFile(_ address: String, mimeType: String = "", disposition: String = "") -> Bool {
    let path = address.prefix { $0 != "?" && $0 != "#" }
    return mimeType.lowercased() == "application/x-bittorrent"
        || path.lowercased().hasSuffix(".torrent")
        || disposition.lowercased().contains(".torrent")
}

/// Whether a release name reads like a film or episode, so that watching makes sense.
public func looksLikeVideo(_ name: String) -> Bool {
    let release = parseReleaseName(name)
    return release.resolution != nil || release.isSeries || release.hevc
}
