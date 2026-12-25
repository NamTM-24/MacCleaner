import SwiftUI

extension ShapeStyle where Self == Color {
    /// System yellow; darkened on a light background, where plain yellow text cannot be read.
    static var warning: Color {
        Color(nsColor: .init(name: nil) {
            $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? .systemYellow : .systemYellow.blended(withFraction: 0.55, of: .black) ?? .systemYellow
        })
    }
}

/// Filled = something can be lost; outlined = only slower, or downloaded again.
struct WarningMark: View {
    let isSerious: Bool

    var body: some View {
        Image(systemName: isSerious ? "exclamationmark.triangle.fill" : "exclamationmark.triangle")
            .foregroundStyle(.warning)
            .accessibilityLabel(isSerious ? "Warning" : "Minor effect")
    }
}

/// What deleting an item costs. Filled = something can be lost; outlined = only slower, or downloaded again.
struct WarningLabel: View {
    let text: String
    var shorter: [String] = []
    let isSerious: Bool
    /// False for a plain remark about something that is only shown.
    var isWarning = true

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            if isWarning {
                WarningMark(isSerious: isSerious).padding(.trailing, 4)
            }
            FittingText(full: text, shorter: shorter)
        }
        .foregroundStyle(isWarning ? AnyShapeStyle(.warning) : AnyShapeStyle(.secondary))
    }
}

/// The short warning; a click opens the whole explanation.
struct WarningButton: View {
    let text: String
    var shorter: [String] = []
    let isSerious: Bool
    /// False for a plain remark about something that is only shown.
    var isWarning = true
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 0) {
                WarningLabel(text: text, shorter: shorter, isSerious: isSerious, isWarning: isWarning)
                Image(systemName: "chevron.down.circle").padding(.leading, 4)
                    .foregroundStyle(isWarning ? AnyShapeStyle(.warning) : AnyShapeStyle(.secondary))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Explain")
        .accessibilityHint("Explains what happens")
    }
}

/// What a row says. A locked row has what to do, in red, below its size; the warning then gets a line of its own if needed.
struct RowText<Title: View, Detail: View, Warning: View>: View {
    let size: Int64
    /// Empty when the row is not locked.
    let unlocks: [Unlock]
    let hasDetail: Bool
    let isBusy: Bool
    /// Asks before doing it.
    let onUnlock: () -> Void
    /// Only explains it; offered when there are several steps.
    let onExplainUnlock: () -> Void
    @ViewBuilder let title: Title
    @ViewBuilder let detail: Detail
    @ViewBuilder let warning: Warning

    var body: some View {
        if unlocks.isEmpty {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    title
                    // On one line when both fit, otherwise below each other.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { detail; warning }
                        VStack(alignment: .leading, spacing: 0) { detail; warning }
                    }
                    .font(.callout).lineLimit(1)
                }
                Spacer(minLength: 8)
                sizeText
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 0) { title; Spacer(minLength: 8); sizeText }
                Group {
                    if hasDetail {
                        HStack(spacing: 0) { detail.fixedSize(); Spacer(minLength: 8); unlock }
                        warning
                    } else {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 0) { warning; Spacer(minLength: 8); unlock }
                            VStack(alignment: .leading, spacing: 0) {
                                warning
                                HStack(spacing: 0) { Spacer(minLength: 0); unlock }
                            }
                        }
                    }
                }
                .font(.callout).lineLimit(1)
            }
        }
    }

    private var sizeText: some View { Text(size.bytes).monospacedDigit().fixedSize().allowsHitTesting(false) }

    private var unlock: some View {
        HStack(spacing: 0) {
            let text = FittingText(full: unlocks.texts[0], shorter: Array(unlocks.texts.dropFirst()))
            // A single step that only the user can do: the text already says all of it.
            if unlocks.count == 1, unlocks[0].action == nil {
                text.allowsHitTesting(false)
            } else {
                Button(action: onUnlock) { text.contentShape(.rect) }
                    .disabled(isBusy)
                    .accessibilityHint("Asks first, then does it")
            }
            if unlocks.count > 1 {
                Button(action: onExplainUnlock) {
                    Image(systemName: "chevron.down.circle").padding(.leading, 4).contentShape(.rect)
                }
                .help("Explain")
                .accessibilityLabel("How to delete it")
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.red)
    }
}

/// Where an item is, always on one line; with a button for the full paths when they are not all there.
struct PathLine: View {
    let paths: [String]
    let onExpand: () -> Void

    var body: some View {
        let places = Shorten.places(paths)
        ViewThatFits(in: .horizontal) {
            if paths.count == 1 { Text(places[0]).allowsHitTesting(false) }
            ForEach(Array(places.enumerated()), id: \.offset) { line($0.element) }
            line(places[places.count - 1]).truncationMode(.middle)
        }
        .font(.callout).lineLimit(1).foregroundStyle(.secondary)
    }

    private func line(_ place: String) -> some View {
        HStack(spacing: 0) {
            Text(place).allowsHitTesting(false)
            Button(action: onExpand) { Image(systemName: "chevron.down.circle").padding(.leading, 4).contentShape(.rect) }
                .buttonStyle(.plain).help("Show the full path").accessibilityLabel("Show the full path")
        }
    }
}

/// The full text behind a warning, for one item or for a group of similar ones; or numbered steps.
struct Explanation {
    struct Part: Identifiable {
        let rule: Rule
        let isWarning: Bool
        /// The items it is about; empty when it is about all of them.
        var names: [String]
        var id: String { rule.id }
    }

    let title: String
    let parts: [Part]
    var steps: [String] = []
    /// Set when it asks before doing the steps.
    var confirm: Confirm?

    struct Confirm {
        let label: String
        let action: () -> Void
    }

    init(title: String, steps: [String], confirm: Confirm? = nil) {
        self.title = title
        self.confirm = confirm
        self.steps = steps
        parts = []
    }

    init(title: String, items: [Item]) {
        self.title = title
        var parts: [Part] = []
        for item in items {
            if let index = parts.firstIndex(where: { $0.rule.id == item.rule.id }) {
                parts[index].names.append(item.title)
            } else {
                parts.append(Part(rule: item.rule, isWarning: item.canBeDeleted, names: [item.title]))
            }
        }
        if parts.count == 1 { parts[0].names = [] }
        self.parts = parts
    }
}

/// Drawn inside the panel: a system alert would take the focus and close the menu bar panel.
struct ExplanationOverlay: View {
    let explanation: Explanation
    let onClose: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.5).contentShape(.rect).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 16) {
                FittingText(full: explanation.title, shorter: Shorten.title(explanation.title), lines: 2).font(.headline)
                ViewThatFits(in: .vertical) {
                    texts
                    ScrollView { texts }
                }
                HStack(spacing: 8) {
                    if let confirm = explanation.confirm {
                        Button("Cancel", action: onClose).buttonStyle(.solid()).keyboardShortcut(.cancelAction)
                        Button(confirm.label) { onClose(); confirm.action() }.buttonStyle(.solid(.red))
                    } else {
                        Button("OK", action: onClose).buttonStyle(.solid(.main)).keyboardShortcut(.defaultAction)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(20)
            .frame(width: 400)
            .fixedSize(horizontal: false, vertical: explanation.parts.count < 4 && explanation.steps.count < 6)
            .background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 36, style: .continuous))
            .padding(.vertical, 40)
            .accessibilityAddTraits(.isModal)
        }
    }

    private var texts: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(explanation.steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if explanation.steps.count > 1 { Text("\(index + 1).").foregroundStyle(.secondary).monospacedDigit() }
                    Text(step).textSelection(.enabled)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(explanation.parts) { part in
                VStack(alignment: .leading, spacing: 0) {
                    if !part.names.isEmpty { FittingText(full: part.names.joined(separator: ", "), shorter: Shorten.list(part.names)) }
                    WarningLabel(text: part.rule.note, isSerious: part.rule.safety == .review, isWarning: part.isWarning)
                    Text(part.rule.details).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
