import Foundation
import Network
import TorPlayerCore

/// Hands a file that is still downloading to the player, over HTTP and only to
/// this device. A request for a part that is not there yet waits for it.
final class StreamServer: @unchecked Sendable {
    struct Source {
        let file: URL
        let size: Int64
        /// Bytes on disk from an offset, up to a limit.
        let available: (Int64, Int64) -> Int64
        /// Says where the player is reading, so that this part comes first.
        let wanted: (Int64) -> Void
        var type = "application/octet-stream"
    }

    private final class Client {
        let connection: NWConnection
        var closed = false

        init(_ connection: NWConnection) {
            self.connection = connection
        }
    }

    // Everything below is used on this queue only.
    private let queue = DispatchQueue(label: "torplayer.stream")
    private var listener: NWListener?
    private var port: UInt16 = 0
    private var sources: [String: Source] = [:]
    /// The newest request for each source: the one that steers the download.
    private var newest: [String: Client] = [:]
    /// Where others reach this server: only this device unless sharing.
    private let host: String?
    /// Keeps other apps and devices from guessing the address.
    private let token = UUID().uuidString

    /// With [shareAt], the phone's address on the local network, other devices
    /// there that know the address can read the file too.
    init(shareAt: String? = nil) {
        host = shareAt
    }

    /// Closes the server and every connection to it.
    func stop() {
        queue.async {
            self.sources = [:]
            for client in self.newest.values { client.connection.cancel() }
            self.newest = [:]
            self.listener?.cancel()
            self.listener = nil
            self.port = 0
        }
    }

    /// The address of [source], or nil if the server cannot start.
    func address(of source: Source, key: String, name: String) async -> URL? {
        await withCheckedContinuation { continuation in
            queue.async {
                self.sources[key] = source
                self.listen { port in
                    var safe = CharacterSet.alphanumerics
                    safe.insert(charactersIn: "-._")
                    let file = name.addingPercentEncoding(withAllowedCharacters: safe) ?? "video"
                    let host = self.host ?? "127.0.0.1"
                    let url = port.flatMap { URL(string: "http://\(host):\($0)/\(self.token)/\(key)/\(file)") }
                    continuation.resume(returning: url)
                }
            }
        }
    }

    /// Stops serving every file of a torrent.
    func forget(prefix: String) {
        queue.async {
            for key in self.sources.keys where key.hasPrefix(prefix) {
                self.sources[key] = nil
                self.newest[key]?.connection.cancel()
                self.newest[key] = nil
            }
        }
    }

    private func listen(_ ready: @escaping (UInt16?) -> Void) {
        // iOS may have closed the listener while the app was away.
        if listener != nil, port != 0 {
            ready(port)
            return
        }
        listener?.cancel()
        listener = nil
        let parameters = NWParameters.tcp
        if host == nil {
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        }
        guard let made = try? NWListener(using: parameters) else {
            ready(nil)
            return
        }
        var answered = false
        made.stateUpdateHandler = { [weak self, weak made] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.port = made?.port?.rawValue ?? 0
                if !answered { ready(self.port == 0 ? nil : self.port) }
                answered = true
            case .failed, .cancelled:
                if self.listener === made {
                    self.listener = nil
                    self.port = 0
                }
                if !answered { ready(nil) }
                answered = true
            default:
                break
            }
        }
        made.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            let client = Client(connection)
            connection.stateUpdateHandler = { state in
                switch state {
                case .failed, .cancelled: client.closed = true
                default: break
                }
            }
            connection.start(queue: self.queue)
            self.receive(client, Data())
        }
        listener = made
        made.start(queue: queue)
    }

    private func receive(_ client: Client, _ sofar: Data) {
        client.connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) {
            [weak self] data, _, complete, error in
            guard let self else { return }
            var buffer = sofar
            if let data { buffer.append(data) }
            if let request = parseStreamRequest(buffer) {
                self.answer(client, request)
            } else if error == nil, !complete, buffer.count < 16384 {
                self.receive(client, buffer)
            } else {
                self.close(client)
            }
        }
    }

    private func answer(_ client: Client, _ request: StreamRequest) {
        let segments = request.segments
        guard segments.count >= 3, segments[0] == token, let source = sources[segments[1]],
              request.method == "GET" || request.method == "HEAD"
        else {
            send(client, Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)) {
                self.close(client)
            }
            return
        }
        let key = segments[1]
        let range = rangeAnswer(request.range, size: source.size)
        let headers = streamHeaders(range, size: source.size, type: source.type)
        let part: (start: Int64, end: Int64)?
        switch range {
        case .whole: part = (0, source.size - 1)
        case let .part(start, end): part = (start, end)
        case .unsatisfiable: part = nil
        }
        // Notice when the player hangs up, which it does on every jump.
        watch(client)
        if request.method == "GET", part != nil { newest[key] = client }
        send(client, headers) {
            if request.method == "GET", let part {
                self.pump(client, key, source, part.start, part.end)
            } else {
                self.close(client)
            }
        }
    }

    private func watch(_ client: Client) {
        client.connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) {
            [weak self] _, _, complete, error in
            guard let self else { return }
            if complete || error != nil {
                self.close(client)
            } else {
                self.watch(client)
            }
        }
    }

    private func pump(_ client: Client, _ key: String, _ source: Source, _ offset: Int64, _ end: Int64) {
        guard !client.closed, sources[key] != nil else {
            close(client)
            return
        }
        if offset > end {
            client.connection.send(
                content: nil, contentContext: .finalMessage, isComplete: true,
                completion: .contentProcessed { [weak self] _ in self?.close(client) }
            )
            return
        }
        if newest[key] === client { source.wanted(offset) }
        let ready = source.available(offset, min(end - offset + 1, 256 * 1024))
        var chunk = Data()
        if ready > 0, let file = try? FileHandle(forReadingFrom: source.file) {
            defer { try? file.close() }
            if (try? file.seek(toOffset: UInt64(offset))) != nil {
                chunk = (try? file.read(upToCount: Int(ready))) ?? Data()
            }
        }
        if chunk.isEmpty {
            queue.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.pump(client, key, source, offset, end)
            }
            return
        }
        let next = offset + Int64(chunk.count)
        send(client, chunk) { self.pump(client, key, source, next, end) }
    }

    private func send(_ client: Client, _ data: Data, then: @escaping () -> Void) {
        client.connection.send(content: data, completion: .contentProcessed { [weak self] error in
            if error != nil {
                self?.close(client)
            } else {
                then()
            }
        })
    }

    private func close(_ client: Client) {
        client.closed = true
        client.connection.cancel()
    }
}
