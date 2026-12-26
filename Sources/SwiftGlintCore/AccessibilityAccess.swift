public enum AccessibilityAccess: Sendable {
    case unrequested, requested, granted

    public mutating func update(trusted: Bool, previouslyRequested: Bool = false) {
        if trusted { self = .granted }
        else if previouslyRequested { self = .requested }
        else if self == .granted { self = .unrequested }
    }

    /// An asynchronous request is still pending when the immediate trust check is false.
    public mutating func beginRequest(trusted: Bool, explicitRetry: Bool = false) -> Bool {
        update(trusted: trusted)
        guard self == .unrequested || (self == .requested && explicitRetry) else { return false }
        self = .requested
        return true
    }

    public func pollInterval(panelVisible: Bool) -> Double? {
        if panelVisible { return 0.5 }
        return self == .requested ? 2 : nil
    }
}
