import SwiftUI

/// The realtime notebook panel's content — spec: realtime-notebook
/// "Free-form note capture, no live transcript". Deliberately a single
/// plain `TextEditor`: no live transcript/ASR, no rich text, no per-note
/// timestamps (see design.md Non-Goals) — the user types blind during the
/// meeting, and enrichment happens post-fact in summarization.
struct NotebookView: View {
    @Binding var text: String
    /// Fired on every edit — `NotebookPanelController` debounces this into
    /// a disk save (see design.md "Persistence").
    var onChange: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Notes")
                .font(.headline)
            TextEditor(text: $text)
                .font(.body)
                // Single-value closure form, not the two-parameter
                // (oldValue, newValue) overload — that one needs macOS 14,
                // this project targets macOS 13 (see Package.swift).
                .onChange(of: text) { _ in onChange() }
        }
        .padding(12)
        .frame(minWidth: 280, minHeight: 200)
    }
}
