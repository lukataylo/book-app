# Release checklist

A walk-through for shipping Shortleaf to the App Store. Roughly in order.

## Identity

- [x] Bundle ID: `com.lukataylor.bookapp` (widget:
      `com.lukataylor.bookapp.widget`) in `project.yml`.
- [ ] iCloud container `iCloud.com.lukataylor.bookapp`: provision it in
      Apple Developer → Identifiers → iCloud Containers, and deploy the
      CloudKit schema to Production in the CloudKit Console before
      release.
- [ ] App ID: enable iCloud, CloudKit, and Background Modes (Audio) in
      the Apple Developer portal.
- [ ] Provisioning profiles: create dev + distribution provisioning
      profiles tied to the new bundle ID.
- [ ] Set your team: copy `BookApp/Supporting/Local.xcconfig.example` to
      `Local.xcconfig`, fill in the team id, re-run `xcodegen generate`.

## Marketing assets

- [ ] App icon: already at
      `BookApp/Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png`.
      Re-run `python3 scripts/generate-icon.py` if you want to tweak.
- [ ] iPhone 6.9" screenshots (1320×2868 or 1290×2796), up to ten — see
      `AppStore/listing.md → Screenshots brief`.
- [ ] iPad 13" screenshots (2064×2752 or 2048×2732). Required: the app
      runs on iPad.
- [ ] App Preview video — 30s walk-through, optional.

## App Store Connect

- [ ] Create the app record with the bundle ID.
- [ ] Paste in `AppStore/listing.md`'s name, subtitle, description, keywords.
- [ ] Privacy URL: link to `AppStore/privacy.md` hosted on GitHub Pages or
      similar (the App Store wants a public URL).
- [ ] Privacy nutrition: see `AppStore/data-safety.md`.
- [ ] Age rating: 4+.
- [ ] Category: Books / Productivity.
- [ ] Pricing: **Free** (no in-app purchases, no subscriptions).
- [ ] Build: archive in Xcode (Product → Archive), upload, attach to the
      App Store record.
- [ ] Export Compliance: Shortleaf uses the system's HTTPS only (URLSession
      to Anthropic and Hugging Face, plus CloudKit). Standard ATS — declare "uses standard
      encryption", no extra paperwork.

## Final review

- [ ] Smoke test on a real device: import an EPUB, compress it, listen to
      a chapter (system voice, then download and use the neural voice,
      lock the screen, take a phone call, unplug headphones), run speed
      mode.
- [ ] Upgrade test: install the previous build with data, then this one;
      the library, highlights and reading positions must still be there.
- [ ] Test offline behavior: airplane-mode the device, verify reader /
      TTS / speed reader still work, and that cloud transformations
      surface a clear "needs internet" state.
- [ ] iCloud round-trip: install on a second device, confirm shelf and
      reading position appear within a minute.
- [ ] Check that no API key is in any committed file: `git grep "sk-ant"`
      should return nothing.
- [ ] Submit for review. Allow ~24-48h.
