import SwiftUI

/// The whole text if it fits, else the longest shorter version that does, else as many lines as allowed.
/// Only when that is not enough either is the text cut with "…".
struct FittingText: View {
    let full: String
    var shorter: [String] = []
    var lines = 1
    /// Shows a shorter version even where the whole text would fit.
    var startsShort = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            // By position: two versions can be the same text, and equal IDs crash here.
            ForEach(Array(versions.enumerated()), id: \.offset) { Text($0.element).lineLimit(1) }
            Text(shorter.last ?? full).lineLimit(lines).truncationMode(.middle)
        }
        .help(full)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(full)
    }

    private var versions: [String] { startsShort && !shorter.isEmpty ? shorter : [full] + shorter }
}
