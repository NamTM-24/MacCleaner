import SwiftUI

extension Int64 {
    var bytes: String { formatted(.byteCount(style: .file)) }
}

private extension Category {
    var symbol: String {
        switch self {
        case .xcode: "hammer"
        case .simulators: "ipad.and.iphone"
        case .caches: "clock.arrow.circlepath"
        case .possible: "questionmark.folder"
        case .library: "building.columns"
        case .packages: "shippingbox"
        case .system: "gearshape"
        case .files: "trash"
        }
    }
}

struct Panel: View {
    let store: Store
    @State private var category = Category.xcode
    @State private var open: Set<ItemGroup.ID> = []
    /// The way into the item that is being looked at; empty = the list.
    @State private var trail: [Place] = []
    @State private var explanation: Explanation?
    @State private var isVisible = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            header.padding(16)
            Divider()
            HStack(spacing: 0) {
                sidebar.frame(width: 192)
                Divider()
                ZStack {
                    if let place = trail.last {
                        PreviewPage(place: place, onExplain: explain) {
                            withAnimation(.smooth) { _ = trail.removeLast() }
                        } onOpen: { next in
                            withAnimation(.smooth) { trail.append(next) }
                        }
                        .id(place.id)
                        .transition(.opacity)
                    } else {
                        list
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            footer.padding(16)
        }
        .allowsHitTesting(explanation == nil)
        .accessibilityHidden(explanation != nil)
        .overlay {
            if let explanation {
                ExplanationOverlay(explanation: explanation) {
                    withAnimation(.smooth) { self.explanation = nil }
                }
                .transition(.opacity)
            }
        }
        .frame(width: 640, height: 680)
        .fontWeight(.medium)
        .transaction { if reduceMotion { $0.animation = nil } }
        .onAppear { store.panelOpened() }
        // The panel's view stays alive while it is closed, so appearing is not enough.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in store.panelOpened() }
        .onChange(of: store.phase) { _, phase in
            if phase == .scanning || phase == .cleaning { withAnimation(.smooth) { trail = [] } }
        }
        .background { WindowVisibility { isVisible = $0 } }
        // Locks come and go by themselves while the panel can be seen; nothing is checked while it is hidden.
        .task(id: isVisible) {
            while isVisible, !Task.isCancelled {
                await store.refreshBlocked()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(store.space.free.bytes) free").font(.title2.weight(.semibold))
                Text("of \(store.space.total.bytes)").foregroundStyle(.secondary)
                Spacer()
                Button("Scan again", systemImage: "arrow.clockwise") { store.scan() }
                    .disabled(store.phase == .scanning || store.phase == .cleaning)
                Menu("More", systemImage: "ellipsis") {
                    Toggle("Open at Login", isOn: Binding { store.opensAtLogin } set: { store.setOpensAtLogin($0) })
                    Divider()
                    Button("Quit Mac Cleaner") { NSApp.terminate(nil) }
                }
                .menuIndicator(.hidden)
                .fixedSize()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .menuStyle(.borderlessButton)

            ProgressView(value: Double(store.space.total - store.space.free), total: Double(max(store.space.total, 1)))
                .accessibilityLabel("Used space")
        }
        .monospacedDigit()
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            ForEach(Category.allCases) { sidebarRow($0) }
            Spacer(minLength: 0)
            if !store.fullAccess { accessNote }
        }
        .padding(8)
    }

    private func sidebarRow(_ category: Category) -> some View {
        let isShown = category == self.category
        let isFaded = category == .possible
        let chosen = store.selectedItems(in: category)
        return Button {
            withAnimation(.smooth) {
                self.category = category
                trail = []
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: category.symbol)
                    .foregroundStyle(isFaded ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint)).frame(width: 20)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 0) {
                        Text(category.rawValue).lineLimit(1)
                            .foregroundStyle(isFaded ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                        if isFaded { WarningMark(isSerious: true).padding(.leading, 4) }
                    }
                    Text(store.size(of: store.items(in: category)).bytes)
                        .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer(minLength: 0)
                if !chosen.isEmpty {
                    Text(chosen.count.formatted()).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                        .accessibilityLabel("\(chosen.count) selected")
                }
            }
            .padding(8)
            .background(.quaternary.opacity(isShown ? 1 : 0), in: .rect(cornerRadius: 8, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(isFaded ? "These may be more than caches. Look inside before you delete them." : category.rawValue)
        .accessibilityAddTraits(isShown ? .isSelected : [])
    }

    private var accessNote: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Trash, Downloads, backups and app containers need Full Disk Access.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Allow…") { store.openFullDiskAccess() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
    }

    // MARK: List

    private var list: some View {
        let items = store.items(in: category)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(ItemGroup.groups(of: items)) { group in
                    if group.items.count == 1 {
                        ItemRow(item: group.items[0], level: 0, store: store, onExplain: explain, onUnlock: askToUnlock, onExplainUnlock: explainUnlock,
                                onShowPaths: showPaths) { show(group.items[0]) }.transition(.opacity)
                    } else {
                        let isOpen = open.contains(group.id)
                        GroupRow(group: group, isOpen: isOpen, store: store, onExplain: explain, onUnlock: askToUnlock, onExplainUnlock: explainUnlock) {
                            withAnimation(.smooth) {
                                if open.remove(group.id) == nil { open.insert(group.id) }
                            }
                        }
                        .transition(.opacity)
                        if isOpen {
                            ForEach(group.items) { item in
                                ItemRow(item: item, level: 1, store: store, onExplain: explain, onUnlock: askToUnlock, onExplainUnlock: explainUnlock,
                                onShowPaths: showPaths) { show(item) }.transition(.opacity)
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 8)
        }
        .overlay {
            if items.isEmpty, store.phase == .idle {
                Text("Nothing to clean").foregroundStyle(.secondary).transition(.opacity)
            }
        }
        .id(category)
        .transition(.opacity)
        .frame(maxWidth: .infinity)
    }

    private func explain(_ title: String, _ items: [Item]) {
        withAnimation(.smooth) { explanation = Explanation(title: title, items: items) }
    }

    private func askToUnlock(_ title: String, _ items: [Item]) {
        let items = items.filter(\.canBeDeleted)
        let unlocks = store.unlocks(of: items)
        let doable = unlocks.filter { $0.action != nil }
        guard !doable.isEmpty else { return explainUnlock(title, items) }
        let names = items.map(\.title)
        let steps = doable.map(\.promise)
            + unlocks.filter { $0.action == nil }.map { "You do this yourself: " + $0.step }
            + ["Tick \(Shorten.list(names).dropFirst(max(0, names.count - 3)).first ?? names.joined(separator: ", ")) "
                + "(\(store.size(of: items).bytes)). Nothing is deleted until you click Clean."]
        let confirm = Explanation.Confirm(label: doable.count == 1 ? doable[0].short.last ?? "Continue" : "Continue") { store.unlock(items) }
        withAnimation(.smooth) { explanation = Explanation(title: "Are you sure?", steps: steps, confirm: confirm) }
    }

    private func showPaths(_ item: Item) {
        let paths = item.paths.map { ($0 as NSString).abbreviatingWithTildeInPath }
        withAnimation(.smooth) { explanation = Explanation(title: "Where it is: \(item.title)", steps: paths) }
    }

    private func explainUnlock(_ title: String, _ items: [Item]) {
        withAnimation(.smooth) { explanation = Explanation(title: "\(title): how to delete", steps: store.unlocks(of: items).map(\.step)) }
    }

    private func show(_ item: Item) {
        withAnimation(.smooth) { trail = [Place(item: item)] }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Text(status).foregroundStyle(.secondary).monospacedDigit().contentTransition(.numericText())
                if store.phase == .confirming {
                    WarningLabel(text: chosenWarnings > 0 ? "\(chosenWarnings) can lose data or need a large download"
                                                          : "Some things will be slower or download again",
                                 isSerious: chosenWarnings > 0)
                        .font(.callout).lineLimit(1).transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            switch store.phase {
            case .scanning, .cleaning:
                ProgressView().controlSize(.small)
            case .confirming:
                Button("Cancel") { store.cancelClean() }.keyboardShortcut(.cancelAction)
                    .buttonStyle(.solid())
                Button("Delete", role: .destructive) { store.clean() }
                    .buttonStyle(.solid(.red))
            case .idle:
                Button("Select Safe") { store.selectSafe() }
                    .buttonStyle(.solid())
                    .disabled(store.safeIDs.isEmpty || store.selected == store.safeIDs)
                    .help("Selects only files that are rebuilt or downloaded again by themselves, and old logs")
                Button("Deselect All") { store.deselectAll() }
                    .buttonStyle(.solid(.red))
                    .disabled(store.selected.isEmpty)
                Button("Clean \(store.size(of: store.selectedItems).bytes)") { store.askToClean() }
                    .buttonStyle(.solid(.main))
                    .disabled(store.selectedItems.isEmpty)
            }
        }
        .frame(height: 32)
    }

    private var chosenWarnings: Int { store.selectedItems.count(where: \.isSerious) }

    private var status: String {
        let chosen = store.selectedItems
        return switch store.phase {
        case .scanning: "\(store.size(of: store.items).bytes) found by \(store.agentCount.formatted()) agents"
        case .cleaning: "Deleting, \((store.freed ?? 0).bytes) removed"
        case .confirming: "Delete \(chosen.count) items for good? \(store.size(of: chosen).bytes)"
        case .idle:
            if let freed = store.freed { "\(freed.bytes) removed" } else { "\(store.size(of: store.items).bytes) found" }
        }
    }
}

private enum Mark {
    case off, some, on, locked, busy, shown
}

private struct MarkView: View {
    let mark: Mark

    var body: some View {
        Group {
            if mark == .busy {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: symbol)
                    .foregroundStyle(mark == .on || mark == .some ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .contentTransition(.symbolEffect(.replace))
            }
        }
        .frame(width: 16)
    }

    private var symbol: String {
        switch mark {
        case .on: "checkmark.circle.fill"
        case .some: "minus.circle.fill"
        case .locked: "lock.fill"
        case .shown: "folder"
        case .off, .busy: "circle"
        }
    }
}

/// Lies behind a row, so that the warning in the row can be a button of its own.
private struct RowButton: View {
    let label: String
    let hint: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { Color.clear.contentShape(.rect) }
            .buttonStyle(.plain)
            .help(label)
            .accessibilityLabel(label)
            .accessibilityHint(hint)
    }
}

/// First level: the circle selects the whole group, the rest of the row opens it.
private struct GroupRow: View {
    let group: ItemGroup
    let isOpen: Bool
    let store: Store
    let onExplain: (String, [Item]) -> Void
    let onUnlock: (String, [Item]) -> Void
    let onExplainUnlock: (String, [Item]) -> Void
    let onOpen: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button { store.toggle(group) } label: {
                MarkView(mark: mark).padding(.leading, 16).padding(.trailing, 8)
                    .frame(maxHeight: .infinity).contentShape(.rect)
            }
            .disabled(free.isEmpty || store.phase == .cleaning)
            .accessibilityLabel("Select \(group.title)")
            .accessibilityAddTraits(mark == .on ? .isSelected : [])
            HStack(spacing: 8) {
                RowText(size: group.size, unlocks: free.isEmpty ? store.unlocks(of: group.items) : [], hasDetail: true, isBusy: mark == .busy) {
                    onUnlock(group.title, group.items)
                } onExplainUnlock: {
                    onExplainUnlock(group.title, group.items)
                } title: {
                    FittingText(full: group.title, lines: 2).allowsHitTesting(false)
                } detail: {
                    Text(detail).foregroundStyle(.secondary).allowsHitTesting(false)
                } warning: {
                    WarningButton(text: group.effects.joined(separator: " · "), shorter: Shorten.list(group.effects, separator: " · "),
                                  isSerious: group.items.contains(where: \.isSerious),
                                  isWarning: group.items.contains(where: \.canBeDeleted)) { onExplain(group.title, group.items) }
                }
                Image(systemName: "chevron.right")
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .frame(width: 16).allowsHitTesting(false)
            }
            .padding(.trailing, 16).padding(.vertical, 4)
            .background { RowButton(label: group.title, hint: isOpen ? "Hides the items" : "Shows the items", action: onOpen) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .buttonStyle(.plain)
    }

    private var free: [Item] { group.items.filter(store.isFree) }
    private var chosen: Int { free.count { store.selected.contains($0.id) } }

    private var mark: Mark {
        if group.items.contains(where: { store.isBusy($0) }) { return .busy }
        if free.isEmpty { return locked == 0 ? .shown : .locked }
        return chosen == 0 ? .off : chosen == free.count ? .on : .some
    }

    private var locked: Int { group.items.count { store.blocked[$0.id] != nil } }

    private var detail: String {
        var parts = ["\(group.items.count) items"]
        if chosen > 0 { parts.append("\(chosen) selected") }
        if locked > 0 { parts.append("\(locked) in use") }
        return parts.joined(separator: ", ")
    }
}

/// Second level, or an item without similar ones: the circle selects it, the rest of the row looks inside.
private struct ItemRow: View {
    let item: Item
    let level: CGFloat
    let store: Store
    let onExplain: (String, [Item]) -> Void
    let onUnlock: (String, [Item]) -> Void
    let onExplainUnlock: (String, [Item]) -> Void
    let onShowPaths: (Item) -> Void
    let onOpen: () -> Void

    var body: some View {
        let unlocks = store.blocked[item.id] ?? []
        let isOn = store.selected.contains(item.id)
        let isBusy = store.isBusy(item)
        let problem = store.problems[item.id]
        HStack(spacing: 0) {
            Button { store.toggle(item) } label: {
                MarkView(mark: isBusy ? .busy : !item.canBeDeleted ? .shown : !unlocks.isEmpty ? .locked : isOn ? .on : .off)
                    .padding(.leading, 16 + 24 * level).padding(.trailing, 8)
                    .frame(maxHeight: .infinity).contentShape(.rect)
            }
            .disabled(!store.isFree(item) || store.phase == .cleaning)
            .accessibilityLabel("Select \(item.title)")
            .accessibilityAddTraits(isOn ? .isSelected : [])
            HStack(spacing: 8) {
                RowText(size: item.size, unlocks: unlocks, hasDetail: problem != nil, isBusy: isBusy) {
                    onUnlock(item.title, [item])
                } onExplainUnlock: {
                    onExplainUnlock(item.title, [item])
                } title: {
                    VStack(alignment: .leading, spacing: 0) {
                        FittingText(full: item.title, shorter: Shorten.title(item.title), lines: 2,
                                    // Below a group all items leave out what the group already says.
                                    startsShort: level > 0).allowsHitTesting(false)
                        if !item.paths.isEmpty { PathLine(paths: item.paths) { onShowPaths(item) } }
                    }
                } detail: {
                    if let problem { Text(problem).foregroundStyle(.red).allowsHitTesting(false) }
                } warning: {
                    if problem == nil {
                        WarningButton(text: item.rule.note, isSerious: item.isSerious, isWarning: item.canBeDeleted) { onExplain(item.title, [item]) }
                    }
                }
                Image(systemName: "eye").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .frame(width: 16).allowsHitTesting(false)
            }
            .padding(.trailing, 16).padding(.vertical, 4)
            .background {
                RowButton(label: item.title, hint: "Shows what is inside", action: onOpen)
                    .disabled(item.paths.isEmpty || store.phase == .cleaning)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .buttonStyle(.plain)
        .contextMenu {
            Button("Show in Finder") { store.showInFinder(item) }
        }
    }
}
