import SwiftUI
import TorPlayerCore

/// Watch rules. They are checked while the app is open: iOS does not let it run
/// on a timetable in the background.
@MainActor
final class Watchlist: ObservableObject {
    static let shared = Watchlist()

    @Published private(set) var rules: [WatchRule] = []
    @Published var notice = ""
    @Published private(set) var checking: Set<String> = []

    private let file: URL
    private let web = URLSessionClient()
    private let service = SearchService(
        sources: SourceRegistry(fetcher: RetryingHttpFetcher(URLSessionFetcher())).sources
    )

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        file = support.appendingPathComponent("watchlist.json")
        if let data = try? Data(contentsOf: file),
           let saved = try? JSONDecoder().decode([WatchRule].self, from: data) {
            rules = saved
        }
    }

    /// Adds a rule, or replaces the one with the same id where it stands.
    func save(_ rule: WatchRule) {
        if let place = rules.firstIndex(where: { $0.id == rule.id }) {
            var changed = rule
            // Keep what has been downloaded; check again with the new terms.
            changed.seen = rules[place].seen
            changed.lastChecked = 0
            rules[place] = changed
        } else {
            rules.insert(rule, at: 0)
        }
        write()
    }

    func delete(_ id: String) {
        rules.removeAll { $0.id == id }
        write()
    }

    func setEnabled(_ id: String, _ enabled: Bool) {
        guard let place = rules.firstIndex(where: { $0.id == id }) else { return }
        rules[place].enabled = enabled
        write()
    }

    func replace(with restored: [WatchRule]) {
        rules = restored
        write()
    }

    /// Watches for episodes of the series in [releaseName] that come after it.
    func follow(_ releaseName: String) -> String {
        let release = parseReleaseName(releaseName)
        guard let episode = release.episode else { return "That release is not a single episode." }
        if rules.contains(where: { $0.seriesKey == release.key }) { return "Already following \(release.title)." }
        var rule = WatchRule(id: UUID().uuidString, name: release.title)
        rule.query = release.title
        rule.quality = release.resolution ?? ""
        rule.seriesKey = release.key
        rule.afterEpisode = episodeOrder(release.season, episode)
        save(rule)
        return "Following new episodes after \(episodeLabel(release.season, episode))."
    }

    func checkDue(_ downloads: Downloads) async {
        let now = Int64(Date().timeIntervalSince1970)
        for rule in rules where rule.isDue(now) {
            await run(rule.id, downloads)
        }
    }

    func run(_ id: String, _ downloads: Downloads) async {
        guard let rule = rules.first(where: { $0.id == id }), !checking.contains(id) else { return }
        checking.insert(id)
        defer { checking.remove(id) }
        var seen = Set(rule.seen)
        var order = rule.seen
        var wanted: [(hash: String, name: String, magnet: String)] = []

        func take(_ marker: String) -> Bool {
            guard seen.insert(marker).inserted else { return false }
            order.append(marker)
            return true
        }

        if !rule.feedUrl.isEmpty {
            guard let response = try? await web.send(WebRequest(rule.feedUrl)), response.ok else {
                notice = "\(rule.name): the feed could not be read."
                return
            }
            for item in parseFeed(response.body) where rule.accepts(item.title) && take(item.infoHash) {
                wanted.append((item.infoHash, item.title, item.magnet))
            }
        } else if !rule.query.isEmpty {
            let category = SearchCategory.allCases.first { "\($0)" == rule.category } ?? .all
            let execution = await service.search(rule.query, category: category)
            let found = execution.document.results.filter {
                $0.seeders >= rule.minSeeders && rule.accepts($0.name)
            }
            var chosen: [TorrentResult] = []
            if rule.seriesKey.isEmpty {
                chosen = Array(found.prefix(10))
            } else {
                for pick in pickNewEpisodes(found, seriesKey: rule.seriesKey, after: rule.afterEpisode, taken: seen)
                    .prefix(10) {
                    _ = take(episodeMarker(pick.order))
                    chosen.append(pick.result)
                }
            }
            for result in chosen where take(result.infoHash) {
                wanted.append((result.infoHash, result.name, result.magnet))
            }
        }

        var added = 0
        for entry in wanted where !downloads.contains(entry.hash) {
            _ = downloads.add(entry.magnet, name: entry.name)
            added += 1
        }
        // Update only the bookkeeping, so that an edit made meanwhile survives.
        if let place = rules.firstIndex(where: { $0.id == id }) {
            rules[place].lastChecked = Int64(Date().timeIntervalSince1970)
            rules[place].seen = Array(order.suffix(500))
            write()
        }
        if added > 0 {
            notice = "\(rule.name): \(added) added to Downloads."
            Notifier.shared.tell(rule.name, notice)
        }
    }

    private func write() {
        if let data = try? JSONEncoder().encode(rules) { try? data.write(to: file, options: .atomic) }
    }
}

struct FollowingView: View {
    @EnvironmentObject private var downloads: Downloads
    @ObservedObject var watchlist = Watchlist.shared
    @State private var editing: WatchRule?

    var body: some View {
        List {
            Section {
                NavigationLink {
                    CalendarView()
                } label: {
                    Label("Episode calendar", systemImage: "calendar")
                }
            }
            .listRowBackground(Brand.card)
            Section {
                if watchlist.rules.isEmpty {
                    Text("Add a rule, or choose Follow series on an episode in Search.")
                        .foregroundStyle(.secondary)
                }
                ForEach(watchlist.rules) { rule in
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(isOn: Binding(
                            get: { rule.enabled }, set: { watchlist.setEnabled(rule.id, $0) }
                        )) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(rule.name)
                                Text(rule.feedUrl.isEmpty ? rule.query : rule.feedUrl)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        HStack(spacing: 16) {
                            Button("Check now") {
                                Task { await watchlist.run(rule.id, downloads) }
                            }
                            .disabled(watchlist.checking.contains(rule.id))
                            Button("Edit") { editing = rule }
                            if watchlist.checking.contains(rule.id) { ProgressView() }
                        }
                        .buttonStyle(.bordered)
                    }
                    .swipeActions {
                        Button("Remove", role: .destructive) { watchlist.delete(rule.id) }
                    }
                }
            } footer: {
                Text(
                    "Rules are checked while TorPlayer is open. New matches are added to Downloads. "
                        + watchlist.notice
                )
            }
            .listRowBackground(Brand.card)
        }
        .scrollContentBackground(.hidden)
        .background(Brand.background.ignoresSafeArea())
        .navigationTitle("Following")
        .toolbar {
            Button {
                editing = WatchRule(id: UUID().uuidString, name: "")
            } label: {
                Label("Add rule", systemImage: "plus")
            }
        }
        .sheet(item: $editing) { RuleEditor(rule: $0) }
    }
}

private struct RuleEditor: View {
    @State var rule: WatchRule
    @Environment(\.dismiss) private var dismiss

    private var usable: Bool {
        !rule.name.trimmingCharacters(in: .whitespaces).isEmpty
            && !(rule.query.isEmpty && rule.feedUrl.isEmpty)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Rule") {
                    TextField("Name", text: $rule.name)
                    TextField("Search words", text: $rule.query)
                    TextField("Or an RSS feed address", text: $rule.feedUrl)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Picker("Category", selection: $rule.category) {
                        ForEach(SearchCategory.allCases, id: \.self) { category in
                            Text(category.group?.rawValue ?? "All").tag("\(category)")
                        }
                    }
                    Stepper("At least \(rule.minSeeders) seeders", value: $rule.minSeeders, in: 0...100)
                }
                Section("Titles") {
                    TextField("Must contain", text: $rule.includeWords)
                    TextField("Must not contain", text: $rule.excludeWords)
                    TextField("Quality, such as 1080p", text: $rule.quality)
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                Section {
                    Picker("Check every", selection: $rule.intervalMinutes) {
                        ForEach([15, 30, 60, 180, 720, 1440], id: \.self) { minutes in
                            Text(minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h").tag(minutes)
                        }
                    }
                }
            }
            .navigationTitle("Watch rule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Watchlist.shared.save(rule)
                        dismiss()
                    }
                    .disabled(!usable)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct Airing: Identifiable {
    let id: String
    let show: String
    let episode: AiringEpisode
}

/// Air dates of recent and coming episodes of followed series.
struct CalendarView: View {
    @ObservedObject var watchlist = Watchlist.shared
    @State private var airings: [Airing] = []
    @State private var message = ""
    @State private var loading = false

    var body: some View {
        List {
            if loading { ProgressView().listRowBackground(Color.clear) }
            if !message.isEmpty {
                Text(message).foregroundStyle(.secondary).listRowBackground(Brand.card)
            }
            ForEach(airings) { airing in
                VStack(alignment: .leading, spacing: 4) {
                    Text(airing.show).font(.headline)
                    Text(
                        "\(episodeLabel(airing.episode.season, airing.episode.episode)) \(airing.episode.name)"
                    )
                    Text(airing.episode.airDate)
                        .font(.footnote)
                        .foregroundStyle(
                            airing.episode.airDate >= StatsStore.day(Date()) ? Brand.teal : .secondary
                        )
                }
                .listRowBackground(Brand.card)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Brand.background.ignoresSafeArea())
        .navigationTitle("Calendar")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        let titles = watchlist.rules.filter { !$0.seriesKey.isEmpty }.map(\.name)
        let credential = Secret.tmdb.value
        if titles.isEmpty {
            message = "Follow a series to see its air dates."
            return
        }
        if credential.isEmpty {
            message = "Add your TMDB key in Settings to see air dates."
            return
        }
        loading = true
        message = ""
        let client = TmdbClient(web: URLSessionClient(), credential: credential)
        // Episodes of the past week stay listed.
        let since = StatsStore.day(Date().addingTimeInterval(-7 * 86400))
        var found: [Airing] = []
        var problems: [String] = []
        for title in titles {
            do {
                guard let schedule = try await client.schedule(title, since: since) else {
                    problems.append("\(title) is not known to TMDB.")
                    continue
                }
                found += schedule.episodes.map {
                    Airing(id: "\(title)-\($0.season)-\($0.episode)", show: schedule.name, episode: $0)
                }
                if schedule.episodes.isEmpty { problems.append("\(schedule.name): no dates (\(schedule.status)).") }
            } catch {
                problems.append("\(title): \(error.localizedDescription)")
            }
        }
        airings = found.sorted { $0.episode.airDate < $1.episode.airDate }
        message = problems.joined(separator: "\n")
        loading = false
    }
}
