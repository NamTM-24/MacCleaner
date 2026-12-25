import Darwin
import Foundation

/// Looks inside an item without changing anything.
enum Preview {
    struct Entry: Sendable, Identifiable {
        let path: String
        let isFolder: Bool
        let size: Int64
        let modified: Date

        var id: String { path }
        var name: String { (path as NSString).lastPathComponent }
    }

    enum Content: Sendable, Equatable {
        case text(String, isWhole: Bool)
        case binary
        case unreadable
    }

    /// The largest entries of a folder, or of several paths taken together, and how many there are in all.
    static func entries(of paths: [String], limit: Int = 30) async -> (largest: [Entry], total: Int) {
        let all = paths.count == 1 ? Matcher.names(in: paths[0]).map { paths[0] + "/" + $0 } : paths
        let entries = await withTaskGroup(of: Entry?.self) { group in
            for path in all { group.addTask { await entry(path) } }
            return await group.reduce(into: [Entry]()) { if let entry = $1 { $0.append(entry) } }
        }
        let sorted = entries.sorted { ($0.size, $1.path) > ($1.size, $0.path) }
        return (Array(sorted.prefix(limit)), sorted.count)
    }

    private static func entry(_ path: String) async -> Entry? {
        var info = stat()
        guard Matcher.isPlain(path), lstat(path, &info) == 0 else { return nil }
        return Entry(path: path, isFolder: info.st_mode & S_IFMT == S_IFDIR, size: await Sizer.size(of: path),
                     modified: Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec)))
    }

    /// The first lines of a file. Only the start is read, however large the file is.
    static func content(of path: String, lines limit: Int = 20) -> Content {
        // A pipe or a link swapped in for the file must neither block nor lead elsewhere.
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return .unreadable }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return .unreadable }

        var bytes = [UInt8](repeating: 0, count: 16 * 1024)
        let count = read(fd, &bytes, bytes.count)
        guard count >= 0 else { return .unreadable }
        bytes.removeLast(bytes.count - count)
        let isAll = Int64(count) == info.st_size
        guard !bytes.contains(0), let text = decode(bytes, isAll: isAll) else { return .binary }

        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let shown = lines.prefix(limit).map { $0.count > 300 ? $0.prefix(300) + "…" : $0 }
        let isWhole = isAll && lines.count <= limit && !lines.contains { $0.count > 300 }
        return .text(shown.joined(separator: "\n"), isWhole: isWhole)
    }

    /// Type identifier of a picture or video, from the first bytes.
    static func mediaType(of path: String) -> String? {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var bytes = [UInt8](repeating: 0, count: 12)
        guard read(fd, &bytes, 12) == 12 else { return nil }
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "public.png" }
        if bytes.starts(with: [0xFF, 0xD8, 0xFF]) { return "public.jpeg" }
        guard bytes[4..<8].elementsEqual("ftyp".utf8) else { return nil }
        switch String(decoding: bytes[8..<12], as: UTF8.self) {
        case "qt  ": return "com.apple.quicktime-movie"
        case "heic", "heix", "mif1": return "public.heic"
        default: return "public.mpeg-4"
        }
    }

    /// Reading only the start can cut the last character in two.
    private static func decode(_ bytes: [UInt8], isAll: Bool) -> String? {
        for cut in 0...(isAll ? 0 : min(3, bytes.count)) {
            if let text = String(validating: bytes.dropLast(cut), as: UTF8.self) { return text }
        }
        return nil
    }
}
