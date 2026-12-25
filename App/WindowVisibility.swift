import SwiftUI

/// Tells whether the window of the panel can be seen. The panel's views stay alive while it is closed.
struct WindowVisibility: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> Observer { Observer(onChange: onChange) }
    func updateNSView(_ view: Observer, context: Context) {}

    final class Observer: NSView {
        private let onChange: (Bool) -> Void

        init(onChange: @escaping (Bool) -> Void) {
            self.onChange = onChange
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("Not used") }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            NotificationCenter.default.removeObserver(self)
            guard let newWindow else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(report), name: NSWindow.didChangeOcclusionStateNotification, object: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            report()
        }

        @objc private func report() {
            let isVisible = window?.occlusionState.contains(.visible) ?? false
            // Not while SwiftUI is still building the view.
            DispatchQueue.main.async { [onChange] in onChange(isVisible) }
        }
    }
}
