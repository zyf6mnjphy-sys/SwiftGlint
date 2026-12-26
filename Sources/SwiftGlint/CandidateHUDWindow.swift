import AppKit
import SwiftGlintCore
import SwiftUI

@MainActor
final class CandidateHUDWindow: NSPanel {
    private let entries: [DictionaryEntry]
    private let speak: (String) -> Void
    private let copy: (String) -> Void
    private let hosting: HUDHostingView
    private let prefixSizes: [CGSize]
    private let surface: HUDSurfaceView
    private var displayedCount: Int

    init(entries: [DictionaryEntry], opacity: Double,
         speak: @escaping (String) -> Void, copy: @escaping (String) -> Void) {
        self.entries = entries
        self.speak = speak
        self.copy = copy
        let count = min(entries.count, HUDPlacement.maximumEntryCount)
        let prefixes = (0..<count).map { index in
            HUDHostingView(rootView: CandidateHUDView(entries: Array(entries.prefix(index + 1)), speak: speak, copy: copy))
        }
        prefixSizes = prefixes.map { view in
            let size = view.fittingSize
            return CGSize(width: size.width.rounded(.up), height: size.height.rounded(.up))
        }
        let hosting = prefixes.last ?? HUDHostingView(rootView: CandidateHUDView(entries: [], speak: speak, copy: copy))
        self.hosting = hosting
        displayedCount = count
        let size = hosting.fittingSize
        let contentSize = CGSize(width: size.width.rounded(.up), height: size.height.rounded(.up))
        surface = HUDSurfaceView(frame: CGRect(origin: .zero, size: contentSize))
        super.init(contentRect: CGRect(origin: .zero, size: contentSize), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        hosting.sizingOptions = []
        hosting.frame = surface.bounds
        hosting.autoresizingMask = [.width, .height]
        surface.addSubview(hosting)
        contentView = surface
        title = "SwiftGlint HUD"
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        hidesOnDeactivate = false
        ignoresMouseEvents = false
        isReleasedWhenClosed = false
        alphaValue = 1
        setOpacity(opacity)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func setOpacity(_ opacity: Double) {
        surface.setOpacity(opacity)
    }

    @discardableResult
    func place(beside candidate: CGRect) -> Bool {
        let center = CGPoint(x: candidate.midX, y: candidate.midY)
        let screen = NSScreen.screens.first(where: { $0.frame.contains(center) })
            ?? NSScreen.screens.first(where: { $0.frame.intersects(candidate) })
        guard let screen, let fit = HUDPlacement.fittingPrefix(sizes: prefixSizes, beside: candidate,
                                                              inside: screen.frame, visibleFrame: screen.visibleFrame) else {
            orderOut(nil)
            return false
        }
        if displayedCount != fit.entryCount {
            hosting.rootView = CandidateHUDView(entries: Array(entries.prefix(fit.entryCount)), speak: speak, copy: copy)
            displayedCount = fit.entryCount
        }
        if frame != fit.frame { setFrame(fit.frame, display: true) }
        if !isVisible { orderFrontRegardless() }
        return true
    }
}

private final class HUDSurfaceView: NSVisualEffectView {
    private let tint = NSView()
    private var opacity = 0.85

    override init(frame: NSRect) {
        super.init(frame: frame)
        material = .popover
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.masksToBounds = true
        layer?.borderWidth = 0.75
        tint.frame = bounds
        tint.autoresizingMask = [.width, .height]
        tint.wantsLayer = true
        addSubview(tint)
        updateColors()
    }

    required init?(coder: NSCoder) { nil }

    func setOpacity(_ value: Double) {
        opacity = value.isFinite ? min(max(value, 0.85), 1) : 0.9
        updateColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
            // Keep the blur and foreground fully opaque. The preference adds only
            // a background tint, reaching solid system glass at 100%.
            let strength = (opacity - 0.85) / 0.15
            tint.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(strength).cgColor
        }
    }
}

private final class HUDHostingView: NSHostingView<CandidateHUDView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct CandidateHUDView: View {
    let entries: [DictionaryEntry]
    let speak: (String) -> Void
    let copy: (String) -> Void
    @State private var copied: DictionaryEntry?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(entries, id: \.self) { entry in
                HStack(spacing: 2) {
                    Button { speak(entry.spokenEnglish) } label: {
                        HStack(spacing: 4) {
                            Text(entry.text)
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                                .layoutPriority(1)
                            Spacer(minLength: 0)
                            EntryBadges(entry: entry)
                        }
                        .padding(.horizontal, 6)
                        .frame(height: 22)
                        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("朗读 \(entry.spokenEnglish)")
                    .accessibilityLabel("朗读 \(entry.spokenEnglish)")
                    GlintIconButton(icon: copied == entry ? "checkmark" : "document.on.document",
                                    label: copied == entry ? "已复制" : "复制 \(entry.text)") {
                        copy(entry.text)
                        copied = entry
                    }
                }
            }
        }
        .padding(5)
        .frame(width: 236)
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(.primary)
    }
}
