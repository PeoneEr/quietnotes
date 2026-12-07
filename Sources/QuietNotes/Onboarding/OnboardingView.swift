import AppKit
import AVFoundation
import Speech
import SwiftUI

enum OnboardingStep: Int, CaseIterable {
    case storage = 0
    case apiKeys = 1
    case permissions = 2
    case ready = 3

    var title: String {
        switch self {
        case .storage: return "Storage"
        case .apiKeys: return "AI & Keys"
        case .permissions: return "Permissions"
        case .ready: return "Ready"
        }
    }
}

struct OnboardingView: View {
    @StateObject private var viewModel = OnboardingViewModel()
    var onComplete: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            stepHeader
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch viewModel.currentStep {
                    case .storage:
                        storageStep
                    case .apiKeys:
                        apiKeysStep
                    case .permissions:
                        permissionsStep
                    case .ready:
                        readyStep
                    }
                }
                .padding(24)
            }

            Divider()
            footerBar
        }
        .frame(width: 560, height: 540)
        .onAppear { viewModel.load() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            viewModel.refreshPermissions()
        }
    }

    // MARK: - Header & Footer

    private var stepHeader: some View {
        HStack(spacing: 12) {
            ForEach(OnboardingStep.allCases, id: \.rawValue) { step in
                HStack(spacing: 6) {
                    ZStack {
                        Circle()
                            .fill(stepBadgeColor(for: step))
                            .frame(width: 22, height: 22)
                        if step.rawValue < viewModel.currentStep.rawValue {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                        } else {
                            Text("\(step.rawValue + 1)")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(step == viewModel.currentStep ? .white : .secondary)
                        }
                    }
                    Text(step.title)
                        .font(.system(size: 12, weight: step == viewModel.currentStep ? .semibold : .regular))
                        .foregroundStyle(step == viewModel.currentStep ? .primary : .secondary)
                }
                if step != OnboardingStep.allCases.last {
                    Spacer()
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func stepBadgeColor(for step: OnboardingStep) -> Color {
        if step.rawValue <= viewModel.currentStep.rawValue {
            return .accentColor
        }
        return Color.secondary.opacity(0.22)
    }

    private var footerBar: some View {
        HStack {
            if viewModel.currentStep != .storage {
                Button("Back") { viewModel.goBack() }
            } else {
                Button("Skip Setup") {
                    viewModel.completeWithoutForcingKeys()
                    onComplete()
                }
                .foregroundStyle(.secondary)
            }

            Spacer()

            if viewModel.currentStep == .ready {
                Button("Start Using QuietNotes") {
                    viewModel.finishOnboarding()
                    onComplete()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            } else {
                Button(viewModel.currentStep == .apiKeys ? "Continue" : "Next") {
                    viewModel.goNext()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }

    // MARK: - Step 1: Storage

    private var storageStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                if let icon = NSApp.applicationIconImage {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 52, height: 52)
                        .cornerRadius(11)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Welcome to QuietNotes")
                        .font(.title2.bold())
                    Text("Meeting notes are saved as plain Markdown (.md) files on your Mac — works with any folder, Obsidian, Notion, or Apple Notes.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Text("Choose how you want to store notes")
                .font(.headline)

            HStack(spacing: 12) {
                presetCard(
                    preset: .plainFolder,
                    icon: "folder.fill",
                    title: "Simple Folder",
                    subtitle: "Saves standard Markdown files directly in ~/Documents/QuietNotes (or any folder)."
                )
                presetCard(
                    preset: .obsidianVault,
                    icon: "tray.full.fill",
                    title: "Obsidian Vault",
                    subtitle: "Daily YYYY-MM-DD subfolders with YAML frontmatter tailored for Obsidian."
                )
            }

            GroupBox {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Notes Folder")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(viewModel.displayFolderPath)
                                .font(.system(.body, design: .monospaced))
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        Button("Choose Folder…") { viewModel.chooseFolder() }
                    }

                    Divider()

                    Picker("Organization", selection: $viewModel.folderLayout) {
                        ForEach(NotesFolderLayout.allCases, id: \.self) { layout in
                            Text(layout.displayName).tag(layout)
                        }
                    }

                    Picker("Markdown Format", selection: $viewModel.markdownStyle) {
                        ForEach(NotesMarkdownStyle.allCases, id: \.self) { style in
                            Text(style.displayName).tag(style)
                        }
                    }

                    Text("Example: \(viewModel.exampleExportPath)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                .padding(6)
            }

            if let error = viewModel.storageErrorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder
    private func presetCard(preset: NotesStoragePreset, icon: String, title: String, subtitle: String) -> some View {
        let isSelected = viewModel.selectedPreset == preset
        Button {
            viewModel.selectPreset(preset)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: icon)
                        .font(.title3)
                        .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    Spacer()
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color.accentColor)
                    }
                }
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 106, alignment: .topLeading)
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(isSelected ? Color.accentColor.opacity(0.1) : Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(isSelected ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: isSelected ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Step 2: Transcription & Summarization

    private var apiKeysStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Choose Transcription & AI")
                    .font(.title2.bold())
                Text("Use cloud APIs with your own keys (stored only in macOS Keychain) or run completely locally with zero API keys.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("Transcription", selection: $viewModel.transcriptionProvider) {
                        ForEach(TranscriptionProvider.allCases, id: \.self) { provider in
                            Text(provider.displayName).tag(provider)
                        }
                    }

                    if viewModel.transcriptionProvider == .appleSpeech {
                        Picker("Language", selection: $viewModel.appleSpeechLocale) {
                            ForEach(AppleSpeechLocale.allCases, id: \.self) { locale in
                                Text(locale.displayName).tag(locale)
                            }
                        }
                        Text("Works completely offline on your Mac — no API key needed.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        HStack {
                            SecureField("Groq API key", text: $viewModel.groqKey)
                            Button("Test") { viewModel.validate(.groq) }
                            statusIcon(viewModel.groqStatus)
                            Link("Get key ↗", destination: URL(string: "https://console.groq.com/keys")!)
                                .font(.caption)
                        }
                        Text("Uses Whisper large-v3-turbo (~$0.04/hour of audio, billed to your Groq account).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(6)
            }

            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("Summarization", selection: $viewModel.summarizationProvider) {
                        ForEach(SummarizationProvider.allCases, id: \.self) { provider in
                            Text(provider.displayName).tag(provider)
                        }
                    }

                    switch viewModel.summarizationProvider {
                    case .openAI:
                        HStack {
                            SecureField("OpenAI API key", text: $viewModel.openAIKey)
                            Button("Test") { viewModel.validate(.openAI) }
                            statusIcon(viewModel.openAIStatus)
                            Link("Get key ↗", destination: URL(string: "https://platform.openai.com/api-keys")!)
                                .font(.caption)
                        }
                        DisclosureGroup("Using a custom OpenAI-compatible gateway?") {
                            TextField("Base URL", text: $viewModel.openAIBaseURL, prompt: Text(SettingsStore.defaultOpenAIBaseURLString))
                                .textFieldStyle(.roundedBorder)
                                .padding(.top, 6)
                        }
                        .font(.caption)

                    case .localLLM:
                        HStack(spacing: 8) {
                            Text("Presets:")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("Ollama (:11434)") {
                                viewModel.localLLMBaseURL = SettingsStore.defaultLocalLLMBaseURLString
                            }
                            .controlSize(.small)
                            Button("LM Studio (:1234)") {
                                viewModel.localLLMBaseURL = SettingsStore.lmStudioBaseURLString
                            }
                            .controlSize(.small)
                        }
                        TextField("Base URL", text: $viewModel.localLLMBaseURL, prompt: Text(SettingsStore.defaultLocalLLMBaseURLString))
                            .textFieldStyle(.roundedBorder)
                        HStack {
                            TextField("Model", text: $viewModel.localLLMModel, prompt: Text(SettingsStore.defaultLocalLLMModel))
                                .textFieldStyle(.roundedBorder)
                            Button("Test & Load") { viewModel.validateLocalLLM() }
                            statusIcon(viewModel.localLLMStatus)
                        }
                        if !viewModel.fetchedLocalModels.isEmpty {
                            Picker("Detected", selection: $viewModel.localLLMModel) {
                                ForEach(viewModel.fetchedLocalModels, id: \.self) { model in
                                    Text(model).tag(model)
                                }
                            }
                        }
                        Text("Connects locally with no API key required.")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                    case .none:
                        Text("Saves the raw meeting transcript (and your live notes) directly as Markdown — no AI model or API key needed.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(6)
            }

            if let message = viewModel.keychainErrorMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder
    private func statusIcon(_ status: KeyValidationStatus) -> some View {
        switch status {
        case .unknown:
            EmptyView()
        case .checking:
            ProgressView().controlSize(.small)
        case .valid:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .invalid:
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        }
    }

    // MARK: - Step 3: Permissions

    private var permissionsStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Grant Audio Permissions")
                    .font(.title2.bold())
                Text("QuietNotes needs Microphone and System Audio access to record both sides of a call locally.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            permissionCard(
                icon: "mic.fill",
                title: "Microphone",
                detail: "Captures your voice during meetings.",
                granted: viewModel.micGranted,
                buttonTitle: viewModel.micStatus == .notDetermined ? "Grant Access" : "Open System Settings",
                action: { viewModel.requestMicrophone() }
            )

            permissionCard(
                icon: "speaker.wave.2.fill",
                title: "System Audio (Screen Recording)",
                detail: "macOS groups system-audio capture under Screen Recording. QuietNotes never captures or stores video frames.",
                granted: viewModel.screenRecordingGranted,
                buttonTitle: viewModel.screenRecordingGranted ? "Granted" : "Grant / Open Settings",
                action: { viewModel.requestScreenRecording() }
            )

            if viewModel.transcriptionProvider == .appleSpeech {
                permissionCard(
                    icon: "waveform",
                    title: "Speech Recognition (On-Device)",
                    detail: "Required by Apple Speech to transcribe meetings locally on your Mac.",
                    granted: viewModel.speechGranted,
                    buttonTitle: viewModel.speechStatus == .notDetermined ? "Grant Access" : "Open System Settings",
                    action: { viewModel.requestSpeechRecognition() }
                )
            }

            HStack {
                Button("Refresh Status") { viewModel.refreshPermissions() }
                Spacer()
                Text("Statuses update automatically when you return from System Settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func permissionCard(
        icon: String,
        title: String,
        detail: String,
        granted: Bool,
        buttonTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        GroupBox {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundStyle(granted ? .green : .orange)
                    .frame(width: 30)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(title).font(.headline)
                        Text(granted ? "Granted" : "Required")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background((granted ? Color.green : Color.orange).opacity(0.15))
                            .foregroundStyle(granted ? .green : .orange)
                            .clipShape(Capsule())
                    }
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()

                if !granted {
                    Button(buttonTitle, action: action)
                }
            }
            .padding(6)
        }
    }

    // MARK: - Step 4: Ready

    private var readyStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("You're All Set")
                    .font(.title2.bold())
                Text("Look for the microphone icon in your top-right menu bar to start or review meetings.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    summaryRow(label: "Notes Folder", value: viewModel.displayFolderPath) {
                        Button("Open") { viewModel.revealFolderInFinder() }
                            .controlSize(.small)
                    }
                    Divider()
                    summaryRow(label: "Organization", value: viewModel.folderLayout.displayName)
                    summaryRow(label: "Format", value: viewModel.markdownStyle.displayName)
                    Divider()
                    summaryRow(label: "Transcription", value: viewModel.transcriptionSummary)
                    summaryRow(label: "Summarization", value: viewModel.summarizationSummary)
                    Divider()
                    summaryRow(label: "Microphone", value: viewModel.micGranted ? "Granted" : "Will prompt on first recording")
                    summaryRow(label: "System Audio", value: viewModel.screenRecordingGranted ? "Granted" : "Will prompt before first recording")
                    if viewModel.transcriptionProvider == .appleSpeech {
                        summaryRow(label: "Speech Recognition", value: viewModel.speechGranted ? "Granted" : "Will prompt on first recording")
                    }
                }
                .padding(6)
            }

            GroupBox("Shortcuts") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Start / Stop Recording")
                        Spacer()
                        Text(SettingsStore.shared.hotKeyCombo.displayString)
                            .font(.system(.body, design: .monospaced))
                    }
                    HStack {
                        Text("Toggle Live Notes Panel (while recording)")
                        Spacer()
                        Text(SettingsStore.shared.notebookHotKeyCombo.displayString)
                            .font(.system(.body, design: .monospaced))
                    }
                }
                .padding(6)
            }
        }
    }

    @ViewBuilder
    private func summaryRow<Trailing: View>(
        label: String,
        value: String,
        @ViewBuilder trailing: () -> Trailing = { EmptyView() }
    ) -> some View {
        HStack {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 110, alignment: .leading)
            Text(value)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            trailing()
        }
        .font(.subheadline)
    }
}

@MainActor
final class OnboardingViewModel: ObservableObject {
    @Published var currentStep: OnboardingStep = .storage
    @Published var selectedPreset: NotesStoragePreset = .plainFolder
    @Published var selectedFolder: URL?
    @Published var folderLayout: NotesFolderLayout = .flat {
        didSet {
            guard !isLoading else { return }
            settings.notesFolderLayout = folderLayout
            syncPresetFromSelection()
            NotificationCenter.default.post(name: .quietNotesSettingsChanged, object: nil)
        }
    }
    @Published var markdownStyle: NotesMarkdownStyle = .plainMarkdown {
        didSet {
            guard !isLoading else { return }
            settings.notesMarkdownStyle = markdownStyle
            syncPresetFromSelection()
            NotificationCenter.default.post(name: .quietNotesSettingsChanged, object: nil)
        }
    }
    @Published var storageErrorMessage: String?

    @Published var groqKey: String = "" { didSet { saveIfEdited(.groq) } }
    @Published var openAIKey: String = "" { didSet { saveIfEdited(.openAI) } }
    @Published var openAIBaseURL: String = "" {
        didSet {
            guard !isLoading else { return }
            settings.openAIBaseURLString = openAIBaseURL
        }
    }
    @Published var transcriptionProvider: TranscriptionProvider = .groq {
        didSet {
            guard !isLoading else { return }
            settings.transcriptionProvider = transcriptionProvider
            NotificationCenter.default.post(name: .quietNotesSettingsChanged, object: nil)
        }
    }
    @Published var appleSpeechLocale: AppleSpeechLocale = .system {
        didSet {
            guard !isLoading else { return }
            settings.appleSpeechLocale = appleSpeechLocale
            NotificationCenter.default.post(name: .quietNotesSettingsChanged, object: nil)
        }
    }
    @Published var summarizationProvider: SummarizationProvider = .openAI {
        didSet {
            guard !isLoading else { return }
            settings.summarizationProvider = summarizationProvider
            NotificationCenter.default.post(name: .quietNotesSettingsChanged, object: nil)
        }
    }
    @Published var localLLMBaseURL: String = SettingsStore.defaultLocalLLMBaseURLString {
        didSet {
            guard !isLoading else { return }
            settings.localLLMBaseURLString = localLLMBaseURL
            NotificationCenter.default.post(name: .quietNotesSettingsChanged, object: nil)
        }
    }
    @Published var localLLMModel: String = SettingsStore.defaultLocalLLMModel {
        didSet {
            guard !isLoading else { return }
            settings.localLLMModel = localLLMModel
            NotificationCenter.default.post(name: .quietNotesSettingsChanged, object: nil)
        }
    }
    @Published var groqStatus: KeyValidationStatus = .unknown
    @Published var openAIStatus: KeyValidationStatus = .unknown
    @Published var localLLMStatus: KeyValidationStatus = .unknown
    @Published var fetchedLocalModels: [String] = []
    @Published var keychainErrorMessage: String?

    @Published var micStatus: AVAuthorizationStatus = .notDetermined
    @Published var micGranted: Bool = false
    @Published var screenRecordingGranted: Bool = false
    @Published var speechStatus: SFSpeechRecognizerAuthorizationStatus = .notDetermined
    @Published var speechGranted: Bool = false

    private let settings = SettingsStore.shared
    private let keychain = KeychainStore()
    private let groqClient = GroqTranscriptionClient()
    private let openAIClient = OpenAISummarizationClient()
    private var isLoading = false

    var displayFolderPath: String {
        let path = (selectedFolder ?? SettingsStore.defaultNotesFolder).path
        return (path as NSString).abbreviatingWithTildeInPath
    }

    var exampleExportPath: String {
        let full = SettingsStore.previewExportPath(folder: selectedFolder, layout: folderLayout)
        return (full as NSString).abbreviatingWithTildeInPath
    }

    func load() {
        isLoading = true
        defer { isLoading = false }

        if let existing = settings.vaultFolder {
            selectedFolder = existing
            folderLayout = settings.notesFolderLayout
            markdownStyle = settings.notesMarkdownStyle
        } else {
            selectedFolder = SettingsStore.defaultNotesFolder
            folderLayout = .flat
            markdownStyle = .plainMarkdown
        }
        syncPresetFromSelection()

        do {
            groqKey = try keychain.get(.groq) ?? ""
        } catch {
            keychainErrorMessage = "Could not read Groq key from Keychain: \(error.localizedDescription)"
        }
        do {
            openAIKey = try keychain.get(.openAI) ?? ""
        } catch {
            keychainErrorMessage = "Could not read OpenAI key from Keychain: \(error.localizedDescription)"
        }
        openAIBaseURL = settings.openAIBaseURLString
        transcriptionProvider = settings.transcriptionProvider
        appleSpeechLocale = settings.appleSpeechLocale
        summarizationProvider = settings.summarizationProvider
        localLLMBaseURL = settings.localLLMBaseURLString
        localLLMModel = settings.localLLMModel
        refreshPermissions()
    }

    var transcriptionSummary: String {
        switch transcriptionProvider {
        case .groq:
            return groqKey.isEmpty ? "Groq Whisper (key needed)" : "Groq Whisper"
        case .appleSpeech:
            return "Apple Speech (\(appleSpeechLocale.displayName))"
        }
    }

    var summarizationSummary: String {
        switch summarizationProvider {
        case .openAI:
            return openAIKey.isEmpty ? "OpenAI (key needed)" : "OpenAI (\(settings.openAIModel))"
        case .localLLM:
            return "Local LLM (\(localLLMModel))"
        case .none:
            return "Transcript Only (No AI)"
        }
    }

    func selectPreset(_ preset: NotesStoragePreset) {
        selectedPreset = preset
        let targetFolder = selectedFolder ?? SettingsStore.defaultNotesFolder
        selectedFolder = targetFolder
        isLoading = true
        preset.apply(to: settings, folder: targetFolder, createDirectory: false)
        folderLayout = settings.notesFolderLayout
        markdownStyle = settings.notesMarkdownStyle
        isLoading = false
        NotificationCenter.default.post(name: .quietNotesSettingsChanged, object: nil)
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose Notes Folder"
        if let current = selectedFolder {
            panel.directoryURL = current
        }
        if panel.runModal() == .OK, let url = panel.url {
            selectedFolder = url
            settings.vaultFolder = url
            storageErrorMessage = nil
            NotificationCenter.default.post(name: .quietNotesSettingsChanged, object: nil)
        }
    }

    func goNext() {
        if currentStep == .storage {
            guard persistStorageStep() else { return }
        }
        if let next = OnboardingStep(rawValue: currentStep.rawValue + 1) {
            currentStep = next
            refreshPermissions()
        }
    }

    func goBack() {
        if let prev = OnboardingStep(rawValue: currentStep.rawValue - 1) {
            currentStep = prev
        }
    }

    func completeWithoutForcingKeys() {
        _ = persistStorageStep()
        finishOnboarding()
    }

    func finishOnboarding() {
        _ = persistStorageStep()
        settings.hasCompletedOnboarding = true
        NotificationCenter.default.post(name: .quietNotesSettingsChanged, object: nil)
    }

    @discardableResult
    private func persistStorageStep() -> Bool {
        let folder = selectedFolder ?? SettingsStore.defaultNotesFolder
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            settings.vaultFolder = folder
            settings.notesFolderLayout = folderLayout
            settings.notesMarkdownStyle = markdownStyle
            storageErrorMessage = nil
            NotificationCenter.default.post(name: .quietNotesSettingsChanged, object: nil)
            return true
        } catch {
            storageErrorMessage = "Could not create folder \(folder.path): \(error.localizedDescription)"
            return false
        }
    }

    private func syncPresetFromSelection() {
        if folderLayout == .dailyFolders && markdownStyle == .obsidianFrontmatter {
            selectedPreset = .obsidianVault
        } else {
            selectedPreset = .plainFolder
        }
    }

    private func saveIfEdited(_ provider: APIProvider) {
        guard !isLoading else { return }
        let value = provider == .groq ? groqKey : openAIKey
        do {
            try keychain.set(value, for: provider)
            keychainErrorMessage = nil
        } catch {
            keychainErrorMessage = "Could not save \(provider.displayName) key to Keychain: \(error.localizedDescription)"
        }
    }

    func validate(_ provider: APIProvider) {
        let key = (provider == .groq ? groqKey : openAIKey).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            setStatus(.invalid, for: provider)
            return
        }
        setStatus(.checking, for: provider)
        Task {
            let isValid: Bool
            switch provider {
            case .groq:
                isValid = (try? await groqClient.validateKey(key)) ?? false
            case .openAI:
                isValid = (try? await openAIClient.validateKey(key)) ?? false
            }
            setStatus(isValid ? .valid : .invalid, for: provider)
        }
    }

    private func setStatus(_ status: KeyValidationStatus, for provider: APIProvider) {
        switch provider {
        case .groq: groqStatus = status
        case .openAI: openAIStatus = status
        }
    }

    func validateLocalLLM() {
        localLLMStatus = .checking
        let url = SettingsStore.resolveURL(localLLMBaseURL, fallback: SettingsStore.defaultLocalLLMBaseURLString)
        Task {
            let models = await OpenAIModelCatalog.fetch(baseURL: url, apiKey: "")
            if let models, !models.isEmpty {
                fetchedLocalModels = models
                if !models.contains(localLLMModel) {
                    localLLMModel = models[0]
                }
                localLLMStatus = .valid
            } else {
                let reachable = (try? await openAIClient.validateConnection(baseURL: url)) ?? false
                localLLMStatus = reachable ? .valid : .invalid
            }
        }
    }

    func refreshPermissions() {
        micStatus = AudioPermissions.microphoneAuthorizationStatus()
        micGranted = AudioPermissions.isMicrophoneGranted()
        screenRecordingGranted = AudioPermissions.isScreenRecordingGranted()
        speechStatus = AudioPermissions.speechRecognitionStatus()
        speechGranted = AudioPermissions.isSpeechRecognitionGranted()
    }

    func requestSpeechRecognition() {
        if speechStatus == .notDetermined {
            Task {
                _ = await AudioPermissions.requestSpeechRecognitionAccess()
                refreshPermissions()
            }
        } else {
            AudioPermissions.openSpeechRecognitionSettings()
        }
    }

    func requestMicrophone() {
        if micStatus == .notDetermined {
            Task {
                _ = await AudioPermissions.requestMicrophoneAccess()
                refreshPermissions()
            }
        } else {
            AudioPermissions.openMicrophoneSettings()
        }
    }

    func requestScreenRecording() {
        if !AudioPermissions.requestScreenRecordingAccess() {
            AudioPermissions.openScreenRecordingSettings()
        }
        refreshPermissions()
    }

    func revealFolderInFinder() {
        let folder = selectedFolder ?? SettingsStore.defaultNotesFolder
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }
}
