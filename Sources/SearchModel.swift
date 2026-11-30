import SwiftUI
import TorPlayerCore

@MainActor
final class SearchModel: ObservableObject {
    @Published var query = ""
    @Published var category = SearchCategory.all {
        didSet { if category != oldValue { search() } }
    }
    @Published var hideDead = UserDefaults.standard.bool(forKey: SettingKey.aliveOnly)
    @Published var sort: SortState?
    @Published private(set) var submitted = ""
    @Published private(set) var found: [TorrentResult] = []
    @Published private(set) var answers: [SourceId: SourceOutcome] = [:]
    @Published private(set) var loading = false
    @Published private(set) var answered = 0
    @Published private(set) var total = 0

    private let registry: SourceRegistry
    private let service: SearchService
    private let cache = SearchCache()
    private var task: Task<Void, Never>?
    /// Tells the answers of an earlier search from those of the present one.
    private var generation = 0
    private var started = false

    init() {
        registry = SourceRegistry(fetcher: RetryingHttpFetcher(URLSessionFetcher()))
        service = SearchService(sources: registry.sources, cache: cache)
    }

    var results: [TorrentResult] {
        let alive = filterResults(found, hideDead: hideDead, reportsHealth: registry.reportsHealth)
        return sortResults(alive, by: sort)
    }

    var suggestion: TorrentResult? { bestMatch(results, query: submitted) }

    var failures: Int { answers.values.filter { !$0.ok }.count }

    func startOnce() {
        guard !started else { return }
        search()
    }

    func refresh() async {
        await cache.clear()
        search()
        await task?.value
    }

    func search() {
        started = true
        task?.cancel()
        generation += 1
        let current = generation
        let wanted = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let chosen = category
        submitted = wanted
        found = []
        answers = [:]
        answered = 0
        total = 0
        loading = true
        task = Task { [service] in
            let execution = await service.search(wanted, category: chosen) { partial, done, count in
                await self.show(partial, done: done, total: count, for: current)
            }
            show(execution, done: execution.document.sources.count, total: execution.document.sources.count, for: current)
            if current == generation { loading = false }
        }
    }

    private func show(_ execution: SearchExecution, done: Int, total count: Int, for search: Int) {
        guard search == generation, !Task.isCancelled else { return }
        found = execution.document.results
        answers = execution.document.sources
        answered = done
        total = count
    }
}
