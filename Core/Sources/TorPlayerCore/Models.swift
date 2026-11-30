/// The eight curated indexes TorPlayer searches.
public enum SourceId: String, CaseIterable, Sendable {
    case fitgirl
    case yts
    case eztv
    case nyaa
    case subsplease
    case tpbMovies = "tpb-movies"
    case tpbTV = "tpb-tv"
    case bittorrented

    public var key: String { rawValue }
}

public enum SourceGroup: String, CaseIterable, Sendable {
    case games = "Games"
    case movies = "Movies"
    case tv = "TV"
    case anime = "Anime"
}

public enum SearchCategory: CaseIterable, Sendable {
    case all, games, movies, tv, anime

    public var group: SourceGroup? {
        switch self {
        case .all: return nil
        case .games: return .games
        case .movies: return .movies
        case .tv: return .tv
        case .anime: return .anime
        }
    }
}

public struct TorrentResult: Equatable, Sendable, Identifiable {
    public var infoHash: String
    public var name: String
    public var sizeBytes: Int64
    public var seeders: Int
    public var leechers: Int
    public var numFiles: Int?
    public var source: SourceId
    public var magnet: String
    /// Unix seconds.
    public var added: Int64?
    /// For an index that mixes kinds of content: whether this one is video.
    public var videoCategory: Bool?

    public var id: String { infoHash }

    public init(
        infoHash: String,
        name: String,
        sizeBytes: Int64 = 0,
        seeders: Int = 0,
        leechers: Int = 0,
        numFiles: Int? = nil,
        source: SourceId,
        magnet: String,
        added: Int64? = nil,
        videoCategory: Bool? = nil
    ) {
        self.infoHash = infoHash
        self.name = name
        self.sizeBytes = sizeBytes
        self.seeders = seeders
        self.leechers = leechers
        self.numFiles = numFiles
        self.source = source
        self.magnet = magnet
        self.added = added
        self.videoCategory = videoCategory
    }

    /// Whether this is a film or a series, which can be watched straight away.
    public var isWatchable: Bool {
        switch source {
        case .yts, .eztv, .tpbMovies, .tpbTV, .bittorrented, .subsplease:
            return true
        // Nyaa also carries books, music and software.
        case .nyaa:
            return videoCategory == true
        case .fitgirl:
            return false
        }
    }
}

public struct SourceOutcome: Equatable, Sendable {
    public let ok: Bool
    public let count: Int
    public let error: String?
    public let code: String?
}

public struct SearchDocument: Sendable {
    public let query: String
    public let category: SearchCategory
    public let count: Int
    public let sources: [SourceId: SourceOutcome]
    public let results: [TorrentResult]
}

public struct SearchExecution: Sendable {
    public let document: SearchDocument
    public let exitCode: Int
}
