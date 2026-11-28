import AppKit
import SwiftUI

/// Asks `shouldClose` before the window closes (close button, ⌘W). SwiftUI has no such hook, so this puts a
/// proxy in front of the window's delegate that answers `windowShouldClose` and forwards everything else.
struct WindowCloseGuard: NSViewRepresentable {
    let shouldClose: @MainActor () -> Bool

    func makeNSView(context: Context) -> GuardView {
        let view = GuardView()
        view.shouldClose = shouldClose
        return view
    }

    func updateNSView(_ view: GuardView, context: Context) {
        view.shouldClose = shouldClose
        view.install()
    }

    final class GuardView: NSView {
        var shouldClose: (@MainActor () -> Bool)?
        private let proxy = CloseProxy()

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            install()
        }

        /// (Re)installs the proxy, also if SwiftUI replaced the delegate since.
        func install() {
            guard let window, window.delegate !== proxy else { return }
            proxy.original = window.delegate
            proxy.shouldClose = { [weak self] in self?.shouldClose?() ?? true }
            window.delegate = proxy
        }
    }
}

private final class CloseProxy: NSObject, NSWindowDelegate {
    nonisolated(unsafe) weak var original: (any NSWindowDelegate)?
    var shouldClose: (@MainActor () -> Bool)?

    override nonisolated func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || (original?.responds(to: selector) ?? false)
    }

    override nonisolated func forwardingTarget(for selector: Selector!) -> Any? {
        if let original, original.responds(to: selector) { return original }
        return super.forwardingTarget(for: selector)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard shouldClose?() ?? true else { return false }
        return original?.windowShouldClose?(sender) ?? true
    }
}
