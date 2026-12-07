import SwiftUI

struct ImportAudioView: View {
    let fileURL: URL
    let onCancel: () -> Void
    let onConfirm: (String) async throws -> Void

    @State private var liveNotes: String = ""
    @State private var durationText: String = "Checking…"
    @State private var recordedAtText: String = ""
    @State private var inspectionError: String?
    @State private var isConverting: Bool = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "waveform.circle.fill")
                    .font(.system(size: 28))
                    .foregroundColor(.accentColor)

                VStack(alignment: .leading, spacing: 2) {
                    Text(fileURL.lastPathComponent)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(metadataLine)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            HStack(spacing: 6) {
                Text("Pipeline:")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Text(providerSummary)
                    .font(.caption.weight(.medium))
            }

            if SettingsStore.shared.vaultFolder == nil {
                Label(
                    "No notes folder configured yet. Finish Setup Wizard before exporting.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.caption)
                .foregroundColor(.orange)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Meeting Notes (optional)")
                    .font(.subheadline.weight(.medium))

                ZStack(alignment: .topLeading) {
                    TextEditor(text: $liveNotes)
                        .font(.body)
                        .disabled(isConverting)
                        .padding(4)
                        .background(Color(NSColor.textBackgroundColor))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(Color(NSColor.separatorColor), lineWidth: 1)
                        )
                        .cornerRadius(6)

                    if liveNotes.isEmpty {
                        Text("Paste key points, agenda items, or decisions from your phone…")
                            .font(.body)
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .allowsHitTesting(false)
                    }
                }
                .frame(minHeight: 150)
            }

            if let displayError = errorMessage ?? inspectionError {
                Text(displayError)
                    .font(.caption)
                    .foregroundColor(.red)
                    .lineLimit(3)
            }

            HStack {
                if isConverting {
                    ProgressView()
                        .controlSize(.small)
                    Text("Preparing audio for transcription…")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button("Cancel") {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(isConverting)

                Button("Import & Process") {
                    startImport()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(isConverting || inspectionError != nil)
            }
        }
        .padding(18)
        .frame(width: 460, height: 380)
        .onAppear {
            loadMetadata()
        }
    }

    private var metadataLine: String {
        if recordedAtText.isEmpty {
            return durationText
        }
        return "\(durationText) · \(recordedAtText)"
    }

    private var providerSummary: String {
        let settings = SettingsStore.shared
        let stt: String = switch settings.transcriptionProvider {
        case .groq: "Groq Whisper"
        case .appleSpeech: "Apple Speech"
        }
        let llm: String = switch settings.summarizationProvider {
        case .openAI: "OpenAI API"
        case .localLLM: "Local LLM"
        case .none: "Transcript Only"
        }
        return "\(stt) · \(llm)"
    }

    private func loadMetadata() {
        do {
            let info = try AudioImporter.inspectAudio(at: fileURL)
            durationText = formatDuration(info.durationSeconds)
            recordedAtText = DateFormatter.localizedString(from: info.recordedAt, dateStyle: .medium, timeStyle: .short)
            inspectionError = nil
        } catch {
            durationText = "Unreadable audio"
            inspectionError = error.localizedDescription
        }
    }

    private func startImport() {
        errorMessage = nil
        isConverting = true
        let notes = liveNotes
        Task { @MainActor in
            do {
                try await onConfirm(notes)
            } catch {
                errorMessage = error.localizedDescription
                isConverting = false
            }
        }
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }
}
