import Darwin
import Foundation
import Synchronization

/// Measures folders with one agent (a child task) per folder and no cap on how many there are.
/// Each agent reads its folder with getattrlistbulk, which returns names and sizes in one call.
enum Sizer {
    /// Allocated bytes, like `du`. Symlinks are not followed and mounted volumes are not entered.
    static func size(of path: String, agents: Counter? = nil) async -> Int64 {
        var info = stat()
        guard lstat(path, &info) == 0 else { return 0 }
        guard info.st_mode & S_IFMT == S_IFDIR else { return Int64(info.st_blocks) * 512 }
        return await folder(path, links: LinkSet(), agents: agents)
    }

    static func size(of paths: [String], agents: Counter? = nil) async -> Int64 {
        await withTaskGroup(of: Int64.self) { group in
            for path in paths { group.addTask { await size(of: path, agents: agents) } }
            return await group.reduce(0, +)
        }
    }

    private static func folder(_ path: String, links: LinkSet, agents: Counter?) async -> Int64 {
        if Task.isCancelled { return 0 }
        agents?.add()
        let (bytes, folders) = read(path, links: links)
        if folders.isEmpty { return bytes }
        return await withTaskGroup(of: Int64.self) { group in
            for name in folders {
                group.addTask { await folder(path + "/" + name, links: links, agents: agents) }
            }
            return await group.reduce(bytes, +)
        }
    }

    private static func read(_ path: String, links: LinkSet) -> (Int64, [String]) {
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return (0, []) }
        defer { close(fd) }

        var want = attrlist()
        want.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        want.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(bitPattern: ATTR_CMN_ERROR)
            | attrgroup_t(bitPattern: ATTR_CMN_NAME) | attrgroup_t(bitPattern: ATTR_CMN_OBJTYPE)
            | attrgroup_t(bitPattern: ATTR_CMN_FILEID)
        want.dirattr = attrgroup_t(bitPattern: ATTR_DIR_MOUNTSTATUS)
        want.fileattr = attrgroup_t(bitPattern: ATTR_FILE_LINKCOUNT) | attrgroup_t(bitPattern: ATTR_FILE_ALLOCSIZE)

        var bytes: Int64 = 0
        var folders: [String] = []
        let capacity = 128 * 1024
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: 16)
        defer { buffer.deallocate() }

        while true {
            let count = getattrlistbulk(fd, &want, buffer, capacity, 0)
            guard count > 0 else { break }
            var entry = UnsafeRawPointer(buffer)
            for _ in 0..<count {
                let length = Int(entry.loadUnaligned(as: UInt32.self))
                defer { entry += length }
                var at = entry + 4
                func next<T: BitwiseCopyable>(_ type: T.Type) -> T {
                    defer { at += MemoryLayout<T>.size }
                    return at.loadUnaligned(as: type)
                }
                let got = next(attribute_set_t.self)
                func has(_ group: attrgroup_t, _ bit: Int32) -> Bool { group & attrgroup_t(bitPattern: bit) != 0 }

                if has(got.commonattr, ATTR_CMN_ERROR), next(UInt32.self) != 0 { continue }
                guard has(got.commonattr, ATTR_CMN_NAME) else { continue }
                let nameBase = at
                let name = next(attrreference_t.self)
                let type = has(got.commonattr, ATTR_CMN_OBJTYPE) ? next(UInt32.self) : 0
                let fileID = has(got.commonattr, ATTR_CMN_FILEID) ? next(UInt64.self) : 0

                if type == VDIR.rawValue {
                    let mount = has(got.dirattr, ATTR_DIR_MOUNTSTATUS) ? next(UInt32.self) : 0
                    if mount & UInt32(DIR_MNTSTATUS_MNTPOINT) == 0 {
                        let start = nameBase + Int(name.attr_dataoffset)
                        folders.append(String(cString: start.assumingMemoryBound(to: CChar.self)))
                    }
                } else {
                    let linkCount = has(got.fileattr, ATTR_FILE_LINKCOUNT) ? next(UInt32.self) : 1
                    let size = has(got.fileattr, ATTR_FILE_ALLOCSIZE) ? next(Int64.self) : 0
                    if linkCount < 2 || links.insert(fileID) { bytes += size }
                }
            }
        }
        return (bytes, folders)
    }
}

/// Hard-linked files count once.
private final class LinkSet: Sendable {
    private let seen = Mutex<Set<UInt64>>([])
    func insert(_ id: UInt64) -> Bool { seen.withLock { $0.insert(id).inserted } }
}

final class Counter: Sendable {
    private let value = Atomic<Int>(0)
    init() {}
    func add() { value.add(1, ordering: .relaxed) }
    var count: Int { value.load(ordering: .relaxed) }
}
