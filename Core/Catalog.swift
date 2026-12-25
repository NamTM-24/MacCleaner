/// Everything the app may delete, in order of precedence (specific rules before general ones).
///
/// Left out on purpose although it looks like cache: IndexedDB, Local Storage, Cookies, HTTPStorages
/// (sign-ins), chat histories, Xcode's UserData, unknown `com.apple.*` caches, anything owned by root.
enum Catalog {
    private static let builds = ["Xcode", "xcodebuild", "swift-build", "swift-test", "SWBBuildService"]
    private static let chrome = ["Google Chrome"]
    private static let android = ["studio", "emulator", "qemu-system-aarch64", "qemu-system-aarch64-headless"]
    /// Their "logs" folder is known to hold nothing but logs for finding faults.
    private static let plainLogs = ["Code", "Code - Insiders", "Cursor", "Windsurf", "Antigravity", "VSCodium", "Claude", "discord", "Figma",
                                    "Slack", "Notion", "Microsoft Teams", "Postman", "GitHub Desktop"]

    static let rules: [Rule] = developer + packages + library + caches + system + files

    // The build data folder can be set to any folder, so only names that Xcode gives are taken.
    private static let developer = [
        Rule(id: "derived", category: .xcode, title: "Xcode build data: $1", note: "Next build is a full, slow build",
             safety: .safe, patterns: ["$DERIVED", "~/Library/Developer/Xcode/DerivedData"].flatMap {
                 ["\($0)/*-" + String(repeating: "?", count: 28), "\($0)/*.noindex"]
             }, apps: builds,
             details: "Xcode compiles the whole project again the next time you build it, and may download its packages again. Your source code is not touched.", group: "Build data"),
        Rule(id: "archives", category: .xcode, title: "Xcode archive: $name", note: "Builds and crash symbols are lost",
             safety: .review, patterns: ["$ARCHIVES/*/*.xcarchive", "~/Library/Developer/Xcode/Archives/*/*.xcarchive"], apps: ["Xcode", "xcodebuild"],
             details: "An archive holds a build you made with Archive, and the symbols needed to read crash reports of that version. Neither can be recreated exactly. Keep the archives of versions that people still use.", group: "Archives"),
        Rule(id: "device-support", category: .xcode, title: "Device symbols: $name",
             note: "Old crash logs may be unreadable", safety: .review,
             patterns: ["~/Library/Developer/Xcode/*DeviceSupport/*"], apps: ["Xcode"],
             details: "Xcode uses these files to debug on a device and to read its crash logs. They are copied again when a device with the same iOS version is connected. For an iOS version you no longer have, old crash logs stay unreadable.", group: "Device symbols and logs"),
        Rule(id: "previews", category: .xcode, title: "Xcode preview simulators", note: "First preview is slow", safety: .safe,
             patterns: ["~/Library/Developer/Xcode/UserData/Previews/Simulator Devices",
                        "~/Library/Developer/Xcode/UserData/Previews/Simulator%20Devices",
                        "~/Library/Developer/Xcode/UserData/IB Support/Simulator Devices",
                        "~/Library/Developer/Xcode/UserData/IB%20Support/Simulator%20Devices"],
             apps: ["Xcode"], keepFolder: true,
             details: "Xcode creates its hidden preview simulators again. The first SwiftUI preview or storyboard you open afterwards takes longer.", group: "Xcode caches"),
        Rule(id: "xcode-docs", category: .xcode, title: "Xcode documentation cache", note: "Documentation opens slowly once", safety: .safe,
             patterns: ["~/Library/Developer/Xcode/DocumentationCache"], apps: ["Xcode"], keepFolder: true,
             details: "Xcode builds its documentation index again when you open the documentation.", group: "Xcode caches"),
        Rule(id: "device-logs", category: .xcode, title: "Device logs", note: "Device crash logs are lost", safety: .review,
             patterns: ["~/Library/Developer/Xcode/*Device Logs", "~/Library/Developer/Xcode/DeviceLogs"],
             apps: ["Xcode"], keepFolder: true,
             details: "These are crash logs that Xcode copied from your devices. They are gone unless the device still has them.", group: "Device symbols and logs"),
        Rule(id: "xcode-agent", category: .xcode, title: "Xcode coding agent", note: "Has to be downloaded again", safety: .review,
             patterns: ["~/Library/Developer/Xcode/CodingAssistant/Agents/*/*"], apps: ["Xcode"],
             details: "Xcode downloads its coding agent again when you use it. Your settings for it stay.", group: "Coding agent"),
        Rule(id: "sim-caches", category: .simulators, title: "Simulator caches", note: "Next simulator start is slower", safety: .safe,
             patterns: ["~/Library/Developer/CoreSimulator/Caches", "$CACHE/com.apple.CoreSimulator.SimRenderingServices.SimMetalHost"],
             apps: ["Simulator", "launchd_sim"], keepFolder: true,
             details: "Simulators build these caches again. The next start takes longer. Apps and data in the simulators stay.", group: "Simulator caches"),
        Rule(id: "clang", category: .xcode, title: "Compiler module cache", note: "Next build is slower", safety: .safe,
             patterns: ["$CACHE/clang"], apps: builds, keepFolder: true,
             details: "The compiler builds these files again during the next build of each project.", group: "Xcode caches"),
        Rule(id: "xcode-caches", category: .xcode, title: "Xcode caches", note: "Xcode is slower at first", safety: .safe,
             patterns: ["~/Library/Caches/com.apple.dt.Xcode", "~/Library/Caches/com.apple.dt.xcodebuild",
                        "~/Library/Caches/com.apple.dt.Instruments"], apps: builds, keepFolder: true,
             details: "Xcode builds its caches again. Your settings and projects stay.", group: "Xcode caches"),
        Rule(id: "install-deltas", category: .xcode, title: "App install cache", note: "Next install on a device is slower",
             safety: .safe,
             patterns: ["~/Library/Containers/com.apple.CoreDevice.CoreDeviceService/Data/Library/Caches/AppInstallationBinaryDeltas"],
             apps: ["Xcode", "xcodebuild", "devicectl"], keepFolder: true, needsFullDiskAccess: true,
             details: "Xcode uses these copies to send only the changes to a device. The next time you run an app on a device, the whole app is copied.", group: "Xcode caches"),
        Rule(id: "tool-builds", category: .xcode, title: "Build data of $1", note: "Next build is slower", safety: .safe,
             patterns: ["~/Library/Caches/*/DerivedData"], apps: ["xcodebuild"], keepFolder: true,
             details: "This is the build data of a tool that keeps its own folder. The tool compiles everything again the next time it builds.", group: "Build data"),
    ]

    private static let packages = [
        Rule(id: "swiftpm", category: .packages, title: "Swift packages", note: "Next build downloads packages again", safety: .safe,
             patterns: ["~/Library/Caches/org.swift.swiftpm"], apps: builds, keepFolder: true,
             details: "Swift packages are downloaded again when a project needs them. You need internet, and access to any private packages.", group: "Package downloads"),
        Rule(id: "homebrew", category: .packages, title: "Homebrew downloads", note: "Next install downloads again", safety: .safe,
             patterns: ["~/Library/Caches/Homebrew", "$HOMEBREW/downloads"], apps: ["brew", "ruby"], keepFolder: true,
             details: "Only the downloaded installers are deleted. Installed programs keep working. Installing the same version again downloads it again.", group: "Package downloads"),
        Rule(id: "npm", category: .packages, title: "npm cache", note: "Next install downloads again", safety: .safe,
             patterns: ["~/.npm/_cacache", "$NPM/_cacache"], apps: ["npm"],
             details: "Projects and installed packages keep working. The next npm install downloads the packages it needs again.", group: "Package downloads"),
        Rule(id: "python", category: .packages, title: "Python packages ($1)", note: "Next install downloads again", safety: .safe,
             patterns: ["~/Library/Caches/pip*", "~/.cache/pip*", "$PIP/http*", "$PIP/wheel*"], apps: ["pip", "pip3"], keepFolder: true,
             details: "Installed Python packages keep working. The next pip install downloads what it needs again.", group: "Package downloads"),
        Rule(id: "uv", category: .packages, title: "uv cache", note: "Next install downloads again", safety: .safe,
             patterns: ["~/.cache/uv", "~/Library/Caches/uv", "$UV/archive-v*", "$UV/wheels-v*", "$UV/sdists-v*", "$UV/simple-v*"], apps: ["uv", "uvx"], keepFolder: true,
             details: "uv downloads packages again when it needs them. Existing environments normally keep working.", group: "Package downloads"),
        Rule(id: "js", category: .packages, title: "$1 cache", note: "Next install downloads again", safety: .safe,
             patterns: ["~/Library/Caches/node-gyp*", "~/Library/Caches/Yarn*", "~/Library/Caches/CocoaPods*",
                        "~/Library/Caches/go-build*"], apps: ["pod", "go", "yarn"], keepFolder: true,
             details: "Installed tools keep working. They download or build these files again when they need them.", group: "Package downloads"),
        Rule(id: "cargo", category: .packages, title: "Cargo downloads", note: "Next build downloads crates again", safety: .safe,
             patterns: ["~/.cargo", "$CARGO"].flatMap { ["\($0)/registry/cache", "\($0)/registry/src"] }, apps: ["cargo"], keepFolder: true,
             details: "Installed Rust programs keep working. The next build downloads its crates again.", group: "Package downloads"),
        Rule(id: "gradle", category: .packages, title: "Gradle: $name", note: "Next build is slow, needs internet", safety: .review,
             patterns: ["~/.gradle", "$GRADLE"].flatMap { ["\($0)/caches/*", "\($0)/wrapper/dists/*"] }, apps: ["java", "studio"],
             details: "Gradle downloads itself and the libraries again and rebuilds its caches. The first Android build can take many minutes and fails without internet. Projects are not touched.", group: "Gradle"),
        Rule(id: "android-images", category: .packages, title: "Android system image: $1", note: "Its emulators stop working", safety: .review,
             patterns: ["~/Library/Android/sdk", "$ANDROID"].map { "\($0)/system-images/*/*/*" }, apps: android,
             details: "Emulators that use this Android version do not start until you download it again in Android Studio.", group: "Android"),
        Rule(id: "android-emulators", category: .packages, title: "Android emulator: $1", note: "Its apps and their data are lost",
             safety: .review, patterns: ["~/.android/avd/*.avd"], apps: android,
             details: "The emulator is deleted with all apps and data in it. Its name may stay in Android Studio's Device Manager; delete it there too.", group: "Android"),
        Rule(id: "docker", category: .packages, title: "Docker disk", note: "All containers and volumes are lost", safety: .review,
             patterns: ["~/Library/Containers/com.docker.docker/Data/vms/*/data/Docker.raw"],
             apps: ["Docker", "Docker Desktop", "com.docker.backend"], needsFullDiskAccess: true,
             details: "This one file holds every Docker image, container and volume, including databases in them. Images can be downloaded again; the rest is gone for good. To remove only what is unused, run “docker system prune” instead.", group: "Docker"),
        Rule(id: "models", category: .packages, title: "AI model: $1", note: "Has to be downloaded again", safety: .review,
             patterns: ["~/.cache/huggingface/hub/models--*", "$HF/hub/models--*", "~/.cache/torch/hub/checkpoints/*"],
             details: "The model is downloaded again when a program asks for it. That can be several GB, and a model that was taken offline cannot be downloaded any more.", group: "AI models"),
        // Newer versions keep the files of all models here; the folders above then only hold links to them.
        Rule(id: "model-files", category: .packages, title: "AI models: files of all models", note: "Have to be downloaded again", safety: .review,
             patterns: ["~/.cache/huggingface/hub/blobs", "$HF/hub/blobs"], keepFolder: true,
             details: "Hugging Face keeps the files of all its models together here. Each model is downloaded again when a program asks for it. That can be many GB, and a model that was taken offline cannot be downloaded any more.", group: "AI models"),
        Rule(id: "browsers", category: .packages, title: "Test browser: $1", note: "Has to be downloaded again", safety: .review,
             patterns: ["~/Library/Caches/ms-playwright/*", "~/.cache/puppeteer/*", "~/.cache/hyperframes/chrome*"],
             details: "Tests and tools that use this browser fail until it has been installed again.", group: "Test browsers"),
        Rule(id: "dot-cache", category: .packages, title: "$1 cache", note: "The tool may lose data", safety: .review,
             patterns: ["~/.cache/*"], exclude: ["huggingface", "torch", "ms-playwright", "puppeteer", "hyperframes"],
             details: "Most tools rebuild this folder. Some keep downloads or their state here, so look inside first.", group: "Other tools"),
    ]

    private static let electron = ["Cache", "Code Cache", "GPUCache", "CachedData", "CachedExtensionVSIXs",
                                   "DawnGraphiteCache", "DawnWebGPUCache", "GrShaderCache", "ShaderCache"]

    private static let library = [
        Rule(id: "chrome", category: .library, title: "Chrome cache", note: "Sites load slower at first", safety: .safe,
             patterns: ["~/Library/Caches/Google/Chrome/*/Cache", "~/Library/Caches/Google/Chrome/*/Code Cache"], apps: chrome,
             details: "Chrome loads pictures and scripts from the internet again. History, passwords, bookmarks and sign-ins stay.", group: "Google Chrome"),
        Rule(id: "chrome-parts", category: .library, title: "Chrome components", note: "Chrome downloads them again", safety: .safe,
             patterns: ["~/Library/Application Support/Google/Chrome/component_crx_cache",
                        "~/Library/Application Support/Google/Chrome/extensions_crx_cache",
                        "~/Library/Application Support/Google/Chrome/optimization_guide_model_store"], apps: chrome,
             details: "Chrome downloads these parts again in the background. Extensions and settings stay.", group: "Google Chrome"),
        Rule(id: "google-updater", category: .library, title: "Google updater downloads", note: "Next update downloads again",
             safety: .safe, patterns: ["~/Library/Application Support/Google/GoogleUpdater/crx_cache"], apps: ["GoogleUpdater"],
             details: "These are updates that were already downloaded. If one is needed, it is downloaded again.", group: "Google Chrome"),
        Rule(id: "electron", category: .library, title: "$1 app cache", note: "App starts slower at first", safety: .safe,
             patterns: electron.flatMap { ["~/Library/Application Support/*/\($0)",
                                           "~/Library/Application Support/*/DesktopProfile/*/\($0)",
                                           "~/Library/Application Support/*/Partitions/*/\($0)"] },
             // Every app built on Chromium has these two; a "Cache" without them can be anything.
             neighbours: ["Preferences", "Local Storage"],
             details: "The app builds its cache again. The first start and the first pages take longer. Settings, sign-ins and documents are stored elsewhere and stay.", group: "$1"),
        Rule(id: "webviews", category: .library, title: "$1 web view cache", note: "Panels load slower at first", safety: .safe,
             patterns: ["~/Library/Application Support/*/WebStorage/*/CacheStorage"],
             details: "Panels and extension pages inside the app load their files again. Settings and extensions stay.", group: "$1"),
        Rule(id: "other-logs", category: .library, title: "$1 logs", note: "May be logs you want to keep", safety: .review,
             patterns: ["~/Library/Application Support/*/logs"], exclude: plainLogs,
             details: "The app keeps a folder called “logs”. Usually these are technical logs, but some apps store chats or your own records there, so look inside first.", group: "$1"),
        Rule(id: "app-logs", category: .library, title: "$1 logs", note: "Old logs are gone for good", safety: .safe,
             patterns: ["~/Library/Application Support/*/logs", "~/Library/Application Support/*/Crashpad"],
             details: "Old log files and crash reports are deleted. You only miss them when you want to look into a past problem.", group: "$1"),
        Rule(id: "claude-vm", category: .library, title: "Claude desktop virtual machine", note: "Its last session may be lost",
             safety: .review, patterns: ["~/Library/Application Support/Claude/vm_bundles"], apps: ["Claude"],
             details: "The Claude desktop app runs some tasks in this virtual machine. It is downloaded again when needed, and files left inside its last session may be lost.", group: "Claude"),
        Rule(id: "wallpaper", category: .library, title: "Moving wallpapers", note: "Have to be downloaded again", safety: .review,
             patterns: ["~/Library/Application Support/com.apple.wallpaper/aerials/videos"], keepFolder: true,
             details: "The moving wallpaper turns into a still picture or a default until it has been downloaded again.", group: "Moving wallpapers"),
        Rule(id: "logs", category: .library, title: "Logs: $1", note: "Old logs are gone for good", safety: .safe,
             patterns: ["~/Library/Logs/*"], mayBeOpen: true,
             details: "Old log files are deleted. You only miss them when you want to look into a past problem.", group: "Logs"),
    ]

    private static let caches = [
        Rule(id: "apple-caches", category: .caches, title: "$1", note: "Its app is slower at first", safety: .safe,
             patterns: ["SFSymbols", "helpd", "python", "e5rt.e5bundlecache"].map { "~/Library/Caches/com.apple.\($0)*" }
                + ["~/Library/Caches/GeoServices*"],
             details: "macOS and its apps build these files again when they need them.", group: "Apple caches"),
        // Some apps keep more than cache here, so nothing below is preselected.
        Rule(id: "caches", category: .caches, title: "$1", note: "The app may lose some data", safety: .review,
             patterns: ["~/Library/Caches/*"],
             exclude: ["com.apple.*", "com.example.maccleaner*", "CloudKit", "FamilyCircle", "familycircled", "PassKit",
                       "GameKit", "AMSDataMigratorTool", "askpermissiond", "mbuseragent", "SiriTTS", "Google", "antigravity",
                       "ipatool", "figma-bridge", "motion-mcp"],
             details: "Most apps rebuild this folder. Some also keep downloads, updates or their state here, so look inside first, and quit the app before you delete it.", group: "App caches"),
    ]

    private static let system = [
        Rule(id: "maps-temp", category: .system, title: "Maps temporary files", note: "Maps may load places again", safety: .safe,
             patterns: ["~/Library/Containers/com.apple.geod/Data/tmp/*"], minAgeDays: 7, needsFullDiskAccess: true,
             details: "These are temporary files of the Maps service, older than a week. Nothing you saved in Maps is stored here.", group: "macOS caches"),
        Rule(id: "photo-analysis", category: .system, title: "Photo analysis cache", note: "Photos analyses the library again",
             safety: .review, patterns: ["~/Library/Containers/com.apple.mediaanalysisd/Data/Library/Caches"],
             keepFolder: true, needsFullDiskAccess: true,
             details: "Your photos stay. macOS may look through the library again for people and objects, which can keep the Mac busy for hours.", group: "macOS caches"),
        Rule(id: "speech", category: .system, title: "Speech model cache", note: "Speech may be slow at first", safety: .review,
             patterns: ["/private/var/tmp/SpeechModelCache"],
             details: "It holds a speech model, and it is not known which program made it. The model is probably created again when it is needed.", group: "macOS caches"),
        Rule(id: "container-caches", category: .caches, title: "$1", note: "The app may lose some data", safety: .review,
             patterns: ["~/Library/Containers/*/Data/Library/Caches"], exclude: ["com.apple.*"],
             keepFolder: true, needsFullDiskAccess: true,
             details: "Most apps rebuild this folder. Some keep downloads or their state here, so look inside first.", group: "App containers"),
    ]

    private static let files = [
        Rule(id: "trash", category: .files, title: "Trash", note: "Everything in it is gone for good", safety: .review,
             patterns: ["~/.Trash"], keepFolder: true, needsFullDiskAccess: true,
             details: "Everything in the Trash is deleted and cannot be put back. Look inside first.", group: "Trash"),
        Rule(id: "installers", category: .files, title: "$name", note: "May be your only copy", safety: .review,
             patterns: ["dmg", "pkg", "xip", "iso", "ipa", "zip"].map { "~/Downloads/*.\($0)" }, needsFullDiskAccess: true,
             details: "The file is deleted from Downloads and does not go to the Trash. Zip files can hold your own work, so check that you have another copy.", group: "Installers and archives"),
        Rule(id: "backups", category: .files, title: "Device backup $1", note: "The backup is gone for good", safety: .review,
             patterns: ["~/Library/Application Support/MobileSync/Backup/*"], needsFullDiskAccess: true,
             details: "A deleted backup cannot be restored. Keep it if this is the only backup of your iPhone or iPad.", group: "Device backups"),
    ]
}
