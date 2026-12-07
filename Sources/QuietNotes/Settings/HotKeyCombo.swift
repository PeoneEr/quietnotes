import AppKit

/// A recordable, persistable global-shortcut combination — spec:
/// menu-bar-control "Global shortcut for start/stop recording". `keyCode` is
/// the virtual keycode space `NSEvent.keyCode` and Carbon's
/// `RegisterEventHotKey` both use, so it round-trips between the Settings
/// recorder and `GlobalHotKey` with no re-encoding. `displayCharacter` is
/// captured directly off the recording `NSEvent` (rather than recomputed
/// from `keyCode` later) so the label is correct under any keyboard layout
/// without needing `UCKeyTranslate`.
struct HotKeyCombo: Codable, Equatable {
    var keyCode: UInt32
    var modifierFlags: UInt
    var displayCharacter: String

    /// ⌘⇧R — R for "Record", unclaimed by macOS itself or by the common
    /// apps this tool runs alongside (unlike e.g. ⌘⇧5, which is Screenshot).
    static let defaultCombo = HotKeyCombo(
        keyCode: 15,
        modifierFlags: NSEvent.ModifierFlags([.command, .shift]).rawValue,
        displayCharacter: "R"
    )

    /// ⌥⌘N — N for "Notes", manually toggles the notes panel independent
    /// of recording start/stop (spec: realtime-notebook "Manual panel
    /// toggle via hotkey"). Deliberately distinct from `defaultCombo` so
    /// the two shortcuts never collide out of the box.
    static let defaultNotebookCombo = HotKeyCombo(
        keyCode: 45,
        modifierFlags: NSEvent.ModifierFlags([.command, .option]).rawValue,
        displayCharacter: "N"
    )

    var modifiers: NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: modifierFlags)
    }

    /// Human-readable combo, e.g. "⌘⇧R" — Settings UI display only; never
    /// used for registration (see `GlobalHotKey.carbonModifiers`).
    var displayString: String {
        var parts = ""
        if modifiers.contains(.control) { parts += "⌃" }
        if modifiers.contains(.option) { parts += "⌥" }
        if modifiers.contains(.shift) { parts += "⇧" }
        if modifiers.contains(.command) { parts += "⌘" }
        parts += displayCharacter
        return parts
    }
}
