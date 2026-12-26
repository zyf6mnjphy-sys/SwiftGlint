import CoreGraphics
import Foundation

public struct CandidateSnapshot: Equatable, Sendable {
    public let text: String
    public let windowFrame: CGRect
    public let processID: Int32

    public init(text: String, windowFrame: CGRect, processID: Int32) {
        self.text = text
        self.windowFrame = windowFrame
        self.processID = processID
    }
}

public struct CandidateDwell {
    public enum Change: Equatable {
        case none
        case hide
        case show(CandidateSnapshot)
        case move(CandidateSnapshot)
    }

    private var candidate: CandidateSnapshot?
    private var since: TimeInterval = 0
    private var isShowing = false

    public init() {}

    public func deadline(delay: TimeInterval) -> TimeInterval? {
        guard candidate != nil, !isShowing else { return nil }
        return since + max(0, min(0.5, delay))
    }

    public mutating func update(_ next: CandidateSnapshot?, now: TimeInterval, delay: TimeInterval) -> Change {
        let previous = candidate
        let wasShowing = isShowing
        candidate = next
        guard let next else {
            isShowing = false
            return wasShowing ? .hide : .none
        }
        if previous?.text != next.text || previous?.processID != next.processID {
            since = now
            isShowing = false
        }
        if let deadline = deadline(delay: delay), now >= deadline {
            isShowing = true
            return .show(next)
        }
        if wasShowing, !isShowing { return .hide }
        if isShowing, previous?.windowFrame != next.windowFrame { return .move(next) }
        return .none
    }
}

public enum HUDPlacement {
    public static let maximumEntryCount = 3

    public struct Fit: Equatable, Sendable {
        public let entryCount: Int
        public let frame: CGRect
    }

    public static func frame(size: CGSize, beside candidate: CGRect, inside screen: CGRect,
                             visibleFrame: CGRect? = nil) -> CGRect? {
        let visible = (visibleFrame ?? screen).insetBy(dx: 6, dy: 0)
        // At popUpMenu level the HUD can use the space above the physical screen
        // bottom, including the area normally reserved for the Dock.
        let bottom = screen.minY + 4
        let safe = CGRect(x: visible.minX, y: bottom, width: visible.width, height: visible.maxY - bottom)
        guard size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0, size.width <= safe.width, size.height <= safe.height,
              !candidate.isEmpty, candidate.intersects(screen) else { return nil }
        let gap: CGFloat = 5
        let alignedX = min(max(candidate.minX, safe.minX), safe.maxX - size.width)
        let frame = CGRect(x: alignedX, y: candidate.minY - gap - size.height, width: size.width, height: size.height)
        return safe.contains(frame) && !frame.intersects(candidate) ? frame : nil
    }

    /// Sizes correspond to prefixes of one, two, and three entries, measured by the HUD.
    public static func fittingPrefix(sizes: [CGSize], beside candidate: CGRect, inside screen: CGRect,
                                     visibleFrame: CGRect? = nil) -> Fit? {
        for index in (0..<min(sizes.count, maximumEntryCount)).reversed() {
            if let frame = frame(size: sizes[index], beside: candidate, inside: screen, visibleFrame: visibleFrame) {
                return Fit(entryCount: index + 1, frame: frame)
            }
        }
        return nil
    }
}
