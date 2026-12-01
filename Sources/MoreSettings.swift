import SwiftUI
import TorPlayerCore

/// When downloads may run and how long finished ones are shared.
struct DownloadRulesView: View {
    @EnvironmentObject private var downloads: Downloads
    @AppStorage(SettingKey.vpnOnly) private var vpnOnly = false
    @AppStorage(SettingKey.chargingOnly) private var chargingOnly = false
    @AppStorage(SettingKey.scheduled) private var scheduled = false
    @AppStorage(SettingKey.scheduleFrom) private var from = 0
    @AppStorage(SettingKey.scheduleTo) private var to = 360
    @AppStorage(SettingKey.seedRatio) private var ratio = 0
    @AppStorage(SettingKey.seedMinutes) private var minutes = 0
    @AppStorage(SettingKey.trackers) private var trackers = ""
    @AppStorage(SettingKey.notify) private var notify = false
    @AppStorage(SettingKey.deleteWatched) private var deleteWatched = false
    @AppStorage(SettingKey.deleteStreamed) private var deleteStreamed = false
    @AppStorage(SettingKey.cleanupDays) private var cleanupDays = 0

    var body: some View {
        Form {
            Section {
                Toggle("VPN only", isOn: $vpnOnly)
                Toggle("Only while charging", isOn: $chargingOnly)
                Toggle("Only at certain hours", isOn: $scheduled)
                if scheduled {
                    DatePicker("From", selection: time($from), displayedComponents: .hourAndMinute)
                    DatePicker("To", selection: time($to), displayedComponents: .hourAndMinute)
                }
            } header: {
                Text("When to download")
            } footer: {
                Text("VPN only sends torrents and direct downloads through a connected VPN, and nothing without one. It does not cover searches, posters, accounts or the in-app browser. Check it with your VPN before relying on it.")
            }
            .listRowBackground(Brand.card)

            Section {
                Picker("Stop at ratio", selection: $ratio) {
                    ForEach([0, 5, 10, 15, 20, 30], id: \.self) { value in
                        Text(value == 0 ? "No limit" : (Double(value) / 10).formatted()).tag(value)
                    }
                }
                Picker("Stop after", selection: $minutes) {
                    ForEach([0, 30, 60, 180, 720, 1440], id: \.self) { value in
                        Text(value == 0 ? "No limit" : value < 60 ? "\(value) min" : "\(value / 60) h").tag(value)
                    }
                }
            } header: {
                Text("Sharing limits")
            } footer: {
                Text("Used when Keep sharing after finishing is on.")
            }
            .listRowBackground(Brand.card)

            Section {
                Toggle("Tell me when something finishes", isOn: $notify)
            }
            .listRowBackground(Brand.card)

            Section {
                Toggle("Delete watched videos", isOn: $deleteWatched)
                Toggle("Delete watched videos that were streamed", isOn: $deleteStreamed)
                Picker("Delete finished downloads after", selection: $cleanupDays) {
                    ForEach([0, 7, 14, 30, 90], id: \.self) { days in
                        Text(days == 0 ? "Never" : "\(days) days").tag(days)
                    }
                }
            } header: {
                Text("Clean-up")
            } footer: {
                Text("These delete files from this iPhone without asking again. Favourites are always kept.")
            }
            .listRowBackground(Brand.card)

            Section {
                TextEditor(text: $trackers)
                    .font(.footnote.monospaced())
                    .frame(minHeight: 100)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("Extra trackers")
            } footer: {
                Text("One address a line, added to every torrent.")
            }
            .listRowBackground(Brand.card)
        }
        .scrollContentBackground(.hidden)
        .background(Brand.background.ignoresSafeArea())
        .navigationTitle("Download rules")
        .onChange(of: vpnOnly) { _ in downloads.applySettings() }
        .onChange(of: chargingOnly) { _ in downloads.applySettings() }
        .onChange(of: scheduled) { on in
            // Hours that were never set are stored, so that the rule sees them.
            if on {
                UserDefaults.standard.set(from, forKey: SettingKey.scheduleFrom)
                UserDefaults.standard.set(to, forKey: SettingKey.scheduleTo)
            }
            downloads.applySettings()
        }
        .onChange(of: ratio) { _ in downloads.applySettings() }
        .onChange(of: minutes) { _ in downloads.applySettings() }
        .onChange(of: notify) { on in
            if on { Notifier.shared.enable() }
        }
    }

    /// A time of day kept as minutes after midnight.
    private func time(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(
                    bySettingHour: minutes.wrappedValue / 60, minute: minutes.wrappedValue % 60,
                    second: 0, of: Date()
                ) ?? Date()
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                minutes.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            }
        )
    }
}

/// Playback and appearance.
struct PlaybackSection: View {
    @AppStorage(SettingKey.background) private var background = true
    @AppStorage(SettingKey.subtitleLanguage) private var language = ""
    @AppStorage(SettingKey.autoSubtitles) private var automatic = false
    @AppStorage(SettingKey.pureBlack) private var pureBlack = false
    @AppStorage(SettingKey.theme) private var theme = "dark"
    @AppStorage(SettingKey.turnPlayer) private var turn = true

    private let languages = [
        ("", "As in the video"), ("en", "English"), ("es", "Español"), ("fr", "Français"), ("hi", "हिन्दी"),
        ("de", "Deutsch"), ("it", "Italiano"), ("ar", "العربية"), ("ta", "தமிழ்"), ("te", "తెలుగు"),
    ]

    var body: some View {
        Section {
            Toggle("Keep playing in the background", isOn: $background)
            Toggle("Turn videos sideways", isOn: $turn)
            Picker("Preferred subtitles", selection: $language) {
                ForEach(languages, id: \.0) { Text($0.1).tag($0.0) }
            }
            if !language.isEmpty {
                Toggle("Fetch missing subtitles", isOn: $automatic)
            }
            Picker("Theme", selection: $theme) {
                Text("Dark").tag("dark")
                Text("Light").tag("light")
                Text("System").tag("system")
            }
            if theme != "light" {
                Toggle("Black background", isOn: $pureBlack)
            }
        } header: {
            Text("Playback and appearance")
        } footer: {
            Text("Fetching subtitles needs your OpenSubtitles key and uses your daily allowance.")
        }
        .listRowBackground(Brand.card)
    }
}
