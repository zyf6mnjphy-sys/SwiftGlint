import Foundation
import Observation
import SwiftGlintCore

struct Preferences: Equatable {
    var hudEnabled: Bool
    var dwell: Double
    var opacity: Double
    var autoSpeech: Bool
    var speechDelay: Double
    var hotKeyEnabled: Bool

    init(_ defaults: UserDefaults) {
        hudEnabled = defaults.object(forKey: "hudEnabled") as? Bool ?? true
        dwell = Self.read(defaults, "candidateDwellDuration", fallback: 0.1, range: 0...0.5)
        opacity = Self.read(defaults, "hudOpacity", fallback: 0.9, range: 0.85...1)
        autoSpeech = defaults.object(forKey: "autoSpeechEnabled") as? Bool ?? false
        speechDelay = Self.read(defaults, "autoSpeechDelay", fallback: 1.2, range: 0.5...2.5)
        hotKeyEnabled = defaults.object(forKey: "quickLookupHotKeyEnabled") as? Bool ?? true
    }

    func save(_ defaults: UserDefaults) {
        defaults.set(hudEnabled, forKey: "hudEnabled")
        defaults.set(dwell, forKey: "candidateDwellDuration")
        defaults.set(opacity, forKey: "hudOpacity")
        defaults.set(autoSpeech, forKey: "autoSpeechEnabled")
        defaults.set(speechDelay, forKey: "autoSpeechDelay")
        defaults.set(hotKeyEnabled, forKey: "quickLookupHotKeyEnabled")
    }

    private static func read(_ defaults: UserDefaults, _ key: String,
                             fallback: Double, range: ClosedRange<Double>) -> Double {
        guard defaults.object(forKey: key) != nil else { return fallback }
        let value = defaults.double(forKey: key)
        return value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : fallback
    }
}

@MainActor
@Observable
final class AppState {
    let dictionaryStatus: DictionaryStatus
    var access = AccessibilityAccess.unrequested
    var hasPermission: Bool { access == .granted }
    var legacyConflict = false
    var launchAtLogin = LaunchAgent.isEnabled
    var launchError: String?
    var hotKeyUnavailable = false
    var focusRequest = 0
    var results: [DictionaryEntry] = []
    var lookupFinished = false

    var preferences = Preferences(.standard) {
        didSet {
            guard oldValue != preferences else { return }
            preferences.save(.standard)
            preferencesChanged?(oldValue)
        }
    }
    var query = "" {
        didSet {
            guard oldValue != query else { return }
            results = []
            lookupFinished = false
            queryChanged?()
        }
    }

    @ObservationIgnored var preferencesChanged: ((Preferences) -> Void)?
    @ObservationIgnored var queryChanged: (() -> Void)?

    init(dictionaryStatus: DictionaryStatus) {
        self.dictionaryStatus = dictionaryStatus
    }
}
