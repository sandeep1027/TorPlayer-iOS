import SwiftUI
import TorPlayerCore

struct SettingsView: View {
    @EnvironmentObject private var downloads: Downloads
    @EnvironmentObject private var saved: Saved
    @AppStorage(SettingKey.wifiOnly) private var wifiOnly = false
    @AppStorage(SettingKey.downloadLimit) private var downloadLimit = 0
    @AppStorage(SettingKey.uploadLimit) private var uploadLimit = 0
    @AppStorage(SettingKey.keepSharing) private var keepSharing = false
    @AppStorage(SettingKey.keepAwake) private var keepAwake = true
    @AppStorage(SettingKey.aliveOnly) private var aliveOnly = false
    @AppStorage(SettingKey.atOnce) private var atOnce = 3
    @State private var used: Int64?
    @State private var clearing = false

    /// Kilobytes per second.
    private let limits = [0, 128, 256, 512, 1024, 2048, 5120, 10240]

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Wi-Fi only", isOn: $wifiOnly)
                    Toggle("Keep sharing after finishing", isOn: $keepSharing)
                    Toggle("Keep the screen on while downloading", isOn: $keepAwake)
                    Picker("Downloads at once", selection: $atOnce) {
                        ForEach([1, 2, 3, 5, 0], id: \.self) { count in
                            Text(count == 0 ? "No limit" : "\(count)").tag(count)
                        }
                    }
                    limitPicker("Download limit", $downloadLimit)
                    limitPicker("Upload limit", $uploadLimit)
                } header: {
                    Text("Downloads")
                } footer: {
                    Text(
                        "Wi-Fi only also holds downloads back on a personal hotspot and in Low Data Mode. "
                            + "Searches still use any connection."
                    )
                }
                .listRowBackground(Brand.card)

                Section("Search") {
                    Toggle("Start with living torrents only", isOn: $aliveOnly)
                    Button("Clear search history") { saved.clearHistory() }
                        .disabled(saved.history.isEmpty)
                }
                .listRowBackground(Brand.card)

                Section("Storage") {
                    HStack {
                        Text("Downloaded files")
                        Spacer()
                        Text(used.map { formatBytes($0) } ?? "…")
                            .foregroundStyle(.secondary)
                    }
                    Button("Clear watch progress", role: .destructive) { clearing = true }
                        .disabled(saved.progress.isEmpty)
                }
                .listRowBackground(Brand.card)

                BackupSection()

                Section("About") {
                    Text("TorPlayer \(version) · libtorrent \(String(cString: tp_version()))")
                    Text(
                        "TorPlayer does not host or index content. Downloading copyrighted material may "
                            + "be illegal where you live, and others in a swarm can see your IP address. "
                            + "It is not affiliated with the Tor Project and does not use the Tor network."
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    Text("Videos Apple's player cannot open use VideoLAN's MobileVLCKit (LGPL 2.1).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    link("Source code", "https://github.com/sandeep1027/TorPlayer-iOS")
                    link("VLCKit", "https://code.videolan.org/videolan/VLCKit")
                    link("libtorrent", "https://libtorrent.org")
                }
                .listRowBackground(Brand.card)
            }
            .scrollContentBackground(.hidden)
            .background(Brand.background.ignoresSafeArea())
            .navigationTitle("Settings")
            .onAppear { used = downloads.usedSpace() }
            .onChange(of: wifiOnly) { _ in downloads.applySettings() }
            .onChange(of: atOnce) { _ in downloads.applySettings() }
            .onChange(of: keepSharing) { _ in downloads.applySettings() }
            .onChange(of: keepAwake) { _ in downloads.applySettings() }
            .onChange(of: downloadLimit) { _ in downloads.applySettings() }
            .onChange(of: uploadLimit) { _ in downloads.applySettings() }
            .confirmationDialog(
                "Forget what has been watched and where you stopped?",
                isPresented: $clearing, titleVisibility: .visible
            ) {
                Button("Clear watch progress", role: .destructive) { saved.clearProgress() }
            }
        }
    }

    private func limitPicker(_ title: String, _ value: Binding<Int>) -> some View {
        Picker(title, selection: value) {
            ForEach(limits, id: \.self) { limit in
                Text(limit == 0 ? "No limit" : formatBytes(Int64(limit) * 1024) + "/s").tag(limit)
            }
        }
    }

    @ViewBuilder
    private func link(_ title: String, _ address: String) -> some View {
        if let url = URL(string: address) {
            Link(title, destination: url)
        }
    }
}
