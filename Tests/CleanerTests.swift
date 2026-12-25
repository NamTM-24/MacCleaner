import Foundation
import Testing

/// Every test works in its own temporary home folder.
struct CleanerTests {
    let home: String
    let matcher: Matcher
    let files = FileManager.default

    init() throws {
        let real = try #require(realpath(NSTemporaryDirectory(), nil))
        defer { free(real) }
        home = String(cString: real) + "/cleaner-" + UUID().uuidString
        matcher = Matcher(home: home, variables: [:])
        try files.createDirectory(atPath: home, withIntermediateDirectories: true)
    }

    func make(_ path: String, bytes: Int = 8192) throws {
        let full = home + "/" + path
        try files.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(repeating: 1, count: bytes).write(to: URL(filePath: full))
    }

    func rule(_ patterns: [String], id: String = "r", exclude: [String] = [], keep: Bool = false, days: Int = 0) -> Rule {
        Rule(id: id, category: .caches, title: "$1", note: "", safety: .safe, patterns: patterns,
             exclude: exclude, keepFolder: keep, minAgeDays: days, details: "", group: "$1")
    }

    func item(_ path: String, _ rule: Rule) -> Item { Item(id: path, rule: rule, title: "", paths: [home + "/" + path]) }
    func exists(_ path: String) -> Bool { files.fileExists(atPath: home + "/" + path) }

    @Test func stepsToUnlock() {
        let running = Running(processes: ["Xcode", "xcodebuild", "launchd_sim"], apps: [
            .init(name: "Xcode", bundleID: "com.apple.dt.Xcode", isRegular: true),
            .init(name: "Code", bundleID: "com.microsoft.VSCode", isRegular: true),
            .init(name: "Helper", bundleID: "com.example.helper", isRegular: false),
            .init(name: "", bundleID: "", isRegular: false),
        ])
        func item(apps: [String] = [], owner: String? = nil, simulators: Set<String> = []) -> Item {
            let rule = Rule(id: "r", category: .caches, title: "", note: "", safety: .safe, patterns: [], apps: apps, details: "", group: "")
            return Item(id: "i", rule: rule, title: "", paths: [], owner: owner, simulators: simulators)
        }
        func unlocks(_ item: Item) -> [Unlock] { running.unlocks(for: item, booted: ["A"]) }
        let xcode = unlocks(item(apps: ["Xcode", "xcodebuild", "swift-build"]))
        #expect(xcode == [.quit(running.apps[0]), .wait(for: "xcodebuild")] && xcode[1].action == nil)
        #expect(xcode.texts.first == "Quit Xcode · Wait until xcodebuild has finished")
        #expect(xcode.texts.last == "Quit Xcode and 1 more")
        #expect(unlocks(item(owner: "com.microsoft.vscode.shipit")).map(\.action) == [.quit(bundleID: "com.microsoft.VSCode")])
        #expect(unlocks(item(owner: "Code")) == [.quit(running.apps[1])])
        #expect(unlocks(item(owner: "com.example.helper"))[0].step.contains("menu bar icon"))
        #expect(unlocks(item(simulators: ["A", "B"])).map(\.action) == [.shutDown(["A"])])
        #expect(unlocks(item(apps: ["launchd_sim"], simulators: ["A"])).map(\.action) == [.shutDown([])])
        #expect(unlocks(item(owner: "org.other", simulators: ["B"])).isEmpty)
        for id in ["", "com.apple.finder", "com.apple.dock"] {
            #expect(!Running.App(name: "x", bundleID: id, isRegular: id == "com.apple.finder").canBeQuit)
        }
        #expect(running.blocker(for: item(owner: "org.other")) == nil)
        #expect(running.blocker(for: item(owner: "Code")) == "Quit the app first")
    }

    @Test func openFilesLockWhateverTheFolderIsCalled() throws {
        let app = Running.App(name: "Foo", bundleID: "org.foo", isRegular: true, path: "/Applications/Foo.app")
        let files = OpenFiles([("/h/Odd Name/Cache/a/b", "/Applications/Foo.app/Contents/Helpers/X.app/Contents/MacOS/X"),
                               ("/h/tool/x", "/opt/bin/node")])
        let running = Running(processes: [], apps: [app], openFiles: files)
        func item(_ path: String, mayBeOpen: Bool = false) -> Item {
            var rule = rule([])
            rule.mayBeOpen = mayBeOpen
            return Item(id: path, rule: rule, title: "", paths: [path], owner: "Odd Name")
        }
        #expect(running.unlocks(for: item("/h/Odd Name/Cache"), booted: []) == [.quit(app)])
        #expect(running.unlocks(for: item("/h/tool"), booted: []) == [.wait(for: "node")])
        #expect(running.blocker(for: item("/h/tool")) == "node is using it")
        #expect(running.blocker(for: item("/h/Odd")) == nil && running.blocker(for: item("/h/tool", mayBeOpen: true)) == nil)

        // The real list: a file held open by a process of ours.
        try make("held/file")
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sleep")
        process.arguments = ["20"]
        process.standardInput = try FileHandle(forReadingFrom: URL(filePath: home + "/held/file"))
        try process.run()
        defer { process.terminate() }
        #expect(OpenFiles.now(home: home).programs(using: [home + "/held"]) == ["/bin/sleep"])
    }

    @Test func runtimesAreLockedWhileASimulatorIsOn() {
        let runtime = Item(id: "i", rule: Simulators.runtime, title: "", paths: [], action: .simctl([]))
        #expect(Running(processes: ["launchd_sim"], apps: []).unlocks(for: runtime, booted: ["A"]).map(\.action) == [.shutDown([])])
        #expect(Running(processes: ["launchd_sim"], apps: []).blocker(for: runtime) != nil)
        #expect(Running(processes: [], apps: []).blocker(for: runtime) == nil)
    }

    @Test func aSimulatorThatIsOnIsOneStep() {
        let device = "/h/Library/Developer/CoreSimulator/Devices/A"
        let files = OpenFiles([(device + "/data/x", "/r/iOS 27.3.simruntime/Contents/Resources/RuntimeRoot/System/SpringBoard.app/SpringBoard"),
                               (device + "/data/y", device + "/data/Containers/Bundle/Application/B/Foo.app/Foo")])
        let running = Running(processes: ["launchd_sim"], apps: [], openFiles: files)
        var item = Item(id: "i", rule: rule([]), title: "", paths: [device], simulators: ["A"])
        #expect(running.unlocks(for: item, booted: ["A"]).map(\.action) == [.shutDown(["A"])])
        // Anything else they have open stays locked.
        item.simulators = []
        #expect(running.unlocks(for: item, booted: ["A"]).count == 2)
    }

    @Test func scriptsAreKnownByTheirOwnName() throws {
        for (arguments, name) in [(["node", "/usr/local/bin/npm", "install"], "npm"), (["npm install x", "", ""], "npm"),
                                  (["/a b/Python", "-m", "pip", "install"], "pip"), (["python3", "/my tools/pip3.12"], "pip3"),
                                  (["/bin/bash", "-pu", "/opt/homebrew/bin/brew"], "brew"), (["node", "/x/yarn.js"], "yarn"),
                                  (["npm run dev"], nil), (["npm exec tool"], nil), (["node", "/x/npm", "start"], nil), (["-zsh"], nil), ([], nil)] {
            #expect(Running.tool(in: arguments) == name, "\(arguments)")
        }

        // The real list, with a script of ours.
        let name = "tool-" + UUID().uuidString
        try "#!/bin/bash\nsleep 20\ntrue\n".write(toFile: home + "/" + name, atomically: true, encoding: .utf8)
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: home + "/" + name)
        let process = Process()
        process.executableURL = URL(filePath: home + "/" + name)
        try process.run()
        defer { process.terminate() }
        #expect(Running.now().processes.contains(name))
    }

    @Test func onlyBrowsersAreCalledBrowsers() throws {
        try make(".cache/hyperframes/chrome/x"); try make(".cache/hyperframes/history/x")
        let browsers = try #require(Catalog.rules.first { $0.id == "browsers" })
        #expect(matcher.paths(for: browsers) == [home + "/.cache/hyperframes/chrome"])
    }

    @Test func appIsFoundByItsFileName() {
        let app = Running.App(name: "Texteditor", bundleID: "org.x", isRegular: true, path: "/Applications/Sublime Text.app")
        let running = Running(processes: [], apps: [app])
        #expect(running.unlocks(for: Item(id: "i", rule: rule([]), title: "", paths: [], owner: "sublime-text"), booted: []) == [.quit(app)])
    }

    @Test func readsMovedToolFolders() throws {
        func write(_ name: String, _ text: String) throws { try text.write(toFile: home + "/" + name, atomically: true, encoding: .utf8) }
        try write(".zshrc", """
        # export HF_HOME=/a/b/c
        export CARGO_HOME="$HOME/dev/my cargo/"
        export GRADLE_USER_HOME=~/dev/gradle # moved
        UV_CACHE_DIR=$(pwd)/uv
        export HOMEBREW_CACHE=/
        export PIP_CACHE_DIR=$HOME/
        export ANDROID_HOME=$OTHER/x/y
        """)
        try write(".npmrc", "registry=https://example.org\ncache=${HOME}/dev/npm\n")
        #expect(Matcher.customFolders(home: home, environment: ["PATH": "/bin"]) == [
            "$CARGO": home + "/dev/my cargo", "$GRADLE": home + "/dev/gradle", "$NPM": home + "/dev/npm"])
        try make("dev/npm/_cacache/x")
        try make("dev/npm/other/x")
        let moved = Matcher(home: home, variables: Matcher.customFolders(home: home, environment: [:]))
        let npm = try #require(Catalog.rules.first { $0.id == "npm" })
        #expect(moved.paths(for: npm) == [home + "/dev/npm/_cacache"])
    }

    @Test func onlyKnownLogsArePreselected() throws {
        for app in ["Code", "Diary"] { try make("Library/Application Support/\(app)/logs/x") }
        let found = Scanner(matcher: matcher, includeSimulators: false).candidates().filter { $0.title.hasSuffix(" logs") }
        #expect(Dictionary(uniqueKeysWithValues: found.map { ($0.owner ?? "", $0.rule.safety) }) == ["Code": .safe, "Diary": .review])
    }

    @Test func appDataIsOnlyShown() async throws {
        let support = "Library/Application Support/"
        for path in ["New App/Cache/a", "New App/Preferences", "New App/Local Storage/b", "New App/deep/VideoCache/c",
                     "New App/plugins/cache/d", "New App/projects/mine", "Maker/Tool/tmp/e", "Other/Cache/f"] {
            try make(support + path, bytes: 40_960)
        }
        try make(".new-app/x")
        try files.createSymbolicLink(atPath: home + "/.config", withDestinationPath: home + "/" + support)
        let apps = [InstalledApp(name: "New App", bundleID: "org.new"), InstalledApp(name: "Maker Tool", bundleID: "org.tool")]
        var items: [Item] = []
        for await item in Scanner(matcher: matcher, includeSimulators: false, minimumSize: 1, apps: { apps }).scan(agents: Counter()) {
            items.append(item)
        }
        func paths(_ items: [Item]) -> [String] { items.flatMap(\.paths).map { String($0.dropFirst(home.count + 1)) }.sorted() }
        // A folder that is only named like a cache is kept apart and never preselected; plugins are left out.
        let named = items.filter { $0.rule.id == "app-caches" }
        #expect(paths(named) == [support + "Maker/Tool/tmp", support + "New App/deep/VideoCache"])
        #expect(named.allSatisfy { $0.rule.category == .possible && $0.isSerious })
        // Both are locked while their app runs, also when it has no file open.
        let running = Running(processes: [], apps: [.init(name: "New", bundleID: "", isRegular: true, path: "/Applications/New App.app")])
        #expect(named.filter { running.blocker(for: $0) != nil }.flatMap(\.paths) == [home + "/" + support + "New App/deep/VideoCache"])
        #expect(paths(items.filter { $0.canBeDeleted && $0.rule.category != .possible && $0.paths[0].hasPrefix(home) }) == [support + "New App/Cache"])
        #expect(paths(items.filter { !$0.canBeDeleted }) == [".new-app", support + "New App"])
        let data = try #require(items.first { $0.title == "New App data" })
        #expect(await data.size == Sizer.size(of: [home + "/.new-app", home + "/" + support + "New App"])
            - Sizer.size(of: [home + "/" + support + "New App/Cache", home + "/" + support + "New App/deep/VideoCache"]))
        #expect(await Cleaner(matcher: matcher).clean(data).problem != nil && exists(support + "New App/projects/mine"))
        // Checked again before deleting.
        let cache = try #require(items.first { $0.rule.id == "electron" })
        try files.removeItem(atPath: home + "/" + support + "New App/Preferences")
        #expect(await Cleaner(matcher: matcher).clean(cache).problem != nil && exists(support + "New App/Cache/a"))
    }

    @Test func itemsSayWhereTheyAre() {
        #expect(Shorten.places(["/a/b/c/d"]) == ["/a/b/c/d", "/…/b/c/d", "/…/c/d", "/…/d"])
        #expect(Shorten.places([NSHomeDirectory() + "/x"]) == ["~/x"] && Shorten.places([]).isEmpty)
        #expect(Shorten.places(["/a/b/c", "/a/b/d/e"]) == ["/a/b (2 places)"])
        #expect(Shorten.places(["/a/x", "/b/x"]) == ["/ (2 places)"])
    }

    @Test func onlyFoundByNameIsUncertain() {
        #expect(Category.allCases.last == .possible)
        #expect(!Catalog.rules.contains { $0.category == .possible })
        #expect(Catalog.rules.first { $0.patterns == ["~/Library/Caches/*"] }?.category == .caches)
    }

    @Test func onlyInstalledAppsCount() throws {
        for path in ["disk/Foo.app/Contents/Helper.app/x", "disk/a/b/Bar.app/x", "disk/a/b/c/d/Deep.app/x", "disk/.hidden/No.app/x"] { try make(path) }
        #expect(InstalledApp.bundles(in: home + "/disk", depth: 4).sorted() == [home + "/disk/Foo.app", home + "/disk/a/b/Bar.app"])
        #expect(InstalledApp.isInstalled("/Volumes/X/Foo.app") && !InstalledApp.isInstalled("/Applications/Foo.app/Contents/H.app"))
        #expect(!InstalledApp.isInstalled("/x/Build/Products/Release/Foo.app") && !InstalledApp.isInstalled("/System/Applications/Notes.app"))
        #expect(InstalledApp.app(at: home + "/disk/Foo.app", readsInfo: false)?.folderNames == ["foo"])
    }

    @Test func sizesLikeDu() async throws {
        for index in 0..<300 { try make("tree/\(index % 7)/\(index % 3)/file\(index)", bytes: index * 100) }
        try files.linkItem(atPath: home + "/tree/1/1/file1", toPath: home + "/tree/hardlink")
        try files.createSymbolicLink(atPath: home + "/tree/link", withDestinationPath: "/Applications")
        let du = await Shell.run(["/usr/bin/du", "-skx", home + "/tree"])
        let expected = try #require(Int64(String(decoding: du.data, as: UTF8.self).prefix { $0.isNumber })) * 1024
        #expect(await Sizer.size(of: home + "/tree") == expected)
    }

    @Test func findsMatchesButNotExcludedOrLinked() throws {
        try make("Caches/a/x"); try make("Caches/com.apple.b/x"); try make("Other/x")
        try files.createSymbolicLink(atPath: home + "/Caches/link", withDestinationPath: home + "/Other")
        #expect(matcher.paths(for: rule(["~/Caches/*"], exclude: ["com.apple.*"])) == [home + "/Caches/a"])
    }

    @Test func excludesByOwner() throws {
        try make("C/com.apple.b/Caches/x"); try make("C/app/Caches/x")
        #expect(matcher.paths(for: rule(["~/C/*/Caches"], exclude: ["com.apple.*"])) == [home + "/C/app/Caches"])
    }

    @Test func ageLimit() throws {
        try make("tmp/new"); try make("tmp/old")
        try files.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -10 * 86_400)], ofItemAtPath: home + "/tmp/old")
        #expect(matcher.paths(for: rule(["~/tmp/*"], days: 7)) == [home + "/tmp/old"])
    }

    @Test func noPathIsCountedTwice() throws {
        try make("Caches/tool/DerivedData/x"); try make("Caches/plain/x")
        let scanner = Scanner(matcher: matcher, rules: [rule(["~/Caches/*/DerivedData"], id: "one"), rule(["~/Caches/*"], id: "two")],
                              includeSimulators: false)
        #expect(scanner.candidates().flatMap(\.paths) == [home + "/Caches/tool/DerivedData", home + "/Caches/plain"])
    }

    @Test func sameTitleIsOneItem() async throws {
        let hash = String(repeating: "a", count: 28)
        try make("D/App-\(hash)/x"); try make("D/App-\(hash.dropLast())b/x"); try make("D/Mine/x")
        let builds = rule(["~/D/*-" + String(repeating: "?", count: 28)])
        let items = Scanner(matcher: matcher, rules: [builds], includeSimulators: false).candidates()
        #expect(items.map(\.title) == ["App"] && items.first?.paths.count == 2)
        #expect(await Cleaner(matcher: matcher).clean(items[0]).problem == nil)
        #expect(try files.contentsOfDirectory(atPath: home + "/D") == ["Mine"])
    }

    @Test func deletesOnlyTheItem() async throws {
        try make("Caches/a/deep/x"); try make("Caches/b/x")
        let result = await Cleaner(matcher: matcher).clean(item("Caches/a", rule(["~/Caches/*"])))
        #expect(result.problem == nil && result.freed == 8192)
        #expect(!exists("Caches/a") && exists("Caches/b/x"))
    }

    @Test func keepsTheFolder() async throws {
        try make("Trash/a/x"); try make("Trash/.hidden")
        _ = await Cleaner(matcher: matcher).clean(item("Trash", rule(["~/Trash"], keep: true)))
        #expect(try files.contentsOfDirectory(atPath: home + "/Trash").isEmpty)
    }

    @Test func refusesPathsOutsideTheRule() async throws {
        try make("Documents/x"); try make("Caches/a/x")
        let caches = rule(["~/Caches/*"])
        for path in ["Documents", "Caches", "Caches/a/x", "Caches/../Documents", "Caches/."] {
            #expect(await Cleaner(matcher: matcher).clean(item(path, caches)).problem != nil)
        }
        #expect(exists("Documents/x") && exists("Caches/a/x"))
    }

    @Test func refusesASwappedParent() async throws {
        try make("Real/a/x")
        try files.createSymbolicLink(atPath: home + "/Caches", withDestinationPath: home + "/Real")
        #expect(await Cleaner(matcher: matcher).clean(item("Caches/a", rule(["~/Caches/*"]))).problem != nil)
        #expect(exists("Real/a/x"))
    }

    @Test func linksInsideAreRemovedNotFollowed() async throws {
        try make("Documents/x"); try make("Caches/a/x")
        try files.createSymbolicLink(atPath: home + "/Caches/a/link", withDestinationPath: home + "/Documents")
        _ = await Cleaner(matcher: matcher).clean(item("Caches/a", rule(["~/Caches/*"])))
        #expect(!exists("Caches/a") && exists("Documents/x"))
    }

    @Test func removesTheRestWhenSomeFilesStay() async throws {
        try make("Caches/a/locked/x"); try make("Caches/a/free/x")
        try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: home + "/Caches/a/locked")
        defer { try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: home + "/Caches/a/locked") }
        let result = await Cleaner(matcher: matcher).clean(item("Caches/a", rule(["~/Caches/*"])))
        #expect(result.problem != nil && result.freed == 8192)
        #expect(!exists("Caches/a/free") && exists("Caches/a/locked/x"))
    }

    @Test func otherDisksAreLeftAlone() async throws {
        let folder = "/System/Volumes/Preboot"
        let name = try #require(try files.contentsOfDirectory(atPath: folder).first { Matcher.isPlain(folder + "/" + $0) })
        let other = rule([folder + "/*"])
        #expect(matcher.paths(for: other).isEmpty)
        #expect(!matcher.verify(folder + "/" + name, against: other))
    }

    @Test func smallSimulatorsShareOneRow() {
        let one = Item(id: "a", rule: rule(["~/x"]), title: "a", paths: ["/a"], simulators: ["A"], size: 1)
        let two = Item(id: "b", rule: rule(["~/x"]), title: "b", paths: ["/b"], simulators: ["B"], size: 2)
        let row = Simulators.merged([one, two])
        #expect(row?.action == .simctl(["delete", "A", "B"]) && row?.simulators == ["A", "B"] && row?.size == 3)
        #expect(Simulators.merged([one])?.id == "a" && Simulators.merged([]) == nil)
    }

    @Test func similarItemsFormALevel() {
        func item(_ id: String, _ owner: String, _ size: Int64) -> Item {
            Item(id: id, rule: rule(["~/x"]), title: id, paths: [], owner: owner, size: size)
        }
        let groups = ItemGroup.groups(of: [item("small", "App", 1), item("alone", "Other", 5), item("big", "App", 9)])
        #expect(groups.map(\.title) == ["App", "Other"])
        #expect(groups[0].items.map(\.id) == ["big", "small"] && groups[0].size == 10)
    }

    @Test func previewListsTheLargestFirst() async throws {
        try make("P/small", bytes: 4096); try make("P/folder/x", bytes: 90_000); try make("P/middle", bytes: 20_000)
        try files.createSymbolicLink(atPath: home + "/P/link", withDestinationPath: "/Applications")
        let found = await Preview.entries(of: [home + "/P"], limit: 2)
        #expect(found.largest.map(\.name) == ["folder", "middle"] && found.total == 3)
        #expect(found.largest[0].isFolder && !found.largest[1].isFolder)
    }

    @Test func previewShowsTheFirstLines() throws {
        func write(_ data: Data) throws -> Preview.Content {
            try data.write(to: URL(filePath: home + "/f"))
            return Preview.content(of: home + "/f", lines: 2)
        }
        #expect(try write(Data("a\nb".utf8)) == .text("a\nb", isWhole: true))
        #expect(try write(Data("a\nb\nc".utf8)) == .text("a\nb", isWhole: false))
        #expect(try write(Data([1, 0, 2])) == .binary)
        // 16 KB ends in the middle of a two-byte letter.
        let long = try write(Data(("x\ny\n" + "z" + String(repeating: "é", count: 20_000)).utf8))
        #expect(long == .text("x\ny", isWhole: false))
    }

    @Test func previewReadsOnlyRealFiles() throws {
        try make("secret")
        try files.createSymbolicLink(atPath: home + "/link", withDestinationPath: home + "/secret")
        #expect(mkfifo(home + "/pipe", 0o600) == 0)
        for name in ["link", "pipe", "missing"] { #expect(Preview.content(of: home + "/" + name) == .unreadable) }
    }

    @Test func mediaIsKnownWithoutAnExtension() throws {
        func type(_ start: [UInt8]) throws -> String? {
            try Data(start + [UInt8](repeating: 0, count: 12)).write(to: URL(filePath: home + "/m"))
            return Preview.mediaType(of: home + "/m")
        }
        #expect(try type([0, 0, 0, 20] + Array("ftypqt  ".utf8)) == "com.apple.quicktime-movie")
        #expect(try type([0, 0, 0, 20] + Array("ftypmp42".utf8)) == "public.mpeg-4")
        #expect(try type([0x89, 0x50, 0x4E, 0x47]) == "public.png")
        #expect(try type(Array("plain".utf8)) == nil)
    }

    /// Without the file the app would always report that access is missing.
    @Test func accessCheckUsesAnExistingFile() {
        #expect(files.fileExists(atPath: Disk.privacyDatabase))
    }

    @Test func everyRuleHasAShortWarning() {
        for rule in Catalog.rules + [Simulators.attachments] {
            #expect((1...36).contains(rule.note.count), "\(rule.id)")
            #expect(rule.details.count > rule.note.count && rule.details.hasSuffix("."), "\(rule.id)")
        }
    }

    @Test func groupsNameTheirEffectsSeriousFirst() {
        func item(_ note: String, _ safety: Safety) -> Item {
            Item(id: note, rule: Rule(id: note, category: .caches, title: "", note: note, safety: safety, patterns: [],
                                             details: "", group: "g"), title: "", paths: [])
        }
        let group = ItemGroup(title: "g", items: [item("slow", .safe), item("lost", .review), item("slow", .safe)])
        #expect(group.effects == ["lost", "slow"])
        #expect(Shorten.list(group.effects, separator: " · ") == ["lost and 1 more"])
    }

    @Test func textsGetShorterStepByStep() {
        #expect(Shorten.title("Device symbols: iPhone (1: 2)") == ["iPhone (1: 2)"] && Shorten.title("Trash").isEmpty)
        #expect(Shorten.fileName("1D27523B-6C19-4647-8CBD-0C9A4DE77147.mov") == ["1D27523B….mov"])
        #expect(Shorten.fileName("a-long-name.txt").isEmpty)
        #expect(Shorten.path("~/a/b/c") == ["~/…/b/c", "~/…/c"] && Shorten.path("~/a").isEmpty)
        #expect(Shorten.path("/private/var/tmp") == ["/…/var/tmp", "/…/tmp"])
        #expect(Shorten.list(["a", "b", "c"]) == ["a, b and 1 more", "a and 2 more"] && Shorten.list(["a"]).isEmpty)
    }

    @Test func mountsAreSeen() {
        #expect(Cleaner.holdsMount("/System/Volumes"))
        #expect(!Cleaner.holdsMount(home))
    }

    @Test func catalogueStaysInKnownPlaces() {
        #expect(Set(Catalog.rules.map(\.id)).count == Catalog.rules.count)
        for pattern in (Catalog.rules + [Simulators.attachments]).flatMap(\.patterns) {
            let known = ["~/Library/", "~/.", "~/Downloads/*.", "$CACHE/", "$DERIVED/*", "$ARCHIVES/*/", "$HOMEBREW/downloads", "$NPM/_cacache", "$PIP/http*", "$PIP/wheel*",
                         "$UV/", "$CARGO/registry/", "$GRADLE/caches/*", "$GRADLE/wrapper/dists/*", "$HF/hub/models--*", "$HF/hub/blobs", "$ANDROID/system-images/*",
                         "/private/var/tmp/Speech"]
            #expect(known.contains(where: pattern.hasPrefix), "\(pattern)")
            #expect(!["~/Library/*", "~/.*", "~/Library/Application Support/*", "~/Library/Containers/*"].contains(pattern))
        }
    }
}
