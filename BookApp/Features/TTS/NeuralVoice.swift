import Foundation
import AVFoundation
import Observation

#if canImport(KokoroTTS)
import CoreML
@preconcurrency import KokoroTTS
#endif

// MARK: - Pure helpers

/// Text + parameter plumbing for the neural voice. No audio, no model —
/// everything here is unit-testable.
enum NeuralSpeech {
    static let defaultVoice = "af_heart"

    /// Curated English presets shown first in the picker (the model ships
    /// 54 voices across 10 languages; the catalog is English).
    static let featuredVoices = [
        "af_heart", "af_bella", "af_nicole", "af_sarah",
        "am_michael", "am_fenrir", "am_puck",
        "bf_emma", "bf_isabella", "bm_george", "bm_fable"
    ]

    /// `AVSpeechUtterance` rate (0…1, where 0.5 is normal speed) → the
    /// model's speed multiplier, so one "Rate" setting drives both engines.
    static func speed(forRate rate: Double) -> Float {
        Float(min(max(rate / 0.5, 0.5), 2.0))
    }

    /// "af_heart" → "Heart · US · Female". Unknown shapes pass through.
    static func voiceLabel(_ id: String) -> String {
        let parts = id.split(separator: "_", maxSplits: 1)
        guard parts.count == 2, parts[0].count == 2 else { return id }
        let accent: String
        switch parts[0].first {
        case "a": accent = "US"
        case "b": accent = "UK"
        default:  accent = String(parts[0].prefix(1)).uppercased()
        }
        let gender = parts[0].last == "m" ? "Male" : "Female"
        return "\(parts[1].capitalized) · \(accent) · \(gender)"
    }

    /// English voices only, featured presets first, then the rest A–Z.
    static func pickerVoices(from available: [String]) -> [String] {
        let english = available.filter { $0.hasPrefix("a") || $0.hasPrefix("b") }
        let featured = featuredVoices.filter { english.contains($0) }
        let rest = english.filter { !featured.contains($0) }.sorted()
        return featured + rest
    }

    struct Sentence: Equatable, Sendable {
        let text: String
        /// UTF-16 range within the paragraph — the same units the reader's
        /// highlight uses for the system voice's per-word ranges.
        let range: NSRange
    }

    /// Split a paragraph into sentences for synthesis. Each sentence is
    /// rendered and highlighted as a unit. Fragments shorter than
    /// `minLength` are merged into a neighbour — the model renders very
    /// short utterances unreliably, and a one-word highlight flicker
    /// ("No.") reads badly.
    static func sentences(in paragraph: String, minLength: Int = 24) -> [Sentence] {
        let ns = paragraph as NSString
        var ranges: [NSRange] = []
        ns.enumerateSubstrings(
            in: NSRange(location: 0, length: ns.length),
            options: [.bySentences, .substringNotRequired]
        ) { _, range, _, _ in
            ranges.append(range)
        }

        // Merge short fragments forward; a short tail merges backward.
        var merged: [NSRange] = []
        var carry: NSRange?
        for range in ranges {
            let current = carry.map { NSUnionRange($0, range) } ?? range
            if trimmedLength(ns, current) < minLength {
                carry = current
            } else {
                merged.append(current)
                carry = nil
            }
        }
        if let tail = carry {
            if let last = merged.popLast() {
                merged.append(NSUnionRange(last, tail))
            } else {
                merged.append(tail)
            }
        }

        return merged.compactMap { range in
            let trimmed = trimmedRange(ns, range)
            guard trimmed.length > 0 else { return nil }
            return Sentence(text: ns.substring(with: trimmed), range: trimmed)
        }
    }

    private static func trimmedRange(_ ns: NSString, _ range: NSRange) -> NSRange {
        let ws = CharacterSet.whitespacesAndNewlines
        var start = range.location
        var end = range.location + range.length
        while start < end, let scalar = UnicodeScalar(ns.character(at: start)), ws.contains(scalar) { start += 1 }
        while end > start, let scalar = UnicodeScalar(ns.character(at: end - 1)), ws.contains(scalar) { end -= 1 }
        return NSRange(location: start, length: end - start)
    }

    private static func trimmedLength(_ ns: NSString, _ range: NSRange) -> Int {
        trimmedRange(ns, range).length
    }
}

// MARK: - Model lifecycle

/// Owns the on-device neural voice (Kokoro-82M, Core ML): the one-time
/// download, loading from disk, and synthesis off the main actor.
///
/// Local-first: the weights are fetched once, on an explicit tap, into
/// Application Support. After that every load is offline and no text ever
/// leaves the device.
@Observable
@MainActor
final class NeuralVoiceService {
    static let shared = NeuralVoiceService()

    enum Status: Equatable {
        case unavailable            // built without the model package
        case notInstalled
        case downloading(Double)    // 0…1
        case installed              // on disk, not in memory
        case loading
        case ready                  // in memory
        case failed(String)
    }

    private(set) var status: Status
    /// Voice ids offered in the picker: the model's own list once it is
    /// loaded, the featured presets before that.
    var voices: [String] { loadedVoices.isEmpty ? NeuralSpeech.featuredVoices : loadedVoices }
    private var loadedVoices: [String] = []
    /// Bumped by `remove()`. Work started under an older value is stale
    /// and must not touch `status`.
    private var generation = 0

    /// Approximate download size, for the button label.
    static let downloadSizeLabel = "320 MB"

    #if canImport(KokoroTTS)
    private var synth: NeuralSynth?
    private var loadTask: Task<Bool, Never>?
    #endif

    init() {
        #if canImport(KokoroTTS)
        // Loading is deferred until narration actually starts — the model
        // is ~200 MB in memory, so merely having it installed costs nothing.
        status = Self.isInstalled ? .installed : .notInstalled
        #else
        status = .unavailable
        #endif
    }

    // MARK: Disk

    /// Application Support (not Caches — iOS purges Caches under storage
    /// pressure, which would silently undo the user's download).
    nonisolated static var modelDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("NeuralVoice/Kokoro-82M", isDirectory: true)
    }

    private nonisolated static var installedMarker: URL {
        modelDirectory.appendingPathComponent(".installed")
    }

    /// True once a download has completed AND loaded successfully. A
    /// half-finished download never counts.
    nonisolated static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: installedMarker.path)
    }

    var isReady: Bool { status == .ready }
    /// Downloaded and usable (whether or not it is in memory right now).
    var isUsable: Bool { status == .installed || status == .loading || status == .ready }

    // MARK: Install / load / remove

    /// Download the model (one time, user-initiated) and load it.
    func install() async {
        #if canImport(KokoroTTS)
        switch status {
        case .notInstalled, .failed: break
        default: return
        }
        status = .downloading(0)
        _ = await load(offline: false)
        #endif
    }

    /// Load an already-installed model from disk. No network. Returns true
    /// when the voice is ready to speak. Safe to call repeatedly — callers
    /// share one in-flight load. After a failed load it returns false
    /// without trying again (so narration doesn't stall on a broken model
    /// before every paragraph) unless `retry` is set.
    @discardableResult
    func ensureLoaded(retry: Bool = false) async -> Bool {
        #if canImport(KokoroTTS)
        if status == .ready { return true }
        guard Self.isInstalled else { return false }
        if case .failed = status, !retry { return false }
        return await load(offline: true)
        #else
        return false
        #endif
    }

    /// Delete the downloaded weights and unload the model. Also cancels a
    /// download in progress.
    func remove() {
        #if canImport(KokoroTTS)
        generation += 1
        loadTask?.cancel()
        loadTask = nil
        synth = nil
        loadedVoices = []
        try? FileManager.default.removeItem(at: Self.modelDirectory)
        status = .notInstalled
        #endif
    }

    /// Release the in-memory model (it stays on disk). Called on a memory
    /// warning while nothing is being narrated; the next Listen reloads it.
    func unload() {
        #if canImport(KokoroTTS)
        guard status == .ready, loadTask == nil else { return }
        synth = nil
        status = .installed
        #endif
    }

    /// Render one sentence to 24 kHz mono PCM. Runs off the main actor.
    func synthesize(_ text: String, voice: String, speed: Float) async throws -> [Float] {
        #if canImport(KokoroTTS)
        try Task.checkCancellation()
        guard let synth else { throw NeuralVoiceError.notLoaded }
        let resolved = loadedVoices.contains(voice) ? voice : (loadedVoices.first ?? NeuralSpeech.defaultVoice)
        return try await synth.render(text: text, voice: resolved, speed: speed)
        #else
        throw NeuralVoiceError.notLoaded
        #endif
    }

    #if canImport(KokoroTTS)
    /// The loader reports the download as the first 70% of its progress,
    /// then vocabulary, Core ML load and warm-up.
    private func noteProgress(_ fraction: Double, offline: Bool, generation: Int) {
        guard generation == self.generation else { return }
        switch status {
        case .downloading, .loading: break
        default: return
        }
        if fraction < 0.7, !offline {
            status = .downloading(fraction / 0.7)
        } else {
            status = .loading
        }
    }

    private func load(offline: Bool) async -> Bool {
        if let loadTask { return await loadTask.value }
        if offline { status = .loading }
        let generation = self.generation
        let report: @Sendable (Double) -> Void = { [weak self] fraction in
            Task { @MainActor [weak self] in
                self?.noteProgress(fraction, offline: offline, generation: generation)
            }
        }
        let task = Task { @MainActor [weak self] () -> Bool in
            let directory = Self.modelDirectory
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let loaded = try await NeuralSynth.load(from: directory, offline: offline, progress: report)
                guard let self else { return false }
                guard generation == self.generation else {
                    self.discardStaleDownload()
                    return false
                }
                var marker = Self.installedMarker
                try? Data().write(to: marker)
                var values = URLResourceValues()
                values.isExcludedFromBackup = true   // re-downloadable; keep it out of iCloud backups
                try? marker.setResourceValues(values)
                var dir = directory
                try? dir.setResourceValues(values)
                self.synth = loaded
                self.loadedVoices = NeuralSpeech.pickerVoices(from: await loaded.voices)
                self.status = .ready
                return true
            } catch {
                guard let self else { return false }
                guard generation == self.generation else {
                    self.discardStaleDownload()
                    return false
                }
                self.status = .failed(offline
                    ? "The neural voice couldn't be loaded. Try removing and downloading it again."
                    : "Download failed. Check your connection and try again.")
                return false
            }
        }
        loadTask = task
        let ok = await task.value
        if generation == self.generation { loadTask = nil }
        return ok
    }

    /// A download that was cancelled may still have written files after
    /// `remove()` cleared the folder. Clear them unless a newer install
    /// has started in the meantime.
    private func discardStaleDownload() {
        guard status == .notInstalled, loadTask == nil else { return }
        try? FileManager.default.removeItem(at: Self.modelDirectory)
    }
    #endif
}

enum NeuralVoiceError: Error {
    case notLoaded
}

#if canImport(KokoroTTS)
/// Serialises synthesis on its own executor so the Core ML calls never
/// block the main actor. The model class is not `Sendable`; it never
/// leaves this actor.
private actor NeuralSynth {
    private let model: KokoroTTSModel

    private init(model: KokoroTTSModel) {
        self.model = model
    }

    static func load(
        from directory: URL,
        offline: Bool,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> NeuralSynth {
        let model = try await KokoroTTSModel.fromPretrained(
            cacheDir: directory,
            offlineMode: offline,
            // No GPU: iOS forbids GPU work in the background, and narration
            // has to keep going with the screen locked.
            computeUnits: .cpuAndNeuralEngine,
            progressHandler: { fraction, _ in progress(fraction) }
        )
        return NeuralSynth(model: model)
    }

    var voices: [String] { model.availableVoices }

    func render(text: String, voice: String, speed: Float) throws -> [Float] {
        // Renders queue up on this actor; one whose paragraph was skipped
        // while it waited should not cost a model call.
        try Task.checkCancellation()
        return try model.synthesize(text: text, voice: voice, language: "en", speed: speed)
    }
}
#endif

// MARK: - Playback

/// Plays rendered PCM through `AVAudioEngine`, one buffer at a time, with
/// pause / resume / stop. `play` returns when the buffer has finished
/// playing or playback was stopped — the caller tells the two apart with
/// its own generation token.
@MainActor
final class NeuralPlayer {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let format: AVAudioFormat
    private var waiter: CheckedContinuation<Void, Never>?
    private var playID = 0
    private var startFailed = false
    private(set) var isPaused = false
    /// Written once in `init`, read once in `deinit` — no concurrent access.
    private nonisolated(unsafe) var configObserver: NSObjectProtocol?

    init(sampleRate: Double = 24_000) {
        // Force-unwrap is safe: a mono Float32 format at a positive sample
        // rate is always constructible.
        format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        // A route change (headphones in/out, Bluetooth) stops the engine.
        // Restart it so an in-flight buffer keeps playing instead of
        // leaving `play` waiting forever.
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.recoverAfterConfigurationChange() }
        }
    }

    deinit {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
    }

    /// Schedule `samples` and wait until they have played (or `stop()`).
    /// If the player is paused the buffer is queued and starts on `resume()`.
    /// Returns false when the audio engine could not be started — nothing
    /// was heard, and the caller should stop rather than carry on silently.
    func play(_ samples: [Float]) async -> Bool {
        guard !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { return true }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { src in
            guard let base = src.baseAddress else { return }
            channel.update(from: base, count: samples.count)
        }

        playID += 1
        let id = playID
        startFailed = false
        let duration = Double(samples.count) / format.sampleRate

        // Safety net. The completion callback is the normal way out, but
        // if the system tears the engine down and drops the buffer (an
        // interruption, a route change) it never fires. Count un-paused
        // time; restart a stopped engine; and once the buffer must have
        // finished, move on rather than wait forever.
        let watchdog = Task { @MainActor [weak self] in
            var played = 0.0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self, self.playID == id, self.waiter != nil else { return }
                if self.isPaused { continue }
                if !self.engine.isRunning { self.start(); continue }
                played += 0.25
                if played > duration + 2 { self.finish(id); return }
            }
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiter = continuation
            node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                Task { @MainActor [weak self] in self?.finish(id) }
            }
            if !isPaused { start() }
        }
        watchdog.cancel()
        return !startFailed
    }

    func pause() {
        isPaused = true
        node.pause()
        engine.pause()
    }

    func resume() {
        isPaused = false
        start()
    }

    /// Drop anything queued and release whoever is waiting in `play`.
    func stop() {
        playID += 1          // late completion callbacks become no-ops
        isPaused = false
        node.stop()
        engine.stop()
        if let waiter {
            self.waiter = nil
            waiter.resume()
        }
    }

    private func start() {
        if !engine.isRunning {
            do { try engine.start() } catch {
                // No usable output (e.g. the audio session is held by a
                // phone call). Drop the buffer and tell the caller.
                startFailed = true
                let id = playID
                node.stop()
                finish(id)
                return
            }
        }
        node.play()
    }

    private func finish(_ id: Int) {
        guard id == playID, let waiter else { return }
        self.waiter = nil
        waiter.resume()
    }

    private func recoverAfterConfigurationChange() {
        guard waiter != nil, !isPaused else { return }
        start()
    }
}
