import Darwin
import Foundation

struct CleanResult: Sendable {
    let id: String
    let freed: Int64
    /// nil = everything went.
    let problem: String?
}

struct Cleaner: Sendable {
    let matcher: Matcher
    init(matcher: Matcher = Matcher()) { self.matcher = matcher }

    /// Deletes for good, all items at the same time.
    func clean(_ items: [Item]) -> AsyncStream<CleanResult> {
        AsyncStream { continuation in
            Task.detached(priority: .userInitiated) {
                await withTaskGroup(of: Void.self) { group in
                    for item in items {
                        group.addTask { continuation.yield(await clean(item)) }
                    }
                }
                continuation.finish()
            }
        }
    }

    func clean(_ item: Item) async -> CleanResult {
        func result(_ freed: Int64, _ problem: String?) -> CleanResult {
            CleanResult(id: item.id, freed: freed, problem: problem)
        }
        guard item.canBeDeleted else { return result(0, "Only shown, never deleted") }
        if let reason = await Running.now().blocker(for: item, checkSimulators: true) { return result(0, reason) }
        if case .simctl(let arguments) = item.action {
            let run = await Simulators.simctl(arguments)
            return run.ok ? result(item.size, nil) : result(0, run.error.isEmpty ? "The tool failed" : run.error)
        }
        guard item.paths.allSatisfy({ matcher.verify($0, against: item.rule) }) else { return result(0, "Changed since the scan") }
        guard !item.paths.contains(where: Self.holdsMount) else { return result(0, "A disk is mounted inside it") }

        let before = await Sizer.size(of: item.paths)
        let failures = await withTaskGroup(of: Int.self) { group in
            for path in item.paths {
                group.addTask { item.rule.keepFolder ? await Self.empty(path) : await Self.remove(path) }
            }
            return await group.reduce(0, +)
        }
        guard failures > 0 else { return result(before, nil) }
        let left = await Sizer.size(of: item.paths)
        return result(max(0, before - left), failures == 1 ? "1 file is protected or in use"
                                                           : "\(failures) files are protected or in use")
    }

    private static func empty(_ folder: String) async -> Int {
        await withTaskGroup(of: Int.self) { group in
            for name in Matcher.names(in: folder) {
                group.addTask { await remove(folder + "/" + name) }
            }
            return await group.reduce(0, +)
        }
    }

    /// Removes as much as possible and returns how many entries stayed.
    private static func remove(_ path: String) async -> Int {
        if (try? FileManager.default.removeItem(atPath: path)) != nil { return 0 }
        var info = stat()
        guard lstat(path, &info) == 0 else { return 0 }
        guard info.st_mode & S_IFMT == S_IFDIR else { return 1 }
        let failures = await empty(path)
        if rmdir(path) == 0 { return 0 }
        return max(failures, 1)
    }

    static func holdsMount(_ path: String) -> Bool {
        var list: UnsafeMutablePointer<statfs>?
        let count = getmntinfo_r_np(&list, MNT_NOWAIT)
        guard count > 0, let list else { return true }
        defer { free(list) }
        return (0..<Int(count)).contains { index in
            let mount = withUnsafeBytes(of: list[index].f_mntonname) {
                String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
            }
            return mount == path || mount.hasPrefix(path + "/")
        }
    }
}

enum Shell {
    struct Output: Sendable { let ok: Bool; let data: Data; let error: String }

    static func run(_ arguments: [String]) async -> Output {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(filePath: arguments[0])
                process.arguments = Array(arguments.dropFirst())
                let out = Pipe()
                process.standardOutput = out
                // A second pipe could fill up and block while the first is read, so errors go to a file.
                let errorFile = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
                FileManager.default.createFile(atPath: errorFile.path, contents: nil)
                defer { try? FileManager.default.removeItem(at: errorFile) }
                process.standardError = try? FileHandle(forWritingTo: errorFile)
                do { try process.run() } catch {
                    continuation.resume(returning: Output(ok: false, data: Data(), error: error.localizedDescription))
                    return
                }
                let data = (try? out.fileHandleForReading.readToEnd()) ?? Data()
                process.waitUntilExit()
                let error = (try? String(contentsOf: errorFile, encoding: .utf8)) ?? ""
                continuation.resume(returning: Output(
                    ok: process.terminationStatus == 0, data: data,
                    error: error.split(separator: "\n").last.map(String.init) ?? ""))
            }
        }
    }
}
