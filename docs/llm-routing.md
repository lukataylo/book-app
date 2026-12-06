# LLM routing

`LLMRouter` is the only component that decides whether a task runs
locally or in the cloud, and which model it picks. Every caller —
TransformationEngine, ImportService — just hands it a
task and gets back an `LLMResponse`. The router keeps a fallback chain
per task type, tries each provider in order, and returns the first
successful result.

## Routing table

Apple Foundation Models (on-device) is the first attempt for every task.
There is no length or token threshold: transformation chunks are sized to
fit the on-device context window, so the same chain applies to any book.
The Claude models are the fallback, in the order shown.

| Task | Default chain | Notes |
|---|---|---|
| Auto-tag categories | Apple FM → Haiku 4.5 | Runs in background after import. Cheap. |
| Short summary | Apple FM → Haiku 4.5 | |
| Compression | Apple FM → Sonnet 4.6 → Opus 4.7 | |
| Expansion ≥3× | Apple FM → Opus 4.7 → Sonnet 4.6 | Opus produces noticeably better long-form expansion. |
| Expansion <3× | Apple FM → Sonnet 4.6 → Opus 4.7 | |
| Style transfer ("spare and literary") | Apple FM → Opus 4.7 → Sonnet 4.6 | Hardest task. Quality matters most. |
| Theme omission | Apple FM → Sonnet 4.6 → Opus 4.7 | |

## Cloud consent

The router never calls Anthropic until the user has granted consent
(`CloudConsent.granted`). Until then every Claude entry in the chain is
skipped — including for background work such as import tagging, which
never shows a prompt itself. If the on-device model couldn't serve the
request and a cloud model could have (an API key is present), the router
throws `LLMError.consentRequired`. The Restyle screen
(`TransformationStudioView`) turns that into the "Send this book to
Anthropic?" prompt and re-runs once the user taps Allow. The prompt is
shown once; the answer is remembered.

## Map-reduce for long books

```
       ┌─────────────────────────────┐
       │   Source book (full text)   │
       └──────────────┬──────────────┘
                      │
                      ▼
            ┌──────────────────┐
            │      Chunker     │   chapter-aware split,
            │                  │   overlap-aware joins,
            │                  │   hard-window oversized blocks
            └────┬─────┬────┬──┘
                 │     │    │
                 ▼     ▼    ▼
              chunk1 chunk2 chunkN
                 │     │    │
            ┌────┴─────┴────┴────┐
            │   Map (per chunk)  │   PromptTemplates.transformChunk
            │   routed model     │   cache_control: ephemeral
            └────┬─────┬────┬────┘   (cloud: source as cached system block)
                 │     │    │
                 ▼     ▼    ▼
              out1   out2  outN
                 │     │    │
                 └─┬───┴────┘
                   ▼
            ┌──────────────────┐
            │  Reduce (seam)   │   PromptTemplates.seamRewrite
            │  rewrites every  │   makes outN+1 flow from outN
            │  chunk boundary  │
            └────────┬─────────┘
                     ▼
            ┌──────────────────┐
            │   Final output   │   persisted as BookVariant
            └──────────────────┘
```

### Caching

For cloud runs, Anthropic prompt caching makes this affordable. The source-text block is
sent with `cache_control: { "type": "ephemeral" }` and is reused across
every map call within the 5-minute TTL — input cost on the cached block
drops to ~10% after the first hit. Two transforms of the same book
back-to-back cost barely more than one.

### Cost telemetry

Every call records:

- input tokens (uncached)
- input tokens (cached read)
- output tokens
- USD cost

Costs are read off the API response itself, not estimated, so the
"Spend this month" number in Settings is exact. Estimates shown in the
TransformationStudio _before_ a run use list prices for the chosen model.

## Provider availability

```
                      ┌────────────────────────┐
                      │    LLMRouter.run()     │
                      └────────────┬───────────┘
                                   │
                    ┌──────────────┴──────────────┐
                    ▼                             ▼
         ┌───────────────────┐         ┌──────────────────┐
         │  LocalProvider    │         │ ClaudeProvider   │
         │  Apple Foundation │         │  Anthropic API   │
         │  Models           │         │                  │
         └─────────┬─────────┘         └─────────┬────────┘
                   │                             │
         `SystemLanguageModel          Needs API key in
         .default.availability         Keychain and cloud
         == .available`                consent granted.
         (iOS 26+)
```

A provider that reports itself unavailable is skipped. A request fails
over down the chain on `missingAPIKey`, `providerUnavailable`,
`rateLimited`, `decodingFailed`, and HTTP 5xx, 401 or 429 responses. Other
errors (any other 4xx, cancellation) bubble up to the caller so the UI can
show a meaningful message. If the chain is exhausted, the router throws
`consentRequired` when consent was the only thing in the way, otherwise
the last error.
