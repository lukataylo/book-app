# Privacy Policy

*Last updated: 2026-12-06*

Shortleaf is a single-developer app that runs entirely on your device and in
your iCloud account. There is no Shortleaf server.

## What we don't collect

We do not collect, store, transmit, sell or share any personal information.
We do not run analytics. We do not have a backend.

## What stays on your device

- Book files you import (EPUB / PDF)
- Generated transformations (compressed, expanded, re-styled variants)
- Annotations, highlights, bookmarks, reading progress
- Reader / TTS / speed-reader settings (kept in the app's database, not
  the Keychain)
- The optional neural voice model, if you choose to download it (see
  "Audiobook playback" below)
- Your Anthropic API key — stored in the iOS Keychain, **never written to
  disk in plain text and never sent to any server other than Anthropic's API
  endpoint when the app makes a cloud request**.

## What syncs to iCloud

When you are signed into iCloud, book files and transformations are kept
in the app's folder in your iCloud Drive, and the metadata for the items
above — including your reader, voice and speed settings, but not the API
key or the neural voice model — syncs to your **private** CloudKit database, accessible only
by you and only on your Apple devices signed into the same Apple Account.
We do not have, and cannot get, access to this data.

## What goes to Anthropic

The only third party that ever receives any of your content is
**Anthropic PBC**, and only with your own Anthropic API key, after you
have agreed to it in the app. The first time a cloud model is needed the
app asks "Send this book to Anthropic?"; nothing is sent to Anthropic
before you tap Allow. You are asked once and the answer is remembered. (The optional neural voice download
described under "Audiobook playback" below is a file download from Hugging
Face; it sends none of your content.)

Exactly what is sent, and when:

- **Cloud transformations (Transformation Studio):** the book / source
  text you choose to transform, together with the prompt, is sent to the
  Anthropic API (`https://api.anthropic.com`).

Category tagging of the books you import runs on-device only; it never
uses the cloud.

These requests are made under **your own Anthropic API key** and
are processed by Anthropic per their published data-handling policy:
<https://www.anthropic.com/privacy>. **Shortleaf does not store this data and
never receives a copy** — the request goes directly from your device to
Anthropic.

You can use Shortleaf without sending anything to Anthropic — no cloud
request is made without an API key and your one-time consent, and the
on-device features
(reader, TTS, speed reading and on-device transformations on Apple
Intelligence devices) work entirely offline. There is **no account, no sign-in, and no
tracking** of any kind.

## Audiobook playback (TTS)

Text-to-speech uses Apple's `AVSpeechSynthesizer`. Voices run on-device.
Premium voices are downloaded directly from Apple, not Shortleaf. No audio
data leaves your device.

**Optional neural voice.** In the Listen sheet you can choose to download
a more natural-sounding voice (the open-source Kokoro-82M model,
Apache-2.0). This is a one-time download of about 320 MB that starts only
when you tap the download button. The model files are fetched from
**Hugging Face** (`huggingface.co`, repository
`aufklarer/Kokoro-82M-CoreML`, including Hugging Face's download CDN), which — like any download host —
necessarily sees your device's IP address and standard request metadata
for that download; see <https://huggingface.co/privacy>. Shortleaf sends no
book text, audio, account or identifier with the request. The files are
stored in the app's Application Support folder on your device and are
excluded from device backups. After the download the voice runs fully
offline: the text being read and the audio produced never leave your
device. You can delete the download at any time from the Listen sheet,
and without it Shortleaf simply uses the system voices described above.

## Children

Shortleaf is rated 4+. We do not knowingly collect any data from anyone of
any age, because we do not collect data.

## Contact

Questions about this policy: please open an issue at
<https://github.com/lukataylo/book-app/issues>.
