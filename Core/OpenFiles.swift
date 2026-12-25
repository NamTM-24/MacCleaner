import Darwin
import Foundation

/// Which programs have files open, so that an app is noticed whatever it calls its folders.
struct OpenFiles: Sendable {
    /// Every open file and all folders above it → the programs (paths) that have it open.
    private var programs: [String: Set<String>] = [:]

    init(_ files: [(path: String, program: String)] = []) {
        for file in files {
            for index in file.path.indices.dropFirst() where file.path[index] == "/" {
                programs[String(file.path[..<index]), default: []].insert(file.program)
            }
            programs[file.path, default: []].insert(file.program)
        }
    }

    func programs(using paths: [String]) -> [String] {
        paths.reduce(into: Set<String>()) { $0.formUnion(programs[$1] ?? []) }.sorted()
    }

    /// Only the user's own programs can be read. macOS's services keep caches open all the time and cope without them.
    static func now(home: String = NSHomeDirectory()) -> OpenFiles {
        var ids = [pid_t](repeating: 0, count: 8192)
        let count = proc_listallpids(&ids, Int32(ids.count * MemoryLayout<pid_t>.stride))
        var files: [(path: String, program: String)] = []
        for id in ids.prefix(Int(max(0, count))) where id != getpid() {
            let program = programPath(id)
            guard !program.isEmpty, !["/System/", "/usr/libexec/", "/usr/sbin/"].contains(where: program.hasPrefix) else { continue }
            for path in paths(openIn: id) where path.hasPrefix(home + "/") || path.hasPrefix("/private/var/") {
                files.append((path, program))
            }
        }
        return OpenFiles(files)
    }

    private static func programPath(_ id: pid_t) -> String {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(id, &buffer, UInt32(buffer.count))
        return String(decoding: buffer.prefix(Int(max(0, length))), as: UTF8.self)
    }

    private static func paths(openIn id: pid_t) -> [String] {
        let stride = MemoryLayout<proc_fdinfo>.stride
        let needed = proc_pidinfo(id, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return [] }
        // More can be opened in between.
        var list = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride + 16)
        let got = proc_pidinfo(id, PROC_PIDLISTFDS, 0, &list, Int32(list.count * stride))
        return list.prefix(Int(max(0, got)) / stride).compactMap { file in
            guard file.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) else { return nil }
            var info = vnode_fdinfowithpath()
            guard proc_pidfdinfo(id, file.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, Int32(MemoryLayout<vnode_fdinfowithpath>.size)) > 0
            else { return nil }
            return withUnsafeBytes(of: info.pvip.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        }
    }
}
