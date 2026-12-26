import Carbon

@MainActor
final class LookupHotKey {
    private static let identifier = EventHotKeyID(signature: 0x53474C54, id: 1) // SGLT
    private var handler: EventHandlerRef?
    private var registration: EventHotKeyRef?
    private let action: () -> Void

    init(action: @escaping () -> Void) {
        self.action = action
    }

    @discardableResult
    func setEnabled(_ enabled: Bool) -> Bool {
        if !enabled {
            if let registration { UnregisterEventHotKey(registration) }
            registration = nil
            if let handler { RemoveEventHandler(handler) }
            handler = nil
            return true
        }
        if registration != nil { return true }

        let target = GetApplicationEventTarget()
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(target, { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            guard GetEventParameter(event, OSType(kEventParamDirectObject), OSType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
                  key.signature == 0x53474C54, key.id == 1 else { return OSStatus(eventNotHandledErr) }
            let shortcut = Unmanaged<LookupHotKey>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { shortcut.action() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard result == noErr else { return false }
        guard RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey), Self.identifier, target,
                                  UInt32(kEventHotKeyExclusive), &registration) == noErr else {
            setEnabled(false)
            return false
        }
        return true
    }
}
