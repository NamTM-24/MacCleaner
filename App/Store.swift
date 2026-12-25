import AppKit
import Observation
import ServiceManagement
import SwiftUI

@MainActor @Observable
final class Store {
    enum Phase { case idle, scanning, confirming, cleaning }

    private(set) var phase = Phase.idle
    private(set) var items: [Item] = []
    private(set) var selected: Set<Item.ID> = []
    private(set) var blocked: [Item.ID: [Unlock]] = [:]
    private(set) var problems: [Item.ID: String] = [:]
    private(set) var cleaning: Set<Item.ID> = []
    /// Items whose apps are being quit.
    private(set) var unlocking: Set<Item.ID> = []
    private(set) var agentCount = 0
    private(set) var freed: Int64?
    private(set) var space = Disk.startupSpace()
    private(set) var fullAccess = Disk.hasFullAccess
    private(set) var opensAtLogin = SMAppService.mainApp.status == .enabled

    @ObservationIgnored private var lastScan = Date.distantPast
    @ObservationIgnored private var scannedWithAccess = false
    @ObservationIgnored private var booted: Set<String> = []

    init() {
        openAtLoginOnFirstRun()
        scan()
    }

    // MARK: List

    func items(in category: Category) -> [Item] { items.filter { $0.rule.category == category } }

    func isBusy(_ item: Item) -> Bool { cleaning.contains(item.id) || unlocking.contains(item.id) }

    /// What can be freed, without what is only shown.
    func size(of items: [Item]) -> Int64 { items.filter(\.canBeDeleted).reduce(0) { $0 + $1.size } }

    func isFree(_ item: Item) -> Bool { item.canBeDeleted && blocked[item.id] == nil }

    func selectedItems(in category: Category) -> [Item] { selectedItems.filter { $0.rule.category == category } }

    var selectedItems: [Item] { items.filter { selected.contains($0.id) && isFree($0) } }

    func toggle(_ item: Item) {
        guard phase != .cleaning, isFree(item) else { return }
        if selected.remove(item.id) == nil { selected.insert(item.id) }
        if phase == .confirming { phase = .idle }
    }

    /// Free items that come back by themselves.
    var safeIDs: Set<Item.ID> {
        Set(items.filter { $0.rule.safety == .safe && isFree($0) }.map(\.id))
    }

    /// Exactly the safe items: anything else that was selected is dropped.
    func selectSafe() {
        guard phase == .idle else { return }
        withAnimation(.smooth) { selected = safeIDs }
    }

    func deselectAll() {
        guard phase == .idle else { return }
        withAnimation(.smooth) { selected = [] }
    }

    /// Selects every free item of the group, or none when all of them are selected.
    func toggle(_ group: ItemGroup) {
        let free = group.items.filter(isFree).map(\.id)
        guard phase != .cleaning, !free.isEmpty else { return }
        if selected.isSuperset(of: free) { selected.subtract(free) } else { selected.formUnion(free) }
        if phase == .confirming { phase = .idle }
    }

    // MARK: Scan

    func panelOpened() {
        space = Disk.startupSpace()
        opensAtLogin = SMAppService.mainApp.status == .enabled
        withAnimation(.smooth) { fullAccess = Disk.hasFullAccess }
        if phase == .idle, fullAccess != scannedWithAccess || Date().timeIntervalSince(lastScan) > 600 {
            scan()
        }
    }

    func unlocks(of items: [Item]) -> [Unlock] { items.flatMap { blocked[$0.id] ?? [] }.unique }

    func scan() {
        guard phase == .idle || phase == .confirming else { return }
        phase = .scanning
        scannedWithAccess = Disk.hasFullAccess
        items = []
        selected = []
        blocked = [:]
        problems = [:]
        freed = nil
        agentCount = 0
        Task {
            let agents = Counter()
            let running = Running.now()
            booted = await Simulators.booted() ?? []
            for await item in Scanner().scan(agents: agents) {
                let unlocks = unlocks(for: item, running)
                withAnimation(.smooth) {
                    items.append(item)
                    blocked[item.id] = unlocks
                    if item.rule.safety == .safe, unlocks == nil { selected.insert(item.id) }
                    agentCount = agents.count
                }
            }
            agentCount = agents.count
            lastScan = .now
            space = Disk.startupSpace()
            withAnimation(.smooth) { phase = .idle }
        }
    }

    private func unlocks(for item: Item, _ running: Running) -> [Unlock]? {
        let unlocks = running.unlocks(for: item, booted: booted)
        return unlocks.isEmpty ? nil : unlocks
    }

    /// Apps open and close while the list is shown. An item that becomes free is not selected by itself.
    func refreshBlocked() async {
        guard phase != .cleaning, !items.isEmpty else { return }
        let running = await Task.detached(priority: .utility) { Running.now() }.value
        // Every simulator that is on has a launchd_sim, so simctl is only asked when there is one.
        let now = running.processes.contains("launchd_sim") ? await Simulators.booted() ?? booted : []
        guard phase != .cleaning else { return }
        booted = now
        var blocked: [Item.ID: [Unlock]] = [:]
        for item in items { blocked[item.id] = unlocks(for: item, running) }
        guard blocked != self.blocked else { return }
        withAnimation(.smooth) {
            for id in self.blocked.keys where blocked[id] == nil { problems[id] = nil }
            self.blocked = blocked
            selected.subtract(blocked.keys)
        }
    }

    /// Quits what uses the items and ticks those that become free. Deletes nothing.
    func unlock(_ locked: [Item]) {
        let ids = Set(locked.filter(\.canBeDeleted).map(\.id))
        guard phase != .cleaning, unlocking.isDisjoint(with: ids) else { return }
        let unlocks = unlocks(of: locked)
        withAnimation(.smooth) {
            unlocking.formUnion(ids)
            for id in ids { problems[id] = nil }
        }
        Task {
            for unlock in unlocks { await unlock.perform() }
            // An app may be asking whether to save.
            for _ in 0..<60 {
                await refreshBlocked()
                if ids.allSatisfy({ blocked[$0] == nil }) { break }
                try? await Task.sleep(for: .milliseconds(500))
            }
            withAnimation(.smooth) {
                unlocking.subtract(ids)
                // More would be deleted than was asked about.
                if phase == .confirming { phase = .idle }
                for id in ids where items.contains(where: { $0.id == id }) {
                    if blocked[id] == nil { selected.insert(id) } else { problems[id] = "Still in use" }
                }
            }
        }
    }

    // MARK: Clean

    func askToClean() { withAnimation(.smooth) { phase = .confirming } }
    func cancelClean() { withAnimation(.smooth) { phase = .idle } }

    func clean() {
        let chosen = selectedItems
        guard phase == .confirming, !chosen.isEmpty else { return }
        withAnimation(.smooth) {
            phase = .cleaning
            freed = 0
            problems = [:]
            cleaning = Set(chosen.map(\.id))
        }
        Task {
            for await result in Cleaner().clean(chosen) {
                withAnimation(.smooth) {
                    freed = (freed ?? 0) + result.freed
                    cleaning.remove(result.id)
                    selected.remove(result.id)
                    if let problem = result.problem {
                        problems[result.id] = problem
                        if let index = items.firstIndex(where: { $0.id == result.id }) { items[index].size -= result.freed }
                    } else {
                        items.removeAll { $0.id == result.id }
                    }
                }
            }
            withAnimation(.smooth) {
                space = Disk.startupSpace()
                phase = .idle
            }
        }
    }

    // MARK: Open at login

    private func openAtLoginOnFirstRun() {
        let key = "askedToOpenAtLogin"
        // A build run from Xcode must not register itself.
        guard Bundle.main.bundlePath.contains("/Applications/"), !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        setOpensAtLogin(true)
    }

    func setOpensAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Open at login: %@", error.localizedDescription)
        }
        if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }

    func openFullDiskAccess() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }

    func showInFinder(_ item: Item) {
        NSWorkspace.shared.activateFileViewerSelecting(item.paths.map { URL(filePath: $0) })
    }
}
