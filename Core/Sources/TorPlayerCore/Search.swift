import Foundation

/// Remembers each source's answer to a query for a few minutes.
public actor SearchCache {
    private let life: TimeInterval
    private let maxEntries: Int
    private var entries: [String: (at: Date, results: [TorrentResult])] = [:]
    /// Keys, oldest first, so that the oldest gives way.
    private var order: [String] = []

    public init(life: TimeInterval = 5 * 60, maxEntries: Int = 100) {
        self.life = life
        self.maxEntries = maxEntries
    }

    public func search(_ source: any Source, _ query: String) async throws -> [TorrentResult] {
        let key = "\(source.id.key)::\(query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
        if let hit = entries[key], Date().timeIntervalSince(hit.at) < life { return hit.results }

        let results = try await source.search(query)
        order.removeAll { $0 == key }
        order.append(key)
        entries[key] = (Date(), results)
        while order.count > maxEntries {
            entries[order.removeFirst()] = nil
        }
        return results
    }

    public func clear() {
        entries = [:]
        order = []
    }
}

private struct TimedOut: Error {}

/// Gives up on [work] after [seconds].
private func withTimeout<T: Sendable>(
    _ seconds: Double,
    _ work: @escaping @Sendable () async throws -> T
) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await work() }
        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            throw TimedOut()
        }
        defer { group.cancelAll() }
        return try await group.next()!
    }
}

public struct SearchService: Sendable {
    public static let defaultTimeout: Double = 45

    private let sources: [any Source]
    private let cache: SearchCache

    public init(sources: [any Source], cache: SearchCache = SearchCache()) {
        self.sources = sources
        self.cache = cache
    }

    /// Asks every source in the category at once. [progress] is called as each
    /// one answers, with what has been found so far.
    public func search(
        _ query: String,
        category: SearchCategory = .all,
        timeout: Double = SearchService.defaultTimeout,
        progress: (@Sendable (SearchExecution, Int, Int) async -> Void)? = nil
    ) async -> SearchExecution {
        let selected = category.group.map { group in sources.filter { $0.groups.contains(group) } } ?? sources
        let cache = self.cache

        return await withTaskGroup(of: (Int, SourceId, [TorrentResult], SourceOutcome).self) { group in
            for (position, source) in selected.enumerated() {
                group.addTask {
                    do {
                        let results = try await withTimeout(timeout) { try await cache.search(source, query) }
                        let outcome = SourceOutcome(ok: true, count: results.count, error: nil, code: nil)
                        return (position, source.id, results, outcome)
                    } catch is TimedOut {
                        let outcome = SourceOutcome(
                            ok: false, count: 0, error: "timed out after \(Int(timeout))s", code: "timeout"
                        )
                        return (position, source.id, [], outcome)
                    } catch {
                        let status = (error as? HttpError)?.status ?? 0
                        let outcome = SourceOutcome(
                            ok: false,
                            count: 0,
                            error: error.localizedDescription,
                            code: status > 0 ? "HTTP \(status)" : "no response"
                        )
                        return (position, source.id, [], outcome)
                    }
                }
            }

            var answers: [(Int, SourceId, [TorrentResult], SourceOutcome)] = []
            for await answer in group {
                answers.append(answer)
                // Combined in the order of the sources, whichever answered first.
                answers.sort { $0.0 < $1.0 }
                if let progress, answers.count < selected.count {
                    await progress(combine(query, category, answers), answers.count, selected.count)
                }
            }
            return combine(query, category, answers)
        }
    }

    private func combine(
        _ query: String,
        _ category: SearchCategory,
        _ answers: [(Int, SourceId, [TorrentResult], SourceOutcome)]
    ) -> SearchExecution {
        let results = defaultOrder(dedupeResults(answers.flatMap { $0.2 }))
        var outcomes: [SourceId: SourceOutcome] = [:]
        for answer in answers { outcomes[answer.1] = answer.3 }
        return SearchExecution(
            document: SearchDocument(
                query: query, category: category, count: results.count, sources: outcomes, results: results
            ),
            exitCode: answers.contains { $0.3.ok } ? 0 : 1
        )
    }
}

/// The same torrent arrives from several sources. Keep one row: the healthiest
/// wins, but the rows it beats are folded in: their announce lists, and any
/// file count or date the winner never reported.
public func dedupeResults(_ list: [TorrentResult]) -> [TorrentResult] {
    var byHash: [String: TorrentResult] = [:]
    var order: [String] = []
    for result in list {
        if let existing = byHash[result.infoHash] {
            byHash[result.infoHash] = merge(existing, result)
        } else {
            byHash[result.infoHash] = result
            order.append(result.infoHash)
        }
    }
    return order.compactMap { byHash[$0] }
}

private func merge(_ a: TorrentResult, _ b: TorrentResult) -> TorrentResult {
    let bWins = b.seeders > a.seeders
    var winner = bWins ? b : a
    let loser = bWins ? a : b
    winner.magnet = mergeMagnetTrackers(winner.magnet, others: [loser.magnet])
    winner.numFiles = winner.numFiles ?? loser.numFiles
    winner.added = winner.added ?? loser.added
    return winner
}

public func filterResults(
    _ list: [TorrentResult],
    hideDead: Bool,
    textFilter: String = "",
    reportsHealth: (SourceId) -> Bool = { _ in true }
) -> [TorrentResult] {
    var filtered = list
    if hideDead {
        filtered = filtered.filter { $0.seeders > 0 || !reportsHealth($0.source) }
    }
    let tokens = textFilter.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
    if tokens.isEmpty { return filtered }

    let phrase = tokens.joined(separator: " ")
    let scored: [(result: TorrentResult, score: Int)] = filtered.compactMap { result in
        let name = result.name.lowercased()
        guard tokens.allSatisfy({ name.contains($0) }) else { return nil }
        var score = 10
        if name.contains(phrase) {
            score += 50
        } else {
            // The words in the order typed count for more.
            var from = name.startIndex
            var inOrder = true
            for token in tokens {
                guard let found = name.range(of: token, range: from..<name.endIndex) else {
                    inOrder = false
                    break
                }
                from = name.index(after: found.lowerBound)
            }
            if inOrder { score += 20 }
        }
        return (result, score)
    }
    return scored.stableSorted { $0.score > $1.score }.map(\.result)
}

public enum SortField: Hashable, Sendable { case size, seeders, source, added }

public struct SortState: Hashable, Sendable {
    public let field: SortField
    public let ascending: Bool

    public init(_ field: SortField, ascending: Bool) {
        self.field = field
        self.ascending = ascending
    }
}

/// nil means the untouched, healthiest-first order.
public let sortCycle: [SortState?] = [nil] + [SortField.size, .seeders, .source, .added].flatMap { field in
    [SortState(field, ascending: true), SortState(field, ascending: false)]
}

public func nextSort(_ current: SortState?) -> SortState? {
    let index = sortCycle.firstIndex { $0 == current } ?? -1
    return sortCycle[(index + 1) % sortCycle.count]
}

/// Healthiest first: seeders descending, then newest.
public func defaultOrder(_ list: [TorrentResult]) -> [TorrentResult] {
    list.stableSorted { a, b in
        if a.seeders != b.seeders { return a.seeders > b.seeders }
        return (a.added ?? 0) > (b.added ?? 0)
    }
}

public func sortResults(_ list: [TorrentResult], by sort: SortState?) -> [TorrentResult] {
    guard let sort else { return list }
    func first<T: Comparable>(_ x: T, _ y: T) -> Bool { sort.ascending ? x < y : x > y }
    return list.stableSorted { a, b in
        switch sort.field {
        case .size:
            if a.sizeBytes != b.sizeBytes { return first(a.sizeBytes, b.sizeBytes) }
            return a.seeders > b.seeders
        case .seeders:
            if a.seeders != b.seeders { return first(a.seeders, b.seeders) }
            return (a.added ?? 0) > (b.added ?? 0)
        case .source:
            if a.source != b.source { return first(a.source.key, b.source.key) }
            return a.seeders > b.seeders
        case .added:
            if (a.added ?? 0) != (b.added ?? 0) { return first(a.added ?? 0, b.added ?? 0) }
            return a.seeders > b.seeders
        }
    }
}
