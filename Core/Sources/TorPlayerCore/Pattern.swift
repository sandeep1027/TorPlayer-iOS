import Foundation

/// A small wrapper over NSRegularExpression, which behaves the same on Linux and iOS.
struct Pattern: @unchecked Sendable {
    struct Match {
        /// Group 0 is the whole match; a group that took no part is empty.
        let groups: [String]
        let range: Range<String.Index>
    }

    private let regex: NSRegularExpression

    init(_ pattern: String, ignoreCase: Bool = false, dotAll: Bool = false) {
        var options: NSRegularExpression.Options = []
        if ignoreCase { options.insert(.caseInsensitive) }
        if dotAll { options.insert(.dotMatchesLineSeparators) }
        // Every pattern is a constant in this package, so a mistake shows up in the tests.
        regex = try! NSRegularExpression(pattern: pattern, options: options)
    }

    func first(in text: String) -> Match? {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
            .flatMap { convert($0, text) }
    }

    func all(in text: String) -> [Match] {
        regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .compactMap { convert($0, text) }
    }

    func matches(_ text: String) -> Bool { first(in: text) != nil }

    func replacing(_ text: String, with replacement: String) -> String {
        regex.stringByReplacingMatches(
            in: text,
            range: NSRange(text.startIndex..., in: text),
            withTemplate: NSRegularExpression.escapedTemplate(for: replacement)
        )
    }

    func split(_ text: String) -> [String] {
        var parts: [String] = []
        var start = text.startIndex
        for match in all(in: text) {
            parts.append(String(text[start..<match.range.lowerBound]))
            start = match.range.upperBound
        }
        parts.append(String(text[start...]))
        return parts.filter { !$0.isEmpty }
    }

    private func convert(_ result: NSTextCheckingResult, _ text: String) -> Match? {
        guard let whole = Range(result.range, in: text) else { return nil }
        let groups = (0..<result.numberOfRanges).map { index -> String in
            guard let range = Range(result.range(at: index), in: text) else { return "" }
            return String(text[range])
        }
        return Match(groups: groups, range: whole)
    }
}

extension Array {
    /// Sorted so that items which compare as equal keep the order they came in.
    func stableSorted(by areInOrder: (Element, Element) -> Bool) -> [Element] {
        enumerated()
            .sorted { a, b in
                if areInOrder(a.element, b.element) { return true }
                if areInOrder(b.element, a.element) { return false }
                return a.offset < b.offset
            }
            .map { $0.element }
    }
}
