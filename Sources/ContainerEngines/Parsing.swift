import Foundation

enum Parsing {
    /// Reads the dates Go programs print: RFC 3339 (`2026-09-01T09:30:00.98Z`)
    /// and `time.String()` (`2026-08-01 08:00:00.12 +0000 UTC`). Go's zero date
    /// means "never" and gives `nil`, like anything else not understood.
    static func date(_ text: String?) -> Date? {
        guard let text, text.count >= 19, !text.hasPrefix("0001-") else { return nil }
        let clock = String(text.prefix(19)).replacingOccurrences(of: " ", with: "T")
        guard let date = try? Date(clock + "Z", strategy: .iso8601) else { return nil }
        let zone = text.dropFirst(19).drop { $0 == "." || $0.isNumber }.drop { $0 == " " }
        if zone.hasPrefix("Z") { return date }
        guard let sign = zone.first, sign == "+" || sign == "-" else { return nil }
        let digits = zone.dropFirst().prefix { $0.isNumber || $0 == ":" }.filter(\.isNumber)
        guard digits.count == 4, let hours = Int(digits.prefix(2)), let minutes = Int(digits.suffix(2)) else { return nil }
        let offset = Double(hours * 3600 + minutes * 60)
        return date.addingTimeInterval(sign == "+" ? -offset : offset)
    }

    /// Reads Docker's rounded sizes, such as `1.23MB`; `nil` for `N/A`.
    static func size(_ text: String) -> Int64? {
        let number = text.prefix { $0.isNumber || $0 == "." }
        let units = ["B": 1.0, "kB": 1e3, "MB": 1e6, "GB": 1e9, "TB": 1e12, "PB": 1e15]
        guard let value = Double(number), let unit = units[text.dropFirst(number.count).trimmingCharacters(in: .whitespaces)]
        else { return nil }
        return Int64((value * unit).rounded())
    }

    /// An image ID without its `sha256:`, which only some commands print.
    static func digest(_ id: String) -> String {
        id.hasPrefix("sha256:") ? String(id.dropFirst(7)) : id
    }

    /// The name of the file that holds a digest's content, or `nil` when it isn't
    /// a plain SHA-256. Manifests come from whoever built the image, so a digest
    /// must never be able to name a path elsewhere.
    static func fileName(ofDigest digest: String) -> String? {
        let name = Self.digest(digest)
        let isHash = name.utf8.count == 64 && name.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }
        return isHash ? name : nil
    }
}
