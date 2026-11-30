// Runs the app's streaming server on the build machine, with a file that
// "arrives" while it is being read, as a download does.
import Foundation

final class Arrival: @unchecked Sendable {
    private let lock = NSLock()
    private var count: Int64 = 0

    var bytes: Int64 {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func add(_ more: Int64) {
        lock.lock()
        count += more
        lock.unlock()
    }
}

func check(_ passed: Bool, _ what: String) {
    print(passed ? "pass: \(what)" : "error: stream check failed: \(what)")
    if !passed { exit(1) }
}

// A check that never finishes has failed.
DispatchQueue.global().asyncAfter(deadline: .now() + 60) { check(false, "finished within a minute") }

let size = 3_000_000
let content = Data((0..<size).map { UInt8($0 % 251) })
let file = FileManager.default.temporaryDirectory.appendingPathComponent("stream check.mkv")
try content.write(to: file)

let arrived = Arrival()
let timer = DispatchSource.makeTimerSource(queue: .global())
timer.schedule(deadline: .now(), repeating: .milliseconds(50))
timer.setEventHandler { if arrived.bytes < Int64(size) { arrived.add(200_000) } }
timer.resume()

let server = StreamServer()
let source = StreamServer.Source(
    file: file,
    size: Int64(size),
    available: { offset, limit in min(max(min(arrived.bytes, Int64(size)) - offset, 0), limit) },
    wanted: { _ in }
)
guard let url = await server.address(of: source, key: "abc-0", name: "stream check.mkv") else {
    check(false, "the server starts")
    exit(1)
}
check(url.host == "127.0.0.1", "the address is on this device only")

func fetch(_ url: URL, _ range: String?) async throws -> (Data, Int) {
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
    if let range { request.setValue(range, forHTTPHeaderField: "Range") }
    let (body, response) = try await URLSession.shared.data(for: request)
    return (body, (response as? HTTPURLResponse)?.statusCode ?? 0)
}

let rest = try await fetch(url, "bytes=100-")
check(rest.1 == 206 && rest.0 == content.subdata(in: 100..<size), "a part that arrives late is waited for")
let middle = try await fetch(url, "bytes=5000-5999")
check(middle.1 == 206 && middle.0 == content.subdata(in: 5000..<6000), "a range is served exactly")
let whole = try await fetch(url, nil)
check(whole.1 == 200 && whole.0 == content, "the whole file is served")
let beyond = try await fetch(url, "bytes=\(size)-")
check(beyond.1 == 416, "a range outside the file is refused")
let wrong = URL(string: url.absoluteString.replacingOccurrences(of: url.pathComponents[1], with: "guess"))!
let refused = try await fetch(wrong, nil)
check(refused.1 == 404, "a wrong address is refused")
server.forget(prefix: "abc")
let removed = try await fetch(url, nil)
check(removed.1 == 404, "a removed download is no longer served")
exit(0)
