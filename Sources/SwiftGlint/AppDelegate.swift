import AppKit
@preconcurrency import ApplicationServices
import Carbon
import SwiftGlintCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let dictionaries = DictionaryStore()
    private lazy var state = AppState(dictionaryStatus: dictionaries.status)
    private let speech = SpeechManager()
    private var statusItem: NSStatusItem?
    private var hubAnchor: NSRect?
    private var lastQuery = ""
    private var permissionTimer: Timer?
    private static let requestKey = "accessibilityPromptAttempted"
    private var previouslyRequested: Bool { UserDefaults.standard.bool(forKey: Self.requestKey) }
    private var pendingRequest: Task<Void, Never>?
    private var shuttingDown = false
    private var searchTask: Task<Void, Never>?
    private var candidateTask: Task<Void, Never>?
    private var currentCandidate: CandidateSnapshot?
    private var firstSpokenTranslation: String?
    private var hud: CandidateHUDWindow?
    private lazy var menu = MenuBarPanel { [weak self] in self?.panelClosed() }
    private lazy var monitor = IMECandidateMonitor(
        onChange: { [weak self] change in self?.candidateChanged(change) },
        onQuickSpeak: { [weak self] in self?.speakTopCandidate() }
    )
    private lazy var hotKey = LookupHotKey { [weak self] in self?.openFromHotKey() }
    private lazy var bridge = ToolHubBridge(
        tool: "swiftglint",
        onMergedMode: { [weak self] merged in self?.setMergedMode(merged) },
        onRequestStatus: { [weak self] in self?.refreshStatus() },
        onCommand: { [weak self] action, anchor in self?.handleCommand(action, anchor: anchor) }
    )

    func applicationDidFinishLaunching(_ notification: Notification) {
        state.preferencesChanged = { [weak self] previous in self?.preferencesChanged(from: previous) }
        state.queryChanged = { [weak self] in self?.lookUpQuery() }
        state.access.update(trusted: AXIsProcessTrusted(), previouslyRequested: previouslyRequested)
        state.legacyConflict = !legacyApps.isEmpty
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification] {
            workspace.addObserver(self, selector: #selector(workspaceChanged(_:)), name: name, object: nil)
        }
        monitor.start()
        updateMonitoring()
        maintainPermissionChecks()
        configureHotKey()
        bridge.start()
        MacUpdater.shared.start()
    }

    private func installApplicationMenu() {
        // Give the accessory application's search field the standard macOS editing shortcuts.
        let menu = NSMenu()
        let application = NSMenuItem()
        let actions = NSMenu()
        actions.addItem(MacUpdater.shared.menuItem())
        actions.addItem(withTitle: "退出 SwiftGlint", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        application.submenu = actions
        menu.addItem(application)

        let editing = NSMenuItem()
        let edit = NSMenu(title: "编辑")
        for (title, action, key) in [
            ("撤销", "undo:", "z"), ("重做", "redo:", "Z"), ("剪切", "cut:", "x"),
            ("复制", "copy:", "c"), ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a")
        ] {
            edit.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
        }
        editing.submenu = edit
        menu.addItem(editing)
        NSApp.mainMenu = menu
    }

    func applicationWillTerminate(_ notification: Notification) {
        shuttingDown = true
        menu.close()
        searchTask?.cancel()
        clearHUD()
        pendingRequest?.cancel()
        permissionTimer?.invalidate()
        monitor.stop()
        hotKey.setEnabled(false)
        bridge.stop()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openPanel()
        return true
    }

    @objc private func statusItemClicked() {
        if menu.isVisible { menu.close() }
        else { openPanel() }
    }

    private func setMergedMode(_ merged: Bool) {
        if merged {
            if let statusItem {
                menu.close()
                NSStatusBar.system.removeStatusItem(statusItem)
                self.statusItem = nil
            }
        } else {
            if hubAnchor != nil { menu.close() }
            hubAnchor = nil
            if statusItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
                item.button?.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "SwiftGlint")
                item.button?.image?.isTemplate = true
                item.button?.setAccessibilityLabel("SwiftGlint")
                item.button?.toolTip = "SwiftGlint"
                item.button?.target = self
                item.button?.action = #selector(statusItemClicked)
                statusItem = item
            }
        }
    }

    private func handleCommand(_ action: String, anchor: NSRect?) {
        switch action {
        case "openPanel": openPanel(anchor: anchor, standalone: false)
        case "requestPermission": requestPermission(explicitRetry: true)
        case "closePanel": menu.close()
        case "toggleHUD": state.preferences.hudEnabled.toggle()
        case "lookupClipboard": openPanel(anchor: anchor, seed: clipboardLookup() ?? "", standalone: false)
        case "quit": NSApp.terminate(nil)
        default: break
        }
    }

    private func openFromHotKey() {
        guard !IsSecureEventInputEnabled() else { openPanel(seed: ""); return }
        let selected = shortText(Accessibility.selectedText(maximumUTF16Length: LookupText.maximumLength * 4))
        openPanel(seed: selected ?? clipboardLookup())
    }

    private func openPanel(anchor: NSRect? = nil, seed: String? = nil, standalone: Bool = true) {
        state.launchAtLogin = LaunchAgent.isEnabled
        if (NSApp.mainMenu?.numberOfItems ?? 0) == 0 { installApplicationMenu() }
        if let anchor, statusItem == nil { hubAnchor = anchor }
        refreshStatus()
        if let seed { state.query = seed }
        monitor.configure(enabled: false, delay: state.preferences.dwell)
        let actions = LookupPanelActions(
            requestPermission: { [weak self] in self?.requestPermission() },
            openPermissionSettings: { [weak self] in self?.openPermissionSettings() },
            quitLegacy: { [weak self] in self?.legacyApps.forEach { _ = $0.terminate() } },
            quit: { NSApp.terminate(nil) },
            setLaunchAtLogin: { [weak self] enabled in self?.changeLaunchAtLogin(enabled) },
            speak: { [weak self] text in self?.speech.speak(text) },
            copy: Self.copy,
            backToHub: standalone ? nil : { [weak self] in
                guard let self else { return }
                self.menu.close()
                self.bridge.returnToHub()
            }
        )
        menu.show(state: state, actions: actions, at: anchor ?? statusItem?.button?.window?.frame ?? hubAnchor)
        maintainPermissionChecks()
        if standalone, statusItem != nil, state.preferences.hudEnabled, state.access == .unrequested {
            requestPermission(keepPanel: true)
        }
    }

    private func panelClosed() {
        updateMonitoring()
        maintainPermissionChecks()
    }

    private func configureHotKey() {
        state.hotKeyUnavailable = !hotKey.setEnabled(state.preferences.hotKeyEnabled)
    }

    private func preferencesChanged(from previous: Preferences) {
        let prefs = state.preferences
        if prefs.hotKeyEnabled != previous.hotKeyEnabled { configureHotKey() }
        if prefs.opacity != previous.opacity { hud?.setOpacity(prefs.opacity) }
        if prefs.autoSpeech != previous.autoSpeech || prefs.speechDelay != previous.speechDelay {
            speech.cancelAutomaticSpeech()
            if hud?.isVisible == true { scheduleSpeechIfEnabled() }
        }
        if prefs.hudEnabled != previous.hudEnabled || prefs.dwell != previous.dwell { updateMonitoring() }
        if prefs.hudEnabled != previous.hudEnabled || prefs.autoSpeech != previous.autoSpeech { publishStatus() }
    }

    private func updateMonitoring() {
        let canShow = state.preferences.hudEnabled && state.hasPermission && state.dictionaryStatus.hasOfflineData
            && !menu.isVisible && !shuttingDown
        monitor.configure(enabled: canShow, delay: state.preferences.dwell)
    }

    private func requestPermission(keepPanel: Bool = false, explicitRetry: Bool = false) {
        guard pendingRequest == nil else { return }
        refreshStatus()
        guard state.access.beginRequest(trusted: state.hasPermission, explicitRetry: explicitRetry) else { return }
        if !keepPanel { menu.close() }
        NSApp.activate()
        if NSApp.isActive {
            sendPermissionRequest()
        } else {
            // A nonactivating menu panel may close before the app comes to the foreground.
            pendingRequest = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                self?.sendPermissionRequest()
            }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if pendingRequest != nil { sendPermissionRequest() }
    }

    private func sendPermissionRequest() {
        pendingRequest?.cancel()
        pendingRequest = nil
        refreshStatus()
        guard !state.hasPermission else { return }
        UserDefaults.standard.set(true, forKey: Self.requestKey)
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)
        maintainPermissionChecks()
    }

    private func openPermissionSettings() {
        refreshStatus()
        guard pendingRequest == nil, state.access == .requested else { return }
        menu.close()
        // Keep Finder and Settings out of the asynchronous native prompt's focus path.
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
        let pane = if #available(macOS 27.3, *) {
            "com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility"
        } else {
            "com.apple.preference.security?Privacy_Accessibility"
        }
        if let url = URL(string: "x-apple.systempreferences:\(pane)") {
            NSWorkspace.shared.open(url)
        }
        maintainPermissionChecks()
    }

    private func maintainPermissionChecks() {
        let interval = shuttingDown ? nil : state.access.pollInterval(panelVisible: menu.isVisible)
        guard permissionTimer?.timeInterval != interval else { return }
        permissionTimer?.invalidate()
        permissionTimer = nil
        guard let interval else { return }
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkEnvironment() }
        }
        timer.tolerance = 0.1
        permissionTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc private nonisolated func workspaceChanged(_ note: Notification) {
        let activation = note.name == NSWorkspace.didActivateApplicationNotification
        let application = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        guard activation || application?.bundleIdentifier == "com.local.glint" else { return }
        DispatchQueue.main.async { [weak self] in self?.checkEnvironment() }
    }

    private var legacyApps: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.local.glint").filter { !$0.isTerminated }
    }

    private func checkEnvironment(publish: Bool = true) {
        let permission = AXIsProcessTrusted()
        let conflict = !legacyApps.isEmpty
        guard state.hasPermission != permission || state.legacyConflict != conflict else { return }
        if state.hasPermission != permission {
            state.access.update(trusted: permission, previouslyRequested: previouslyRequested)
            updateMonitoring()
            maintainPermissionChecks()
        }
        state.legacyConflict = conflict
        if publish { publishStatus() }
    }

    private func refreshStatus() {
        checkEnvironment(publish: false)
        publishStatus()
    }

    private func recordQuery(_ term: String) {
        guard lastQuery != term else { return }
        lastQuery = term
        publishStatus()
    }

    private func publishStatus() {
        bridge.publish([
            "hudEnabled": state.preferences.hudEnabled,
            "hasPermission": state.hasPermission,
            "dictReady": state.dictionaryStatus.isReady,
            "autoSpeech": state.preferences.autoSpeech,
            "lastQuery": lastQuery,
            "legacyConflict": state.legacyConflict
        ])
    }

    private func lookUpQuery() {
        searchTask?.cancel()
        let query = LookupText.trimmed(state.query)
        guard !query.isEmpty else { return }
        guard query.count <= LookupText.maximumLength else { state.lookupFinished = true; return }
        searchTask = Task { [weak self, dictionaries] in
            do { try await Task.sleep(for: .milliseconds(50)) }
            catch { return }
            let results = await Task.detached(priority: .userInitiated) {
                dictionaries.lookup(query, useSystemFallback: true)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.state.results = results
            self.state.lookupFinished = true
            self.recordQuery(query)
        }
    }

    private func candidateChanged(_ change: CandidateDwell.Change) {
        switch change {
        case .hide: clearHUD()
        case .move(let candidate):
            currentCandidate = candidate
            guard let hud else { return }
            let wasVisible = hud.isVisible
            if hud.place(beside: candidate.windowFrame) {
                if !wasVisible { scheduleSpeechIfEnabled() }
            } else {
                speech.cancelAutomaticSpeech()
            }
        case .show(let candidate):
            clearHUD()
            currentCandidate = candidate
            candidateTask = Task { [weak self, dictionaries] in
                let results = await Task.detached(priority: .userInitiated) {
                    Array(dictionaries.lookupChinese(candidate.text).prefix(4))
                }.value
                guard !Task.isCancelled, let self, let current = self.currentCandidate,
                      let first = results.first else { return }
                let hud = CandidateHUDWindow(entries: results, opacity: self.state.preferences.opacity,
                                             speak: { [weak self] text in self?.speech.speak(text) }, copy: Self.copy)
                self.hud = hud
                self.firstSpokenTranslation = first.spokenEnglish
                if hud.place(beside: current.windowFrame) { self.scheduleSpeechIfEnabled() }
                self.recordQuery(current.text)
            }
        case .none: break
        }
    }

    private func clearHUD() {
        candidateTask?.cancel()
        candidateTask = nil
        currentCandidate = nil
        firstSpokenTranslation = nil
        speech.cancelAutomaticSpeech()
        hud?.close()
        hud = nil
    }

    private func speakTopCandidate() {
        if hud?.isVisible == true, let firstSpokenTranslation { speech.speak(firstSpokenTranslation) }
    }

    private func scheduleSpeechIfEnabled() {
        if state.preferences.autoSpeech, let firstSpokenTranslation {
            speech.schedule(firstSpokenTranslation, after: state.preferences.speechDelay)
        }
    }

    private func changeLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAgent.setEnabled(enabled)
            state.launchError = nil
        } catch {
            state.launchError = "无法设置开机自启 · \(error.localizedDescription)"
        }
        state.launchAtLogin = LaunchAgent.isEnabled
    }

    private func clipboardLookup() -> String? {
        shortText(NSPasteboard.general.string(forType: .string))
    }

    private func shortText(_ text: String?) -> String? {
        guard let text = text.map(LookupText.trimmed), !text.isEmpty,
              text.count <= LookupText.maximumLength, !text.contains(where: \.isNewline) else { return nil }
        return text
    }

    private static func copy(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}
