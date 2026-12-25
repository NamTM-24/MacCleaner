import SwiftUI

/// Plain opaque fill. The system's coloured buttons are Liquid Glass here, and their tint
/// spreads into the glass of the panel and of the buttons beside them.
struct SolidButtonStyle: ButtonStyle {
    enum Role { case normal, main, red }
    let role: Role
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.semibold)
            .foregroundStyle(role == .normal || !isEnabled ? AnyShapeStyle(.primary) : AnyShapeStyle(.white))
            .padding(.horizontal, 16)
            .frame(height: 32)
            .background(isEnabled ? fill : Self.gray, in: .capsule)
            .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.7 : 1)
            .contentShape(.capsule)
    }

    private static let gray = Color(nsColor: .init(name: nil) {
        $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 0.25, alpha: 1) : NSColor(white: 0.86, alpha: 1)
    })

    /// Darkened so that the white text stays easy to read.
    private var fill: Color {
        switch role {
        case .normal: Self.gray
        case .main: .blue.mix(with: .black, by: 0.25)
        case .red: .red.mix(with: .black, by: 0.25)
        }
    }
}

extension ButtonStyle where Self == SolidButtonStyle {
    static func solid(_ role: SolidButtonStyle.Role = .normal) -> SolidButtonStyle { SolidButtonStyle(role: role) }
}
