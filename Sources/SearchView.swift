import SwiftUI
import TorPlayerCore
import UIKit

struct SearchView: View {
    @ObservedObject var model: SearchModel
    @EnvironmentObject private var downloads: Downloads
    @EnvironmentObject private var saved: Saved
    @State private var chosen: TorrentResult?
    @State private var browsing: BrowseSite?
    @State private var watching: Watching?
    @FocusState private var typing: Bool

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
                header.plainRow()

                if let best = model.suggestion {
                    bestCard(best)
                }

                ForEach(model.results) { result in
                    Button { chosen = result } label: { ResultRow(result: result) }
                        .buttonStyle(.plain)
                        .cardRow()
                }

                SectionHeading(title: "More sites").plainRow()
                ForEach(BrowseSite.allCases) { site in
                    Button { browsing = site } label: {
                        Label("Search \(site.label) in the browser", systemImage: "globe")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .cardRow()
                }
            }
            .cardList()
            .scrollDismissesKeyboard(.immediately)
            .toolbar(.hidden, for: .navigationBar)
            .refreshable { await model.refresh() }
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
            .fullScreenCover(item: $watching) { target in
                WatchView(id: target.id)
                    .environmentObject(downloads)
                    .environmentObject(saved)
            }
            .onAppear { model.startOnce() }
        }
    }

    /// The title, the search field, categories and what was found.
    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Search").font(.largeTitle.bold())
                Spacer()
                filterMenu
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Films, shows, games", text: $model.query)
                    .focused($typing)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .onSubmit { run() }
                if !model.query.isEmpty {
                    Button {
                        model.query = ""
                        typing = true
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Clear")
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 46)
            .background(Brand.card, in: Capsule())
            if typing && model.query.isEmpty && !saved.history.isEmpty {
                Flow {
                    ForEach(saved.history.prefix(8), id: \.self) { query in
                        Button {
                            model.query = query
                            run()
                        } label: {
                            Chip(verbatim: query, icon: "clock")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(SearchCategory.allCases, id: \.self) { category in
                        Button { model.category = category } label: {
                            Chip(
                                text: LocalizedStringKey(category.group?.rawValue ?? "All"),
                                filled: model.category == category
                            )
                        }
                        .buttonStyle(.borderless)
                        .accessibilityAddTraits(model.category == category ? [.isSelected] : [])
                    }
                }
            }
            HStack(spacing: 8) {
                if model.loading { ProgressView() }
                Text(!model.loading && model.results.isEmpty ? "No matches. " + status : status)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer()
                if !model.submitted.isEmpty {
                    Button {
                        saved.toggleSearch(model.submitted)
                    } label: {
                        Chip(
                            text: saved.isSavedSearch(model.submitted) ? "Search saved" : "Save this search",
                            icon: saved.isSavedSearch(model.submitted) ? "bookmark.fill" : "bookmark"
                        )
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
    }

    private var filterMenu: some View {
        Menu {
            Toggle("Alive only", isOn: $model.hideDead)
            Picker("Sort by", selection: $model.sort) {
                ForEach(sortCycle, id: \.self) { sort in
                    Text(sortName(sort)).tag(sort)
                }
            }
        } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.body.weight(.semibold))
                .frame(width: 42, height: 42)
                .background(Brand.card, in: Circle())
        }
        .accessibilityLabel("Filters")
    }

    private func bestCard(_ best: TorrentResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { chosen = best } label: {
                HStack(spacing: 12) {
                    Poster(title: best.name, width: 52)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Best match")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Brand.chipText)
                        Text(cleanText(best.name))
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(2)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            HStack(spacing: 8) {
                if best.isWatchable {
                    Button {
                        _ = downloads.add(best.magnet, name: best.name)
                        if downloads.contains(best.infoHash) { watching = Watching(id: best.infoHash) }
                    } label: {
                        Chip(text: "Watch now", icon: "play.fill", filled: true)
                    }
                }
                Button {
                    _ = downloads.add(best.magnet, name: best.name)
                } label: {
                    Chip(
                        text: downloads.contains(best.infoHash) ? "In Downloads" : "Download",
                        icon: "arrow.down.circle"
                    )
                }
                .disabled(downloads.contains(best.infoHash))
                Spacer()
                Text(formatBytes(best.sizeBytes))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
        }
        .cardRow(Brand.highlight)
    }

    private func run() {
        typing = false
        saved.remember(model.query)
        model.search()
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
        let release = parseReleaseName(result.name)
        VStack(alignment: .leading, spacing: 8) {
            Text(cleanText(result.name))
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
            HStack(spacing: 6) {
                Chip(verbatim: sourceName(result.source))
                if let resolution = release.resolution { Chip(verbatim: resolution) }
                if result.sizeBytes > 0 {
                    Text(formatBytes(result.sizeBytes))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Label(formatCount(result.seeders), systemImage: "arrow.up")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Brand.teal)
                    .lineLimit(1)
                    .accessibilityLabel("\(formatCount(result.seeders)) seeders")
            }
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
