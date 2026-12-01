import Foundation

// Newer versions of the app, how a picture fills the screen, and handing a
// video to another player.

/// A published version of the app.
public struct Release: Equatable, Sendable {
    public let version: String
    public let notes: String
    /// The `.ipa` to download.
    public let file: String
    public let name: String
    public let size: Int64
    /// In lower case hexadecimal, if GitHub gave one.
    public let sha256: String?
}

/// Reads GitHub's answer about the latest release. Nil if it has no `.ipa` on
/// GitHub's own address.
public func parseRelease(_ body: String) -> Release? {
    guard let found = JSONObject(try? JSONObject.parse(body)), let tag = found.string("tag_name") else {
        return nil
    }
    for asset in found.objects("assets") ?? [] {
        guard let name = asset.string("name"), name.lowercased().hasSuffix(".ipa"),
              let file = asset.string("browser_download_url"), file.hasPrefix("https://github.com/")
        else { continue }
        let digest = asset.string("digest").flatMap {
            $0.hasPrefix("sha256:") ? String($0.dropFirst(7)).lowercased() : nil
        }
        return Release(
            version: tag.hasPrefix("v") ? String(tag.dropFirst()) : tag,
            notes: found.string("body") ?? "",
            file: file,
            name: name.replacingOccurrences(of: "/", with: "_"),
            size: asset.long("size") ?? 0,
            sha256: digest
        )
    }
    return nil
}

/// Compares versions such as "1.10.1" number by number.
public func isNewer(_ version: String, than current: String) -> Bool {
    func numbers(_ text: String) -> [Int] {
        text.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
    }
    var a = numbers(version)
    var b = numbers(current)
    while a.count < b.count { a.append(0) }
    while b.count < a.count { b.append(0) }
    return b.lexicographicallyPrecedes(a)
}

/// How the picture fills the screen.
public enum PictureFit: String, CaseIterable, Identifiable, Sendable {
    case fit, fill, stretch, wide, standard

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .fit: return "Fit"
        case .fill: return "Fill, cutting the edges"
        case .stretch: return "Stretch"
        case .wide: return "16:9"
        case .standard: return "4:3"
        }
    }

    /// The shape to force on the picture and the shape to cut it to, as "w:h"
    /// for a screen of this size.
    public func geometry(width: Int, height: Int) -> (aspect: String?, crop: String?) {
        let screen = width > 0 && height > 0 ? "\(width):\(height)" : nil
        switch self {
        case .fit: return (nil, nil)
        case .fill: return (nil, screen)
        case .stretch: return (screen, nil)
        case .wide: return ("16:9", nil)
        case .standard: return ("4:3", nil)
        }
    }
}

/// The link that asks another player to play a web address. Nil for a choice
/// that has no such link.
public func externalPlayerLink(_ player: String, video: String) -> String? {
    guard video.hasPrefix("http://") || video.hasPrefix("https://") else { return nil }
    switch player {
    case "vlc": return "vlc-x-callback://x-callback-url/stream?url=" + percentEncode(video)
    case "infuse": return "infuse://x-callback-url/play?url=" + percentEncode(video)
    default: return nil
    }
}
