import AppKit
import ApplicationServices
import Carbon
import SwiftGlintCore

@MainActor
final class IMECandidateMonitor: NSObject {
    private let onChange: (CandidateDwell.Change) -> Void
    private let onQuickSpeak: () -> Void
    private let reader = AXCandidateReader()
    private var dwell = CandidateDwell()
    private var delay = 0.1
    private var enabled = false
    private var source: ChineseInputSource?
    private var hostPID: pid_t?
    private var inputMethodPID: pid_t?
    private var observer: AXObserver?
    private var inputEvents: Any?
    private var hoverEvents: Any?
    private var timer: Timer?
    private var frame: CGRect?
    private var hoveredPoint: CGPoint?
    private var optionPressed = false
    private var probing = false
    private var generation = 0
    private var activeUntil: TimeInterval = 0

    init(onChange: @escaping (CandidateDwell.Change) -> Void, onQuickSpeak: @escaping () -> Void) {
        self.onChange = onChange
        self.onQuickSpeak = onQuickSpeak
    }

    func start() {
        let sourceChanged = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(inputSourceChanged(_:)),
                                                            name: sourceChanged, object: nil,
                                                            suspensionBehavior: .deliverImmediately)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(focusChanged(_:)),
                              name: NSWorkspace.didActivateApplicationNotification, object: nil)
        workspace.addObserver(self, selector: #selector(focusChanged(_:)),
                              name: NSWorkspace.willSleepNotification, object: nil)
    }

    func stop() {
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        configure(enabled: false, delay: delay)
    }

    func configure(enabled: Bool, delay: TimeInterval) {
        self.delay = delay
        if self.enabled != enabled {
            self.enabled = enabled
            refreshInputSource()
        } else if frame != nil, enabled {
            schedule(after: 0)
        }
    }

    private func refreshInputSource() {
        let selected = enabled ? ChineseInputSource.current : nil
        guard selected != source || (selected != nil && inputEvents == nil) else { return }
        source = selected
        resetSession()
        if let inputEvents { NSEvent.removeMonitor(inputEvents) }
        inputEvents = nil
        removeObserver()
        hostPID = nil
        inputMethodPID = nil
        guard source != nil else { return }
        reconnect()
        inputEvents = NSEvent.addGlobalMonitorForEvents(
            matching: [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            MainActor.assumeIsolated { self?.handleInput(event) }
        }
    }

    @objc private nonisolated func inputSourceChanged(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in self?.refreshInputSource() }
    }

    @objc private nonisolated func focusChanged(_ notification: Notification) {
        let sleeping = notification.name == NSWorkspace.willSleepNotification
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.resetSession()
            if !sleeping { self.reconnect() }
        }
    }

    private func reconnect() {
        guard let source else { return }
        let foreground = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let host = foreground == getpid() ? nil : foreground
        inputMethodPID = NSRunningApplication.runningApplications(withBundleIdentifier: source.bundleID)
            .first(where: { !$0.isTerminated })?.processIdentifier
        guard host != hostPID else { return }
        hostPID = host
        removeObserver()
        guard let host else { return }
        var observer: AXObserver?
        let error = AXObserverCreate(host, { _, _, name, context in
            guard let context else { return }
            let monitor = Unmanaged<IMECandidateMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.accessibilityChanged(name as String) }
        }, &observer)
        guard error == .success, let observer else { return }
        let root = AXUIElementCreateApplication(host)
        AXUIElementSetMessagingTimeout(root, 0.035)
        let context = Unmanaged.passUnretained(self).toOpaque()
        for name in [kAXWindowCreatedNotification, kAXFocusedUIElementChangedNotification,
                     kAXSelectedChildrenChangedNotification, kAXSelectedRowsChangedNotification] {
            AXObserverAddNotification(observer, root, name as CFString, context)
        }
        self.observer = observer
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }

    private func removeObserver() {
        guard let observer else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        self.observer = nil
    }

    private func accessibilityChanged(_ name: String) {
        // Window creation can wake the monitor without a keystroke. The observer only exists for a Chinese input source.
        if name == kAXWindowCreatedNotification || frame != nil || activeUntil > now { activate(after: 0.012) }
    }

    private func handleInput(_ event: NSEvent) {
        guard source != nil else { return }
        let modifiers = event.modifierFlags.intersection([.option, .control, .command, .shift])
        switch event.type {
        case .flagsChanged:
            if [UInt16(kVK_Option), UInt16(kVK_RightOption)].contains(event.keyCode) {
                if modifiers == .option {
                    optionPressed = frame != nil
                } else {
                    if optionPressed, modifiers.isEmpty { onQuickSpeak() }
                    optionPressed = false
                }
            } else {
                optionPressed = false
            }
        case .keyDown:
            generation += 1
            optionPressed = false
            hoveredPoint = nil
            if modifiers.contains(.command) || modifiers.contains(.control) {
                if frame != nil { resetSession(); activate(after: 0.025) }
                return
            }
            let endsComposition = [kVK_Escape, kVK_Return, kVK_ANSI_KeypadEnter, kVK_Space]
                .contains(Int(event.keyCode))
            if frame != nil, endsComposition { resetSession() }
            activate(after: endsComposition ? 0.024 : 0.012)
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            optionPressed = false
            if let frame {
                if !frame.contains(NSEvent.mouseLocation) { resetSession() }
                activate(after: 0.018)
            }
        default: break
        }
    }

    private func activate(after interval: TimeInterval) {
        guard source != nil else { return }
        activeUntil = now + 0.32
        schedule(after: interval)
    }

    private func schedule(after interval: TimeInterval) {
        guard source != nil, !probing else { return }
        let fireDate = Date(timeIntervalSinceNow: interval)
        if let timer, timer.fireDate <= fireDate { return }
        timer?.invalidate()
        let timer = Timer(fire: fireDate, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.probe() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func probe() {
        timer = nil
        guard source != nil, !IsSecureEventInputEnabled() else { resetSession(); return }
        if hostPID == nil || inputMethodPID == nil { reconnect() }
        probing = true
        let generation = self.generation
        let host = hostPID
        let inputMethod = inputMethodPID
        let point = hoveredPoint
        Task { [weak self, reader] in
            let candidate = await reader.snapshot(hostPID: host, inputMethodPID: inputMethod, hovering: point)
            guard let self else { return }
            self.probing = false
            if self.generation == generation {
                self.update(candidate)
            } else if self.activeUntil > self.now {
                self.schedule(after: 0.02)
            }
        }
    }

    private func update(_ candidate: CandidateSnapshot?) {
        let time = now
        frame = candidate?.windowFrame
        if candidate == nil {
            hoveredPoint = nil
            setHoverMonitoring(false)
        } else {
            setHoverMonitoring(true)
        }
        let change = dwell.update(candidate, now: time, delay: delay)
        if change != .none { onChange(change) }
        guard candidate != nil || time < activeUntil else { return }
        let interval = time < activeUntil ? 0.038 : 0.10
        let remaining = dwell.deadline(delay: delay).map { max(0.005, $0 - time) } ?? interval
        schedule(after: min(interval, remaining))
    }

    private func setHoverMonitoring(_ enabled: Bool) {
        if enabled, hoverEvents == nil {
            hoverEvents = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let frame = self.frame else { return }
                    let point = NSEvent.mouseLocation
                    if frame.contains(point) {
                        self.hoveredPoint = point
                        self.activate(after: 0.012)
                    }
                }
            }
        } else if !enabled, let hoverEvents {
            NSEvent.removeMonitor(hoverEvents)
            self.hoverEvents = nil
        }
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private func resetSession() {
        generation += 1
        activeUntil = 0
        frame = nil
        hoveredPoint = nil
        optionPressed = false
        timer?.invalidate()
        timer = nil
        setHoverMonitoring(false)
        if dwell.update(nil, now: now, delay: delay) == .hide { onChange(.hide) }
    }
}

private struct ChineseInputSource: Equatable {
    let id: String
    let bundleID: String

    static var current: Self? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return nil }
        func property<T>(_ key: CFString) -> T? {
            guard let pointer = TISGetInputSourceProperty(source, key) else { return nil }
            return Unmanaged<AnyObject>.fromOpaque(pointer).takeUnretainedValue() as? T
        }
        guard let id: String = property(kTISPropertyInputSourceID),
              let bundleID: String = property(kTISPropertyBundleID),
              let type: String = property(kTISPropertyInputSourceType),
              type != (kTISTypeKeyboardLayout as String) else { return nil }
        let languages: [String] = property(kTISPropertyInputSourceLanguages) ?? []
        guard bundleID == "com.apple.inputmethod.SCIM" || languages.contains(where: { $0.hasPrefix("zh") })
        else { return nil }
        return Self(id: id, bundleID: bundleID)
    }
}
