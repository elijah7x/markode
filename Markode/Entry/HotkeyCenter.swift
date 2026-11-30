import Carbon

nonisolated private enum HotKeyConstants {
    static let signature: OSType = 0x4D4B_4445 // 'MKDE'
    static let identifier: UInt32 = 1
}

nonisolated private func carbonHotKeyCallback(
    _ nextHandler: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event else {
        return OSStatus(eventNotHandledErr)
    }

    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )
    guard status == noErr,
          hotKeyID.signature == HotKeyConstants.signature,
          hotKeyID.id == HotKeyConstants.identifier else {
        return OSStatus(eventNotHandledErr)
    }

    MainActor.assumeIsolated {
        HotkeyCenter.activeCenter?.invokeAction()
    }
    return noErr
}

final class HotkeyCenter {
    fileprivate static weak var activeCenter: HotkeyCenter?

    private var eventHandler: EventHandlerRef?
    private var hotKeyRef: EventHotKeyRef?
    private var action: (@MainActor () -> Void)?

    func register(_ shortcut: Shortcut, action: @escaping @MainActor () -> Void) -> Bool {
        unregister()
        installHandlerIfNeeded()
        guard eventHandler != nil else {
            return false
        }

        let hotKeyID = EventHotKeyID(
            signature: HotKeyConstants.signature,
            id: HotKeyConstants.identifier
        )
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        guard status == noErr, let ref else {
            return false
        }

        self.hotKeyRef = ref
        self.action = action
        return true
    }

    func unregister() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
        action = nil
    }

    fileprivate func invokeAction() {
        action?()
    }

    private func installHandlerIfNeeded() {
        Self.activeCenter = self
        guard eventHandler == nil else { return }

        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        var handlerRef: EventHandlerRef?
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            carbonHotKeyCallback,
            1,
            &spec,
            nil,
            &handlerRef
        )
        if status == noErr {
            eventHandler = handlerRef
        }
    }
}
