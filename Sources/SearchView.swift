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

                if model.results.isEmpty {
                    if model.loading {
                        ForEach(0..<4, id: \.self) { _ in SkeletonCard().plainRow() }
                    } else {
                        EmptyState(
                            title: "No matches",
                            message: "Try fewer words, or switch to All. Some sources may be offline."
                        ) {
                            if model.category != .all {
                                Button { model.category = .all } label: {
                                    Chip(text: "Show all", large: true)
                                }
                            }
                            Button {
                                Task { await model.refresh() }
                            } label: {
                                Chip(text: "Search again", icon: "arrow.clockwise", filled: true, large: true)
                            }
                        }
                        .buttonStyle(.plain)
                        .plainRow()
                    }
                }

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
                            .font(.cardTitle)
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
        VStack(alignment: .leading, spacing: Space.m) {
            HStack {
                Text("Search").font(.screenTitle)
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
            .frame(minHeight: 48)
            .background(Brand.card, in: Capsule())
            if model.query.isEmpty && !saved.history.isEmpty {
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
                Text(status)
                    .font(.meta)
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
                .font(.cardTitle)
                .frame(width: 44, height: 44)
                .background(Brand.card, in: Circle())
        }
        .accessibilityLabel("Filters")
    }

    private func bestCard(_ best: TorrentResult) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Button { chosen = best } label: {
                HStack(spacing: 12) {
                    Poster(title: best.name, width: 52)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Best match")
                            .font(.meta.weight(.semibold))
                            .foregroundStyle(Brand.chipText)
                        Text(cleanText(best.name))
                            .font(.cardTitle)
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
                        if downloads.contains(best.infoHash) {
                            Haptics.success()
                            watching = Watching(id: best.infoHash)
                        }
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
                    .font(.meta)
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
        // What was found is named by what it is: the newest, or an answer.
        var text = model.loading && model.total > 0
            ? "Searching \(model.answered)/\(model.total) sources…"
            : model.submitted.isEmpty ? NSLocalizedString("Latest releases", comment: "") : "\(model.results.count) results"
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
    @EnvironmentObject private var downloads: Downloads

    var body: some View {
        let release = parseReleaseName(result.name)
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .top, spacing: Space.s) {
                Text(cleanText(result.name))
                    .font(.cardTitle)
                    .lineLimit(2)
                Spacer(minLength: 0)
                if downloads.contains(result.infoHash) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Brand.teal)
                        .accessibilityLabel("In Downloads")
                }
            }
            HStack(spacing: Space.s) {
                Chip(verbatim: sourceName(result.source))
                if let resolution = release.resolution { Chip(verbatim: resolution) }
                if result.sizeBytes > 0 {
                    Text(formatBytes(result.sizeBytes))
                        .font(.meta)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Label(formatCount(result.seeders), systemImage: "arrow.up")
                    .font(.meta.weight(.semibold))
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

    private var isDownloaded: Bool { downloads.contains(result.infoHash) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                Text(cleanText(result.name))
                    .font(.heading)
                Flow {
                    Chip(verbatim: sourceName(result.source))
                    if let resolution = parseReleaseName(result.name).resolution { Chip(verbatim: resolution) }
                    if result.sizeBytes > 0 { Chip(verbatim: formatBytes(result.sizeBytes)) }
                    Label("\(formatCount(result.seeders)) seeders", systemImage: "arrow.up")
                        .font(.meta.weight(.semibold))
                        .foregroundStyle(Brand.teal)
                        .frame(minHeight: 32)
                    Text("\(result.leechers) leechers")
                        .font(.meta)
                        .foregroundStyle(.secondary)
                        .frame(minHeight: 32)
                }
                if result.isWatchable, let info = metadata.info(result.name) {
                    HStack(alignment: .top, spacing: Space.l) {
                        Poster(title: result.name, width: 88)
                        VStack(alignment: .leading, spacing: Space.s) {
                            Text("\(info.title) \(info.year)").font(.cardTitle)
                            if info.rating > 0 {
                                Label(String(format: "%.1f / 10", info.rating), systemImage: "star.fill")
                                    .font(.meta)
                                    .foregroundStyle(Brand.teal)
                            }
                            Text(info.overview)
                                .font(.bodyText)
                                .foregroundStyle(.secondary)
                                .lineLimit(8)
                        }
                    }
                }
                Text(result.infoHash)
                    .font(.meta.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .padding(Space.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task { if result.isWatchable { await metadata.lookup(result.name) } }
        .background(Brand.background.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) { actions }
        .presentationDetents([.medium, .large])
        .sheet(isPresented: $debrid) { DebridView(magnet: result.magnet, name: result.name) }
        .fullScreenCover(item: $watching) { target in
            WatchView(id: target.id)
                .environmentObject(downloads)
                .environmentObject(saved)
        }
    }

    /// The main actions sit at the bottom, where a thumb reaches them.
    private var actions: some View {
        VStack(spacing: Space.s) {
            if !note.isEmpty {
                Text(note)
                    .font(.meta)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: Space.m) {
                if result.isWatchable {
                    Button { add(watch: true) } label: {
                        Chip(text: "Watch now", icon: "play.fill", filled: true, large: true, wide: true)
                    }
                }
                Button { add(watch: false) } label: {
                    Chip(
                        text: isDownloaded ? "In Downloads" : "Download",
                        icon: isDownloaded ? "checkmark" : "arrow.down.circle",
                        large: true, wide: true
                    )
                }
                .disabled(isDownloaded)
                Menu {
                    if !DebridProvider.configured.isEmpty {
                        Button { debrid = true } label: { Label("Get through debrid", systemImage: "cloud") }
                    }
                    if parseReleaseName(result.name).episode != nil {
                        Button {
                            note = Watchlist.shared.follow(result.name)
                        } label: {
                            Label("Follow series", systemImage: "bell")
                        }
                    }
                    Button {
                        UIPasteboard.general.string = result.magnet
                        note = "Magnet link copied."
                    } label: {
                        Label("Copy magnet link", systemImage: "doc.on.doc")
                    }
                    Button {
                        guard let url = URL(string: result.magnet) else { return }
                        openURL(url) { accepted in
                            if !accepted { note = "No app on this device opens magnet links." }
                        }
                    } label: {
                        Label("Open in another app", systemImage: "arrow.up.forward.app")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.cardTitle)
                        .foregroundStyle(Brand.chipText)
                        .frame(width: 44, height: 44)
                        .background(Brand.chip, in: Circle())
                }
                .accessibilityLabel("More")
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, Space.xl)
        .padding(.vertical, Space.m)
        .background(
            Brand.background
                .overlay(alignment: .top) { Brand.violet.opacity(0.12).frame(height: 0.5) }
                .ignoresSafeArea()
        )
    }

    private func add(watch: Bool) {
        note = downloads.add(result.magnet, name: result.name)
        guard isDownloaded else { return }
        Haptics.success()
        if watch { watching = Watching(id: result.infoHash) }
    }
}
