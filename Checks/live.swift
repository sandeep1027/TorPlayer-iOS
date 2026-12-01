// Downloads a video with the app's engine from a seeder on this machine, serves
// it with the app's server and has VLC play it while it arrives.
//
// usage: live <magnet> <work folder> <VLC program> <start second>
import Foundation

final class Log: @unchecked Sendable {
    private let lock = NSLock()
    private let began = Date()
    private var last: Int64 = -1

    func say(_ text: String) {
        print(String(format: "[%6.1f] ", Date().timeIntervalSince(began)) + text)
        fflush(stdout)
    }

    /// Reports where the player reads, when that jumps.
    func asked(_ offset: Int64, _ size: Int64) {
        lock.lock()
        defer { lock.unlock() }
        if last < 0 || offset < last || offset > last + 4_000_000 {
            say("player reads from byte \(offset) (\(offset * 100 / max(size, 1))%)")
        }
        last = offset
        if Date().timeIntervalSince(reported) > 3 {
            reported = Date()
            say("player is at \(offset * 100 / max(size, 1))%")
        }
    }

    /// Reports how long the player had to wait for data.
    func answered(_ offset: Int64, _ ready: Int64) {
        lock.lock()
        defer { lock.unlock() }
        if ready <= 0 {
            if waitingSince == nil { waitingSince = Date() }
        } else if let since = waitingSince {
            waitingSince = nil
            let waited = Date().timeIntervalSince(since)
            if waited > 1 { say(String(format: "waited %.1f s for byte %lld", waited, offset)) }
        }
    }

    private var reported = Date.distantPast
    private var waitingSince: Date?
}

let arguments = CommandLine.arguments
let magnet = arguments[1]
let work = arguments[2]
let program = arguments[3]
let startAt = Int(arguments[4]) ?? 0
/// The only network interface the engine may use; empty means any.
let interface = arguments.count > 5 ? arguments[5] : ""
let log = Log()

let folder = work + "/downloads"
let resume = work + "/resume"
for path in [folder, resume] {
    try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
}

guard let session = tp_create(folder, resume, interface) else { fatalError("no engine") }
let key = String(magnet.components(separatedBy: "btih:")[1].prefix(40)).lowercased()
var reason = [CChar](repeating: 0, count: 256)
guard tp_add(session, key, magnet, 0, &reason, 256) == 1 else { fatalError(String(cString: reason)) }

var waited = 0
while tp_file_count(session, key) == 0 {
    tp_pump(session)
    try await Task.sleep(nanoseconds: 200_000_000)
    waited += 1
    if waited > 150 {
        log.say("error: no file list after 30 seconds")
        exit(1)
    }
}
var file = TPFile()
_ = tp_file(session, key, 0, &file)
let path = withUnsafeBytes(of: file.path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
let size = file.size
log.say("file list arrived: \(path), \(size) bytes")

tp_stream(session, key, 0, 0)
let server = StreamServer()
let source = StreamServer.Source(
    file: URL(fileURLWithPath: folder + "/" + path),
    size: size,
    available: { offset, limit in
        let ready = tp_available(session, key, 0, offset, limit)
        log.answered(offset, ready)
        return ready
    },
    wanted: { offset in
        log.asked(offset, size)
        tp_stream(session, key, 0, offset)
    }
)
guard let url = await server.address(of: source, key: "\(key)-0", name: path) else { fatalError("no server") }

// The same options as the app gives its player.
let player = Process()
player.executableURL = URL(fileURLWithPath: program)
var options = [
    "-I", "dummy", "--vout=vdummy", "--aout=adummy", "--play-and-exit", "--no-video-title-show",
    "--network-caching=3000", "--http-reconnect", "-vv",
    "--start-time=\(startAt)", "--stop-time=\(startAt + 15)", url.absoluteString,
]
if startAt == 0 { options.removeAll { $0.hasPrefix("--start-time") } }
player.arguments = options
let output = URL(fileURLWithPath: work + "/vlc-\(startAt).log")
FileManager.default.createFile(atPath: output.path, contents: nil)
let handle = try FileHandle(forWritingTo: output)
player.standardOutput = handle
player.standardError = handle
try player.run()
log.say("VLC started at second \(startAt)")

let began = Date()
var seconds = 0
while player.isRunning {
    tp_pump(session)
    try await Task.sleep(nanoseconds: 1_000_000_000)
    seconds += 1
    var status = TPStatus()
    _ = tp_status(session, key, &status)
    if seconds % 5 == 0 { log.say("downloaded \(Int(status.progress * 100))% at \(status.downloadRate / 1000) kB/s") }
    // Starting up and 15 seconds of film; more means the player kept waiting.
    if Date().timeIntervalSince(began) > 35 { break }
}
let took = Date().timeIntervalSince(began)
var status = TPStatus()
_ = tp_status(session, key, &status)
if player.isRunning {
    player.terminate()
    log.say("error: VLC did not play 15 seconds from \(startAt)s within \(Int(took)) seconds")
    exit(1)
}
// 15 seconds of video cannot be played much faster than that.
if took < 12 {
    log.say("error: VLC gave up after \(took) seconds")
    exit(1)
}
log.say("pass: played from \(startAt)s in \(Int(took)) seconds, \(Int(status.progress * 100))% downloaded")
exit(0)
