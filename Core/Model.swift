import Foundation

enum Category: String, CaseIterable, Sendable, Identifiable {
    case xcode = "Xcode"
    case simulators = "Simulators"
    case caches = "Caches"
    case library = "Library"
    case packages = "Packages"
    case system = "System Data"
    case files = "Trash & Downloads"
    /// Found by name inside an app's own data, not in a standard place, so it comes last and is faded.
    case possible = "Possible Caches"

    var id: String { rawValue }
}

enum Safety: Sendable {
    /// Comes back by itself; preselected.
    case safe
    /// Costs a download, or something is gone for good; never preselected.
    case review
}

/// One kind of deletable location. Only paths that match a rule can ever be deleted.
struct Rule: Sendable, Identifiable {
    let id: String
    let category: Category
    /// Shown for the item. `$1` = the name matched by the first wildcard, without Xcode's 28-letter hash;
    /// `$name` = the name of the file or folder itself.
    let title: String
    /// What deleting it costs; shown as a warning, so it has to fit on one short line.
    let note: String
    let safety: Safety
    /// `~` = home, `$CACHE` = this user's cache folder in /private/var/folders,
    /// `$DERIVED` and `$ARCHIVES` = the folders set in Xcode; the others = package tools moved elsewhere.
    /// `*` and `?` match within one path component. Matches with the same title are one item.
    let patterns: [String]
    /// Names (fnmatch) of matches, or of the `$1` folder, to leave alone.
    var exclude: [String] = []
    /// Names that must lie beside a match. They show that a folder really is what its name says.
    var neighbours: [String] = []
    /// Processes that must not be running.
    var apps: [String] = []
    /// Empty the folder but keep the folder itself.
    var keepFolder = false
    /// Only matches not modified for this many days.
    var minAgeDays = 0
    /// macOS asks about these folders one by one unless the app has Full Disk Access.
    var needsFullDiskAccess = false
    /// Can go while a program has it open, such as logs.
    var mayBeOpen = false
    /// The whole explanation behind the note.
    var details: String
    /// Items of a category with the same group form one level in the list. `$1` as in the title.
    var group: String
}

enum Action: Sendable, Equatable {
    case remove
    /// Apple's simctl deletes it.
    case simctl([String])
    /// Never deleted, only listed.
    case show
}

struct Item: Sendable, Identifiable {
    let id: String
    let rule: Rule
    let title: String
    /// Everything one rule lists under the same title is one item.
    var paths: [String]
    var action = Action.remove
    /// The app or bundle ID in the path; it must not be running.
    var owner: String?
    /// The simulators it belongs to; they must be shut down.
    var simulators: Set<String> = []
    var size: Int64 = 0

    /// Deleting it can lose something, or costs a large download. Otherwise it only costs some time.
    var isSerious: Bool { canBeDeleted && rule.safety == .review }

    var canBeDeleted: Bool { action != .show }

    var group: String { rule.group.replacingOccurrences(of: "$1", with: owner ?? "") }
}

/// One row on the first level: similar items, or a single item on its own.
struct ItemGroup: Identifiable {
    let title: String
    let items: [Item]

    var id: String { items[0].rule.category.rawValue + "/" + title }
    /// What can be freed; only when that is nothing, what is shown.
    var size: Int64 {
        let free = items.filter(\.canBeDeleted)
        return (free.isEmpty ? items : free).reduce(0) { $0 + $1.size }
    }

    /// What deleting the group costs: every effect once, those that can lose something first.
    var effects: [String] {
        var seen: Set<String> = []
        let items = items.contains(where: \.canBeDeleted) ? items.filter(\.canBeDeleted) : items
        return (items.filter(\.isSerious) + items.filter { !$0.isSerious }).map(\.rule.note).filter { seen.insert($0).inserted }
    }

    /// Largest first, on both levels.
    static func groups(of items: [Item]) -> [ItemGroup] {
        Dictionary(grouping: items, by: \.group)
            .map { ItemGroup(title: $0, items: $1.sorted { $0.size > $1.size }) }
            .sorted { ($0.size, $1.title) > ($1.size, $0.title) }
    }
}
