import SwiftUI
import TorPlayerCore

struct SettingsView: View {
    let shown: Bool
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
                    Text("Wi-Fi only also holds downloads back on a personal hotspot and in Low Data Mode. Searches still use any connection.")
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

                Section {
                    NavigationLink("Download rules and clean-up") { DownloadRulesView() }
                }
                .listRowBackground(Brand.card)

                PlaybackSection()

                OutsideSection()

                ServicesSection()

                NetworkSection()

                Section {
                    NavigationLink("Statistics") { StatisticsView() }
                    NavigationLink("Diagnostics") { DiagnosticsView() }
                }
                .listRowBackground(Brand.card)

                BackupSection()

                UpdateSection()

                Section("About") {
                    Text("TorPlayer \(version) · libtorrent \(String(cString: tp_version()))")
                    Text("TorPlayer does not host or index content. Downloading copyrighted material may be illegal where you live, and others in a swarm can see your IP address. It is not affiliated with the Tor Project and does not use the Tor network.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    Text("Videos Apple's player cannot open use VideoLAN's MobileVLCKit (LGPL 2.1).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .listRowBackground(Brand.card)

                Section("Credits") {
                    if let made = URL(string: "https://github.com/sandeep1027") {
                        Link("Developed by sandeep", destination: made)
                    }
                    if let from = URL(string: "https://github.com/baairon/torlink") {
                        Link("Inspired by torlink by baairon", destination: from)
                    }
                    NavigationLink("Licences") { LicencesView() }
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
            .onChange(of: shown) { visible in
                if visible { used = downloads.usedSpace() }
            }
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

/// The person's own keys for the optional online services.
private struct ServicesSection: View {
    @AppStorage(SettingKey.debrid) private var debrid = false
    @AppStorage(SettingKey.cachedOnly) private var cachedOnly = false
    @State private var tmdb = Secret.tmdb.value
    @State private var subtitles = Secret.openSubtitles.value
    @State private var torbox = Secret.torbox.value
    @State private var realDebrid = Secret.realDebrid.value
    @State private var message = ""

    var body: some View {
        Section {
            key("TMDB key", $tmdb, .tmdb)
            key("OpenSubtitles key", $subtitles, .openSubtitles)
            Toggle("Debrid services", isOn: $debrid)
            if debrid {
                Toggle("Only torrents already cached", isOn: $cachedOnly)
                key("TorBox token", $torbox, .torbox)
                key("Real-Debrid token", $realDebrid, .realDebrid)
                Button("Check debrid accounts") { check() }
            }
            if !message.isEmpty { Text(message).font(.footnote) }
        } header: {
            Text("Online services")
        } footer: {
            Text("Each needs your own key. Keys stay in this device's Keychain and are left out of backups. This product uses the TMDB API but is not endorsed or certified by TMDB.")
        }
        .listRowBackground(Brand.card)
    }

    private func key(_ title: LocalizedStringKey, _ text: Binding<String>, _ secret: Secret) -> some View {
        SecureField(title, text: text)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .onChange(of: text.wrappedValue) { value in
                secret.set(value)
                if secret == .tmdb { Metadata.shared.forgetFailures() }
            }
    }

    private func check() {
        message = "Checking…"
        Task {
            var lines: [String] = []
            for provider in DebridProvider.configured {
                let client = DebridClient(provider: provider, token: provider.secret.value, web: URLSessionClient())
                do {
                    lines.append("\(provider.label): \(try await client.account())")
                } catch {
                    lines.append("\(provider.label): \(error.localizedDescription)")
                }
            }
            message = lines.isEmpty ? "No token entered." : lines.joined(separator: "\n")
        }
    }
}

private struct NetworkSection: View {
    @AppStorage(SettingKey.dns) private var dns = ""
    @AppStorage(SettingKey.dnsAddress) private var address = ""

    var body: some View {
        Section {
            Picker("Encrypted DNS", selection: $dns) {
                ForEach(EncryptedDNS.providers, id: \.key) { Text($0.label).tag($0.key) }
            }
            if dns == "custom" {
                TextField("https://…/dns-query", text: $address)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                if EncryptedDNS.address(address) == nil {
                    Text("Enter an https address.").font(.footnote).foregroundStyle(.red)
                }
            }
        } header: {
            Text("Network")
        } footer: {
            Text("Looks site names up with the service you choose, which then sees those names. It covers searches, posters and accounts, not the in-app browser or torrent traffic.")
        }
        .listRowBackground(Brand.card)
        .onChange(of: dns) { _ in EncryptedDNS.apply() }
        .onChange(of: address) { _ in EncryptedDNS.apply() }
    }
}

/// The licences of the libraries inside the app, as they came with their sources.
private struct LicencesView: View {
    private struct Library: Identifiable {
        let id: String
        let file: String
    }

    private let libraries = [
        Library(id: "libtorrent", file: "libtorrent"),
        Library(id: "Boost", file: "boost"),
        Library(id: "MobileVLCKit", file: "MobileVLCKit"),
    ]

    var body: some View {
        List(libraries) { library in
            NavigationLink(library.id) {
                ScrollView {
                    Text(verbatim: text(library.file))
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(Brand.background.ignoresSafeArea())
                .navigationTitle(library.id)
            }
            .listRowBackground(Brand.card)
        }
        .scrollContentBackground(.hidden)
        .background(Brand.background.ignoresSafeArea())
        .navigationTitle("Licences")
    }

    private func text(_ name: String) -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: "txt", subdirectory: "Licenses"),
              let found = try? String(contentsOf: url, encoding: .utf8)
        else { return "The licence text is missing from this build." }
        return found
    }
}
