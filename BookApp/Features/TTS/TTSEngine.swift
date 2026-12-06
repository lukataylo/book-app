import Foundation
import AVFoundation
import Observation
import MediaPlayer

#if canImport(UIKit)
import UIKit
#endif

/// Wraps `AVSpeechSynthesizer` for the reader.
///
/// Responsibilities:
///   - Activate the audio session before each playback start (not just at
///     init), so the very first tap of Listen actually produces sound even
///     when the session hasn't been touched yet.
///   - Strip `# Heading` markers from spoken text — the synthesizer would
///     otherwise read out "hash chapter VII…".
///   - Robust voice resolution: saved-id → currentLanguageCode → any
///     English voice → first installed voice. Empty `voiceIdentifier` is
///     no longer fatal.
///   - Skip empty paragraphs automatically so an empty `\n\n` block doesn't
///     silently fast-forward the queue.
///   - Live rate / pitch / voice changes — the active utterance restarts
///     from the start of its paragraph at the new setting so the user
///     hears the change immediately.
///   - `restartCurrentParagraph()` for the "rewind" button.
///
/// Lock-screen + remote command center integration (`MPNowPlayingInfoCenter`)
/// keeps play/pause/skip working when the app is backgrounded.
@Observable
@MainActor
final class TTSEngine: NSObject {
    static let shared = TTSEngine()

    var isPlaying: Bool = false
    var currentParagraph: Int = 0
    var currentRange: NSRange = NSRange(location: 0, length: 0)
    var currentText: String = ""
    var sleepFiresAt: Date?
    /// Surface the most recent failure so callers can show a helpful toast
    /// instead of the user staring at silent buttons.
    var lastError: String?

    private let synth = AVSpeechSynthesizer()
    private var paragraphs: [String] = []   // already cleaned of `# ` markers
    /// For each entry in `paragraphs`, the index it occupied in the caller's
    /// raw paragraph list (i.e. the reader's `viewModel.paragraphs`). The
    /// engine drops empties + image markers, so engine-index ≠ block-index;
    /// the reader needs the original index to highlight + auto-scroll the
    /// active block in the body.
    private var sourceIndexes: [Int] = []
    private var settings: TTSSettings = TTSSettings()
    /// Identity of the utterance the engine *intends* to be speaking right
    /// now. The `AVSpeechSynthesizerDelegate` callbacks fire asynchronously
    /// for cancelled/finished utterances; without an identity check, a
    /// stale `didFinish` from a previously-stopped utterance can race the
    /// freshly-started one and call `skipForward()` against the new
    /// paragraph list, jumping the user past paragraph 0 the moment they
    /// tap Listen.
    private var activeUtterance: AVSpeechUtterance?
    private var sleepTimer: Timer?
    // Neural-voice playback. `neuralToken` identifies the paragraph the
    // engine intends to be narrating; a task whose token is stale stops
    // at its next checkpoint (same idea as `activeUtterance` above).
    private var neuralPlayerStorage: NeuralPlayer?
    /// Built on first use — most sessions never touch the neural voice.
    private var neuralPlayer: NeuralPlayer {
        if let neuralPlayerStorage { return neuralPlayerStorage }
        let player = NeuralPlayer()
        neuralPlayerStorage = player
        return player
    }
    private var neuralTask: Task<Void, Never>?
    private var neuralRender: Task<[Float], Error>?
    private var neuralToken = 0
    private var neuralActive = false
    /// Identifies the content currently loaded into the engine so callers
    /// can detect "Listen tab tapped on a different book than the one we
    /// were narrating". Without this, `togglePlayback` would resume the
    /// previous book's paragraphs at the previous index — confusing at
    /// best, and crash-prone when the old `currentParagraph` no longer
    /// exists in the new content.
    private var loadedKey: String?
    /// Timestamp of the last in-app `pause()` / `resume()`. The audio-session
    /// interruption observer consults this to ignore the spurious `.began`
    /// notification iOS sometimes posts in immediate response to our own
    /// `pauseSpeaking` / `setActive(true)` calls. Without this guard,
    /// tapping pause then play immediately re-paused the synth — the
    /// observer's `.began` handler fired AFTER `resume()` flipped
    /// `isPlaying` back to true, and called `pause()` a second time.
    private var lastUserAction: Date?
    /// Notification observers held so they can be cleanly removed in
    /// `deinit`. Required even though `TTSEngine.shared` lives for the
    /// app's lifetime — without it, any future code path that creates a
    /// second engine (tests, previews, future split-window iPad support)
    /// would leave the original observer alive and double-fire on every
    /// audio interruption.
    ///
    /// `nonisolated(unsafe)` is safe here: the array is only mutated
    /// during `init` (which runs on the MainActor), and the only read
    /// is from `deinit` (one-shot, after which `self` no longer exists).
    /// No concurrent access is possible.
    @ObservationIgnored
    private nonisolated(unsafe) var observers: [NSObjectProtocol] = []
    // Now-playing metadata for lock-screen / control-centre.
    private var nowPlayingTitle: String = "Shortleaf"
    private var nowPlayingAuthor: String = ""
    private var nowPlayingCoverData: Data?

    // Resume-after-relaunch persistence keys.
    private let resumeBookKey      = "TTS.resumeBookID"
    private let resumeVariantKey   = "TTS.resumeVariantID"
    private let resumeParagraphKey = "TTS.resumeParagraph"
    private let resumeTimeKey      = "TTS.resumeTimestamp"

    override init() {
        super.init()
        synth.delegate = self
        configureRemoteControls()
        configureAudioInterruptionHandling()
        configureRouteChangeHandling()
        configureMemoryWarningHandling()
        // Audio session is configured + activated lazily on first play —
        // doing it at init() can race with app launch and silently fail.
    }

    func configure(settings: TTSSettings) {
        self.settings = settings
        // Warm the neural voice from disk as soon as we know it's wanted,
        // so the first tap of Listen doesn't wait on a Core ML load.
        if settings.useNeuralVoice, isPlaying, NeuralVoiceService.isInstalled {
            Task { await NeuralVoiceService.shared.ensureLoaded() }
        }
    }

    /// Optional metadata for the lock-screen / control-centre card. Caller
    /// passes the book's cover/title/author when starting playback so iOS
    /// shows real artwork instead of a generic title.
    func configureNowPlaying(title: String, author: String, coverData: Data?) {
        self.nowPlayingTitle = title
        self.nowPlayingAuthor = author
        self.nowPlayingCoverData = coverData
    }

    var hasLoadedContent: Bool { !paragraphs.isEmpty }

    /// True iff the engine's currently-loaded paragraphs come from the
    /// given book + variant. The reader uses this when the user taps the
    /// Listen tab to decide whether to keep narrating what's already
    /// playing or restart with the visible book's content.
    func isLoadedFor(bookID: UUID, variantID: UUID) -> Bool {
        loadedKey == "\(bookID.uuidString)/\(variantID.uuidString)"
    }

    /// Live rate (0.0…1.0 in AVSpeech units). Reading-app UI usually maps
    /// this onto "1×" / "1.5×" labels.
    var currentRate: Double { settings.rate }

    /// Index in the reader's body block list of the paragraph currently
    /// being narrated, or nil when nothing is loaded. Used to highlight +
    /// auto-scroll the active paragraph.
    var currentSourceParagraph: Int? {
        guard sourceIndexes.indices.contains(currentParagraph) else { return nil }
        return sourceIndexes[currentParagraph]
    }

    /// User-configured colour for the per-word cursor the reader paints
    /// over the active paragraph. Exposed here so the reader doesn't have
    /// to round-trip through SettingsStore on every paragraph re-render.
    var highlightColorHex: String { settings.highlightColorHex }

    /// Test-only accessor for the interruption-suppression timestamp.
    /// Production callers should use `shouldSuppressInterruption(...)`
    /// directly instead of reaching into the raw value.
    var lastUserActionForTesting: Date? { lastUserAction }

    /// Single entry-point for the reader's Listen button. Pass the book +
    /// variant ID so the engine can tell whether the caller is asking it
    /// to toggle the *current* narration or start one for fresh content
    /// (e.g. user opened a different book and tapped Listen).
    func togglePlayback(bookID: UUID, variantID: UUID, paragraphs rawParagraphs: [String]) {
        let key = "\(bookID.uuidString)/\(variantID.uuidString)"
        if loadedKey != nil, loadedKey != key {
            // Switching content — stop the old utterance before loading
            // the new one. Not stopping first means `synth.speak` runs
            // while a previous utterance is still being cancelled, which
            // is the iOS 18 race that surfaces as a hard crash inside
            // AVSpeechSynthesizer.
            stop()
            play(bookID: bookID, variantID: variantID, paragraphs: rawParagraphs)
            return
        }
        if isPlaying {
            pause()
        } else if hasLoadedContent {
            resume()
        } else {
            play(bookID: bookID, variantID: variantID, paragraphs: rawParagraphs)
        }
    }

    func play(bookID: UUID, variantID: UUID, paragraphs rawParagraphs: [String], startAt index: Int = 0) {
        let prepared = Self.cleanParagraphs(rawParagraphs)
        let cleaned = prepared.cleaned
        let sources = prepared.sources
        guard !cleaned.isEmpty else {
            lastError = "Nothing to read in this section."
            return
        }
        // Drain the synth ONLY when it's actually speaking. iOS 18 has a
        // race where a `stopSpeaking` immediately followed by `speak` on
        // the same runloop tick can silently drop the new utterance —
        // checking `isSpeaking` first avoids the no-op stop that triggers
        // the race on a fresh first tap of Listen.
        if synth.isSpeaking || synth.isPaused {
            activeUtterance = nil   // any pending didFinish will be ignored
            synth.stopSpeaking(at: .immediate)
        }
        cancelNeural()
        self.paragraphs = cleaned
        self.sourceIndexes = sources
        self.currentParagraph = max(0, min(index, cleaned.count - 1))
        self.loadedKey = "\(bookID.uuidString)/\(variantID.uuidString)"
        activateAudioSession()
        speakCurrent()
        isPlaying = true
        updateNowPlaying()
    }

    func pause() {
        lastUserAction = .now
        if neuralActive {
            neuralPlayer.pause()
        } else {
            synth.pauseSpeaking(at: .word)
        }
        isPlaying = false
        updateNowPlaying()
    }

    func resume() {
        // If the synth is paused mid-utterance just continue. If a
        // pause-at-word was requested but hasn't taken effect yet (the
        // synth is still speaking the current word), `continueSpeaking`
        // cancels the pending pause and lets it keep going. Only fall
        // back to re-speaking when there's nothing in flight at all.
        lastUserAction = .now
        activateAudioSession()
        if neuralActive {
            neuralPlayer.resume()
        } else if synth.isPaused || synth.isSpeaking {
            synth.continueSpeaking()
        } else {
            speakCurrent()
        }
        isPlaying = true
        updateNowPlaying()
    }

    func stop() {
        // Mark the active utterance dead before cancelling so the delegate's
        // didFinish/didCancel callbacks bail out instead of racing the
        // next play() call.
        activeUtterance = nil
        synth.stopSpeaking(at: .immediate)
        cancelNeural()
        isPlaying = false
        currentRange = NSRange(location: 0, length: 0)
        currentText = ""
        sourceIndexes = []
        sleepTimer?.invalidate()
        sleepFiresAt = nil
        deactivateAudioSession()
    }

    /// Restart the paragraph that's currently playing (or queued) from the
    /// top — wired to a "rewind" / restart button in the mini-player.
    func restartCurrentParagraph() {
        synth.stopSpeaking(at: .immediate)
        cancelNeural()
        speakCurrent()
        isPlaying = true
        updateNowPlaying()
    }

    func skipForward() {
        guard currentParagraph + 1 < paragraphs.count else { stop(); return }
        synth.stopSpeaking(at: .immediate)
        cancelNeural()
        currentParagraph += 1
        speakCurrent()
        notifyParagraphChanged()
    }

    /// Hook fired whenever `currentParagraph` advances. Subscribers can
    /// persist resume state from outside the engine without having to
    /// poll on a timer.
    var onParagraphChange: (@MainActor (Int) -> Void)?

    private func notifyParagraphChanged() {
        if let hook = onParagraphChange {
            Task { @MainActor in hook(currentParagraph) }
        }
    }

    func skipBackward() {
        // First tap restarts the current paragraph. Second tap (within ~2s
        // back at the start) jumps to the previous paragraph. Mirrors the
        // way music players treat the back button.
        if currentRange.location < 6 && currentParagraph > 0 {
            synth.stopSpeaking(at: .immediate)
            cancelNeural()
            currentParagraph -= 1
            speakCurrent()
            notifyParagraphChanged()
        } else {
            restartCurrentParagraph()
        }
    }

    /// Apply a new rate / pitch / voice immediately by stopping the current
    /// utterance and re-speaking from the top of the current paragraph.
    func applyLiveSettingChange() {
        guard isPlaying else {
            // Paused mid-paragraph on the neural voice: drop what was
            // rendered with the old settings so resume() re-speaks the
            // paragraph with the new ones.
            if neuralActive { cancelNeural() }
            return
        }
        synth.stopSpeaking(at: .immediate)
        cancelNeural()
        speakCurrent()
    }

    /// Reapply the audio-session category so a flip of the "mix with other
    /// audio" toggle takes effect mid-playback (otherwise the new mode
    /// only kicks in on the next play()).
    func applyAudioRoutingChange() {
        activateAudioSession()
        updateNowPlaying()
    }

    /// Cycles through 0.4 → 0.5 → 0.6 → 0.7 → 0.4 … so a single tap on the
    /// rate badge in the mini-player feels obvious.
    func cycleRate() {
        let preset: Float = Float(settings.rate)
        let next: Float
        switch preset {
        case ..<0.45: next = 0.5
        case ..<0.55: next = 0.6
        case ..<0.65: next = 0.7
        default:      next = 0.4
        }
        settings.rate = Double(next)
        applyLiveSettingChange()
        persistSettingsChange()
    }

    /// Mini-player rate / pitch / voice tweaks update the live `settings`
    /// instance but were never written back to SwiftData — a force-quit
    /// would lose the change. Push the model context to save (best
    /// effort; the settings row is a singleton so we don't need to
    /// re-resolve it).
    private func persistSettingsChange() {
        let ctx = settings.modelContext
        Task { @MainActor in
            try? ctx?.save()
        }
    }

    func startSleepTimer(minutes: Int) {
        sleepTimer?.invalidate()
        guard minutes > 0 else { sleepFiresAt = nil; return }
        sleepFiresAt = Date.now.addingTimeInterval(TimeInterval(minutes * 60))
        sleepTimer = Timer.scheduledTimer(withTimeInterval: TimeInterval(minutes * 60), repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.stop()
                #if canImport(UIKit)
                // Light tap so the user notices the timer fired even
                // if the screen is off — useful when listening to a
                // book at bedtime on a propped-up phone.
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                #endif
            }
        }
    }

    /// All speech voices grouped by language, sorted by quality (premium
    /// first) then by name. Used by the voice picker.
    static var availableVoices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().sorted {
            if $0.language != $1.language { return $0.language < $1.language }
            if $0.quality != $1.quality   { return $0.quality.rawValue > $1.quality.rawValue }
            return $0.name < $1.name
        }
    }

    /// Pretty label for a voice — "Samantha (Enhanced) · en-US".
    static func label(for voice: AVSpeechSynthesisVoice) -> String {
        let q: String
        switch voice.quality {
        case .premium: q = " · Premium"
        case .enhanced: q = " · Enhanced"
        default: q = ""
        }
        return "\(voice.name)\(q) · \(voice.language)"
    }

    // MARK: - Private

    static func stripHeadingMarker(_ text: String) -> String {
        text.hasPrefix("# ") ? String(text.dropFirst(2)) : text
    }

    /// Strip headings + image markers + empties from a raw paragraph list,
    /// and record the original index of each surviving paragraph so the
    /// reader can map engine-index → block-index for highlight + scroll.
    /// Pure (no `self`) so tests can assert the mapping invariants without
    /// instantiating the engine or touching audio APIs.
    static func cleanParagraphs(_ raw: [String]) -> (cleaned: [String], sources: [Int]) {
        var cleaned: [String] = []
        var sources: [Int] = []
        cleaned.reserveCapacity(raw.count)
        sources.reserveCapacity(raw.count)
        for (originalIndex, p) in raw.enumerated() {
            let stripped = stripHeadingMarker(p)
            if stripped.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            if stripped.hasPrefix("[img:") && stripped.hasSuffix("]") { continue }
            cleaned.append(stripped)
            sources.append(originalIndex)
        }
        return (cleaned, sources)
    }

    /// True when an audio-session `.began` interruption should be ignored
    /// because the user just pressed pause or play in-app and iOS posted
    /// the spurious notification in immediate response. Pure helper so a
    /// test can pin behaviour without waiting on real timers.
    static func shouldSuppressInterruption(
        lastUserAction: Date?,
        now: Date = .now,
        window: TimeInterval = 0.6
    ) -> Bool {
        guard let last = lastUserAction else { return false }
        return now.timeIntervalSince(last) < window
    }

    private func speakCurrent() {
        guard let text = paragraphs[safe: currentParagraph] else {
            isPlaying = false
            updateNowPlaying()
            return
        }
        currentText = text
        if settings.useNeuralVoice, NeuralVoiceService.isInstalled {
            speakNeural(text)
        } else {
            speakSystem(text)
        }
    }

    private func speakSystem(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = clampedRate(settings.rate)
        utterance.pitchMultiplier = Float(max(0.5, min(2.0, settings.pitch)))
        utterance.volume = Float(max(0.0, min(1.0, settings.volume)))
        utterance.voice = resolvedVoice()
        if settings.pauseAtPunctuation {
            utterance.preUtteranceDelay = 0
            utterance.postUtteranceDelay = 0.15
        }
        // Stash identity so the delegate callbacks can tell stale events
        // (cancelled by stop() / play() during a content switch) apart
        // from the natural end of the current utterance.
        activeUtterance = utterance
        synth.speak(utterance)
    }

    // MARK: Neural voice

    /// Narrate `text` with the on-device neural voice, sentence by
    /// sentence. Each sentence is rendered off the main actor while the
    /// previous one plays, so there is no gap between them. The sentence
    /// being spoken is published through `currentRange`, which the reader
    /// already uses to paint the highlight.
    ///
    /// Any failure (model missing, render error) falls back to the system
    /// voice for this paragraph — Listen never goes silent.
    private func speakNeural(_ text: String) {
        cancelNeural()
        let sentences = NeuralSpeech.sentences(in: text)
        // Nothing speakable (whitespace only): let the system path finish
        // it instantly and advance.
        guard !sentences.isEmpty else { speakSystem(text); return }
        activeUtterance = nil      // a late didFinish from the system voice must not advance us
        currentRange = NSRange(location: 0, length: 0)
        neuralToken += 1
        let token = neuralToken
        neuralActive = true
        let voice = settings.neuralVoiceID
        let speed = NeuralSpeech.speed(forRate: settings.rate)

        neuralTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let service = NeuralVoiceService.shared
            guard await service.ensureLoaded() else {
                self.fallBackToSystemVoice(text, token: token)
                return
            }
            guard token == self.neuralToken else { return }

            @MainActor func render(_ index: Int) -> Task<[Float], Error> {
                let sentence = sentences[index].text
                let task = Task { try await service.synthesize(sentence, voice: voice, speed: speed) }
                self.neuralRender = task     // so cancelNeural() can drop it
                return task
            }

            var pending: Task<[Float], Error>? = render(0)
            for (index, sentence) in sentences.enumerated() {
                let samples: [Float]
                do {
                    guard let task = pending else { break }
                    samples = try await task.value
                } catch {
                    self.fallBackToSystemVoice(text, token: token)
                    return
                }
                guard token == self.neuralToken else { pending?.cancel(); return }
                // Start rendering the next sentence before this one plays.
                pending = index + 1 < sentences.count ? render(index + 1) : nil
                self.currentRange = sentence.range
                let played = await self.neuralPlayer.play(samples)
                guard token == self.neuralToken else {
                    pending?.cancel()
                    return
                }
                guard played else {
                    // The audio engine wouldn't start. Stop here, keeping
                    // the position, instead of racing silently through
                    // the rest of the book.
                    self.cancelNeural()
                    self.isPlaying = false
                    self.lastError = "Couldn't start audio playback. Tap play to try again."
                    self.updateNowPlaying()
                    return
                }
            }
            self.neuralActive = false
            self.neuralTask = nil
            guard self.isPlaying else { return }
            self.skipForward()
        }
    }

    private func fallBackToSystemVoice(_ text: String, token: Int) {
        guard token == neuralToken else { return }
        neuralActive = false
        neuralTask = nil
        lastError = "The neural voice isn't available right now — using the system voice."
        guard isPlaying else { return }
        speakSystem(text)
    }

    /// Invalidate any in-flight neural narration and silence the player.
    private func cancelNeural() {
        neuralToken += 1
        neuralTask?.cancel()
        neuralTask = nil
        neuralRender?.cancel()
        neuralRender = nil
        neuralActive = false
        neuralPlayerStorage?.stop()
    }

    private func clampedRate(_ raw: Double) -> Float {
        let v = Float(raw)
        return min(max(v, AVSpeechUtteranceMinimumSpeechRate),
                   AVSpeechUtteranceMaximumSpeechRate)
    }

    private func resolvedVoice() -> AVSpeechSynthesisVoice? {
        if !settings.voiceIdentifier.isEmpty,
           let v = AVSpeechSynthesisVoice(identifier: settings.voiceIdentifier) {
            return v
        }
        if let v = AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode()) {
            return v
        }
        if let english = AVSpeechSynthesisVoice.speechVoices()
            .first(where: { $0.language.hasPrefix("en") }) {
            return english
        }
        return AVSpeechSynthesisVoice.speechVoices().first
    }

    private func activateAudioSession() {
        #if canImport(UIKit)
        let session = AVAudioSession.sharedInstance()
        do {
            // `.playback` overrides silent-mode so the user actually hears
            // narration. `.spokenAudio` mode triggers the right ducking
            // behaviour against music apps.
            //
            // Two distinct behaviours, toggled by the user in TTS Settings:
            //
            //  • `mixWithOtherAudio = true` (default): pass `.duckOthers`
            //    so any active music/podcast gets quieter while TTS
            //    speaks. As a side effect iOS treats us as secondary
            //    audio and DOES NOT promote us into the lock-screen
            //    now-playing card.
            //
            //  • `mixWithOtherAudio = false`: no options. TTS becomes the
            //    primary audio session, other audio is paused, and the
            //    lock-screen mini-player shows the book cover + transport
            //    controls wired up via `configureRemoteControls`.
            //
            // `.duckOthers` + `.interruptSpokenAudioAndMixWithOthers` are
            // mutually exclusive — passing both threw on iOS 18 and
            // crashed Listen on first tap; don't combine them.
            let options: AVAudioSession.CategoryOptions = settings.mixWithOtherAudio
                ? [.duckOthers]
                : []
            try session.setCategory(
                .playback,
                mode: .spokenAudio,
                options: options
            )
            try session.setActive(true, options: [.notifyOthersOnDeactivation])
            lastError = nil
        } catch {
            lastError = "Audio unavailable: \(error.localizedDescription)"
        }
        #endif
    }

    private func deactivateAudioSession() {
        #if canImport(UIKit)
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: [.notifyOthersOnDeactivation])
        #endif
    }

    /// Subscribe to system audio-interruption events (incoming phone call,
    /// Siri, FaceTime, another app starting playback). Without this the
    /// synth keeps "speaking" silently while the system has taken away
    /// our audio focus, and on resume the user sees a paused state with
    /// no obvious way back to where they were.
    private func configureAudioInterruptionHandling() {
        #if canImport(UIKit)
        let token = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            guard let self else { return }
            // Extract the Sendable primitives from `note.userInfo` *outside*
            // the Task — `[AnyHashable: Any]` isn't Sendable, so capturing
            // it across an actor hop trips Swift 6's strict-concurrency
            // checker and refuses to compile.
            guard let info = note.userInfo,
                  let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            let optsRaw = info[AVAudioSessionInterruptionOptionKey] as? UInt
            Task { @MainActor in
                switch type {
                case .began:
                    // Suppress the spurious `.began` iOS posts in
                    // immediate response to our own pauseSpeaking /
                    // setActive(true) calls. Real interruptions (phone
                    // call, Siri) don't arrive within milliseconds of a
                    // user tap.
                    if Self.shouldSuppressInterruption(lastUserAction: self.lastUserAction) {
                        return
                    }
                    if self.isPlaying { self.pause() }
                case .ended:
                    let opts = optsRaw.map {
                        AVAudioSession.InterruptionOptions(rawValue: $0)
                    } ?? []
                    if opts.contains(.shouldResume), self.hasLoadedContent {
                        self.resume()
                    }
                @unknown default:
                    break
                }
            }
        }
        observers.append(token)
        #endif
    }

    /// The neural voice holds ~200 MB once loaded. Give it back under
    /// memory pressure when nothing is being narrated; it reloads from
    /// disk on the next Listen.
    private func configureMemoryWarningHandling() {
        #if canImport(UIKit)
        let token = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.neuralActive else { return }
                NeuralVoiceService.shared.unload()
            }
        }
        observers.append(token)
        #endif
    }

    /// Pause when a route change indicates the previous output went away
    /// (AirPods unplugged, Bluetooth speaker disconnected). Apple's HIG
    /// requires this — `routeChangeReason` `.oldDeviceUnavailable` should
    /// stop playback so audio doesn't suddenly blast out of the iPhone
    /// speaker into the user's pocket.
    private func configureRouteChangeHandling() {
        #if canImport(UIKit)
        let token = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            guard let self else { return }
            guard let info = note.userInfo,
                  let raw = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return }
            guard reason == .oldDeviceUnavailable else { return }
            Task { @MainActor in
                if self.isPlaying { self.pause() }
            }
        }
        observers.append(token)
        #endif
    }

    deinit {
        // Singleton in production but tests + previews may build a
        // throwaway engine. Strip the observer subscriptions so the
        // dead instance doesn't keep receiving system notifications
        // and double-firing the live engine's handlers.
        for token in observers {
            NotificationCenter.default.removeObserver(token)
        }
    }

    private func configureRemoteControls() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skipForward() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skipBackward() }
            return .success
        }
    }

    private func updateNowPlaying() {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: nowPlayingTitle,
            MPMediaItemPropertyArtist: nowPlayingAuthor.isEmpty ? "Shortleaf" : nowPlayingAuthor,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        #if canImport(UIKit)
        // Defensive: malformed cover data, zero-size images, or images
        // whose CGImage failed to decode would each crash the
        // MPMediaItemArtwork pipeline (it calls dispatch_assert_queue_fail
        // when its internal asserts trip). Reject all three up front;
        // Listen still works, the lock screen just falls back to the
        // generic icon.
        //
        // The artwork request handler is called by MediaPlayer on its own
        // serial queue. We render into the *requested* size with
        // UIGraphicsImageRenderer rather than returning the original
        // image at a different size — Apple's sample explicitly does this
        // and skipping it has been the source of intermittent
        // dispatch-queue traps on iOS 18.
        // Route through ImageDecoding rather than `UIImage(data:)` so a
        // partially-corrupt cover doesn't print "-17102 decompressing
        // image" to the console as a side effect of touching Listen.
        if let data = nowPlayingCoverData,
           let source = ImageDecoding.decode(data: data),
           source.size.width > 0,
           source.size.height > 0 {
            info[MPMediaItemPropertyArtwork] = Self.makeArtwork(from: source)
        }
        #endif

        // `MPNowPlayingInfoCenter.nowPlayingInfo =` MUST be set from the
        // main thread. Even though TTSEngine is @MainActor, SwiftUI's
        // async renderer can hop our `.onChange(of: mode)` action onto a
        // background thread on iOS 18+ — the resulting trap is
        // `dispatch_assert_queue_fail` deep inside MediaPlayer's own
        // serial queue. Force the actual setter call onto the main queue
        // so the contract is honoured regardless of how we got here.
        let payload = info
        if Thread.isMainThread {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = payload
        } else {
            DispatchQueue.main.async {
                MPNowPlayingInfoCenter.default().nowPlayingInfo = payload
            }
        }
    }

    #if canImport(UIKit)
    /// Build the lock-screen artwork in a `nonisolated` context so the
    /// rendering closure doesn't inherit `@MainActor` from the enclosing
    /// `updateNowPlaying`. MediaPlayer invokes the closure on its own
    /// internal serial queue (`*/accessQueue`); under Swift 6's strict
    /// concurrency, an inferred-MainActor closure executed off the main
    /// thread trips `dispatch_assert_queue_fail` and crashes the app the
    /// instant the user taps Listen with a cover-bearing book.
    nonisolated private static func makeArtwork(from image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { requested in
            let renderer = UIGraphicsImageRenderer(size: requested)
            return renderer.image { _ in
                image.draw(in: CGRect(origin: .zero, size: requested))
            }
        }
    }
    #endif

    // MARK: - Resume persistence

    /// Snapshot the currently-playing position to UserDefaults so a future
    /// app launch can offer "Resume listening". Called whenever paragraph
    /// changes during playback.
    func persistResumePoint(bookID: UUID, variantID: UUID?) {
        let defaults = UserDefaults.standard
        defaults.set(bookID.uuidString, forKey: resumeBookKey)
        defaults.set(variantID?.uuidString, forKey: resumeVariantKey)
        defaults.set(currentParagraph, forKey: resumeParagraphKey)
        defaults.set(Date.now.timeIntervalSince1970, forKey: resumeTimeKey)
    }

    /// Last-saved resume point, if any. Older than 7 days is ignored
    /// (avoid offering "Resume" for a session you started a month ago).
    static func resumePoint() -> ResumePoint? {
        let defaults = UserDefaults.standard
        guard let bookString = defaults.string(forKey: "TTS.resumeBookID"),
              let bookID = UUID(uuidString: bookString) else { return nil }
        let ts = defaults.double(forKey: "TTS.resumeTimestamp")
        let variant = defaults.string(forKey: "TTS.resumeVariantID").flatMap(UUID.init)
        let para = defaults.integer(forKey: "TTS.resumeParagraph")
        let age = Date.now.timeIntervalSince1970 - ts
        guard age >= 0, age < 7 * 24 * 60 * 60 else { return nil }
        return ResumePoint(bookID: bookID, variantID: variant, paragraph: para)
    }

    static func clearResumePoint() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "TTS.resumeBookID")
        defaults.removeObject(forKey: "TTS.resumeVariantID")
        defaults.removeObject(forKey: "TTS.resumeParagraph")
        defaults.removeObject(forKey: "TTS.resumeTimestamp")
    }

    struct ResumePoint: Sendable {
        let bookID: UUID
        let variantID: UUID?
        let paragraph: Int
    }
}

extension TTSEngine: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                       willSpeakRangeOfSpeechString characterRange: NSRange,
                                       utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.currentRange = characterRange
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                       didFinish utterance: AVSpeechUtterance) {
        // ObjectIdentifier is Sendable; the AVSpeechUtterance itself is
        // not, so we capture identity by pointer value rather than the
        // object. Identity guard prevents stale didFinish events for
        // cancelled-during-content-switch utterances from advancing the
        // freshly-started new utterance past paragraph 0.
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in
            guard let active = self.activeUtterance,
                  ObjectIdentifier(active) == id else { return }
            guard self.isPlaying else { return }
            self.activeUtterance = nil
            self.skipForward()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                       didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in
            if let active = self.activeUtterance,
               ObjectIdentifier(active) == id {
                self.activeUtterance = nil
            }
        }
    }
}
