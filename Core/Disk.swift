import Foundation

enum Disk {
    /// Opening the privacy database works only with Full Disk Access, and never shows a prompt.
    static let privacyDatabase = "/Library/Application Support/com.apple.TCC/TCC.db"

    static var hasFullAccess: Bool {
        let fd = open(privacyDatabase, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return false }
        close(fd)
        return true
    }

    static func id(of path: String) -> dev_t? {
        var info = stat()
        return lstat(path, &info) == 0 ? info.st_dev : nil
    }

    static func startupSpace() -> (free: Int64, total: Int64) {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
        let values = try? URL(filePath: NSHomeDirectory()).resourceValues(forKeys: keys)
        return (values?.volumeAvailableCapacityForImportantUsage ?? 0, Int64(values?.volumeTotalCapacity ?? 0))
    }
}
