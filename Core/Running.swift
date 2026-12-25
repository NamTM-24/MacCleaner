import AppKit

/// What to do so that an item in use can be deleted.
struct Unlock: Hashable, Sendable {
    enum Action: Hashable, Sendable {
        /// Asks the app to quit, so that it can still save.
        case quit(bundleID: String)
        /// Empty = all of them.
        case shutDown(Set<String>)
    }

    /// For the row, longest first.
    let short: [String]
    /// How to do it by hand.
    let step: String
    /// What the app does after a confirmation; nil when only the user can do it.
    var action: Action?
    var promise = ""

    static func quit(_ app: Running.App) -> Unlock {
        let step = app.isRegular ? "Save your work in \(app.name), then press ⌘Q there. Closing its window is not enough."
            : "Quit \(app.name) from its menu bar icon. If it has none, stop it in Activity Monitor."
        return Unlock(short: ["Quit \(app.name)"], step: step,
                      action: app.canBeQuit ? .quit(bundleID: app.bundleID) : nil,
                      promise: "Quit \(app.name). It may ask you to save your work.")
    }

    static func shutDown(_ simulators: Set<String>) -> Unlock {
        Unlock(short: ["Shut down the simulators", "Shut down simulators"],
               step: "Shut down the simulators: in the Simulator app, choose Device > Shut Down. "
                   + "If none is visible, run “xcrun simctl shutdown all” in Terminal.",
               action: .shutDown(simulators),
               promise: simulators.isEmpty ? "Shut down all simulators. Whatever runs in them stops."
                   : "Shut down the simulators in use here. Whatever runs in them stops.")
    }

    static func wait(for tool: String) -> Unlock {
        Unlock(short: ["Wait until \(tool) has finished", "Wait for \(tool)"],
               step: "Wait until \(tool) has finished, or stop it in Activity Monitor.")
    }

    func perform() async {
        switch action {
        case .quit(let id):
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: id) { app.terminate() }
        case .shutDown(let ids):
            // One call each: one that is already shut down makes a joint call fail.
            for id in ids.isEmpty ? ["all"] : ids.sorted() { _ = await Simulators.simctl(["shutdown", id]) }
        case nil: break
        }
    }
}

extension [Unlock] {
    var unique: [Unlock] { reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }

    /// "Quit A · Quit B", then shorter ones.
    var texts: [String] {
        let full = compactMap(\.short.first), brief = compactMap(\.short.last)
        return [full.joined(separator: " · "), brief.joined(separator: " · ")]
            + Shorten.list(full, separator: " · ") + Shorten.list(brief, separator: " · ").suffix(1)
    }
}

/// What is running now, to keep files that are in use.
struct Running: Sendable {
    let processes: Set<String>
    let apps: [App]
    var openFiles = OpenFiles()

    struct App: Hashable, Sendable {
        let name: String
        let bundleID: String
        /// Has a Dock icon and a Quit command.
        let isRegular: Bool
        /// Where the app itself is.
        var path = ""

        /// Not the parts of macOS, which start again by themselves or are needed.
        var canBeQuit: Bool {
            !bundleID.isEmpty && bundleID != Bundle.main.bundleIdentifier && bundleID != "com.apple.finder"
                && (isRegular || !bundleID.hasPrefix("com.apple."))
        }
    }

    static func now() -> Running {
        Running(processes: processNames(), apps: NSWorkspace.shared.runningApplications.map {
            App(name: $0.localizedName ?? "", bundleID: $0.bundleIdentifier ?? "", isRegular: $0.activationPolicy == .regular,
                path: $0.bundleURL?.path ?? "")
        }, openFiles: .now())
    }

    func blocker(for item: Item) -> String? {
        if let app = item.rule.apps.first(where: processes.contains) {
            return app == "launchd_sim" ? "Shut down all simulators first" : "Quit \(app) first"
        }
        if !owners(of: item).isEmpty { return "Quit the app first" }
        return users(of: item).first.map { "\($0.name) is using it" }
    }

    private func owners(of item: Item) -> [App] {
        guard let owner = item.owner?.lowercased() else { return [] }
        return apps.filter {
            let id = $0.bundleID.lowercased()
            return [$0.name, (($0.path as NSString).lastPathComponent as NSString).deletingPathExtension].contains { Self.plain($0) == Self.plain(owner) }
                || !id.isEmpty && (owner == id || owner.hasPrefix(id + "."))
        }
    }

    /// "Sublime Text", "sublime-text" → "sublimetext".
    private static func plain(_ name: String) -> String {
        let plain = InstalledApp.plain(name)
        return plain.isEmpty ? name : plain
    }

    /// The programs with files of the item open; a helper inside an app counts as that app.
    private func users(of item: Item) -> [(name: String, app: App?)] {
        guard !item.rule.mayBeOpen else { return [] }
        // What runs inside a simulator stops with it, and these items already wait for that.
        let waitsForSimulators = !item.simulators.isEmpty || item.rule.apps.contains("launchd_sim")
        return openFiles.programs(using: item.paths).filter { !waitsForSimulators || !Self.isInSimulator($0) }.map { program in
            let parts = program.split(separator: "/").map(String.init)
            guard let index = parts.firstIndex(where: { $0.hasSuffix(".app") }) else { return (parts.last ?? program, nil) }
            let path = "/" + parts[...index].joined(separator: "/")
            return (String(parts[index].dropLast(4)), apps.first { $0.path == path })
        }
    }

    private static func isInSimulator(_ program: String) -> Bool {
        program.contains(".simruntime/") || program.contains("/CoreSimulator/Devices/")
    }

    /// Everything that keeps the item locked; empty when it is free.
    func unlocks(for item: Item, booted: Set<String>) -> [Unlock] {
        guard item.canBeDeleted else { return [] }
        let names = item.rule.apps.filter(processes.contains)
        var unlocks: [Unlock] = []
        if names.contains("launchd_sim") {
            unlocks.append(.shutDown([]))
        } else if !booted.isDisjoint(with: item.simulators) {
            unlocks.append(.shutDown(booted.intersection(item.simulators)))
        }
        for name in names where name != "launchd_sim" {
            unlocks.append(apps.first { $0.name == name && $0.isRegular }.map(Unlock.quit) ?? .wait(for: name))
        }
        unlocks += owners(of: item).map(Unlock.quit)
        unlocks += users(of: item).map { user in user.app.map(Unlock.quit) ?? .wait(for: user.name) }
        return unlocks.unique
    }

    func blocker(for item: Item, checkSimulators: Bool) async -> String? {
        if let reason = blocker(for: item) { return reason }
        guard checkSimulators, !item.simulators.isEmpty else { return nil }
        guard let booted = await Simulators.booted() else { return "Simulator state is unknown" }
        return booted.isDisjoint(with: item.simulators) ? nil : Simulators.bootedReason
    }

    private static func processNames() -> Set<String> {
        var ids = [pid_t](repeating: 0, count: 8192)
        let count = proc_listallpids(&ids, Int32(ids.count * MemoryLayout<pid_t>.size))
        var names: Set<String> = []
        for id in ids.prefix(Int(max(0, count))) {
            var buffer = [UInt8](repeating: 0, count: 256)
            let length = proc_name(id, &buffer, UInt32(buffer.count))
            guard length > 0 else { continue }
            let name = String(decoding: buffer.prefix(Int(length)), as: UTF8.self)
            names.insert(name)
            if interpreters.contains(name) || name.lowercased().hasPrefix("python"), let tool = tool(in: arguments(of: id)) { names.insert(tool) }
        }
        return names
    }

    /// Tools such as npm are scripts: macOS only gives the name of the program that runs them.
    private static let interpreters: Set<String> = ["node", "ruby", "bash", "sh", "zsh"]

    /// The script that an interpreter runs: "node /usr/local/bin/npm install" → "npm", "python3 -m pip" → "pip".
    static func tool(in arguments: [String]) -> String? {
        guard let first = arguments.first else { return nil }
        // npm puts one text in place of its arguments: "npm install x".
        let isTitle = first.contains(" ") && !first.hasPrefix("/")
        let words = isTitle ? first.split(separator: " ").map(String.init) : Array(arguments.dropFirst().drop { $0.hasPrefix("-") })
        guard let script = words.first else { return nil }
        let name = ((script as NSString).lastPathComponent as NSString).deletingPathExtension
        // These run a program, often for hours, and do not need the cache for it.
        if ["npm", "yarn"].contains(name), words.count > 1, ["run", "run-script", "exec", "start", "test"].contains(words[1]) { return nil }
        return name.isEmpty ? nil : name
    }

    private static func arguments(of id: pid_t) -> [String] {
        var request = [CTL_KERN, KERN_PROCARGS2, id]
        var size = 0
        guard sysctl(&request, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&request, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return [] }
        // The number of arguments, the program's path, some zeros, the arguments, the environment.
        let count = Int(bytes.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        let rest = bytes[4..<size].drop { $0 != 0 }.drop { $0 == 0 }
        return rest.split(separator: 0, maxSplits: max(0, count), omittingEmptySubsequences: false).prefix(max(0, count))
            .map { String(decoding: $0, as: UTF8.self) }
    }
}
