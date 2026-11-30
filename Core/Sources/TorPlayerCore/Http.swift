import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public let userAgent = "TorPlayer/0.1 (+https://github.com/sandeep1027/TorPlayer-iOS)"

public struct HttpResponse: Sendable {
    public let status: Int
    public let body: String
    /// Header names are in lower case.
    public let headers: [String: String]

    public init(status: Int, body: String, headers: [String: String] = [:]) {
        self.status = status
        self.body = body
        self.headers = headers
    }

    public var ok: Bool { (200...299).contains(status) }
}

public struct HttpError: LocalizedError, Sendable {
    public let status: Int
    public let message: String
    /// True when retrying cannot help (blocked, or a Retry-After past the cap).
    public let fatal: Bool

    public init(_ status: Int, _ message: String, fatal: Bool = false) {
        self.status = status
        self.message = message
        self.fatal = fatal
    }

    public var errorDescription: String? { message }
}

/// The small piece of HTTP the sources need.
public protocol HttpFetcher: Sendable {
    func get(_ url: String, headers: [String: String]) async throws -> HttpResponse
}

public struct URLSessionFetcher: HttpFetcher {
    private let session: URLSession

    public init() {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 25
        configuration.timeoutIntervalForResource = 35
        session = URLSession(configuration: configuration)
    }

    public func get(_ url: String, headers: [String: String]) async throws -> HttpResponse {
        guard let address = URL(string: url) else { throw HttpError(0, "Bad address: \(url)", fatal: true) }
        var request = URLRequest(url: address)
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw HttpError(0, "No response from \(url)") }
        var found: [String: String] = [:]
        for (name, value) in http.allHeaderFields {
            found[String(describing: name).lowercased()] = String(describing: value)
        }
        return HttpResponse(status: http.statusCode, body: String(decoding: data, as: UTF8.self), headers: found)
    }
}

/// Retries transient failures with exponential backoff and jitter. A Retry-After
/// longer than the cap is refused rather than slept through, so that one index
/// cannot hold a search up.
public struct RetryingHttpFetcher: HttpFetcher {
    private static let retryStatus: Set<Int> = [408, 425, 429, 500, 502, 503, 504]

    private let wrapped: HttpFetcher
    private let retries: Int
    private let baseMs: Int64
    private let capMs: Int64
    private let sleep: @Sendable (Int64) async throws -> Void

    public init(
        _ wrapped: HttpFetcher,
        retries: Int = 3,
        baseMs: Int64 = 500,
        capMs: Int64 = 20_000,
        sleep: @escaping @Sendable (Int64) async throws -> Void = {
            try await Task.sleep(nanoseconds: UInt64($0) * 1_000_000)
        }
    ) {
        self.wrapped = wrapped
        self.retries = retries
        self.baseMs = baseMs
        self.capMs = capMs
        self.sleep = sleep
    }

    public func get(_ url: String, headers: [String: String]) async throws -> HttpResponse {
        var attempt = 0
        while true {
            try Task.checkCancellation()
            var retryAfterMs: Int64 = 0
            do {
                let response = try await wrapped.get(url, headers: headers)
                guard Self.retryStatus.contains(response.status) else { return response }

                let server = (response.headers["server"] ?? "").lowercased()
                if response.status == 503 && (server.contains("ddos-guard") || server.contains("cloudflare")) {
                    throw HttpError(
                        response.status,
                        "Request to \(url) blocked by \(server) (HTTP \(response.status)).",
                        fatal: true
                    )
                }
                if attempt >= retries {
                    throw HttpError(
                        response.status,
                        "Request to \(url) failed after \(retries) retries (HTTP \(response.status)).",
                        fatal: true
                    )
                }
                if let seconds = parseRetryAfterSeconds(response.headers["retry-after"]) {
                    retryAfterMs = seconds > capMs / 1000 ? Int64.max : seconds * 1000
                    if retryAfterMs > capMs {
                        throw HttpError(
                            response.status,
                            "Request to \(url) was told to retry in \(seconds)s (HTTP \(response.status)).",
                            fatal: true
                        )
                    }
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as HttpError {
                if error.fatal { throw error }
                if error.status != 0 && !Self.retryStatus.contains(error.status) { throw error }
                if attempt >= retries { throw error }
            } catch {
                if attempt >= retries { throw error }
            }
            try await sleep(max(backoffDelay(attempt), retryAfterMs))
            attempt += 1
        }
    }

    private func backoffDelay(_ attempt: Int) -> Int64 {
        let exponential = min(capMs, baseMs * (1 << min(attempt, 20)))
        return exponential <= 0 ? 0 : Int64.random(in: 0...exponential)
    }
}

public func parseRetryAfterSeconds(_ value: String?) -> Int64? {
    guard let raw = value?.trimmingCharacters(in: .whitespaces), let seconds = Int64(raw), seconds >= 0 else {
        return nil
    }
    return seconds
}

private let hexDigits = Array("0123456789ABCDEF")

/// RFC 3986 percent-encoding for query keys and values.
public func percentEncode(_ input: String) -> String {
    var out = ""
    for byte in input.utf8 {
        switch byte {
        case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0x2D, 0x5F, 0x2E, 0x7E:
            out.unicodeScalars.append(UnicodeScalar(byte))
        default:
            out.append("%")
            out.append(hexDigits[Int(byte >> 4)])
            out.append(hexDigits[Int(byte & 0x0f)])
        }
    }
    return out
}

public func percentDecode(_ input: String) -> String {
    let bytes = Array(input.utf8)
    var out: [UInt8] = []
    var i = 0
    while i < bytes.count {
        if bytes[i] == UInt8(ascii: "%"), i + 2 < bytes.count,
           let high = hexValue(bytes[i + 1]), let low = hexValue(bytes[i + 2]) {
            out.append(high << 4 | low)
            i += 3
            continue
        }
        out.append(bytes[i] == UInt8(ascii: "+") ? UInt8(ascii: " ") : bytes[i])
        i += 1
    }
    return String(decoding: out, as: UTF8.self)
}

public func queryString(_ params: [(String, String)]) -> String {
    params.map { "\(percentEncode($0.0))=\(percentEncode($0.1))" }.joined(separator: "&")
}

private func hexValue(_ byte: UInt8) -> UInt8? {
    switch byte {
    case 0x30...0x39: return byte - 0x30
    case 0x61...0x66: return byte - 0x61 + 10
    case 0x41...0x46: return byte - 0x41 + 10
    default: return nil
    }
}
