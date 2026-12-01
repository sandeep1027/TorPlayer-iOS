import SwiftUI
import TorPlayerCore

/// A file fetched from a debrid service over an ordinary web link.
struct DirectItem: Codable, Identifiable, Equatable {
    let id: String
    let name: String
    /// Relative to the downloads folder.
    let file: String
    var size: Int64
    var received: Int64 = 0
    var done = false
    var failed: String?
}

/// Moves a finished file into place before the system throws it away.
private final class DirectDelegate: NSObject, URLSessionDownloadDelegate {
    let folder: URL
    var progressed: ((String, Int64, Int64, Int64) -> Void)?
    var ended: ((String, String?) -> Void)?

    init(folder: URL) { self.folder = folder }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytes: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        progressed?(downloadTask.taskDescription ?? "", bytes, totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL
    ) {
        let parts = (downloadTask.taskDescription ?? "").split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        var failure: String?
        if (200...299).contains(status) {
            let target = folder.appendingPathComponent(parts[1])
            do {
                try FileManager.default.createDirectory(
                    at: target.deletingLastPathComponent(), withIntermediateDirectories: true
                )
                try? FileManager.default.removeItem(at: target)
                try FileManager.default.moveItem(at: location, to: target)
            } catch {
                failure = error.localizedDescription
            }
        } else {
            failure = "The server answered \(status)."
        }
        ended?(downloadTask.taskDescription ?? "", failure)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { ended?(task.taskDescription ?? "", error.localizedDescription) }
    }
}

@MainActor
final class DirectDownloads: ObservableObject {
    static let shared = DirectDownloads()

    @Published private(set) var items: [DirectItem] = []
    let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Downloads", isDirectory: true)
    private let list: URL
    private var session: URLSession!

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        list = support.appendingPathComponent("direct.json")
        if let data = try? Data(contentsOf: list),
           let saved = try? JSONDecoder().decode([DirectItem].self, from: data) {
            items = saved
        }
        // Nothing survives the app being closed.
        for place in items.indices where !items[place].done && items[place].failed == nil {
            items[place].failed = "Interrupted. Choose it again from Search."
        }
        let delegate = DirectDelegate(folder: folder)
        delegate.progressed = { [weak self] task, bytes, written, expected in
            Task { @MainActor in self?.progress(task, bytes, written, expected) }
        }
        delegate.ended = { [weak self] task, failure in
            Task { @MainActor in self?.end(task, failure) }
        }
        session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
    }

    func start(_ url: URL, name: String, size: Int64) {
        let id = UUID().uuidString
        var safe = name.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "|", with: "_")
        while safe.hasPrefix(".") { safe.removeFirst() }
        if safe.isEmpty { safe = "file" }
        let file = "Debrid/\(id.prefix(8))/\(safe)"
        var request = URLRequest(url: url)
        let wifiOnly = UserDefaults.standard.bool(forKey: SettingKey.wifiOnly)
        request.allowsExpensiveNetworkAccess = !wifiOnly
        request.allowsConstrainedNetworkAccess = !wifiOnly
        let task = session.downloadTask(with: request)
        task.taskDescription = "\(id)|\(file)"
        items.insert(DirectItem(id: id, name: name, file: file, size: size), at: 0)
        save()
        if allowed { task.resume() }
    }

    func remove(_ item: DirectItem) {
        session.getAllTasks { tasks in
            tasks.first { $0.taskDescription?.hasPrefix(item.id) == true }?.cancel()
        }
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(item.file).deletingLastPathComponent())
        items.removeAll { $0.id == item.id }
        save()
    }

    private var allowed = true

    /// Holds direct downloads back, or lets them go on.
    func allow(_ wanted: Bool) {
        guard wanted != allowed else { return }
        allowed = wanted
        session.getAllTasks { tasks in
            for task in tasks {
                if wanted { task.resume() } else { task.suspend() }
            }
        }
    }

    func location(_ item: DirectItem) -> URL { folder.appendingPathComponent(item.file) }

    private func place(_ task: String) -> Int? {
        items.firstIndex { task.hasPrefix($0.id + "|") }
    }

    private func progress(_ task: String, _ bytes: Int64, _ written: Int64, _ expected: Int64) {
        StatsStore.shared.add(Traffic(direct: bytes))
        guard let place = place(task) else { return }
        items[place].received = written
        if expected > 0 { items[place].size = expected }
    }

    private func end(_ task: String, _ failure: String?) {
        guard let place = place(task), !items[place].done else { return }
        if let failure {
            items[place].failed = failure
        } else {
            items[place].done = true
            items[place].failed = nil
        }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) { try? data.write(to: list, options: .atomic) }
    }
}

/// The direct downloads, shown below the torrents.
struct DirectSection: View {
    @ObservedObject var direct = DirectDownloads.shared
    @State private var playing: PlayingVideo?

    var body: some View {
        if !direct.items.isEmpty {
            Section("Direct downloads") {
                ForEach(direct.items) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.name).lineLimit(2)
                        if let failed = item.failed {
                            Text(failed).font(.footnote).foregroundStyle(.red)
                        } else if item.done {
                            if isVideoPath(item.file) {
                                Button {
                                    let url = direct.location(item)
                                    playing = PlayingVideo(
                                        url: url, title: item.name,
                                        useVLC: !appleVideoTypes.contains(url.pathExtension.lowercased())
                                    )
                                } label: {
                                    Label("Play", systemImage: "play.fill")
                                }
                                .buttonStyle(.bordered)
                            }
                            ShareLink(item: direct.location(item)) {
                                Label("Share", systemImage: "square.and.arrow.up")
                            }
                            .buttonStyle(.borderless)
                        } else {
                            ProgressView(value: item.size > 0 ? Double(item.received) / Double(item.size) : 0)
                                .tint(Brand.teal)
                            Text("\(formatBytes(item.received)) of \(formatBytes(item.size))")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .swipeActions(allowsFullSwipe: false) {
                        Button("Remove", role: .destructive) { direct.remove(item) }
                    }
                }
            }
            .listRowBackground(Brand.card)
            .fullScreenCover(item: $playing) { video in
                PlayerScreen(video: video) { playing = nil }
            }
        }
    }
}

/// Fetching a magnet link through a debrid account.
struct DebridView: View {
    let magnet: String
    let name: String
    @Environment(\.dismiss) private var dismiss
    @State private var provider: DebridProvider?
    @State private var torrent: DebridTorrent?
    @State private var chosen: DebridFile?
    @State private var message = ""
    @State private var busy = false
    @State private var playing: PlayingVideo?
    @AppStorage(SettingKey.player) private var player = ""
    @AppStorage(SettingKey.cachedOnly) private var cachedOnly = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            List {
                if let torrent {
                    Section(torrent.name) {
                        ForEach(torrent.files) { file in
                            Button { chosen = file } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(file.name).lineLimit(3)
                                    Text(formatBytes(file.bytes))
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(busy)
                        }
                    }
                    .listRowBackground(Brand.card)
                } else {
                    Section("Choose a service") {
                        ForEach(DebridProvider.configured) { service in
                            Button(service.label) { resolve(service) }
                                .disabled(busy)
                        }
                    }
                    .listRowBackground(Brand.card)
                }
                if busy || !message.isEmpty {
                    HStack(spacing: 12) {
                        if busy { ProgressView() }
                        Text(message).font(.footnote)
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Brand.background.ignoresSafeArea())
            .navigationTitle("Debrid")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Close") { dismiss() } }
            .confirmationDialog(
                chosen?.name ?? "",
                isPresented: Binding(get: { chosen != nil }, set: { if !$0 { chosen = nil } }),
                titleVisibility: .visible,
                presenting: chosen
            ) { file in
                if isVideoPath(file.name) {
                    Button("Watch now") { fetch(file, watch: true) }
                }
                Button("Download") { fetch(file, watch: false) }
                Button("Cancel", role: .cancel) {}
            }
            .fullScreenCover(item: $playing) { video in
                PlayerScreen(video: video) { playing = nil }
            }
        }
        .themed()
    }

    private func client(_ service: DebridProvider) -> DebridClient {
        DebridClient(provider: service, token: service.secret.value, web: URLSessionClient())
    }

    private func resolve(_ service: DebridProvider) {
        provider = service
        busy = true
        message = "Adding to \(service.label)…"
        Task {
            do {
                torrent = try await client(service).resolve(magnet, cachedOnly: cachedOnly) { status in
                    Task { @MainActor in
                        if busy { message = status }
                    }
                }
                message = ""
            } catch {
                message = error.localizedDescription
            }
            busy = false
        }
    }

    private func fetch(_ file: DebridFile, watch: Bool) {
        guard let provider, let torrent else { return }
        busy = true
        message = "Getting the link…"
        Task {
            do {
                let link = try await client(provider).link(torrent, file)
                guard let url = URL(string: link) else { throw DebridError("The link could not be read.") }
                if watch, let other = externalPlayerLink(player, video: link), let address = URL(string: other) {
                    message = ""
                    openURL(address) { opened in
                        if !opened {
                            playing = PlayingVideo(url: url, title: file.name, useVLC: true)
                        }
                    }
                } else if watch {
                    playing = PlayingVideo(url: url, title: file.name, useVLC: true)
                    message = ""
                } else {
                    DirectDownloads.shared.start(url, name: file.name, size: file.bytes)
                    message = "Added to Downloads."
                }
            } catch {
                message = error.localizedDescription
            }
            busy = false
        }
    }
}
