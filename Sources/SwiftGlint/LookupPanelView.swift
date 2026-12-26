import SwiftGlintCore
import SwiftUI

struct LookupPanelActions {
    let requestPermission: () -> Void
    let openPermissionSettings: () -> Void
    let quitLegacy: () -> Void
    let quit: () -> Void
    let setLaunchAtLogin: (Bool) -> Void
    let speak: (String) -> Void
    let copy: (String) -> Void
    let backToHub: (() -> Void)?

    init(
        requestPermission: @escaping () -> Void,
        openPermissionSettings: @escaping () -> Void,
        quitLegacy: @escaping () -> Void,
        quit: @escaping () -> Void,
        setLaunchAtLogin: @escaping (Bool) -> Void,
        speak: @escaping (String) -> Void,
        copy: @escaping (String) -> Void,
        backToHub: (() -> Void)? = nil
    ) {
        self.requestPermission = requestPermission
        self.openPermissionSettings = openPermissionSettings
        self.quitLegacy = quitLegacy
        self.quit = quit
        self.setLaunchAtLogin = setLaunchAtLogin
        self.speak = speak
        self.copy = copy
        self.backToHub = backToHub
    }
}

struct LookupPanelView: View {
    @Bindable var state: AppState
    let actions: LookupPanelActions
    let sizeChanged: (CGFloat) -> Void
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            header
            if state.legacyConflict {
                banner("检测到原版 Glint 正在运行，可能出现双翻译浮窗", icon: "exclamationmark.triangle.fill") {
                    Button("退出原 Glint", action: actions.quitLegacy).buttonStyle(.bordered)
                }
            }
            if !state.hasPermission {
                banner(permissionHint, icon: "lock.shield") {
                    if state.access == .requested {
                        Button("打开系统设置", action: actions.openPermissionSettings).buttonStyle(.bordered)
                    } else {
                        Button("去授权", action: actions.requestPermission).buttonStyle(.borderedProminent)
                    }
                }
            }
            lookup
            settings
            footer
        }
        .padding(12)
        .frame(width: 328)
        .fixedSize(horizontal: false, vertical: true)
        .glintSurface(radius: 14)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }, action: sizeChanged)
        .task(id: state.focusRequest) {
            await Task.yield()
            guard !Task.isCancelled else { return }
            searchFocused = true
        }
    }

    private var header: some View {
        HStack(spacing: 7) {
            if let backToHub = actions.backToHub {
                Button(action: backToHub) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("返回 ToolHub")
                .accessibilityLabel("返回 ToolHub")
            }
            Image(systemName: "sparkles")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(LinearGradient(colors: [.orange, .purple], startPoint: .bottomLeading, endPoint: .topTrailing))
                .accessibilityHidden(true)
            Text("SwiftGlint").font(.system(size: 15, weight: .semibold))
            Spacer(minLength: 2)
            HStack(spacing: 4) {
                Circle().fill(statusColor).frame(width: 5, height: 5).accessibilityHidden(true)
                Text(statusLabel).font(.system(size: 10, weight: .medium))
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(.primary.opacity(0.06), in: Capsule())
            .fixedSize()
            GlintIconButton(icon: "arrow.down.circle", label: "检查更新…") {
                MacUpdater.shared.check()
            }
            Button(action: actions.quit) {
                Text("退出")
                    .frame(minWidth: 24, minHeight: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .fixedSize()
        }
        .lineLimit(1)
    }

    private var statusColor: Color {
        if !state.preferences.hudEnabled || !state.dictionaryStatus.hasOfflineData { return .gray }
        return state.hasPermission ? .green : .orange
    }

    private var statusLabel: String {
        if !state.preferences.hudEnabled || !state.dictionaryStatus.hasOfflineData { return "已暂停" }
        return state.hasPermission ? "HUD 运行中" : "需辅助功能"
    }

    private var permissionHint: String {
        if state.access == .requested { return "列表中没有？将访达中选中的 SwiftGlint 拖入辅助功能。" }
        return "允许辅助功能后即可读取输入法候选。"
    }

    private func banner<Actions: View>(_ message: String, icon: String, @ViewBuilder buttons: () -> Actions) -> some View {
        HStack(alignment: .center, spacing: 7) {
            Image(systemName: icon).foregroundStyle(.orange).accessibilityHidden(true)
            Text(message).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack(spacing: 6, content: buttons)
                .controlSize(.mini)
                .fixedSize()
        }
        .padding(7)
        .background(.orange.opacity(0.11), in: RoundedRectangle(cornerRadius: 7))
    }

    private var lookup: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("输入中文或英文实时查词…", text: $state.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused($searchFocused)
                    .accessibilityIdentifier("lookupSearch")
                if !state.query.isEmpty {
                    GlintIconButton(icon: "xmark.circle.fill", label: "清空查词") {
                        state.query = ""
                        searchFocused = true
                    }
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 31)
            .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(searchFocused ? Color.accentColor.opacity(0.62) : .clear, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            if state.results.isEmpty, state.lookupFinished {
                Text(emptyMessage)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 3)
            }
            ForEach(state.results.prefix(5), id: \.self) { entry in
                LookupResultRow(entry: entry, speak: actions.speak, copy: actions.copy)
            }
        }
    }

    private var emptyMessage: String {
        if state.query.count > LookupText.maximumLength { return "请输入 64 个字以内的词或短语。" }
        if !state.dictionaryStatus.hasOfflineData { return "离线词典不可用。" }
        return "没有找到释义。"
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("输入法候选词英文浮窗", isOn: $state.preferences.hudEnabled)
                .font(.system(size: 12, weight: .semibold))
            VStack(spacing: 4) {
                slider("触发延迟", value: $state.preferences.dwell, range: 0...0.5, unit: .seconds)
                slider("浮窗背景", value: $state.preferences.opacity, range: 0.85...1, unit: .percent)
            }
            .disabled(!state.preferences.hudEnabled)
            Divider()
            Toggle("自动朗读英语", isOn: $state.preferences.autoSpeech)
            slider("朗读延迟", value: $state.preferences.speechDelay, range: 0.5...2.5, unit: .seconds)
                .disabled(!state.preferences.autoSpeech)
            Toggle("⌥Space 快速查词", isOn: $state.preferences.hotKeyEnabled)
                .help("候选浮窗打开时，轻按 Option 可朗读第一条释义。")
            if state.hotKeyUnavailable {
                Text("⌥Space 无法注册，可能已被其他应用占用。").foregroundStyle(.orange)
            }
        }
        .font(.system(size: 11))
        .controlSize(.mini)
        .toggleStyle(.switch)
        .padding(9)
        .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
    }

    private enum SliderUnit { case seconds, percent }

    private func slider(_ label: String, value: Binding<Double>, range: ClosedRange<Double>, unit: SliderUnit) -> some View {
        let reading = unit == .seconds ? String(format: "%.2g s", value.wrappedValue)
                                      : "\(Int((value.wrappedValue * 100).rounded()))%"
        return HStack(spacing: 6) {
            Text(label).frame(width: 62, alignment: .leading)
            Slider(value: value, in: range) {
                Text(label)
            }
            .labelsHidden()
            Text(reading)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 43, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label(dictionaryLabel, systemImage: "books.vertical")
                    .help(state.dictionaryStatus.entryCount.map { "CC-CEDICT 收录 \($0) 个词条" } ?? dictionaryLabel)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 6)
                Toggle("开机自启", isOn: Binding(get: { state.launchAtLogin }, set: { actions.setLaunchAtLogin($0) }))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .fixedSize()
            }
            if let error = state.launchError {
                Text(error).foregroundStyle(.orange).lineLimit(2).help(error)
            }
        }
        .font(.system(size: 10))
    }

    private var dictionaryLabel: String {
        let status = state.dictionaryStatus
        if status.isReady { return "CC-CEDICT + ECDICT 已就绪" }
        if status.hasCEDICT { return "仅 CC-CEDICT 可用" }
        if status.hasECDICT { return "仅 ECDICT 可用" }
        return "未找到离线词典"
    }
}

private struct LookupResultRow: View {
    let entry: DictionaryEntry
    let speak: (String) -> Void
    let copy: (String) -> Void
    @State private var copied = false

    var body: some View {
        HStack(spacing: 5) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.text).font(.system(size: 12, weight: .medium))
                    .lineLimit(entry.isSystemDefinition ? 3 : 1)
                if let term = entry.matchedTerm {
                    Text(term).font(.system(size: 9)).foregroundStyle(.secondary)
                }
            }
            .help(entry.text)
            .layoutPriority(1)
            Spacer(minLength: 1)
            EntryBadges(entry: entry)
            GlintIconButton(icon: "speaker.wave.2", label: "朗读 \(entry.spokenEnglish)") { speak(entry.spokenEnglish) }
            GlintIconButton(icon: copied ? "checkmark" : "document.on.document",
                            label: copied ? "已复制" : "复制 \(entry.text)") {
                copy(entry.text)
                copied = true
            }
        }
        .padding(.leading, 5)
    }
}

struct EntryBadges: View {
    let entry: DictionaryEntry

    var body: some View {
        let labels = [entry.partOfSpeechLabel] + entry.badges + (entry.isSystemDefinition ? ["系统词典"] : [])
        ForEach(labels.filter { !$0.isEmpty }, id: \.self) { label in
            Text(label)
                .font(.system(size: 9, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .background(.primary.opacity(0.07), in: Capsule())
        }
    }
}

struct GlintIconButton: View {
    let icon: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 21, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

extension View {
    func glintSurface(radius: CGFloat) -> some View {
        self
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: radius))
            .overlay {
                RoundedRectangle(cornerRadius: radius)
                    .strokeBorder(.primary.opacity(0.14), lineWidth: 0.75)
                    .allowsHitTesting(false)
            }
    }
}
