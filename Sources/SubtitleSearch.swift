import SwiftUI
import TorPlayerCore

/// Searching OpenSubtitles for the video that is playing.
struct SubtitleSearchView: View {
    /// Handed a subtitle file saved on the device.
    let chosen: (URL) -> Void
    @State private var query: String
    @AppStorage("subtitleLanguage") private var language = "en"
    @State private var results: [SubtitleResult] = []
    @State private var message = ""
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss

    private let languages = [
        ("en", "English"), ("es", "Español"), ("fr", "Français"), ("hi", "हिन्दी"), ("de", "Deutsch"),
        ("it", "Italiano"), ("pt-br", "Português (BR)"), ("ar", "العربية"), ("ta", "தமிழ்"), ("te", "తెలుగు"),
    ]

    init(title: String, chosen: @escaping (URL) -> Void) {
        self.chosen = chosen
        let release = parseReleaseName(title)
        let episode = release.episode == nil ? "" : " " + episodeLabel(release.season, release.episode)
        _query = State(initialValue: release.title + episode)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Title", text: $query)
                        .onSubmit { search() }
                    Picker("Language", selection: $language) {
                        ForEach(languages, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    Button("Search") { search() }
                        .disabled(busy || query.isEmpty)
                }
                .listRowBackground(Brand.card)
                if busy || !message.isEmpty {
                    HStack(spacing: 12) {
                        if busy { ProgressView() }
                        Text(message).font(.footnote)
                    }
                    .listRowBackground(Color.clear)
                }
                ForEach(results) { result in
                    Button { download(result) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(result.release.isEmpty ? result.fileName : result.release)
                                .lineLimit(2)
                            Text("\(result.title) · \(result.language) · \(result.downloads) downloads")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                    .listRowBackground(Brand.card)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Brand.background.ignoresSafeArea())
            .navigationTitle("Subtitles")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Close") { dismiss() } }
            .onAppear {
                if Secret.openSubtitles.value.isEmpty {
                    message = "Add your OpenSubtitles key in Settings first."
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var client: SubtitleClient {
        SubtitleClient(web: URLSessionClient(), key: Secret.openSubtitles.value)
    }

    private func search() {
        guard !Secret.openSubtitles.value.isEmpty, !busy else { return }
        busy = true
        message = "Searching…"
        Task {
            do {
                results = try await client.search(query, language: language)
                message = results.isEmpty ? "No subtitles found." : ""
            } catch {
                message = error.localizedDescription
            }
            busy = false
        }
    }

    private func download(_ result: SubtitleResult) {
        busy = true
        message = "Downloading…"
        Task {
            do {
                let text = try await client.download(result)
                // The name from the service is only trusted for its ending.
                let type = (result.fileName as NSString).pathExtension.lowercased()
                let ending = ["srt", "ass", "ssa", "vtt", "sub"].contains(type) ? type : "srt"
                let file = FileManager.default.temporaryDirectory
                    .appendingPathComponent("subtitle-\(result.id).\(ending)")
                try text.write(to: file, atomically: true, encoding: .utf8)
                chosen(file)
                dismiss()
            } catch {
                message = error.localizedDescription
            }
            busy = false
        }
    }
}
