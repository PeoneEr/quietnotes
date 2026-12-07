# Changelog

All notable changes to QuietNotes are documented in this file.

## 0.5.0 (2026-12-07)

### Added
- **Import Audio File…** (`⌘I`) in the menu bar to process external recordings (`.m4a` from iPhone Voice Memos, `.wav`, `.mp3`, `.caf`, `.aiff`, `.flac`) with optional meeting notes (`liveNotes`) and non-destructive 16 kHz mono conversion.
- Mic-only recording safeguard in `AudioRecorder` so recordings and crash recovery still succeed even when system audio produced no frames.

## 0.4.0 (2026-12-07)

### Added
- On-device transcription via Apple Speech (`SFSpeechRecognizer`) with automatic audio chunking, language selection, and offline recognition when available.
- Keyless Local LLM summarization for OpenAI-compatible servers on `localhost` (Ollama and LM Studio presets, endpoint check, and resilient JSON parsing).
- Transcript-Only mode to save raw timestamped transcripts without calling an AI summarizer.
- Speech Recognition permission & status card in Settings, plus updated Setup Wizard steps for local and cloud providers.

## 0.3.0 (2026-12-07)

### Added
- Automatic in-app updates via Sparkle 2 with EdDSA signature verification and a **Check for Updates…** menu item.
- Signed and notarized Universal macOS build (`arm64` + `x86_64`).

## 0.2.0 (2026-12-06)

### Added
- 4-step first-run Setup Wizard covering permissions, folder selection, note format, and AI providers.
- Flexible Markdown storage allowing plain folders alongside Obsidian vaults, with configurable frontmatter or clean Markdown output.
- Menu bar and Settings UX polish.

## 0.1.0 (2026-12-06)

### Added
- Initial public release of QuietNotes.
- Menu bar audio capture combining microphone input and macOS system audio via ScreenCaptureKit.
- Cloud speech transcription via Groq Whisper and structured meeting summarization via OpenAI-compatible APIs.
- Automatic Markdown export with meeting summaries, action items, decisions, and full transcripts.
