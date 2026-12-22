import Cocoa
import SwiftUI

/// Takes the keyboard while it's open (Esc, 1–9) without bringing this app to the front.
private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Opens and closes the panel under the mascot. It closes on a click anywhere else, Esc, or the mascot again.
@available(macOS 14.0, *)
final class PanelController {
    let store: PanelStore
    private let panel: NSPanel
    /// The menu bar's bottom edge, the mascot's centre (nil if hidden) and the rightmost edge to use.
    private let anchor: () -> (top: CGFloat, tipX: CGFloat?, rightEdge: CGFloat, bottom: CGFloat)
    private var monitors: [Any] = []
    private var refresh: Timer?
    var onRefresh: () -> Void = {}

    var isOpen: Bool { panel.isVisible }

    init(store: PanelStore, anchor: @escaping () -> (top: CGFloat, tipX: CGFloat?, rightEdge: CGFloat, bottom: CGFloat)) {
        self.store = store
        self.anchor = anchor
        panel = KeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false   // the box draws its own hard pixel shadow
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let host = NSHostingView(rootView: PanelView(store: store))
        host.sizingOptions = []   // the window is as tall as the screen allows; the box hangs from its top
        panel.contentView = host
    }

    func open() {
        guard !isOpen else { return }
        let a = anchor()
        let width = PanelView.totalWidth
        let minX = min(a.tipX.map { $0 - PanelView.tipX } ?? (a.rightEdge - width), a.rightEdge - width)
        store.showTail = a.tipX != nil
        store.showIdle = false
        panel.setFrame(NSRect(x: minX, y: a.bottom, width: width, height: a.top - a.bottom), display: true)
        panel.orderFrontRegardless()
        panel.makeKey()
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in self?.close() },
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in self?.key(e) == true ? nil : e },
        ].compactMap { $0 }
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.onRefresh() }   // times tick
        RunLoop.main.add(t, forMode: .common)
        refresh = t
    }

    func close() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        refresh?.invalidate()
        refresh = nil
        panel.orderOut(nil)
    }

    private func key(_ e: NSEvent) -> Bool {
        if e.keyCode == 53 { close(); return true }   // Esc
        guard let n = e.charactersIgnoringModifiers.flatMap({ Int($0) }), n >= 1 else { return false }
        let ids = store.model.jumpOrder
        if n <= ids.count { store.onOpen(ids[n - 1]) }
        return true
    }
}
