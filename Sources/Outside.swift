import CryptoKit
import SwiftUI
import TorPlayerCore
import UIKit
import UniformTypeIdentifiers

// Handing videos to other apps, exporting to a folder and fetching new versions.

/// The system's share sheet, for opening a file in another app.
struct ActivityView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct FolderPicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onPick: (URL) -> Void

        init(onPick: @escaping (URL) -> Void) { self.onPick = onPick }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let url = urls.first { onPick(url) }
        }
    }
}

/// Copying finished downloads to a folder of the person's choosing.
@MainActor
final class Exporter: ObservableObject {
    static let shared = Exporter()

    private let key = "exportFolder"
    @Published private(set) var folderName: String?
    @Published var message = ""

    private init() { folderName = folder?.lastPathComponent }

    /// The chosen folder. The system's bookmark keeps the permission to use it.
    private var folder: URL? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        var stale = false
        return try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale)
    }

    func choose(_ url: URL) {
        let opened = url.startAccessingSecurityScopedResource()
        defer { if opened { url.stopAccessingSecurityScopedResource() } }
        do {
            UserDefaults.standard.set(try url.bookmarkData(), forKey: key)
            folderName = url.lastPathComponent
            message = ""
        } catch {
            message = "That folder cannot be used: \(error.localizedDescription)"
        }
    }

    func forget() {
        UserDefaults.standard.removeObject(forKey: key)
        folderName = nil
    }

    /// Copies a file or folder there. One already there is left as it is.
    func copy(_ source: URL) {
        guard let folder else {
            message = "Choose an export folder in Settings first."
            return
        }
        message = "Exporting \(source.lastPathComponent)…"
        Task.detached(priority: .utility) {
            let opened = folder.startAccessingSecurityScopedResource()
            defer { if opened { folder.stopAccessingSecurityScopedResource() } }
            let target = folder.appendingPathComponent(source.lastPathComponent)
            let result: String
            if FileManager.default.fileExists(atPath: target.path) {
                result = "\(source.lastPathComponent) is already in the folder."
            } else {
                do {
                    try FileManager.default.copyItem(at: source, to: target)
                    result = "Exported \(source.lastPathComponent)."
                } catch {
                    result = "Could not export: \(error.localizedDescription)"
                }
            }
            await MainActor.run { Exporter.shared.message = result }
        }
    }
}

/// Opening videos elsewhere, exporting and the debrid choice.
struct OutsideSection: View {
    @AppStorage(SettingKey.player) private var player = ""
    @AppStorage(SettingKey.autoExport) private var automatic = false
    @ObservedObject var exporter = Exporter.shared
    @State private var picking = false

    var body: some View {
        Section {
            Picker("Open videos with", selection: $player) {
                Text("TorPlayer").tag("")
                Text("Share to another app").tag("share")
                Text("VLC").tag("vlc")
                Text("Infuse").tag("infuse")
            }
        } footer: {
            Text("A finished file is handed over through the share sheet. VLC and Infuse also open debrid links directly. A torrent that is still downloading always plays in TorPlayer, because iOS pauses it when another app is in front.")
        }
        .listRowBackground(Brand.card)

        Section {
            Button("Choose export folder") { picking = true }
                .sheet(isPresented: $picking) {
                    FolderPicker { url in
                        exporter.choose(url)
                        picking = false
                    }
                    .ignoresSafeArea()
                }
            if let name = exporter.folderName {
                HStack {
                    Text(name)
                    Spacer()
                    Button("Forget") { exporter.forget() }
                        .buttonStyle(.borderless)
                }
                Toggle("Export finished downloads", isOn: $automatic)
            }
            if !exporter.message.isEmpty { Text(exporter.message).font(.footnote) }
        } header: {
            Text("Export")
        } footer: {
            Text("Downloads are also visible in the Files app, under TorPlayer.")
        }
        .listRowBackground(Brand.card)
    }
}

/// Looking for a newer release and fetching it for the sideloading tool.
struct UpdateSection: View {
    @State private var release: Release?
    @State private var file: URL?
    @State private var message = ""
    @State private var busy = false

    private var current: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    var body: some View {
        Section {
            Button("Check for updates") { check() }
                .disabled(busy)
            if let release {
                Text("Version \(release.version)")
                    .font(.headline)
                if !release.notes.isEmpty {
                    Text(release.notes).font(.footnote).lineLimit(10)
                }
                if let file {
                    ShareLink(item: file) {
                        Label("Send to your sideloading app", systemImage: "square.and.arrow.up")
                    }
                } else {
                    Button("Download update") { download(release) }
                        .disabled(busy)
                }
            }
            if busy { ProgressView() }
            if !message.isEmpty { Text(message).font(.footnote) }
        } header: {
            Text("Updates")
        } footer: {
            Text("iOS does not let an app install itself. The new .ipa is saved in the Files app, to install with your sideloading tool.")
        }
        .listRowBackground(Brand.card)
    }

    private func check() {
        busy = true
        message = ""
        release = nil
        file = nil
        Task {
            defer { busy = false }
            do {
                let answer = try await URLSessionClient().send(WebRequest(
                    "https://api.github.com/repos/sandeep1027/TorPlayer-iOS/releases/latest",
                    headers: ["Accept": "application/vnd.github+json", "User-Agent": "TorPlayer"]
                ))
                if answer.status == 404 {
                    message = "No release has been published yet."
                    return
                }
                guard answer.ok, let found = parseRelease(answer.body) else {
                    message = "The latest release could not be read."
                    return
                }
                if isNewer(found.version, than: current) {
                    release = found
                } else {
                    message = "You have the newest version."
                }
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func download(_ release: Release) {
        guard let url = URL(string: release.file) else { return }
        busy = true
        message = ""
        Task {
            defer { busy = false }
            do {
                let (temporary, response) = try await URLSession.shared.download(from: url)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                    message = "The download failed."
                    return
                }
                // Nothing is kept unless it is exactly what GitHub describes.
                let data = try Data(contentsOf: temporary, options: .mappedIfSafe)
                let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                if Int64(data.count) != release.size || (release.sha256 != nil && release.sha256 != digest) {
                    message = "The file does not match the release, so it was not kept."
                    return
                }
                let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("Updates", isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let target = folder.appendingPathComponent(release.name)
                try? FileManager.default.removeItem(at: target)
                try FileManager.default.moveItem(at: temporary, to: target)
                file = target
            } catch {
                message = error.localizedDescription
            }
        }
    }
}
