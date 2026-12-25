import Foundation

struct Scanner: Sendable {
    let matcher: Matcher
    let rules: [Rule]
    let includeSimulators: Bool
    /// Smaller items are noise in the list.
    let minimumSize: Int64
    /// Apps whose own folders are looked up by name.
    let apps: @Sendable () async -> [InstalledApp]

    init(matcher: Matcher = Matcher(), rules: [Rule] = Catalog.rules,
                includeSimulators: Bool = true, minimumSize: Int64 = 10_000_000,
                apps: @escaping @Sendable () async -> [InstalledApp] = InstalledApp.all) {
        self.matcher = matcher
        self.rules = rules
        self.includeSimulators = includeSimulators
        self.minimumSize = minimumSize
        self.apps = apps
    }

    /// Every item starts at once; each arrives as soon as it is measured.
    func scan(agents: Counter) -> AsyncStream<Item> {
        AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                await withTaskGroup(of: Void.self) { group in
                    let known = candidates()
                    for item in known {
                        group.addTask {
                            var item = item
                            item.size = await Sizer.size(of: item.paths, agents: agents)
                            if item.size >= minimumSize, !Task.isCancelled { continuation.yield(item) }
                        }
                    }
                    group.addTask {
                        let folders = AppFolders.find(for: await apps(), home: matcher.home)
                        await withTaskGroup(of: Void.self) { group in
                            for app in folders {
                                group.addTask {
                                    for item in await items(of: app, besides: known.flatMap(\.paths), agents: agents) where !Task.isCancelled {
                                        continuation.yield(item)
                                    }
                                }
                            }
                        }
                    }
                    if includeSimulators {
                        group.addTask {
                            await Simulators.find(matcher: matcher, agents: agents) { item in
                                if item.size >= minimumSize, !Task.isCancelled { continuation.yield(item) }
                            }
                        }
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// What the rules did not list of one app: folders named like a cache, and the rest of its data, which is only shown.
    func items(of app: AppFolders, besides known: [String], agents: Counter) async -> [Item] {
        var items: [Item] = []
        var listed = known.filter { path in app.folders.contains { path == $0 || path.hasPrefix($0 + "/") } }
        if let rule = app.cacheRule {
            for var item in candidates(of: [rule], besides: known) {
                listed += item.paths
                // The rule names whole paths, so it cannot tell the app.
                item.owner = app.app
                item.size = await Sizer.size(of: item.paths, agents: agents)
                if item.size >= minimumSize { items.append(item) }
            }
        }
        var data = app.dataItem
        data.paths.removeAll { path in known.contains { path == $0 || path.hasPrefix($0 + "/") } }
        data.size = await Sizer.size(of: data.paths, agents: agents) - Sizer.size(of: listed, agents: agents)
        // Every app has some; only much of it is worth a row.
        if data.size >= 10 * minimumSize { items.append(data) }
        return items
    }

    /// Rules are in order of precedence: a path taken by one rule (or a parent or child of it)
    /// is not listed again by a later one, so nothing is counted twice.
    func candidates(of rules: [Rule]? = nil, besides known: [String] = []) -> [Item] {
        var taken = Set(known)
        var parents = Set(known.flatMap(Self.ancestors))
        var items: [Item] = []
        var positions: [String: Int] = [:]
        let fullAccess = Disk.hasFullAccess
        for rule in rules ?? self.rules where fullAccess || !rule.needsFullDiskAccess {
            for path in matcher.paths(for: rule) {
                let above = Self.ancestors(of: path)
                if taken.contains(path) || parents.contains(path) || above.contains(where: taken.contains) { continue }
                taken.insert(path)
                parents.formUnion(above)
                let owner = matcher.owner(of: path, by: rule)
                let name = (owner ?? "").replacing(/-[a-z]{28}$/, with: "")
                let title = rule.title.replacingOccurrences(of: "$1", with: name)
                    .replacingOccurrences(of: "$name", with: (path as NSString).lastPathComponent)
                let id = rule.id + "/" + title
                if let position = positions[id] {
                    items[position].paths.append(path)
                } else {
                    positions[id] = items.count
                    items.append(Item(id: id, rule: rule, title: title, paths: [path], owner: owner))
                }
            }
        }
        return items
    }

    private static func ancestors(of path: String) -> [String] {
        var result: [String] = []
        var current = (path as NSString).deletingLastPathComponent
        while current.count > 1 {
            result.append(current)
            current = (current as NSString).deletingLastPathComponent
        }
        return result
    }
}
