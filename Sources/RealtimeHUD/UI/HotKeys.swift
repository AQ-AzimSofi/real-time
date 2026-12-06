import Carbon.HIToolbox

/// Global hotkeys via Carbon: they work while other apps are focused and need no Accessibility permission.
final class HotKeys {
    private var handlers: [UInt32: () -> Void] = [:]
    private var references: [EventHotKeyRef] = []
    private var nextID: UInt32 = 1

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return noErr }
            var hotKeyID = EventHotKeyID()
            GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID
            )
            let owner = Unmanaged<HotKeys>.fromOpaque(context).takeUnretainedValue()
            owner.handlers[hotKeyID.id]?()
            return noErr
        }, 1, &spec, context, nil)
    }

    /// Registers Control+Option+key.
    func register(keyCode: Int, action: @escaping () -> Void) {
        let id = nextID
        nextID += 1
        handlers[id] = action
        var reference: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x5254_4844), id: id)
        RegisterEventHotKey(
            UInt32(keyCode), UInt32(controlKey | optionKey), hotKeyID,
            GetApplicationEventTarget(), 0, &reference
        )
        guard let reference else { return }
        references.append(reference)
    }
}
