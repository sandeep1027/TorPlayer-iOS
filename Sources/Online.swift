import Foundation
import Network
import Security
import SwiftUI
import TorPlayerCore

/// The person's own keys for online services, kept in the Keychain and left out
/// of backups.
enum Secret: String, CaseIterable {
    case tmdb, openSubtitles, torbox, realDebrid

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.torplayer.keys",
            kSecAttrAccount as String: rawValue,
        ]
    }

    var value: String {
        var wanted = query
        wanted[kSecReturnData as String] = true
        var found: CFTypeRef?
        guard SecItemCopyMatching(wanted as CFDictionary, &found) == errSecSuccess,
              let data = found as? Data
        else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    func set(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        SecItemDelete(query as CFDictionary)
        guard !clean.isEmpty else { return }
        var item = query
        item[kSecValueData as String] = Data(clean.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }
}

extension DebridProvider {
    var secret: Secret { self == .torbox ? .torbox : .realDebrid }

    /// The services with a token, if debrid is switched on.
    static var configured: [DebridProvider] {
        guard UserDefaults.standard.bool(forKey: SettingKey.debrid) else { return [] }
        return allCases.filter { !$0.secret.value.isEmpty }
    }
}

/// Posters and descriptions from TMDB, remembered on the device. Does nothing
/// without a key.
@MainActor
final class Metadata: ObservableObject {
    static let shared = Metadata()

    @Published private var found: [String: MediaInfo] = [:]
    /// Asked already, or being asked; forgotten when the app restarts.
    private var asked: Set<String> = []
    private let file: URL

    private init() {
        file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("media-info.json")
        if let data = try? Data(contentsOf: file),
           let saved = try? JSONDecoder().decode([String: MediaInfo].self, from: data) {
            found = saved
        }
    }

    private func key(_ release: ReleaseName) -> String {
        "\(release.key)|\(release.year.map(String.init) ?? "")|\(release.isSeries)"
    }

    func info(_ name: String) -> MediaInfo? { found[key(parseReleaseName(name))] }

    func lookup(_ name: String) async {
        let release = parseReleaseName(name)
        let id = key(release)
        guard found[id] == nil, !asked.contains(id) else { return }
        let credential = Secret.tmdb.value
        guard !credential.isEmpty else { return }
        asked.insert(id)
        do {
            guard let info = try await TmdbClient(web: URLSessionClient(), credential: credential).find(release)
            else { return }
            found[id] = info
            if let data = try? JSONEncoder().encode(found) { try? data.write(to: file, options: .atomic) }
        } catch {
            // Offline or a wrong key: ask again another time.
            asked.remove(id)
        }
    }

    /// So that a new key is tried at once.
    func forgetFailures() { asked = [] }
}

/// Artwork for a release, or a tile with the first letter of its title.
struct Poster: View {
    let title: String
    var width: CGFloat = 44
    @ObservedObject var metadata = Metadata.shared

    var body: some View {
        Group {
            if let address = metadata.info(title)?.posterUrl, let url = URL(string: address) {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    letter
                }
            } else {
                letter
            }
        }
        .frame(width: width, height: width * 1.4)
        .clipShape(RoundedRectangle(cornerRadius: width / 5, style: .continuous))
        .accessibilityHidden(true)
        .task(id: title) { await metadata.lookup(title) }
    }

    private var letter: some View {
        Text(parseReleaseName(title).title.prefix(1).uppercased())
            .font(.title2.bold())
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(tint)
    }

    /// The same colour for the same title every time.
    private var tint: Color {
        let colours: [Color] = [
            Color(red: 0.23, green: 0.36, blue: 0.55), Color(red: 0.55, green: 0.29, blue: 0.43),
            Color(red: 0.18, green: 0.44, blue: 0.40), Color(red: 0.54, green: 0.38, blue: 0.20),
            Color(red: 0.36, green: 0.27, blue: 0.62),
        ]
        let sum = parseReleaseName(title).title.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return colours[sum % colours.count]
    }
}

/// Looking site names up over DNS over HTTPS, for the app's own requests.
enum EncryptedDNS {
    static let providers: [(key: String, label: String)] = [
        ("", "Off"), ("cloudflare", "Cloudflare"), ("google", "Google"), ("quad9", "Quad9"), ("custom", "Custom"),
    ]

    /// A DNS over HTTPS address as typed, or nil if it cannot be used.
    static func address(_ text: String) -> URL? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https", url.host?.isEmpty == false
        else { return nil }
        return url
    }

    static func apply() {
        let chosen = UserDefaults.standard.string(forKey: SettingKey.dns) ?? ""
        let custom = UserDefaults.standard.string(forKey: SettingKey.dnsAddress) ?? ""
        // The server addresses are given too, so that finding the service needs no lookup.
        let service: (URL?, [String])
        switch chosen {
        case "cloudflare": service = (URL(string: "https://cloudflare-dns.com/dns-query"), ["1.1.1.1", "1.0.0.1"])
        case "google": service = (URL(string: "https://dns.google/dns-query"), ["8.8.8.8", "8.8.4.4"])
        case "quad9": service = (URL(string: "https://dns.quad9.net/dns-query"), ["9.9.9.9", "149.112.112.112"])
        case "custom": service = (address(custom), [])
        default: service = (nil, [])
        }
        let context = NWParameters.PrivacyContext.default
        if let url = service.0 {
            let servers = service.1.map { NWEndpoint.hostPort(host: NWEndpoint.Host($0), port: 443) }
            context.requireEncryptedNameResolution(true, fallbackResolver: .https(url, serverAddresses: servers))
        } else {
            context.requireEncryptedNameResolution(false, fallbackResolver: nil)
        }
        context.flushCache()
    }
}

/// What has been moved, counted on the device.
@MainActor
final class StatsStore: ObservableObject {
    static let shared = StatsStore()

    @Published private(set) var statistics: Statistics
    /// Counted but not yet added up and written.
    private var pending = Traffic()
    private var written = Date.distantPast
    private let file: URL

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        file = support.appendingPathComponent("statistics.json")
        let saved = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Statistics.self, from: $0) }
        statistics = saved ?? Statistics(since: StatsStore.day(Date()))
    }

    nonisolated static func day(_ date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        return format.string(from: date)
    }

    func add(_ moved: Traffic) {
        pending = pending + moved
        if Date().timeIntervalSince(written) > 10 { flush() }
    }

    func flush() {
        guard !pending.isEmpty else { return }
        statistics.add(pending, on: StatsStore.day(Date()))
        pending = Traffic()
        written = Date()
        save()
    }

    func reset() {
        pending = Traffic()
        statistics = Statistics(since: StatsStore.day(Date()))
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(statistics) { try? data.write(to: file, options: .atomic) }
    }
}

struct StatisticsView: View {
    @ObservedObject var stats = StatsStore.shared
    @State private var resetting = false

    var body: some View {
        List {
            period("Today", from: StatsStore.day(Date()))
            period("Last 7 days", from: StatsStore.day(Date().addingTimeInterval(-6 * 86400)))
            period("Last 30 days", from: StatsStore.day(Date().addingTimeInterval(-29 * 86400)))
            Section {
                rows(stats.statistics.total)
            } header: {
                Text("Since \(stats.statistics.since)")
            }
            .listRowBackground(Brand.card)
            Button("Reset statistics", role: .destructive) { resetting = true }
                .listRowBackground(Brand.card)
        }
        .scrollContentBackground(.hidden)
        .background(Brand.background.ignoresSafeArea())
        .navigationTitle("Statistics")
        .onAppear { stats.flush() }
        .confirmationDialog("Start counting again?", isPresented: $resetting, titleVisibility: .visible) {
            Button("Reset statistics", role: .destructive) { stats.reset() }
        }
    }

    private func period(_ title: LocalizedStringKey, from day: String) -> some View {
        Section {
            rows(stats.statistics.since(day: day))
        } header: {
            Text(title)
        }
        .listRowBackground(Brand.card)
    }

    @ViewBuilder
    private func rows(_ traffic: Traffic) -> some View {
        row("Downloaded", traffic.downloaded)
        row("Uploaded", traffic.uploaded)
        if traffic.direct > 0 { row("Direct downloads", traffic.direct) }
    }

    private func row(_ title: LocalizedStringKey, _ bytes: Int64) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(formatBytes(bytes)).foregroundStyle(.secondary)
        }
    }
}
