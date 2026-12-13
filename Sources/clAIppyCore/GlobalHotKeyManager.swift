import Carbon.HIToolbox
import Foundation

/// Registers one or more system-wide Carbon hot keys (e.g., Cmd+Shift+V, Cmd+Shift+B)
/// without requiring Accessibility permissions.
public final class GlobalHotKeyManager {
    private static let signature = OSType(0x434C4950) // "CLIP"

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [UInt32: EventHotKeyRef] = [:]
    private var handlers: [UInt32: @Sendable () -> Void] = [:]
    private let lock = NSLock()

    public init() {
        installEventHandler()
    }

    public convenience init(
        keyCode: UInt32 = UInt32(kVK_ANSI_V),
        modifiers: UInt32 = UInt32(cmdKey | shiftKey),
        handler: @escaping @Sendable () -> Void
    ) {
        self.init()
        register(id: 1, keyCode: keyCode, modifiers: modifiers, handler: handler)
    }

    deinit {
        unregisterAll()
    }

    public func register(
        id: UInt32,
        keyCode: UInt32,
        modifiers: UInt32,
        handler: @escaping @Sendable () -> Void
    ) {
        unregister(id: id)

        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        guard status == noErr, let ref else { return }

        lock.lock()
        hotKeyRefs[id] = ref
        handlers[id] = handler
        lock.unlock()
    }

    public func unregister(id: UInt32) {
        lock.lock()
        let ref = hotKeyRefs.removeValue(forKey: id)
        handlers.removeValue(forKey: id)
        lock.unlock()

        if let ref {
            UnregisterEventHotKey(ref)
        }
    }

    public func unregisterAll() {
        lock.lock()
        let refs = Array(hotKeyRefs.values)
        hotKeyRefs.removeAll()
        handlers.removeAll()
        lock.unlock()

        for ref in refs {
            UnregisterEventHotKey(ref)
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }

    private func installEventHandler() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let userData = Unmanaged.passUnretained(self).toOpaque()
        let callback: EventHandlerUPP = { _, event, userData in
            guard let userData, let event else { return noErr }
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
            guard status == noErr else { return noErr }

            let manager = Unmanaged<GlobalHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
            if let action = manager.handler(for: hotKeyID.id) {
                DispatchQueue.main.async {
                    action()
                }
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventType,
            userData,
            &eventHandlerRef
        )
    }

    private func handler(for id: UInt32) -> (@Sendable () -> Void)? {
        lock.lock()
        defer { lock.unlock() }
        return handlers[id]
    }
}
