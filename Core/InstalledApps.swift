import Foundation

/// An app somewhere on the Mac. Its names lead to the folders it keeps in the home folder.
struct InstalledApp: Sendable {
    let name: String
    let bundleID: String
    /// Everything a folder of it may be called, simplified by `plain`.
    let folderNames: Set<String>

    init(name: String, bundleID: String, otherNames: [String] = []) {
        self.name = name
        self.bundleID = bundleID
        folderNames = Set(([name, bundleID] + otherNames).map(Self.plain).filter { $0.count >= 3 })
    }

    /// "Sublime Text", "sublime-text" → "sublimetext".
    static func plain(_ name: String) -> String { name.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// All apps that Spotlight knows, and those it does not in the usual folders and on other disks.
    /// Other disks are only read, to learn the names of the apps on them.
    static func all() async -> [InstalledApp] {
        async let known = Shell.run(["/usr/bin/mdfind", "kMDItemContentType == 'com.apple.application-bundle'"])
        var paths = Set(bundles(in: "/Applications", depth: 3) + bundles(in: NSHomeDirectory() + "/Applications", depth: 3))
        // Without Full Disk Access macOS would ask about each disk.
        let mayReadDisks = Disk.hasFullAccess
        if mayReadDisks {
            for disk in Matcher.names(in: "/Volumes") where Matcher.isPlain("/Volumes/" + disk) {
                paths.formUnion(bundles(in: "/Volumes/" + disk, depth: 4))
            }
        }
        paths.formUnion(String(decoding: await known.data, as: UTF8.self).split(separator: "\n").map(String.init))
        return paths.sorted().filter(isInstalled).compactMap { app(at: $0, readsInfo: mayReadDisks || !$0.hasPrefix("/Volumes/")) }
    }

    /// Not a part of macOS, a helper inside another app, or something that was just built.
    static func isInstalled(_ path: String) -> Bool {
        path.hasSuffix(".app") && !["/System/", "/Library/Apple/", "/Library/Developer/"].contains(where: path.hasPrefix)
            && !["/DerivedData/", "/Build/Products/", "/CoreSimulator/", "/.Trash", ".app/", ".backupdb/"].contains(where: path.contains)
    }

    static func bundles(in folder: String, depth: Int) -> [String] {
        guard depth > 0 else { return [] }
        return Matcher.names(in: folder).filter { !$0.hasPrefix(".") && $0 != "node_modules" }.flatMap { name -> [String] in
            let path = folder + "/" + name
            return name.hasSuffix(".app") ? [path] : bundles(in: path, depth: depth - 1)
        }
    }

    static func app(at path: String, readsInfo: Bool) -> InstalledApp? {
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        guard readsInfo else { return InstalledApp(name: name, bundleID: "") }
        guard let data = FileManager.default.contents(atPath: path + "/Contents/Info.plist"),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        let id = info["CFBundleIdentifier"] as? String ?? ""
        // Apple's own apps have rules of their own where it is safe.
        guard !id.hasPrefix("com.apple."), !id.hasPrefix("com.example.maccleaner") else { return nil }
        return InstalledApp(name: name, bundleID: id, otherNames: ["CFBundleName", "CFBundleDisplayName", "CFBundleExecutable"]
            .compactMap { info[$0] as? String })
    }
}

/// The folders of one app in the home folder.
struct AppFolders: Sendable {
    /// The app's file name, which tells whether it is running.
    let app: String
    let group: String
    let folders: [String]

    /// Finds each app's folders by its names. All of them are on the disk of the home folder.
    static func find(for apps: [InstalledApp], home: String = NSHomeDirectory(), fullAccess: Bool = Disk.hasFullAccess) -> [AppFolders] {
        var names: [String: String] = [:]
        for app in apps { for name in app.folderNames where names[name] == nil { names[name] = app.name } }
        let support = home + "/Library/Application Support"
        var found: [String: [String]] = [:]
        var groups: [String: String] = [:]
        func check(_ folder: String, _ name: String) -> Bool {
            guard let app = names[InstalledApp.plain(name)], isFolder(folder) else { return false }
            found[app, default: []].append(folder)
            return true
        }
        for name in Matcher.names(in: support).sorted() where !name.hasPrefix("com.apple.") {
            let path = support + "/" + name
            // The list already calls an app by this folder.
            if check(path, name) { groups[names[InstalledApp.plain(name)]!] = name } else if isFolder(path) {
                // "Google/Chrome": the maker's folder, then the app's.
                for inner in Matcher.names(in: path).sorted() where !check(path + "/" + inner, inner) { _ = check(path + "/" + inner, name + inner) }
            }
        }
        for name in Matcher.names(in: home).sorted()
        where name.hasPrefix(".") && ![".config", ".local", ".cache", ".ssh", ".gnupg", ".Trash"].contains(name) {
            _ = check(home + "/" + name, name)
        }
        // A link to somewhere else would list the same folder twice.
        for folder in [home + "/.config", home + "/.local/share"]
        where isFolder(folder) && isFolder((folder as NSString).deletingLastPathComponent) {
            for name in Matcher.names(in: folder).sorted() { _ = check(folder + "/" + name, name) }
        }
        if fullAccess {
            for app in apps where !app.bundleID.isEmpty { _ = check(home + "/Library/Containers/" + app.bundleID, app.name) }
        }
        return found.map { AppFolders(app: $0, group: groups[$0] ?? $0, folders: Array(Set($1)).sorted()) }.sorted { $0.group < $1.group }
    }

    /// Folders below these that are only named like a cache, up to five levels down.
    func caches() -> [String] { folders.flatMap { Self.caches(in: $0, depth: 5) } }

    private static func caches(in folder: String, depth: Int) -> [String] {
        guard depth > 0 else { return [] }
        return Matcher.names(in: folder).sorted().flatMap { name -> [String] in
            let path = folder + "/" + name
            guard !name.contains(where: { "*?".contains($0) }), !name.hasSuffix(".app"),
                  !parts.contains(name.lowercased()), isFolder(path) else { return [] }
            return isCache(name) ? [path] : caches(in: path, depth: depth - 1)
        }
    }

    /// Installed parts of an app. A "cache" in there can be the part itself, such as Claude Code's plugins.
    private static let parts: Set<String> = ["plugins", "modules", "node_modules", "extensions", "packages", "versions", "bin", "lib"]

    static func isCache(_ name: String) -> Bool {
        ["cache", "caches", "tmp", "temp"].contains(name.lowercased()) || name.hasSuffix("Cache") || name.hasSuffix("Caches")
    }

    private static func isFolder(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }

    var cacheRule: Rule? {
        let caches = caches()
        guard !caches.isEmpty else { return nil }
        return Rule(id: "app-caches", category: .possible, title: group, note: "Only named like a cache",
                    safety: .review, patterns: caches,
                    details: "These folders inside the app's data were found by their name alone. Most apps rebuild them, but some keep something they need there and may stop working properly. Look inside first, and delete them only if you know the app.",
                    group: "Found by name")
    }

    var dataItem: Item {
        let rule = Rule(id: "app-data", category: .library, title: "\(group) data", note: "Your data, only shown here", safety: .review, patterns: [],
                        details: "This is everything else the app keeps: settings, sign-ins, projects, chats or downloads. Mac Cleaner never deletes it. If it is too big, free space inside the app itself, or look at the folder in Finder.",
                        group: group)
        return Item(id: "app-data/" + group, rule: rule, title: rule.title, paths: folders, action: .show)
    }
}
