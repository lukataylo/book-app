import SwiftUI
import SwiftData
import AVFoundation

/// TTS controls — opens from the reader's voice button. Voice picker,
/// rate / pitch, highlight colour, sleep timer, and play controls.
///
/// Voices are loaded asynchronously and cached: `AVSpeechSynthesisVoice
/// .speechVoices()` walks the system's installed-voices catalogue
/// synchronously, which iOS 18 has been known to either hang on
/// (speech daemon busy / mid-download) or crash through with a
/// daemon-disconnect trap. Calling it from `body` while the sheet
/// presents was a reproducible "click TTS, app crashes" path. Loading
/// off the main actor and capping the list at 80 entries (sorted by
/// quality so Premium / Enhanced come first) keeps the picker
/// responsive without losing the useful voices.
struct TTSSettingsSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var settings: TTSSettings?
    @State private var engine = TTSEngine.shared
    @State private var neural = NeuralVoiceService.shared
    @State private var confirmRemoveNeural = false
    @State private var voices: [VoiceDescriptor] = []
    @State private var voicesLoaded: Bool = false
    @State private var persistTask: Task<Void, Never>?

    private struct VoiceDescriptor: Identifiable, Hashable, Sendable {
        let id: String         // identifier
        let name: String
        let language: String
        let qualityLabel: String
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Listen")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
                .task { await loadEverything() }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let settings {
            Form {
                neuralSection(settings: settings)
                voiceSection(settings: settings)
                speedSection(settings: settings)
                highlightSection(settings: settings)
                sleepSection(settings: settings)
                playbackSection
            }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Neural voice

    /// The on-device neural voice: a one-time download, then fully local.
    /// The toggle only appears once the model is ready, so "on" always
    /// means it will actually be used.
    @ViewBuilder
    private func neuralSection(settings: TTSSettings) -> some View {
        Section {
            switch neural.status {
            case .unavailable:
                EmptyView()
            case .notInstalled:
                Button {
                    Task {
                        await neural.install()
                        // Opt in automatically: the user just asked for it.
                        if neural.isReady {
                            settings.useNeuralVoice = true
                            persist()
                            engine.applyLiveSettingChange()
                        }
                    }
                } label: {
                    Label("Download neural voice (\(NeuralVoiceService.downloadSizeLabel))", systemImage: "arrow.down.circle")
                }
            case .downloading(let fraction):
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(value: fraction)
                    Text("Downloading… \(Int(fraction * 100))%")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .accessibilityElement(children: .combine)
                Button("Cancel download", role: .cancel) { neural.remove() }
            case .loading:
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Preparing the voice…").foregroundStyle(.secondary)
                }
            case .installed, .ready:
                Toggle("Use neural voice", isOn: Binding(
                    get: { settings.useNeuralVoice },
                    set: {
                        settings.useNeuralVoice = $0
                        persist()
                        engine.applyLiveSettingChange()
                    }
                ))
                if settings.useNeuralVoice {
                    Picker("Voice", selection: Binding(
                        get: { neural.voices.contains(settings.neuralVoiceID) ? settings.neuralVoiceID : (neural.voices.first ?? settings.neuralVoiceID) },
                        set: {
                            settings.neuralVoiceID = $0
                            persist()
                            engine.applyLiveSettingChange()
                        }
                    )) {
                        ForEach(neural.voices, id: \.self) { id in
                            Text(NeuralSpeech.voiceLabel(id)).tag(id)
                        }
                    }
                }
                Button("Remove download", role: .destructive) {
                    confirmRemoveNeural = true
                }
            case .failed(let message):
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button("Try again") {
                    Task {
                        if NeuralVoiceService.isInstalled {
                            await neural.ensureLoaded(retry: true)
                        } else {
                            await neural.install()
                        }
                    }
                }
                if NeuralVoiceService.isInstalled {
                    Button("Remove download", role: .destructive) { confirmRemoveNeural = true }
                }
            }
        } header: {
            if neural.status != .unavailable { Text("Neural voice") }
        } footer: {
            if neural.status != .unavailable {
                Text("A natural-sounding voice that runs entirely on this device. One download, then it works offline and nothing you read is sent anywhere. Highlights follow sentence by sentence.")
            }
        }
        .confirmationDialog("Remove the neural voice?", isPresented: $confirmRemoveNeural, titleVisibility: .visible) {
            Button("Remove download", role: .destructive) {
                if settings.useNeuralVoice {
                    settings.useNeuralVoice = false
                    persist()
                    engine.applyLiveSettingChange()
                }
                neural.remove()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Listen goes back to the system voice. You can download it again any time.")
        }
    }

    @ViewBuilder
    private func voiceSection(settings: TTSSettings) -> some View {
        Section("System voice") {
            Picker("Voice", selection: Binding(
                get: { settings.voiceIdentifier },
                set: { settings.voiceIdentifier = $0; persist() }
            )) {
                Text("Default for language").tag("")
                if !voicesLoaded {
                    Text("Loading voices…").tag("__loading__")
                } else {
                    ForEach(voices) { voice in
                        Text("\(voice.name) · \(voice.language) · \(voice.qualityLabel)")
                            .tag(voice.id)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func speedSection(settings: TTSSettings) -> some View {
        Section("Speed") {
            HStack(spacing: 12) {
                Text("Rate")
                Spacer(minLength: 8)
                let rateMin = Double(AVSpeechUtteranceMinimumSpeechRate)
                let rateMax = Double(AVSpeechUtteranceMaximumSpeechRate)
                Slider(
                    value: Binding(
                        get: { settings.rate },
                        set: { settings.rate = $0; persist() }
                    ),
                    in: rateMin...rateMax
                )
                .frame(maxWidth: 160)
                Text(String(format: "%.2f", settings.rate))
                    .monospacedDigit()
                    .frame(width: 44, alignment: .trailing)
            }
            // Pitch and punctuation pauses are system-voice controls; the
            // neural voice has its own prosody.
            if !(settings.useNeuralVoice && neural.isUsable) {
                HStack(spacing: 12) {
                    Text("Pitch")
                    Spacer(minLength: 8)
                    Slider(
                        value: Binding(
                            get: { settings.pitch },
                            set: { settings.pitch = $0; persist() }
                        ),
                        in: 0.5...2.0
                    )
                    .frame(maxWidth: 160)
                    Text(String(format: "%.2f", settings.pitch))
                        .monospacedDigit()
                        .frame(width: 44, alignment: .trailing)
                }
                Toggle("Pause at punctuation", isOn: Binding(
                    get: { settings.pauseAtPunctuation },
                    set: { settings.pauseAtPunctuation = $0; persist() }
                ))
            }
        }
    }

    @ViewBuilder
    private func highlightSection(settings: TTSSettings) -> some View {
        Section("Highlight colour") {
            HighlightColorPicker(hex: Binding(
                get: { settings.highlightColorHex },
                set: { settings.highlightColorHex = $0; persist() }
            ))
        }
    }

    @ViewBuilder
    private func sleepSection(settings: TTSSettings) -> some View {
        Section("Sleep timer") {
            Picker("Stop after", selection: Binding(
                get: { settings.sleepTimerMinutes },
                set: { settings.sleepTimerMinutes = $0; persist() }
            )) {
                Text("Off").tag(0)
                Text("5 min").tag(5)
                Text("15 min").tag(15)
                Text("30 min").tag(30)
                Text("1 hour").tag(60)
            }
            .pickerStyle(.segmented)
            .onChange(of: settings.sleepTimerMinutes) { _, m in
                engine.startSleepTimer(minutes: m)
            }
        }
    }

    @ViewBuilder
    private var playbackSection: some View {
        if let settings {
            Section {
                Toggle("Mix with other audio", isOn: Binding(
                    get: { settings.mixWithOtherAudio },
                    set: {
                        settings.mixWithOtherAudio = $0
                        persist()
                        engine.applyAudioRoutingChange()
                    }
                ))
            } footer: {
                Text(settings.mixWithOtherAudio
                     ? "Other audio stays playing underneath. TTS won't appear in the lock-screen mini-player."
                     : "TTS takes over playback. Other audio pauses, and you get cover + skip controls on the lock screen.")
            }
            // Only when a book is loaded — from the Settings tab there is
            // nothing to play, and a dead button helps nobody.
            if engine.hasLoadedContent {
                Section {
                    Button {
                        engine.isPlaying ? engine.pause() : engine.resume()
                    } label: {
                        Label(engine.isPlaying ? "Pause" : "Play",
                              systemImage: engine.isPlaying ? "pause.fill" : "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .accessibilityIdentifier("listen.sheet.playPause")
                }
            }
        }
    }

    // MARK: - Async load

    /// Resolve settings + voice catalogue without blocking the open
    /// animation. Settings are cheap (SwiftData fetch on the main actor);
    /// the voice list is the slow part — we walk it on a detached task
    /// because `AVSpeechSynthesisVoice.speechVoices()` does a synchronous
    /// hop into the system speech daemon and can stall the main runloop
    /// for hundreds of milliseconds on iOS 18.
    private func loadEverything() async {
        let resolved = SettingsStore.shared.tts(in: modelContext)
        settings = resolved
        engine.configure(settings: resolved)

        let descriptors: [VoiceDescriptor] = await Task.detached(priority: .userInitiated) {
            let raw = AVSpeechSynthesisVoice.speechVoices()
            // Sort: Premium > Enhanced > Standard, then by language, then name.
            let sorted = raw.sorted {
                if $0.quality != $1.quality {
                    return $0.quality.rawValue > $1.quality.rawValue
                }
                if $0.language != $1.language { return $0.language < $1.language }
                return $0.name < $1.name
            }
            return sorted.prefix(80).map {
                VoiceDescriptor(
                    id: $0.identifier,
                    name: $0.name,
                    language: $0.language,
                    qualityLabel: Self.qualityLabel($0.quality)
                )
            }
        }.value

        voices = descriptors
        voicesLoaded = true
    }

    private func persist() {
        guard let settings else { return }
        engine.configure(settings: settings)
        // Pickers / steppers in this sheet fire many times per gesture.
        // Coalesce the SwiftData save so we don't block the main thread
        // on CloudKit sync mid-drag.
        persistTask?.cancel()
        persistTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            try? modelContext.save()
        }
    }

    /// `nonisolated` because the detached task that populates `voices`
    /// runs off the main actor — calling a MainActor-isolated static
    /// function from there would warn under Swift 6 strict concurrency.
    /// This is a pure function over an enum value, no state access.
    nonisolated private static func qualityLabel(_ q: AVSpeechSynthesisVoiceQuality) -> String {
        switch q {
        case .default:  return "Standard"
        case .enhanced: return "Enhanced"
        case .premium:  return "Premium"
        @unknown default: return "—"
        }
    }
}

private struct HighlightColorPicker: View {
    @Binding var hex: String

    private let palette = ["#FFE082", "#FFAB91", "#A5D6A7", "#90CAF9", "#CE93D8"]
    private static let names = ["#FFE082": "Yellow", "#FFAB91": "Coral", "#A5D6A7": "Green",
                                "#90CAF9": "Blue", "#CE93D8": "Purple"]

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            ForEach(palette, id: \.self) { p in
                Button {
                    hex = p
                } label: {
                    Circle()
                        .fill(Color(hex: p))
                        .frame(width: 32, height: 32)
                        .padding(4)
                        .overlay(
                            Circle()
                                .strokeBorder(Color.primary.opacity(p == hex ? 0.9 : 0), lineWidth: 2)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Self.names[p] ?? "Colour")
                .accessibilityAddTraits(p == hex ? .isSelected : [])
            }
        }
    }
}
