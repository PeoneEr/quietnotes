import AppKit
import SwiftUI

/// Click-to-record field for the global shortcut — spec: menu-bar-control
/// "Global shortcut configuration". Captures the next raw `keyDown` via a
/// first-responder `NSView`; SwiftUI has no native way to intercept a key
/// event before it becomes text, and this project deliberately carries no
/// third-party dependencies.
struct ShortcutRecorderView: NSViewRepresentable {
    @Binding var isRecording: Bool
    var onCapture: (HotKeyCombo) -> Void

    func makeNSView(context: Context) -> RecorderNSView {
        let view = RecorderNSView()
        view.onCapture = { combo in
            onCapture(combo)
            isRecording = false
        }
        view.onCancel = { isRecording = false }
        return view
    }

    func updateNSView(_ nsView: RecorderNSView, context: Context) {
        if isRecording {
            nsView.window?.makeFirstResponder(nsView)
        }
    }
}

final class RecorderNSView: NSView {
    var onCapture: ((HotKeyCombo) -> Void)?
    var onCancel: (() -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        // Esc (keyCode 53) cancels without changing the saved combo.
        guard event.keyCode != 53 else {
            onCancel?()
            return
        }
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        // Require at least one modifier — a bare letter would fight every
        // text field in every other app the moment this is registered.
        guard !modifiers.isEmpty else { return }
        let character = event.charactersIgnoringModifiers?.uppercased() ?? "?"
        onCapture?(HotKeyCombo(keyCode: UInt32(event.keyCode), modifierFlags: modifiers.rawValue, displayCharacter: character))
    }
}
