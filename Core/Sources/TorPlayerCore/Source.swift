import Foundation

public protocol Source: Sendable {
    var id: SourceId { get }
    var label: String { get }
    var groups: Set<SourceGroup> { get }
    /// True when the feed carries real swarm counts. False means seeders: 0 is
    /// "unknown", not "dead", and the alive-only filter must not drop those rows.
    var reportsHealth: Bool { get }
    func search(_ query: String) async throws -> [TorrentResult]
}

/// The curated list.
public struct SourceRegistry: Sendable {
    public let sources: [any Source]

    public init(fetcher: any HttpFetcher) {
        sources = [
            FitGirlSource(fetcher: fetcher),
            YtsSource(fetcher: fetcher),
            PirateBaySource.movies(fetcher),
            EztvSource(fetcher: fetcher),
            PirateBaySource.tv(fetcher),
            NyaaSource(fetcher: fetcher),
            SubsPleaseSource(fetcher: fetcher),
            BitTorrentedSource(fetcher: fetcher),
        ]
    }

    public func reportsHealth(_ id: SourceId) -> Bool {
        sources.first { $0.id == id }?.reportsHealth ?? true
    }
}

/// A loosely typed JSON object: these indexes send numbers as text and back.
struct JSONObject {
    let raw: [String: Any]

    init?(_ value: Any?) {
        guard let dictionary = value as? [String: Any] else { return nil }
        raw = dictionary
    }

    static func parse(_ text: String) throws -> Any {
        try JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])
    }

    func string(_ key: String) -> String? {
        let text: String?
        switch raw[key] {
        case let value as String: text = value
        case let value as NSNumber: text = value.stringValue
        default: text = nil
        }
        guard let text, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return text
    }

    func long(_ key: String) -> Int64? { string(key).flatMap { Int64($0) } }

    func int(_ key: String) -> Int? { string(key).flatMap { Int($0) } }

    func object(_ key: String) -> JSONObject? { JSONObject(raw[key]) }

    /// The objects in the array at [key], skipping anything else.
    func objects(_ key: String) -> [JSONObject]? {
        (raw[key] as? [Any])?.compactMap { JSONObject($0) }
    }
}

func fetchChecked(
    _ fetcher: any HttpFetcher,
    _ url: String,
    accept: String,
    name: String
) async throws -> String {
    let response = try await fetcher.get(url, headers: ["User-Agent": userAgent, "Accept": accept])
    guard response.ok else { throw HttpError(response.status, "\(name) returned \(response.status)") }
    return response.body
}
