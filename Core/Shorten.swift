import Foundation

/// Shorter versions of a text, longest first, for places where the whole text does not fit.
enum Shorten {
    /// "Device symbols: iPhone14,5 27.2.1" → "iPhone14,5 27.2.1". The group above already says the rest.
    static func title(_ title: String) -> [String] {
        guard let colon = title.range(of: ": ") else { return [] }
        return [String(title[colon.upperBound...])]
    }

    /// "1D27523B-6C19-4647-8CBD-0C9A4DE77147.mov" → "1D27523B….mov". Random letters say nothing more.
    static func fileName(_ name: String) -> [String] {
        guard let match = name.wholeMatch(of: /([0-9A-Fa-f]{8})(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}(.*)/) else { return [] }
        return ["\(match.1)…\(match.2)"]
    }

    /// "~/Library/A/B/C" → "~/…/A/B/C", "~/…/B/C", "~/…/C": the end says the most.
    static func path(_ path: String) -> [String] {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count > 3 else { return [] }
        return (2..<parts.count).map { parts[0] + "/…/" + parts[$0...].joined(separator: "/") }
    }

    /// Where an item is, longest first. Several places: the folder they share, and how many there are.
    static func places(_ paths: [String]) -> [String] {
        guard let first = paths.first else { return [] }
        var place = first
        var count = ""
        if paths.count > 1 {
            var shared = (first as NSString).pathComponents.dropLast()
            for path in paths {
                shared = zip(shared, (path as NSString).pathComponents.dropLast()).prefix { $0 == $1 }.map(\.0)[...]
            }
            place = NSString.path(withComponents: Array(shared))
            count = " (\(paths.count) places)"
        }
        let short = (place as NSString).abbreviatingWithTildeInPath
        return ([short] + path(short)).map { $0 + count }
    }

    /// "a, b, c" → "a, b and 1 more", "a and 2 more".
    static func list(_ names: [String], separator: String = ", ") -> [String] {
        guard names.count > 1 else { return [] }
        return (1..<names.count).reversed().map {
            names.prefix($0).joined(separator: separator) + " and \(names.count - $0) more"
        }
    }
}
