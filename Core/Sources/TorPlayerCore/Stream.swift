import Foundation

// The little of HTTP that a player needs to read a file from the app itself.

public struct StreamRequest: Equatable, Sendable {
    public let method: String
    public let segments: [String]
    public let range: String?
}

/// The request held in [data], or nil while its headers are still arriving.
public func parseStreamRequest(_ data: Data) -> StreamRequest? {
    let text = String(decoding: data, as: UTF8.self)
    guard let end = text.range(of: "\r\n\r\n") else { return nil }
    let lines = String(text[..<end.lowerBound]).components(separatedBy: "\r\n")
    let parts = (lines.first ?? "").split(separator: " ")
    guard parts.count >= 2 else { return nil }
    let path = parts[1].split(separator: "?", maxSplits: 1).first.map(String.init) ?? ""
    var range: String?
    for line in lines.dropFirst() {
        guard let colon = line.firstIndex(of: ":") else { continue }
        if line[..<colon].lowercased() == "range" {
            range = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
    }
    return StreamRequest(
        method: parts[0].uppercased(),
        segments: path.split(separator: "/").map(String.init),
        range: range
    )
}

public enum RangeAnswer: Equatable, Sendable {
    case whole
    /// Both ends included.
    case part(Int64, Int64)
    case unsatisfiable
}

/// What a Range header asks of a file of [size] bytes. One that cannot be
/// understood is ignored, as HTTP allows.
public func rangeAnswer(_ header: String?, size: Int64) -> RangeAnswer {
    guard let header, header.lowercased().hasPrefix("bytes=") else { return .whole }
    // Of several ranges only the first is served.
    let first = header.dropFirst(6).split(separator: ",").first ?? ""
    let ends = first.split(separator: "-", omittingEmptySubsequences: false)
        .map { $0.trimmingCharacters(in: .whitespaces) }
    guard ends.count == 2 else { return .whole }
    if ends[0].isEmpty {
        // The last so many bytes.
        guard let count = Int64(ends[1]) else { return .whole }
        guard count > 0, size > 0 else { return .unsatisfiable }
        return .part(max(size - count, 0), size - 1)
    }
    guard let start = Int64(ends[0]), start >= 0 else { return .whole }
    var end = size - 1
    if !ends[1].isEmpty {
        guard let wanted = Int64(ends[1]), wanted >= start else { return .whole }
        end = min(wanted, size - 1)
    }
    return start < size ? .part(start, end) : .unsatisfiable
}

/// The status line and headers for an answer to [answer].
public func streamHeaders(_ answer: RangeAnswer, size: Int64, type: String) -> Data {
    var lines: [String]
    switch answer {
    case .whole:
        lines = ["HTTP/1.1 200 OK", "Content-Length: \(size)"]
    case let .part(start, end):
        lines = [
            "HTTP/1.1 206 Partial Content",
            "Content-Length: \(end - start + 1)",
            "Content-Range: bytes \(start)-\(end)/\(size)",
        ]
    case .unsatisfiable:
        lines = ["HTTP/1.1 416 Range Not Satisfiable", "Content-Length: 0", "Content-Range: bytes */\(size)"]
    }
    lines += ["Content-Type: \(type)", "Accept-Ranges: bytes", "Connection: close"]
    return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
}
