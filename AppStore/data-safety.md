# App Store data-safety questionnaire — answers

Use these when filling out the Privacy section in App Store Connect.

## Data Collection

> **Do you or your third-party partners collect data from this app?**

**No** — for everything Shortleaf itself handles.

The requests to **Anthropic** (made only after you have agreed to them in
the app's one-time consent prompt) are governed by Anthropic's own data
policy. App Store Connect treats those as
third-party collection only if Shortleaf passes user-identifying data; we
don't pass any identifier (no name, email, account, advertising ID). What
is sent under your own API key is the book / source text you choose to
transform. The app does not store it, and there is no account. Declare
this honestly:

| Data type | Linked to user? | Used for tracking? | Purpose |
|---|---|---|---|
| User content (book/source text you transform) | No | No | App functionality (transformations) |

Set everything else to "Data not collected".

### Data shared with third parties

**Anthropic — User Content — App Functionality — not linked to identity,
not used for tracking.** Sent only with the user's own Anthropic API key,
only after the user has granted consent in a one-time prompt that names
Anthropic, and never stored by the app.

**Hugging Face — nothing shared.** The optional neural voice for Listen is
a one-time, user-initiated download of model files (~320 MB) from
`huggingface.co` (repository `aufklarer/Kokoro-82M-CoreML`; Hugging Face
may serve the files from its own CDN hosts). The app sends no user content and no identifier with
that request; as with any download host, Hugging Face necessarily sees the
device's IP address. Nothing is declared for it.

## Privacy practices summary (the nutrition-label result)

- **Data Not Collected** by Shortleaf.
- **Data Not Linked to You**: User content (book/source text, passed to Anthropic when you choose).
- **Third party**: Anthropic only, under the user's own API key, not stored by the app.
- No tracking. No account.

## App Privacy Details — long form

### What user data does the app handle?

- Books you import (stay local + iCloud private DB).
- Reading position, highlights, annotations and bookmarks (stay local +
  iCloud private DB).
- Anthropic API key (Keychain, never transmitted to Shortleaf).
- Voice / typography / margin preferences (stored with the library in the
  app's local database; synced through the user's iCloud private DB when
  iCloud is available). Only the API key is in the Keychain.
- The optional neural voice model, if downloaded (Application Support on
  the device, excluded from backup; not user data).

### What data leaves the device?

- Only the prompt + source text for a cloud transformation, sent directly
  to `api.anthropic.com` under the user's API key. Nothing is sent until
  the user has tapped Allow on a one-time consent prompt; the app's
  router blocks every Anthropic call before that. The app does not store
  this data.
- Category tagging of imported books runs on-device only (Apple
  Intelligence); it never uses the cloud.
- iCloud sync for metadata + transformation outputs to the user's private
  CloudKit database.
- No user data for the optional neural voice: the one-time model download
  is a plain file request to `huggingface.co` (which sees the device's IP
  address, like any download host). After that the voice runs offline and
  no text or audio leaves the device.

### Is anything used for tracking?

No.

### Is anything sold to third parties?

No.
