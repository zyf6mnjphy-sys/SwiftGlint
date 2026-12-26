import CoreGraphics

public enum CandidateBounds {
    /// AX list/window containers can reserve space for rows that are not on screen.
    /// Only visible items (or the selected item's frame) describe the candidate pill.
    public static func frame(visibleItems: [CGRect], selectedItem: CGRect?, containers: [CGRect] = []) -> CGRect? {
        let frames = visibleItems + (selectedItem.map { [$0] } ?? [])
        let bounds = frames.filter(valid).reduce(nil as CGRect?) { bounds, frame in
            bounds?.union(frame) ?? frame
        }
        guard let bounds else { return nil }
        // Candidate items may omit the bezel. Containers can clip this small
        // padding, but can never contribute their reserved/empty area.
        return containers.filter { valid($0) && $0.contains(bounds) }
            .reduce(bounds.insetBy(dx: -4, dy: -4)) { $0.intersection($1) }
    }

    private static func valid(_ frame: CGRect) -> Bool {
        !frame.isNull && !frame.isInfinite &&
        frame.origin.x.isFinite && frame.origin.y.isFinite &&
        frame.size.width.isFinite && frame.size.height.isFinite && frame.size.width > 0 && frame.size.height > 0 &&
        frame.maxX.isFinite && frame.maxY.isFinite
    }
}
