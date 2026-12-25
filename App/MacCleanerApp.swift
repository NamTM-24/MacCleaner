import SwiftUI

@main
enum Main {
    static func main() async {
        if CommandLine.arguments.contains("--scan") {
            await printScan()
        } else {
            MacCleanerApp.main()
        }
    }

    /// `MacCleaner --scan` prints the list and deletes nothing.
    private static func printScan() async {
        let agents = Counter()
        let start = ContinuousClock.now
        let running = Running.now()
        var items: [Item] = []
        for await item in Scanner().scan(agents: agents) {
            items.append(item)
        }
        for item in items.sorted(by: { $0.size > $1.size }) {
            let state = !item.canBeDeleted ? "shown" : await running.blocker(for: item, checkSimulators: false) ?? (item.rule.safety == .safe ? "safe" : "review")
            print(item.size.formatted(.byteCount(style: .file)), state, item.rule.category.rawValue, item.title, "\(item.paths.count): " + (item.paths.first ?? ""),
                  separator: " | ")
        }
        let total = items.filter(\.canBeDeleted).reduce(0) { $0 + $1.size }
        print("\(items.count) items, \(total.formatted(.byteCount(style: .file))), \(agents.count) agents, "
            + "\(ContinuousClock.now - start)")
    }
}

struct MacCleanerApp: App {
    @State private var store = Store()

    var body: some Scene {
        MenuBarExtra("Mac Cleaner", systemImage: "internaldrive") {
            Panel(store: store)
        }
        .menuBarExtraStyle(.window)
    }
}
