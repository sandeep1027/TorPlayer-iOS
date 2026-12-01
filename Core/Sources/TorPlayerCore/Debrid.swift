import Foundation

// TorBox and Real-Debrid: services that fetch a torrent on their own servers
// and hand back ordinary web links.

public enum DebridProvider: String, CaseIterable, Identifiable, Sendable {
    case torbox, realDebrid

    public var id: String { rawValue }
    public var label: String { self == .torbox ? "TorBox" : "Real-Debrid" }
}

public struct DebridFile: Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let path: String
    public let bytes: Int64
}

public struct DebridTorrent: Equatable, Sendable {
    public let id: String
    public let name: String
    public let status: String
    /// 0 to 1.
    public let progress: Double
    public let files: [DebridFile]
    public let links: [String]
    public let ready: Bool
}

public struct DebridError: LocalizedError, Sendable {
    public let message: String
    public var errorDescription: String? { message }

    public init(_ message: String) { self.message = message }
}

private func json(_ body: String) -> JSONObject? { JSONObject(try? JSONObject.parse(body)) }

private func fraction(_ raw: String?, finished: Bool) -> Double {
    if finished { return 1 }
    let value = raw.flatMap { Double($0) } ?? 0
    return min(max(value > 1 ? value / 100 : value, 0), 1)
}

private func flag(_ object: JSONObject, _ key: String) -> Bool {
    (object.raw[key] as? Bool) == true
}

private func directLink(_ value: String?) throws -> String {
    guard let value, value.hasPrefix("https://") || value.hasPrefix("http://") else {
        throw DebridError("The provider returned no direct link.")
    }
    return value
}

public func parseTorBoxTorrent(_ item: [String: Any], id: String) -> DebridTorrent? {
    guard let found = JSONObject(item) else { return nil }
    let finished = flag(found, "download_finished")
    let status = found.string("download_state") ?? (finished ? "completed" : "unknown")
    let files = (found.objects("files") ?? []).enumerated().map { number, file -> DebridFile in
        let path = file.string("absolute_path") ?? file.string("name") ?? "file-\(number)"
        return DebridFile(
            id: file.string("id") ?? String(number),
            name: file.string("short_name") ?? path.components(separatedBy: "/").last ?? path,
            path: path,
            bytes: file.long("size") ?? 0
        )
    }
    return DebridTorrent(
        id: found.string("id") ?? id,
        name: found.string("name") ?? id,
        status: status,
        progress: fraction(found.string("progress"), finished: finished),
        files: files,
        links: [],
        ready: finished || flag(found, "download_present")
            || ["cached", "completed", "finished"].contains(status.lowercased())
    )
}

public func parseRealDebridTorrent(_ body: String, id: String) -> DebridTorrent? {
    guard let found = json(body) else { return nil }
    let files = (found.objects("files") ?? []).enumerated().map { number, file -> DebridFile in
        let path = file.string("path") ?? "file-\(number)"
        return DebridFile(
            id: file.string("id") ?? String(number),
            name: path.components(separatedBy: "/").last ?? path,
            path: String(path.drop { $0 == "/" }),
            bytes: file.long("bytes") ?? 0
        )
    }
    let status = found.string("status") ?? "unknown"
    let done = status.lowercased() == "downloaded"
    return DebridTorrent(
        id: found.string("id") ?? id,
        name: found.string("filename") ?? files.first?.name ?? id,
        status: status,
        progress: fraction(found.string("progress"), finished: done),
        files: files,
        links: (found.raw["links"] as? [String]) ?? [],
        ready: done
    )
}

public struct DebridClient: Sendable {
    public let provider: DebridProvider
    private let web: any WebClient
    private let token: String
    private let pause: @Sendable () async throws -> Void
    /// How often to ask before giving up: about two minutes.
    private let attempts = 60

    public init(
        provider: DebridProvider, token: String, web: any WebClient,
        pause: @escaping @Sendable () async throws -> Void = { try await Task.sleep(nanoseconds: 2_000_000_000) }
    ) {
        self.provider = provider
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        self.web = web
        self.pause = pause
    }

    private var base: String {
        provider == .torbox ? "https://api.torbox.app" : "https://api.real-debrid.com/rest/1.0"
    }

    private var headers: [String: String] {
        ["Authorization": "Bearer \(token)", "Accept": "application/json"]
    }

    private func send(
        _ path: String, method: String = "GET", form: [(String, String)]? = nil,
        multipart: [(String, String)]? = nil
    ) async throws -> HttpResponse {
        var all = headers
        var body: String?
        if let form {
            all["Content-Type"] = "application/x-www-form-urlencoded"
            body = queryString(form)
        }
        if let multipart {
            let boundary = "----TorPlayer\(UInt64.random(in: 0...UInt64.max))"
            all["Content-Type"] = "multipart/form-data; boundary=\(boundary)"
            body = multipart.map {
                "--\(boundary)\r\nContent-Disposition: form-data; name=\"\($0.0)\"\r\n\r\n\($0.1)\r\n"
            }.joined() + "--\(boundary)--\r\n"
        }
        return try await web.send(WebRequest(base + path, method: method, headers: all, body: body))
    }

    /// Checks an answer and returns its object.
    private func checked(_ response: HttpResponse, _ action: String) throws -> JSONObject {
        let found = json(response.body)
        let said = found?.string("detail") ?? found?.string("error")
        if !response.ok || (found?.raw["success"] as? Bool) == false {
            throw DebridError(said ?? "\(provider.label) \(action) failed (HTTP \(response.status)).")
        }
        guard let found else { throw DebridError("\(provider.label) sent an answer that could not be read.") }
        return found
    }

    /// A line about the account, to confirm that the token works.
    public func account() async throws -> String {
        if provider == .torbox {
            let found = try checked(await send("/v1/api/user/me"), "account")
            let data = found.object("data")
            return data?.string("email") ?? "TorBox account"
        }
        let found = try checked(await send("/user"), "account")
        return found.string("username") ?? "Real-Debrid account"
    }

    /// Adds a magnet link and waits until the files can be listed.
    public func resolve(
        _ magnet: String, cachedOnly: Bool = false,
        progress: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> DebridTorrent {
        if cachedOnly && provider == .realDebrid {
            guard try await isCached(magnet) else {
                throw DebridError("This torrent is not cached on Real-Debrid.")
            }
        }
        progress("Adding to \(provider.label)")
        let id = try await add(magnet, cachedOnly: cachedOnly)
        var last = "queued"
        for _ in 0..<attempts {
            let torrent = try await status(id)
            last = torrent.status
            progress("\(torrent.status) (\(Int(torrent.progress * 100))%)")
            if provider == .torbox {
                if torrent.ready { return torrent }
            } else {
                let state = torrent.status.lowercased()
                if state == "waiting_files_selection" || state == "downloaded" { return torrent }
                if ["magnet_error", "error", "virus", "dead"].contains(state) {
                    throw DebridError("Real-Debrid could not process this torrent (\(torrent.status)).")
                }
            }
            try await pause()
        }
        throw DebridError("\(provider.label) took too long (\(last)).")
    }

    /// A direct web link for one file of a resolved torrent.
    public func link(_ torrent: DebridTorrent, _ file: DebridFile) async throws -> String {
        if provider == .torbox {
            let query = queryString([
                ("token", token), ("torrent_id", torrent.id), ("file_id", file.id), ("redirect", "false"),
            ])
            let found = try checked(await send("/v1/api/torrents/requestdl?" + query), "download link")
            return try directLink(
                (found.raw["data"] as? String) ?? found.object("data")?.string("url")
                    ?? found.object("data")?.string("download")
            )
        }
        let chosen = try await send(
            "/torrents/selectFiles/\(torrent.id)", method: "POST", form: [("files", file.id)]
        )
        guard chosen.ok else { _ = try checked(chosen, "select files"); throw DebridError("Selection failed.") }
        for _ in 0..<attempts {
            let now = try await status(torrent.id)
            if now.ready {
                guard let hoster = now.links.first else { throw DebridError("Real-Debrid returned no link.") }
                let found = try checked(
                    await send("/unrestrict/link", method: "POST", form: [("link", hoster)]), "unrestrict"
                )
                return try directLink(found.string("download"))
            }
            if ["magnet_error", "error", "virus", "dead"].contains(now.status.lowercased()) {
                throw DebridError("Real-Debrid could not download this selection.")
            }
            try await pause()
        }
        throw DebridError("Real-Debrid took too long making the file ready.")
    }

    /// Whether Real-Debrid already holds the torrent.
    private func isCached(_ magnet: String) async throws -> Bool {
        guard let hash = parseMagnet(magnet)?.infoHash else { return false }
        let response = try await send("/torrents/instantAvailability/\(hash)")
        guard response.ok, let found = json(response.body) else { return false }
        let entry = found.raw.first { $0.key.lowercased() == hash }?.value
        return !((JSONObject(entry)?.raw["rd"] as? [Any]) ?? []).isEmpty
    }

    private func add(_ magnet: String, cachedOnly: Bool) async throws -> String {
        if provider == .realDebrid {
            let found = try checked(
                await send("/torrents/addMagnet", method: "POST", form: [("magnet", magnet)]), "add magnet"
            )
            guard let id = found.string("id") else { throw DebridError("Real-Debrid returned no torrent id.") }
            return id
        }
        let found = try checked(
            await send("/v1/api/torrents/createtorrent", method: "POST", multipart: [
                ("magnet", magnet), ("seed", "3"), ("allow_zip", "false"), ("as_queued", "false"),
                ("add_only_if_cached", cachedOnly ? "true" : "false"),
            ]),
            "add torrent"
        )
        guard let id = found.object("data")?.string("torrent_id") else {
            throw DebridError(found.object("data")?.string("detail") ?? "TorBox queued this torrent. Try later.")
        }
        return id
    }

    private func status(_ id: String) async throws -> DebridTorrent {
        if provider == .realDebrid {
            let response = try await send("/torrents/info/\(id)")
            _ = try checked(response, "torrent status")
            guard let torrent = parseRealDebridTorrent(response.body, id: id) else {
                throw DebridError("Real-Debrid returned no torrent status.")
            }
            return torrent
        }
        let query = queryString([("id", id), ("bypass_cache", "true")])
        let found = try checked(await send("/v1/api/torrents/mylist?" + query), "torrent status")
        let item = (found.raw["data"] as? [String: Any])
            ?? (found.raw["data"] as? [Any])?.first as? [String: Any]
        guard let item, let torrent = parseTorBoxTorrent(item, id: id) else {
            throw DebridError("TorBox returned no torrent status.")
        }
        return torrent
    }
}
