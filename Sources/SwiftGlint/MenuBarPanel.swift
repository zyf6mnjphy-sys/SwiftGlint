import AppKit
import SwiftUI

@MainActor
final class MenuBarPanel: NSObject, NSWindowDelegate {
    private var panel: KeyablePanel?
    private var outsideClick: Any?
    private var escapeKey: Any?
    private var anchor: NSRect?
    private var height: CGFloat = 300
    private let onClose: () -> Void

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
    }

    var isVisible: Bool { panel?.isVisible == true }

    func show(state: AppState, actions: LookupPanelActions, at anchor: NSRect?) {
        self.anchor = anchor
        if let panel {
            // Reopening from a different entry point must refresh the navigation action.
            if let hosting = panel.contentView as? NSHostingView<LookupPanelView> {
                hosting.rootView = LookupPanelView(state: state, actions: actions, sizeChanged: hosting.rootView.sizeChanged)
            }
            position()
            panel.makeKeyAndOrderFront(nil)
            state.focusRequest += 1
            return
        }
        let window = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: 328, height: height),
                                  styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        let hosting = NSHostingView(rootView: LookupPanelView(state: state, actions: actions) { [weak self, weak window] height in
            DispatchQueue.main.async {
                guard let self, let window, self.panel === window else { return }
                self.height = height.rounded(.up)
                self.position()
            }
        })
        let initialHeight = hosting.fittingSize.height
        if initialHeight > 0 { height = initialHeight.rounded(.up) }
        hosting.sizingOptions = []
        window.title = "SwiftGlint"
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .popUpMenu
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = false
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.delegate = self
        panel = window

        position()
        window.makeKeyAndOrderFront(nil)
        state.focusRequest += 1
        outsideClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
        escapeKey = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak window] event in
            guard event.window === window, event.keyCode == 53 else { return event }
            self?.close()
            return nil
        }
    }

    func close() {
        guard let window = panel else { return }
        if let outsideClick { NSEvent.removeMonitor(outsideClick) }
        if let escapeKey { NSEvent.removeMonitor(escapeKey) }
        outsideClick = nil
        escapeKey = nil
        panel = nil
        window.delegate = nil
        window.close()
        onClose()
    }

    func windowDidResignKey(_ notification: Notification) {
        if notification.object as? NSPanel === panel { close() }
    }

    private func position() {
        let center = anchor.map { NSPoint(x: $0.midX, y: $0.midY) } ?? NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.main else { return }
        let visible = screen.visibleFrame.insetBy(dx: 6, dy: 6)
        let width: CGFloat = 328
        let x = min(max(anchor.map { $0.midX - width / 2 } ?? visible.maxX - width, visible.minX), visible.maxX - width)
        let top = min(anchor.map { $0.minY - 4 } ?? visible.maxY, visible.maxY)
        let y = max(visible.minY, top - height)
        let frame = NSRect(x: x.rounded(), y: y.rounded(), width: width, height: height)
        if panel?.frame != frame { panel?.setFrame(frame, display: true) }
    }
}

private final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
