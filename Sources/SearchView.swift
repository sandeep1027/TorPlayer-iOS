import SwiftUI
import TorPlayerCore
import UIKit

struct SearchView: View {
    @ObservedObject var model: SearchModel
    @EnvironmentObject private var downloads: Downloads
    @EnvironmentObject private var saved: Saved
    @State private var chosen: TorrentResult?
    @State private var browsing: BrowseSite?

    @Environment(\.horizontalSizeClass) private var width

    /// Room for the details beside the list.
    private var wide: Bool { width == .regular }

    var body: some View {
        HStack(spacing: 0) {
            results
            if wide {
                Divider()
                Group {
                    if let chosen {
                        ResultDetail(result: chosen)
                            .id(chosen.id)
                    } else {
                        Text("Choose a result to see it here.")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Brand.background.ignoresSafeArea())
                    }
                }
                .frame(width: 380)
            }
        }
    }

    private var results: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Category", selection: $model.category) {
                        ForEach(SearchCategory.allCases, id: \.self) { category in
                            Text(category.group?.rawValue ?? "All").tag(category)
                        }
                    }
                    .pickerStyle(.segmented)
                    HStack(spacing: 8) {
                        if model.loading { ProgressView() }
                        Text(!model.loading && model.results.isEmpty ? "No matches. " + status : status)
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    if !model.submitted.isEmpty {
                        Button {
                            saved.toggleSearch(model.submitted)
                        } label: {
                            Label(
                                saved.isSavedSearch(model.submitted) ? "Search saved" : "Save this search",
                                systemImage: saved.isSavedSearch(model.submitted) ? "bookmark.fill" : "bookmark"
                            )
                            .font(.footnote)
                            .foregroundStyle(Brand.violet)
                        }
                    }
                }
                .listRowBackground(Color.clear)

                if let best = model.suggestion {
                    Section {
                        Button { chosen = best } label: { ResultRow(result: best) }
                    } header: {
                        SectionHeading(title: "Best match")
                    }
                    .listRowBackground(Brand.violet.opacity(0.25))
                }

                Section {
                    ForEach(model.results) { result in
                        Button { chosen = result } label: { ResultRow(result: result) }
                    }
                }
                .listRowBackground(Brand.card)

                Section {
                    ForEach(BrowseSite.allCases) { site in
                        Button { browsing = site } label: {
                            Label("Search \(site.label) in the browser", systemImage: "globe")
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                    }
                } header: {
                    SectionHeading(title: "More sites")
                }
                .listRowBackground(Brand.card)
            }
            .buttonStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Brand.background.ignoresSafeArea())
            .navigationTitle("Search")
            .searchable(text: $model.query, prompt: "Films, shows, games")
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .searchSuggestions {
                if model.query.isEmpty {
                    ForEach(saved.history.prefix(8), id: \.self) { query in
                        Label(query, systemImage: "clock").searchCompletion(query)
                    }
                }
            }
            .onSubmit(of: .search) {
                saved.remember(model.query)
                model.search()
            }
            .refreshable { await model.refresh() }
            .toolbar {
                Menu {
                    Toggle("Alive only", isOn: $model.hideDead)
                    Picker("Sort by", selection: $model.sort) {
                        ForEach(sortCycle, id: \.self) { sort in
                            Text(sortName(sort)).tag(sort)
                        }
                    }
                } label: {
                    Label("Filters", systemImage: "slider.horizontal.3")
                }
            }
            .sheet(item: Binding(get: { wide ? nil : chosen }, set: { chosen = $0 })) {
                ResultDetail(result: $0)
                    .environmentObject(downloads)
                    .environmentObject(saved)
            }
            .fullScreenCover(item: $browsing) { site in
                SiteBrowserView(site: site, query: model.query)
                    .environmentObject(downloads)
                    .environmentObject(saved)
            }
            .onAppear { model.startOnce() }
        }
    }

    private var status: String {
        var text = model.loading && model.total > 0
            ? "Searching \(model.answered)/\(model.total) sources…"
            : "Results: \(model.results.count)"
        if model.failures > 0 { text += " · Sources offline: \(model.failures)" }
        return text
    }

    private func sortName(_ sort: SortState?) -> String {
        guard let sort else { return "Default" }
        let field: String
        switch sort.field {
        case .size: field = "Size"
        case .seeders: field = "Seeders"
        case .source: field = "Source"
        case .added: field = "Date added"
        }
        return field + (sort.ascending ? " ↑" : " ↓")
    }
}

private func sourceName(_ source: SourceId) -> String {
    switch source {
    case .fitgirl: return "FG"
    case .yts: return "YTS"
    case .eztv: return "EZTV"
    case .nyaa: return "Nyaa"
    case .subsplease: return "SubsPlease"
    case .tpbMovies, .tpbTV: return "TPB"
    case .bittorrented: return "BitTorrented"
    }
}

private func details(_ result: TorrentResult) -> String {
    var parts: [String] = []
    if result.sizeBytes > 0 { parts.append(formatBytes(result.sizeBytes)) }
    parts.append("\(formatCount(result.seeders)) seeders")
    let age = formatRelative(result.added, now: Int64(Date().timeIntervalSince1970))
    if !age.isEmpty { parts.append(age) }
    return parts.joined(separator: " · ")
}

struct ResultRow: View {
    let result: TorrentResult

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(sourceName(result.source))
                .font(.caption.bold())
                .foregroundStyle(Brand.teal)
            Text(cleanText(result.name))
                .font(.headline)
                .lineLimit(2)
            Text(details(result))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// What is known about a result, and what can be done with it.
struct ResultDetail: View {
    let result: TorrentResult
    @EnvironmentObject private var downloads: Downloads
    @EnvironmentObject private var saved: Saved
    @Environment(\.openURL) private var openURL
    @State private var note = ""
    @State private var watching: Watching?
    @State private var debrid = false
    @ObservedObject var metadata = Metadata.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(cleanText(result.name))
                    .font(.title3.bold())
                if result.isWatchable {
                    HStack(alignment: .top, spacing: 12) {
                        if metadata.info(result.name) != nil { Poster(title: result.name, width: 90) }
                        if let info = metadata.info(result.name) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("\(info.title) \(info.year)").font(.headline)
                                if info.rating > 0 {
                                    Label(String(format: "%.1f / 10", info.rating), systemImage: "star.fill")
                                        .font(.footnote)
                                        .foregroundStyle(Brand.teal)
                                }
                                Text(info.overview).font(.footnote).lineLimit(8)
                            }
                        }
                    }
                    .task { await metadata.lookup(result.name) }
                }
                Text("\(sourceName(result.source)) · \(details(result)) · \(result.leechers) leechers")
                    .foregroundStyle(.secondary)
                Text(result.infoHash)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)

                if result.isWatchable {
                    Button {
                        note = downloads.add(result.magnet, name: result.name)
                        if downloads.contains(result.infoHash) { watching = Watching(id: result.infoHash) }
                    } label: {
                        Label("Watch now", systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Brand.violet)
                }

                Button {
                    note = downloads.add(result.magnet, name: result.name)
                } label: {
                    Label(
                        downloads.contains(result.infoHash) ? "In Downloads" : "Download",
                        systemImage: "arrow.down.circle"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Brand.violet)
                .disabled(downloads.contains(result.infoHash))

                if !DebridProvider.configured.isEmpty {
                    Button { debrid = true } label: {
                        Label("Get through debrid", systemImage: "cloud")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(Brand.teal)
                }

                if parseReleaseName(result.name).episode != nil {
                    Button {
                        note = Watchlist.shared.follow(result.name)
                    } label: {
                        Label("Follow series", systemImage: "bell")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(Brand.teal)
                }

                Button {
                    UIPasteboard.general.string = result.magnet
                    note = "Magnet link copied."
                } label: {
                    Label("Copy magnet link", systemImage: "doc.on.doc")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(Brand.violet)

                Button {
                    guard let url = URL(string: result.magnet) else { return }
                    openURL(url) { accepted in
                        if !accepted { note = "No app on this device opens magnet links." }
                    }
                } label: {
                    Label("Open in another app", systemImage: "arrow.up.forward.app")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(Brand.teal)

                Text(note.isEmpty ? "Keep TorPlayer open while it downloads." : note)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Brand.background.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .sheet(isPresented: $debrid) { DebridView(magnet: result.magnet, name: result.name) }
        .fullScreenCover(item: $watching) { target in
            WatchView(id: target.id)
                .environmentObject(downloads)
                .environmentObject(saved)
        }
    }
}
