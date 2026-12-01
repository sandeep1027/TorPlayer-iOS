import MetricKit
import SwiftUI
import TorPlayerCore
import UIKit

/// Letting another device on the same Wi-Fi watch one video, until stopped.
struct ShareView: View {
    let id: String
    let video: VideoEntry
    @EnvironmentObject private var downloads: Downloads
    @Environment(\.dismiss) private var dismiss
    @State private var server: StreamServer?
    @State private var address: URL?
    @State private var message = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(video.name)
                    if let address {
                        Text(address.absoluteString)
                            .font(.footnote.monospaced())
                            .textSelection(.enabled)
                        Button("Copy address") { UIPasteboard.general.string = address.absoluteString }
                    }
                    if !message.isEmpty { Text(message) }
                } footer: {
                    Text("Open the address in a player or browser on the same Wi-Fi. Anyone there who has it can watch this video. Keep this screen open; closing it stops sharing.")
                }
                .listRowBackground(Brand.card)
                Button("Stop sharing", role: .destructive) { dismiss() }
                    .listRowBackground(Brand.card)
            }
            .scrollContentBackground(.hidden)
            .background(Brand.background.ignoresSafeArea())
            .navigationTitle("Play on another device")
            .navigationBarTitleDisplayMode(.inline)
            .task { await start() }
            .onDisappear {
                server?.stop()
                server = nil
                ScreenAwake.sharing = false
            }
        }
        .preferredColorScheme(.dark)
    }

    private func start() async {
        guard server == nil else { return }
        guard let host = Device.wifiAddress else {
            message = "Connect to Wi-Fi to share."
            return
        }
        guard let source = downloads.source(id, video) else {
            message = "The file is no longer there."
            return
        }
        // A server of its own: stopping it ends every connection to it.
        let made = StreamServer(shareAt: host)
        server = made
        ScreenAwake.sharing = true
        address = await made.address(of: source, key: "\(id)-\(video.index)", name: video.name)
        if address == nil { message = "Sharing could not start." }
    }
}

/// Speed limits, order, trackers and peers of one download.
struct DetailsView: View {
    let id: String
    @EnvironmentObject private var downloads: Downloads
    @Environment(\.dismiss) private var dismiss
    @State private var trackers: [[String]] = []
    @State private var peers: [[String]] = []
    @State private var tracker = ""

    private let limits = [0, 128, 256, 512, 1024, 2048, 5120]

    var body: some View {
        NavigationStack {
            List {
                if let item = downloads.item(id) {
                    Section {
                        Text(item.name)
                        Text(item.id)
                            .font(.footnote.monospaced())
                            .textSelection(.enabled)
                        Button("Copy magnet link") { UIPasteboard.general.string = item.magnet }
                    }
                    .listRowBackground(Brand.card)
                    Section("This download") {
                        limit("Download limit", item.downloadLimit ?? 0) {
                            options(item, download: $0)
                        }
                        limit("Upload limit", item.uploadLimit ?? 0) {
                            options(item, upload: $0)
                        }
                        Toggle("Download in order", isOn: Binding(
                            get: { item.sequential ?? false },
                            set: { options(item, sequential: $0) }
                        ))
                    }
                    .listRowBackground(Brand.card)
                    Section("Trackers") {
                        ForEach(trackers, id: \.self) { line in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(line.first ?? "").font(.footnote).lineLimit(2)
                                if line.count > 2, line[1] != "0" || !line[2].isEmpty {
                                    Text("Failures: \(line[1]) \(line[2])")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        TextField("Add a tracker address", text: $tracker)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onSubmit {
                                let address = tracker.trimmingCharacters(in: .whitespaces)
                                if address.contains("://") { downloads.addTracker(id, address) }
                                tracker = ""
                            }
                    }
                    .listRowBackground(Brand.card)
                    Section("Peers: \(peers.count)") {
                        ForEach(peers, id: \.self) { line in
                            if line.count > 4 {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("\(line[0]) \(line[1])").font(.footnote).lineLimit(1)
                                    Text("↓ \(formatBytes(Int64(line[2]) ?? 0))/s · ↑ \(formatBytes(Int64(line[3]) ?? 0))/s · \(line[4])%")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .listRowBackground(Brand.card)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Brand.background.ignoresSafeArea())
            .navigationTitle("Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .task {
                while !Task.isCancelled {
                    trackers = downloads.details(id, peers: false)
                    peers = downloads.details(id, peers: true)
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func options(_ item: DownloadItem, download: Int? = nil, upload: Int? = nil, sequential: Bool? = nil) {
        downloads.setOptions(
            id,
            download: download ?? item.downloadLimit ?? 0,
            upload: upload ?? item.uploadLimit ?? 0,
            sequential: sequential ?? item.sequential ?? false
        )
    }

    private func limit(_ title: LocalizedStringKey, _ value: Int, _ set: @escaping (Int) -> Void) -> some View {
        Picker(title, selection: Binding(get: { value }, set: set)) {
            ForEach(limits, id: \.self) { limit in
                Text(limit == 0 ? "No limit" : formatBytes(Int64(limit) * 1024) + "/s").tag(limit)
            }
        }
    }
}

/// Keeps the system's reports about crashes of this app, on the device.
final class CrashReports: NSObject, MXMetricManagerSubscriber {
    static let shared = CrashReports()

    static var file: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("crash-report.json")
    }

    func start() { MXMetricManager.shared.add(self) }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads where !(payload.crashDiagnostics ?? []).isEmpty {
            try? payload.jsonRepresentation().write(to: CrashReports.file, options: .atomic)
        }
    }
}

/// The last crash report and the engine's log. Nothing is sent unless shared.
struct DiagnosticsView: View {
    @EnvironmentObject private var downloads: Downloads
    @State private var log = ""
    @State private var crash = ""

    var body: some View {
        List {
            section("Last crash report", crash)
            section("Engine log", log)
        }
        .scrollContentBackground(.hidden)
        .background(Brand.background.ignoresSafeArea())
        .navigationTitle("Diagnostics")
        .onAppear {
            log = downloads.log()
            if let data = try? Data(contentsOf: CrashReports.file) {
                crash = redactReport(String(decoding: data, as: UTF8.self))
            }
        }
    }

    private func section(_ title: LocalizedStringKey, _ text: String) -> some View {
        Section {
            if text.isEmpty {
                Text("Nothing recorded.").foregroundStyle(.secondary)
            } else {
                ShareLink(item: text) { Label("Share", systemImage: "square.and.arrow.up") }
                Text(String(text.prefix(4000)))
                    .font(.caption2.monospaced())
                    .textSelection(.enabled)
            }
        } header: {
            Text(title)
        }
        .listRowBackground(Brand.card)
    }
}
