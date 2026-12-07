import AppKit
import Carbon.HIToolbox

/// Thin wrapper over Carbon's global-hotkey API — the only way to catch a
/// system-wide key combo in an AppKit app without triggering the Input
/// Monitoring/Accessibility permission prompt that `NSEvent.addGlobalMonitorForEvents`
/// or a `CGEventTap` would require — spec: menu-bar-control "Global
/// shortcut". `HIToolbox`'s hotkey APIs remain supported for exactly this
/// use case even though the rest of Carbon is deprecated.
///
/// One instance owns at most one registered combo — `register` always
/// unregisters whatever was there first, matching the spec's "only one
/// shortcut active at a time".
final class GlobalHotKey {
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private var handler: (() -> Void)?
    /// The `(signature, id)` this instance most recently registered —
    /// needed so its event-handler callback can tell "a hotkey fired" apart
    /// from "*my* hotkey fired". Two or more `GlobalHotKey` instances each
    /// install their own handler on the same `GetApplicationEventTarget()`
    /// (Carbon has no per-instance target), and Carbon calls installed
    /// handlers for a matching event class/kind newest-first regardless of
    /// which physical combo triggered the event — without this check,
    /// registering a second instance made every instance's handler fire on
    /// every registered hotkey's keypress.
    private var registeredHotKeyID: EventHotKeyID?

    /// Four-char signature Carbon requires to namespace hotkey IDs — value
    /// is arbitrary, just needs to not collide with another app's.
    private static let signature: OSType = {
        var sig: OSType = 0
        for scalar in "QNHK".unicodeScalars { sig = (sig << 8) + OSType(scalar.value) }
        return sig
    }()
    private static var nextID: UInt32 = 1

    /// Registers `combo` as a system-wide hotkey; `handler` fires whenever
    /// it's pressed, on the thread Carbon's event dispatch runs on (the main
    /// thread, in practice — callers still hop to `@MainActor` explicitly
    /// rather than rely on that). Throws if the combo is already claimed by
    /// another app or by the system itself (e.g. an Input Source switcher
    /// shortcut) — callers should fall back to a previously-working combo.
    func register(_ combo: HotKeyCombo, handler: @escaping () -> Void) throws {
        unregister()
        self.handler = handler

        if eventHandler == nil {
            var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let selfPtr = Unmanaged.passUnretained(self).toOpaque()
            let status = InstallEventHandler(GetApplicationEventTarget(), { callRef, event, userData in
                guard let userData, let event else { return noErr }
                let instance = Unmanaged<GlobalHotKey>.fromOpaque(userData).takeUnretainedValue()
                var firedID = EventHotKeyID()
                let paramStatus = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                    nil, MemoryLayout<EventHotKeyID>.size, nil, &firedID
                )
                if paramStatus == noErr,
                   let registered = instance.registeredHotKeyID,
                   firedID.signature == registered.signature, firedID.id == registered.id {
                    instance.handler?()
                }
                // Always forward — other `GlobalHotKey` instances installed
                // their own handler on this same shared target and need
                // their turn at the same event, regardless of whether it
                // was "ours" above.
                return CallNextEventHandler(callRef, event)
            }, 1, &eventType, selfPtr, &eventHandler)
            guard status == noErr else {
                throw GlobalHotKeyError.registrationFailed(status)
            }
        }

        let hotKeyID = EventHotKeyID(signature: Self.signature, id: Self.nextID)
        Self.nextID += 1
        let status = RegisterEventHotKey(
            combo.keyCode,
            Self.carbonModifiers(from: combo.modifiers),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        guard status == noErr else {
            hotKeyRef = nil
            throw GlobalHotKeyError.registrationFailed(status)
        }
        registeredHotKeyID = hotKeyID
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        registeredHotKeyID = nil
    }

    deinit {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
    }

    /// `NSEvent.ModifierFlags` (what the Settings recorder captures) and
    /// Carbon's modifier bits do not share bit positions — this is the one
    /// place that conversion happens.
    private static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var carbon: UInt32 = 0
        if flags.contains(.command) { carbon |= UInt32(cmdKey) }
        if flags.contains(.option) { carbon |= UInt32(optionKey) }
        if flags.contains(.control) { carbon |= UInt32(controlKey) }
        if flags.contains(.shift) { carbon |= UInt32(shiftKey) }
        return carbon
    }
}

enum GlobalHotKeyError: LocalizedError {
    case registrationFailed(OSStatus)

    var errorDescription: String? {
        switch self {
        case .registrationFailed:
            return "That keyboard shortcut is already in use by another app or by macOS itself."
        }
    }
}

/// Posted whenever Settings saves a new `HotKeyCombo`, so `MenuBarController`
/// re-registers without either side needing a direct reference to the other.
extension Notification.Name {
    static let quietNotesGlobalShortcutChanged = Notification.Name("ru.vbritvich.quietnotes.globalShortcutChanged")

    /// Same idea as `quietNotesGlobalShortcutChanged`, but for the separate
    /// notes-panel-toggle shortcut (spec: realtime-notebook "Manual panel
    /// toggle via hotkey") — kept distinct so saving one shortcut never
    /// re-registers the other.
    static let quietNotesNotebookShortcutChanged = Notification.Name("ru.vbritvich.quietnotes.notebookShortcutChanged")
}
