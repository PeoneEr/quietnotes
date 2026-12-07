# QuietNotes

A tiny, open-source, self-hosted alternative to Granola-style meeting note
apps for macOS. Records microphone + system (call) audio locally, transcribes
via Groq's Whisper API, summarizes via OpenAI, and exports Markdown notes
into any folder on your Mac (like `~/Documents/QuietNotes` or an Obsidian
vault) — no server, no account, no subscription.

## Download

- **Website:** [quietnotes.vbritvich.ru](https://quietnotes.vbritvich.ru)
- **Latest release (Universal DMG for Apple Silicon & Intel, macOS 13+):**
  [GitHub Releases](https://github.com/PeoneEr/quietnotes/releases/latest)

Release builds are signed with a Developer ID certificate and notarized by Apple.

## What it does

- **Records** microphone and system audio simultaneously (via
  ScreenCaptureKit — no virtual audio driver / BlackHole needed) while you're
  in a meeting, in any app — or **imports external audio** (`.m4a`, `.wav`,
  `.mp3`, `.caf`, `.flac`) via **Import Audio File…** (`⌘I`) with optional notes.
- **Transcribes** via Groq's `whisper-large-v3-turbo` **or** built-in on-device
  **Apple Speech** (offline, free, no API key required).
- **Summarizes** via OpenAI, a **Local LLM** (**Ollama / LM Studio**, no key),
  or exports **Transcript Only** (no AI).
- **Auto-updates (Sparkle 2)** — built-in EdDSA-signed OTA updates via
  **Check for Updates…** in the menu bar and Settings.
- **Exports** the result as a plain Markdown file into any folder you choose —
  either standard Markdown in a single folder (`YYYY-MM-DD-HHmm-slug.md`) or
  daily subfolders with YAML frontmatter for Obsidian (`YYYY-MM-DD/HHmm-slug.md`),
  with zero plugin or REST API dependency.

## What it deliberately doesn't do (v1)

- No speaker diarization — transcripts are plain text, no "who said what".
- No bundled API keys — bring your own Groq + OpenAI keys, stored only in
  the macOS Keychain.
- No backend, no telemetry, no account. Everything runs on your Mac; audio
  never leaves it except for the one upload to Groq for transcription.

## Requirements

- macOS 13 (Ventura) or later
- Either **zero API keys** (built-in on-device **Apple Speech** + **Ollama /
  LM Studio** or **Transcript Only**), or your own [Groq](https://console.groq.com)
  / [OpenAI](https://platform.openai.com) API keys (or any OpenAI-compatible
  gateway) — stored only in the macOS Keychain
- Full Xcode (not just Command Line Tools) if you want to build/run tests —
  see [Building](#building)

## Setup

1. Launch QuietNotes (either from the signed `.dmg` or `./scripts/build-app.sh`).
2. The first-run **Setup Wizard** guides you through:
   - Choosing where and how to save notes (**Simple Folder** in `~/Documents/QuietNotes`
     or **Obsidian Vault** with daily subfolders and YAML frontmatter).
   - Adding your Groq and OpenAI API keys (with **Test** buttons and optional
     custom **Base URL** for OpenAI-compatible gateways).
   - Granting **Microphone** and **Screen Recording** (system audio) permissions.
3. Click the menu bar icon → **Start Recording** (or press `⌘⇧R`) before your
   meeting, **Stop Recording** after. Exported meetings appear right in the menu
   bar — click one to open the Markdown note, or retry a failed step in one click.

The very first recording will trigger a macOS Screen Recording permission
prompt — this is required for system-audio capture even though no video is
ever read (see `NSScreenCaptureDescription` in `Resources/Info.plist`).

## Building

This is a plain Swift Package — no `.xcodeproj` is checked in.

```bash
swift build
```

You can also open the folder directly in Xcode (`File > Open...` on
`Package.swift`) and run/debug from there.

To run the test suite, you need full Xcode installed and selected (Command
Line Tools alone don't ship `XCTest.framework` for macOS):

```bash
sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
sudo xcodebuild -license   # accept once
swift test
```

### Packaging as a real .app

Running via `swift run` works for development, but ScreenCaptureKit/Keychain
permission prompts and `LSUIElement` (no Dock icon) only behave correctly
inside a real, stably-identified `.app` bundle. Use the packaging script:

```bash
./scripts/build-app.sh
open dist/QuietNotes.app
```

This builds a release binary, wraps it with `Resources/Info.plist`, and
code-signs the result.

For distributable universal (`arm64` + `x86_64`) builds signed with a
`Developer ID Application` certificate and notarized into a `.dmg`, use:

```bash
./scripts/release.sh
```

### Keychain access & code signing

`build-app.sh` looks for a local certificate named **"QuietNotes Local Code
Signing"** in your login Keychain and signs with it if present, falling back
to ad-hoc signing (`--sign -`) otherwise.

This matters because of how the Keychain protects the stored Groq/OpenAI API
keys: it ties access to the app's *designated requirement*. Ad-hoc signing
derives that from the binary's own content hash (`cdhash`) — which changes on
every rebuild, so macOS treats each rebuild as a different app and the keys
stop being readable (they're not deleted, just inaccessible; look for the red
error text under "API Keys" in Settings if this happens). Signing with a
real certificate instead binds the designated requirement to
`identifier "ru.vbritvich.quietnotes" and certificate leaf = H"<cert hash>"`
— stable across rebuilds as long as the bundle identifier and the signing
cert stay the same.

To set this up once:

```bash
scripts/setup-codesign.sh
```

**Run this exactly once per Mac.** It's idempotent — if
"QuietNotes Local Code Signing" already exists it prints a message and exits
without touching anything — specifically so re-running it by habit (or
because a fresh Keychain-access prompt made you think signing broke again)
can't regenerate the certificate. Regenerating it *would* create a new key
pair with a new SHA-1 leaf hash, and since the Keychain ACLs protecting the
stored Groq/OpenAI keys are pinned to
`certificate leaf = H"<that hash>"`, a new cert silently invalidates every
previously-granted "Always Allow" — the next Keychain read prompts again,
which looks identical to the ad-hoc cdhash-churn bug this identity exists to
fix, but is actually just a fresh identity needing its own one-time grant. If
you genuinely need to rotate the identity (lost/corrupted key, new machine),
delete the old one first — `security delete-certificate -c "QuietNotes Local
Code Signing"` — then re-run the script; expect one more round of Keychain
prompts afterward, which is expected and not a bug.

Equivalent manual commands, if you'd rather not run the script:

```bash
openssl req -x509 -newkey rsa:2048 -keyout key.pem -out cert.pem -days 3650 -nodes \
  -subj "/CN=QuietNotes Local Code Signing" -sha256 \
  -addext "basicConstraints=critical,CA:true" \
  -addext "keyUsage=critical,digitalSignature,keyCertSign" \
  -addext "extendedKeyUsage=critical,codeSigning"
openssl pkcs12 -export -legacy -out cert.p12 -inkey key.pem -in cert.pem \
  -passout pass:temporary123 -name "QuietNotes Local Code Signing"
security import cert.p12 -k ~/Library/Keychains/login.keychain-db \
  -P temporary123 -T /usr/bin/codesign -A
rm key.pem cert.p12  # keep cert.pem if you want it around; the private key never needs to leave the Keychain
```

Check `security find-certificate -c "QuietNotes Local Code Signing"` first —
if that already succeeds, don't run this again.

No `security add-trusted-cert`/`set-key-partition-list` step is needed — the
`-T /usr/bin/codesign -A` import already authorizes `codesign` to use the
key non-interactively, and the Keychain ACL match on the stored API keys is a
plain leaf-hash comparison that doesn't require the certificate to be trusted
as an anchor (`security find-identity -p codesigning` will list it as
untrusted — that's expected, not a problem). Without this cert, the script
still works (ad-hoc fallback), you'll just need to re-enter your API keys
after every rebuild.

## Privacy & security

- API keys are stored only in the macOS Keychain (`ru.vbritvich.quietnotes.apikeys`)
  — never in UserDefaults, plists, or log files.
  Everything is BYO-key with no bundled or shared credentials.
- Raw audio recordings stay on local disk and are only ever uploaded to Groq
  for transcription — nothing is stored server-side by this app.
- No analytics, no telemetry, no crash reporting.

## License

MIT — see [LICENSE](LICENSE).
