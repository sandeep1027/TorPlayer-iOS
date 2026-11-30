import SwiftUI
import TorPlayerCore

/// Saving the app's lists and settings to a file, and bringing them back.
struct BackupSection: View {
    @EnvironmentObject private var downloads: Downloads
    @EnvironmentObject private var saved: Saved
    @State private var made: URL?
    @State private var picking = false
    @State private var chosen: Backup?
    @State private var message = ""

    var body: some View {
        Section {
            Button("Make a backup") { export() }
            if let made {
                ShareLink(item: made) {
                    Label("Save or send the backup", systemImage: "square.and.arrow.up")
                }
            }
            Button("Restore from a backup") { picking = true }
                .sheet(isPresented: $picking) {
                    DocumentPicker(
                        onPick: { url in
                            picking = false
                            read(url)
                        },
                        onCancel: { picking = false }
                    )
                    .ignoresSafeArea()
                }
                .confirmationDialog(
                    "Restore this backup? Settings, favourites, searches and watch progress are replaced.",
                    isPresented: Binding(get: { chosen != nil }, set: { if !$0 { chosen = nil } }),
                    titleVisibility: .visible,
                    presenting: chosen
                ) { backup in
                    Button("Restore") { restore(backup) }
                    Button("Cancel", role: .cancel) {}
                }
            if !message.isEmpty {
                Text(message).font(.footnote)
            }
        } header: {
            Text("Backup")
        } footer: {
            Text(
                "Holds downloads, search history, saved searches, favourites, watch progress and "
                    + "settings, but not the downloaded files. Backups from the Android app cannot be read."
            )
        }
        .listRowBackground(Brand.card)
    }

    private func export() {
        let defaults = UserDefaults.standard
        var numbers: [String: Int] = [:]
        var switches: [String: Bool] = [:]
        for key in SettingKey.numbers where defaults.object(forKey: key) != nil {
            numbers[key] = defaults.integer(forKey: key)
        }
        for key in SettingKey.switches where defaults.object(forKey: key) != nil {
            switches[key] = defaults.bool(forKey: key)
        }
        var texts: [String: String] = [:]
        for key in SettingKey.texts {
            texts[key] = defaults.string(forKey: key)
        }
        var backup = Backup(
            downloads: downloads.backup(), saved: saved.contents, numbers: numbers, switches: switches
        )
        backup.texts = texts
        backup.rules = Watchlist.shared.rules
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("TorPlayer-backup.json")
        do {
            try backup.encoded().write(to: file, options: .atomic)
            made = file
            message = "Backup made."
        } catch {
            message = "Could not make the backup: \(error.localizedDescription)"
        }
    }

    private func read(_ url: URL) {
        defer { try? FileManager.default.removeItem(at: url) }
        if let data = try? Data(contentsOf: url), let backup = Backup.read(data) {
            chosen = backup
        } else {
            message = "That file is not a TorPlayer backup."
        }
    }

    private func restore(_ backup: Backup) {
        let defaults = UserDefaults.standard
        // Only settings this version knows are taken.
        for (key, value) in backup.numbers where SettingKey.numbers.contains(key) && value >= 0 {
            defaults.set(min(value, 1_000_000), forKey: key)
        }
        for (key, value) in backup.switches where SettingKey.switches.contains(key) {
            defaults.set(value, forKey: key)
        }
        for (key, value) in backup.texts ?? [:] where SettingKey.texts.contains(key) {
            defaults.set(value, forKey: key)
        }
        EncryptedDNS.apply()
        if let rules = backup.rules { Watchlist.shared.replace(with: rules) }
        saved.replace(with: backup.saved)
        let count = downloads.restore(backup.downloads)
        downloads.applySettings()
        message = "Restored. \(count) downloads were added."
    }
}
