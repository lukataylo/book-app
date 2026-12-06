<div align="center">

<img src="BookApp/Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png" width="120" alt="Shortleaf" />

# Shortleaf

**Books that bend to your time.**

Compress a 400-page book to 20 pages. Expand 5 pages to 50.
Listen on-device. Speed-read at 1,000 wpm. Re-style any book to read like another.

<sub>iOS · iPadOS · SwiftUI · SwiftData + CloudKit · Apple Foundation Models · Claude</sub>

[Setup](#setup) · [Architecture](docs/architecture.md) · [LLM routing](docs/llm-routing.md) · [Data model](docs/data-model.md) · [Privacy](AppStore/privacy.md)

<img src="docs/screenshots/library-empty.png" width="280" alt="Library home" />

</div>

---

## What it does

Most reading apps assume you have time for the whole book. Shortleaf doesn't.

A summary-first catalog of original "The Big Ideas in …" editions of major
non-fiction (~15 min each, clean-room prose with attribution), alongside
everything you import yourself. Then five things, done well:

- **Elastic length.** Compress a 400-page treatise into a 20-page summary that keeps the author's voice. Or expand a five-page essay into a chapter. The model preserves tone, structure and key arguments.
- **Listen on-device.** Every book becomes an audiobook. Download the optional neural voice once (Kokoro-82M, ~320 MB, Core ML) and narration runs entirely on the device — offline, nothing you read leaves it — with the sentence lighting up as it's spoken. Without the download, the system voices work out of the box with word-level highlighting.
- **Speed-read.** The current paragraph and word light up and the page advances for you, at any pace from 150 to 1,200 wpm.
- **Re-style.** Make a dense academic chapter read like a spare, literary essay. Strip references to a theme you don't care about.
- **Yours.** Books in your iCloud Drive. Anthropic API key in your Keychain. No backend.

## Setup

```bash
brew install xcodegen
cd book-app
xcodegen generate
open BookApp.xcodeproj
```

In Xcode, set your **Team** under *Signing & Capabilities* and choose a unique
bundle id. Build and run on **iPhone 17 Pro** (or any iOS 18+ simulator).

On first launch:

1. The library opens with the 80 bundled summaries. Tap **+** on the home
   screen to import an `.epub` or `.pdf` of your own.
2. Optional: open *Settings → AI* and paste your Anthropic API key for
   cloud transformations. It's stored in the iOS Keychain — never on disk
   in plain text, never in the project. The first cloud run asks for your
   consent before anything is sent.

Get a Claude API key at <https://console.anthropic.com/>.

## Tech

| Layer | Choice |
|---|---|
| UI | SwiftUI on iOS 18+ / iPadOS 18+ |
| Persistence | SwiftData with private CloudKit sync |
| EPUB | In-house parser over `ReadiumZIPFoundation` |
| PDF | PDFKit |
| TTS | `AVSpeechSynthesizer` with word-range highlighting; optional on-device Kokoro-82M neural voice (Core ML) |
| Local LLM | Apple Foundation Models (iOS 26+, Apple Intelligence devices) |
| Cloud LLM | Claude Sonnet 4.6 / Opus 4.7 via Anthropic Messages API + ephemeral prompt caching |

See [docs/architecture.md](docs/architecture.md) for the full picture.

## Topics

`ios` · `swiftui` · `ipados` · `swiftdata` · `cloudkit` · `epub-reader` ·
`pdf-reader` · `text-to-speech` · `speed-reading` · `claude-api` ·
`anthropic` · `apple-foundation-models` · `book-summarizer`

## License

Personal-use license. The transformations of imported books are stored
locally and on your iCloud account; do not redistribute. The app does not
facilitate any public sharing of transformed content.
