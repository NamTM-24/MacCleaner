import Foundation

/// Simulators and their runtimes. simctl deletes them; only the test attachments are plain files.
enum Simulators {
    /// Smaller simulators share one row.
    private static let smallSize: Int64 = 50_000_000

    static let bootedReason = "Shut the simulator down first"

    private static let device = Rule(
        id: "simulator", category: .simulators, title: "", note: "Its apps and their data are lost",
        safety: .review, patterns: [],
        details: "The simulator is removed with every app and file in it. You can add a new, empty one in Xcode.", group: "Simulators")
    /// simctl would shut running simulators down without asking.
    static let runtime = Rule(
        id: "runtime", category: .simulators, title: "", note: "Its simulators stop working",
        safety: .review, patterns: [], apps: ["launchd_sim"],
        details: "All simulators with this iOS version stop working until you download it again in Xcode, which is about 8 GB.", group: "Runtimes")
    private static let sharedCache = Rule(
        id: "simulator-dyld", category: .simulators, title: "Simulator system cache",
        note: "Next simulator start is very slow", safety: .safe, patterns: [], apps: ["Simulator", "launchd_sim"],
        details: "The simulators build this cache again. The next start of each iOS version can take several minutes.", group: "Simulator caches")
    static let attachments = Rule(
        id: "simulator-attachments", category: .simulators, title: "Test recordings",
        note: "Test videos and pictures are lost", safety: .review,
        patterns: ["~/Library/Developer/CoreSimulator/Devices/*/data/Containers/Data/InternalDaemon/*/tmp/Attachments"],
        apps: ["xcodebuild"], keepFolder: true,
        details: "Xcode recorded these videos and pictures during UI tests. They cannot be made again without running the same tests. The simulator and its apps stay.", group: "Test recordings")

    private struct DeviceList: Decodable {
        struct Device: Decodable { let udid: String; let name: String; let state: String }
        let devices: [String: [Device]]
    }
    private struct Runtime: Decodable {
        let identifier: String
        let version: String
        let platformIdentifier: String
        let sizeBytes: Int64?
        let deletable: Bool?
        let path: String?
    }

    /// Runs simctl from the selected Xcode directly: `xcrun` would offer to install tools on a Mac without them.
    static func simctl(_ arguments: [String]) async -> Shell.Output {
        let selected = try? FileManager.default.destinationOfSymbolicLink(atPath: "/var/db/xcode_select_link")
        let tool = (selected ?? "/Applications/Xcode.app/Contents/Developer") + "/usr/bin/simctl"
        guard FileManager.default.isExecutableFile(atPath: tool) else {
            return .init(ok: false, data: Data(), error: "Xcode is not installed")
        }
        return await Shell.run([tool] + arguments)
    }

    private static func devices() async -> [(runtime: String, device: DeviceList.Device)]? {
        let run = await simctl(["list", "devices", "-j"])
        guard run.ok, let list = try? JSONDecoder().decode(DeviceList.self, from: run.data) else { return nil }
        return list.devices.flatMap { key, devices in
            let name = key.split(separator: ".").last.map(String.init) ?? key   // iOS-27-3
            let parts = name.split(separator: "-")
            let title = parts.prefix(1).joined() + " " + parts.dropFirst().joined(separator: ".")
            return devices.map { (title, $0) }
        }
    }

    /// Everything that is not fully shut down; nil when simctl gives no answer.
    static func booted() async -> Set<String>? {
        guard let all = await devices() else { return nil }
        return Set(all.filter { $0.device.state != "Shutdown" }.map(\.device.udid))
    }

    static func find(matcher: Matcher, agents: Counter, found: @escaping @Sendable (Item) -> Void) async {
        let attachmentPaths = matcher.paths(for: attachments)
        let small = await withTaskGroup(of: Item?.self) { group in
            group.addTask { await runtimeItems().forEach(found); return nil }
            group.addTask { found(await cacheItem(agents: agents)); return nil }
            for (system, device) in await devices() ?? [] {
                group.addTask {
                    let folder = matcher.home + "/Library/Developer/CoreSimulator/Devices/" + device.udid
                    let name = "\(device.name) (\(system))"
                    var inside: Int64 = 0
                    for path in attachmentPaths where path.hasPrefix(folder + "/") {
                        let size = await Sizer.size(of: path, agents: agents)
                        inside += size
                        found(Item(id: path, rule: attachments, title: "\(attachments.title): \(device.name)",
                                   paths: [path], simulators: [device.udid], size: size))
                    }
                    // Attachments have their own row, so they are not counted here again.
                    let size = await Sizer.size(of: folder, agents: agents) - inside
                    let item = Item(id: folder, rule: self.device, title: name, paths: [folder],
                                    action: .simctl(["delete", device.udid]), simulators: [device.udid], size: max(0, size))
                    if size < smallSize, inside == 0, device.state == "Shutdown" { return item }
                    found(item)
                    return nil
                }
            }
            return await group.reduce(into: [Item]()) { if let item = $1 { $0.append(item) } }
        }
        if let item = merged(small) { found(item) }
    }

    static func merged(_ items: [Item]) -> Item? {
        guard items.count > 1 else { return items.first }
        let ids = items.flatMap(\.simulators).sorted()
        return Item(id: "small-simulators", rule: device, title: "\(items.count) small simulators", paths: items.flatMap(\.paths),
                    action: .simctl(["delete"] + ids), simulators: Set(ids), size: items.reduce(0) { $0 + $1.size })
    }

    private static func runtimeItems() async -> [Item] {
        let run = await simctl(["runtime", "list", "-j"])
        guard run.ok, let list = try? JSONDecoder().decode([String: Runtime].self, from: run.data) else { return [] }
        let platforms = ["iphonesimulator": "iOS", "watchsimulator": "watchOS",
                         "appletvsimulator": "tvOS", "xrsimulator": "visionOS"]
        return list.values.filter { $0.deletable == true }.map { entry in
            let platform = entry.platformIdentifier.split(separator: ".").last.map(String.init) ?? ""
            return Item(id: "runtime-" + entry.identifier, rule: runtime,
                        title: "\(platforms[platform] ?? platform) \(entry.version) simulator runtime",
                        paths: [entry.path].compactMap(\.self), action: .simctl(["runtime", "delete", entry.identifier]),
                        size: entry.sizeBytes ?? 0)
        }
    }

    private static func cacheItem(agents: Counter) async -> Item {
        let path = "/Library/Developer/CoreSimulator/Caches/dyld"
        let size = await Sizer.size(of: path, agents: agents)
        return Item(id: path, rule: sharedCache, title: sharedCache.title, paths: [path],
                     action: .simctl(["runtime", "dyld_shared_cache", "remove", "--all"]), size: size)
    }
}
