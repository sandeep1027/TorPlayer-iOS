import Foundation

/// What the person has kept: watch progress, favourites and searches.
public struct SavedContents: Codable, Equatable, Sendable {
    public var progress: [String: WatchProgress]
    public var favourites: [String]
    public var searches: [String]
    public var history: [String]

    public init(
        progress: [String: WatchProgress] = [:], favourites: [String] = [],
        searches: [String] = [], history: [String] = []
    ) {
        self.progress = progress
        self.favourites = favourites
        self.searches = searches
        self.history = history
    }
}

/// A download as a backup remembers it. The files themselves are not included.
public struct BackupDownload: Codable, Equatable, Sendable {
    public var magnet: String
    public var name: String
    public var paused: Bool
    public var skipped: [Int]?
    public var added: Int64?

    public init(magnet: String, name: String, paused: Bool, skipped: [Int]?, added: Int64?) {
        self.magnet = magnet
        self.name = name
        self.paused = paused
        self.skipped = skipped
        self.added = added
    }
}

public struct Backup: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var downloads: [BackupDownload]
    public var saved: SavedContents
    public var numbers: [String: Int]
    public var switches: [String: Bool]
    /// Absent from older backups, which then leave the present ones alone.
    public var texts: [String: String]?
    public var rules: [WatchRule]?

    public init(
        downloads: [BackupDownload], saved: SavedContents,
        numbers: [String: Int], switches: [String: Bool]
    ) {
        version = Backup.currentVersion
        self.downloads = downloads
        self.saved = saved
        self.numbers = numbers
        self.switches = switches
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    /// Nil for anything that is not a backup this version understands.
    public static func read(_ data: Data) -> Backup? {
        guard let backup = try? JSONDecoder().decode(Backup.self, from: data),
              backup.version == currentVersion
        else { return nil }
        return backup
    }
}
