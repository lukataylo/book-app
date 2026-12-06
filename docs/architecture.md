# Architecture

BookApp is a single SwiftUI codebase targeting iOS 18+ and iPadOS 18+.
Everything runs locally; the only things that touch the network are the
optional Anthropic API calls for cloud AI (only after you have given
consent), and the optional one-time download of the neural voice
model for Listen. There is no BookApp server.

```
┌─────────────────────────────────────────────────────────────────────┐
│                         BookApp (SwiftUI)                           │
│                                                                     │
│  ┌─────────────┐ ┌─────────────┐ ┌──────────┐ ┌─────────┐ ┌──────┐  │
│  │   Library   │ │   Reader    │ │   TTS    │ │  Speed  │ │  AI  │  │
│  │   ─────     │ │   ─────     │ │  ─────   │ │  mode   │ │ ──── │  │
│  │ shelves +   │ │ font /      │ │ word-    │ │ in the  │ │ comp │  │
│  │ search +    │ │ margin /    │ │ level    │ │ reader  │ │ exp  │  │
│  │ import      │ │ theme       │ │ highlight│ │ 150-    │ │ style│  │
│  │             │ │ controls    │ │          │ │ 1200wpm │ │ omit │  │
│  └─────────────┘ └─────────────┘ └──────────┘ └─────────┘ └──────┘  │
│         │              │             │             │          │     │
│         └──────────────┴─────────────┴─────────────┴──────────┘     │
│                            │                                        │
│  ┌─────────────────────────┴──────────────────────────────────┐     │
│  │ Services                                                    │    │
│  │                                                             │    │
│  │  BookParser  →  EPUB (ZIPFoundation)                        │    │
│  │              →  PDF  (PDFKit)                               │    │
│  │              →  MOBI (not supported; stub errors out)       │    │
│  │                                                             │    │
│  │  LLMRouter   →  LocalProvider  (FoundationModels)           │    │
│  │              →  ClaudeProvider (Anthropic Messages API)     │    │
│  │                                                             │    │
│  │  Storage     →  iCloud Drive (book files + variants)        │    │
│  │              →  SwiftData + CloudKit (metadata)             │    │
│  │                                                             │    │
│  │  Keychain    →  Anthropic API key                           │    │
│  └─────────────────────────────────────────────────────────────┘    │
└─────────────────────────────────────────────────────────────────────┘

                        ┌──────────────────────┐
                        │ User's iCloud account │
                        ├──────────────────────┤
                        │ • iCloud Drive        │  binaries
                        │ • Private CloudKit DB │  metadata
                        └──────────────────────┘
                                     ▲
                                     │ sync
                                     │
                        ┌──────────────────────┐
                        │  Other Apple devices │
                        └──────────────────────┘

                        ┌──────────────────────┐
                        │  api.anthropic.com   │  cloud AI only, with the
                        ├──────────────────────┤  user's own key and after
                        │  Claude 4.x          │  one-time consent
                        └──────────────────────┘

                        ┌──────────────────────┐
                        │  huggingface.co      │  optional one-time download
                        ├──────────────────────┤  of the neural voice model
                        │  Kokoro-82M weights  │  (~320 MB), user-initiated
                        └──────────────────────┘
```

## Layered modules

### `App/`

`BookAppApp` constructs the model container and seeds the root scene.
`RootTabView` hosts two tabs: Library and Settings.

### `Models/`

Eight `@Model` classes, all CloudKit-compatible:

- `Book`, `BookVariant`, `Annotation`, `ReadingProgress`, `Bookmark`
- `ReaderSettings`, `TTSSettings`, `SpeedReaderSettings`

Every property is optional or has a default. We don't use `@Attribute(.unique)` because CloudKit-private databases reject unique constraints — uniqueness is enforced by construction (UUIDs).

See [docs/data-model.md](data-model.md) for the schema.

### `Services/`

#### `BookParser/`

`PDFParser` uses PDFKit. `EPUBParser` parses the EPUB ZIP container, OPF
manifest and spine in-house using `ReadiumZIPFoundation` (transitively
pulled in by Readium) for ZIP reads, and `XMLParser` for the OPF +
container.xml. `MOBIConverter` is a stub: MOBI / AZW3 import is not supported and
surfaces a friendly "convert with Calibre" error.

#### `LLM/`

The most interesting module.

- `LLMRouter` is the only place that knows about provider availability.
  Every caller hands it a task; the router picks the best provider, falls
  back if needed, returns a finished `LLMResponse`.
- `LocalProvider` wraps Apple Foundation Models (iOS 26+ on Apple
  Intelligence devices). There is no other on-device model: the MLX
  package is commented out in `project.yml` and no MLX code path exists.
  Where Apple Intelligence isn't available the router falls through to
  the cloud provider.
- The router never calls Anthropic before the user has granted consent
  (`CloudConsent` in `Services/Privacy/`).
- `ClaudeProvider` is a thin URLSession wrapper around the Anthropic
  Messages API. Source text is sent as a system block with
  `cache_control: ephemeral` so subsequent transforms of the same book pay
  ~10% of the input-token price within the 5-minute cache TTL.
- `Chunker` does token-aware map-reduce: splits on chapter markers, packs
  blocks into chunks under the budget, hard-windows oversized blocks, and
  carries `overlapTokens` of context across chunk boundaries.
- `PromptTemplates` is the one place every transformation prompt lives.

See [docs/llm-routing.md](llm-routing.md).

#### `Storage/`

`BookStore` owns the iCloud Drive container (`iCloud.com.lukataylor.bookapp`).
Books and transformations are stored as files there; metadata stays in
CloudKit. This keeps the CloudKit quota tiny while still giving you a
shareable Files-app folder.

#### `Keychain/`

`KeychainStore` is a 60-line wrapper around `Security.framework`. Only
ever stores the Anthropic API key.

### `Features/`

One folder per feature, each with views + view-model + the engine that
talks to services.

- `Library/` — home shelf, category groups, book cards.
- `Import/` — document picker + the end-to-end import pipeline.
- `Reader/` — paginated reflowable reader + settings sheet. Speed mode
  lives here too: an inline mode that highlights the current paragraph
  and word and auto-advances at 150–1,200 wpm.
- `TTS/` — playback engine + voice picker. System voices
  (`AVSpeechSynthesizer`, word-level highlight) by default; an optional
  on-device neural voice is described below.
- `Onboarding/` — the first-launch intro panels.
- `Transformations/` — TransformationStudio + map-reduce engine + cost
  estimate.
- `Settings/` — API key, monthly spend, privacy notice.

#### Neural voice (optional)

`TTS/NeuralVoice.swift` adds Kokoro-82M (Core ML, Apache-2.0) through the
`KokoroTTS` product of the
[speech-swift](https://github.com/soniqo/speech-swift) package.
`NeuralVoiceService` owns the lifecycle: a one-time, user-initiated
download of ~320 MB of weights from Hugging Face into
`Application Support/NeuralVoice/Kokoro-82M` (excluded from backup), then
offline loads from disk; the user can remove the download from the Listen
sheet. `TTSEngine` uses it when `TTSSettings.useNeuralVoice` is on and the
model is installed: each paragraph is split into sentences, rendered off
the main actor one sentence ahead, and played through `AVAudioEngine`, so
the highlight follows sentence by sentence rather than word by word. Any
failure falls back to the system voice for that paragraph.

### `Design/`

`Theme` (palette + spacing + radii + book-spine colors) and `Typography`
(serif tokens for titles, SF Pro for chrome).

## Concurrency

Swift 6 strict concurrency, complete checking.

- `LLMRouter`, `LocalProvider`, `ClaudeProvider` are actors.
- Engines (Transformation, Import, TTS) are `@MainActor` — they
  only ever run on the main queue, which keeps them free of cross-actor
  hops when reading SwiftData models.
- The EPUB parser uses an internal `DataCollector` actor to accumulate
  ZIP-extract chunks safely.
- Delegate methods that come from non-isolated callbacks
  (`AVSpeechSynthesizerDelegate`) are marked `nonisolated` and dispatch
  back to the main actor via `Task { @MainActor in ... }`.

## Persistence + sync

`NSPersistentCloudKitContainer`-style: `ModelConfiguration` with
`cloudKitDatabase: .private("iCloud.com.lukataylor.bookapp")`. SwiftData
handles the round-trip. The simulator without an iCloud account
uses the same store on disk with sync off.

`BookAppApp` opens the store in a fixed fallback order: the
CloudKit-backed container first; if that fails (no iCloud account,
entitlement problem), the same store on disk without sync, so the library
still persists on the device; and an in-memory container only as a last
resort. If none of the three opens, the app shows a recoverable error
screen instead of crashing.

Book binaries and variant outputs are stored under
`<iCloud Drive>/BookApp/<bookID>/` so they appear in the Files app and
can be inspected/edited externally if needed.

## Privacy posture

- **No analytics. No telemetry. No backend.**
- Local-first: everything that can run on-device does.
- Nothing is sent to Anthropic until the user has agreed to it in a
  one-time consent prompt; the router enforces this for every cloud call.
- The neural voice download is opt-in and carries no user data; after it,
  synthesis is fully offline.
- API key in Keychain, never in source, never sent anywhere except
  `api.anthropic.com`.

See [AppStore/privacy.md](../AppStore/privacy.md) for the user-facing version.
