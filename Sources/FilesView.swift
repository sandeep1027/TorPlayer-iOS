import SwiftUI
import TorPlayerCore

/// Which files of a download to fetch.
struct FilesView: View {
    let id: String
    @EnvironmentObject private var downloads: Downloads
    @Environment(\.dismiss) private var dismiss
    @State private var files: [VideoEntry] = []

    private var skipped: Set<Int> { Set(downloads.item(id)?.skipped ?? []) }

    var body: some View {
        NavigationStack {
            List {
                if files.isEmpty {
                    HStack(spacing: 12) {
                        ProgressView()
                        // A queued or paused download learns its files once it runs.
                        Text("Waiting for the file list… \(downloads.status[id]?.state ?? "")")
                    }
                    .listRowBackground(Brand.card)
                }
                ForEach(files) { file in
                    let wanted = !skipped.contains(file.index)
                    Toggle(isOn: Binding(
                        get: { wanted },
                        set: { downloads.setWanted(id, file.index, $0) }
                    )) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(file.name).lineLimit(3)
                            Text(formatBytes(file.size))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    // Something has to be left to download.
                    .disabled(wanted && files.count - skipped.count <= 1)
                    .listRowBackground(Brand.card)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Brand.background.ignoresSafeArea())
            .navigationTitle("Files")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .task {
                // A new magnet link takes a while to learn what is in it.
                while files.isEmpty && !Task.isCancelled {
                    files = downloads.allFiles(of: id)
                    if files.isEmpty { try? await Task.sleep(nanoseconds: 1_000_000_000) }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
