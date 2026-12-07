import SwiftUI
import SwiftData

struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var apiKey: String = ""
    @State private var hasKey: Bool = false
    @State private var monthlySpend: Double = 0
    @State private var onDeviceStatus: String = "Checking…"
    @State private var onDeviceTestResult: String?
    @State private var testingOnDevice: Bool = false
    @StateObject private var stats = ReadingStats.shared

    @State private var reader: ReaderSettings?
    @State private var speed: SpeedReaderSettings?
    @State private var tts: TTSSettings?
    @State private var showsReadingStyle = false
    @State private var showsListenSettings = false

    @State private var confirmReset = false
    @State private var resetDone = false

    private static let privacyPolicyURL = URL(string: "https://lukataylo.github.io/book-app/privacy")
    private static let supportURL = URL(string: "mailto:luka.dadiani@me.com")

    var body: some View {
        NavigationStack {
            Form {
                readingSection
                listeningSection
                speedSection
                activitySection
                cloudSection
                onDeviceSection

                Section {
                    DiagnosticsRow()
                } header: {
                    Text("Diagnostics")
                } footer: {
                    Text("Crash and hang reports stay on this device until you share them. They arrive in a daily batch, so check back tomorrow if the app crashed today.")
                }

                Section {
                    Button("Reset all content", role: .destructive) {
                        confirmReset = true
                    }
                } header: {
                    Text("Data")
                } footer: {
                    Text("Deletes every book, version, and highlight from this device. The starter library reloads next launch.")
                }

                Section("About") {
                    NavigationLink("Acknowledgements & licenses") {
                        AcknowledgementsView()
                    }
                    if let url = Self.privacyPolicyURL {
                        Link(destination: url) { linkRow("Privacy Policy") }
                    }
                    if let url = Self.supportURL {
                        Link(destination: url) { linkRow("Contact support") }
                    }
                    LabeledContent("Version", value: appVersion)
                }
            }
            .navigationTitle("Settings")
            .onAppear {
                recomputeSpend()
                hasKey = KeychainStore.shared.read(.anthropicAPIKey) != nil
                reader = SettingsStore.shared.reader(in: modelContext)
                speed = SettingsStore.shared.speed(in: modelContext)
                tts = SettingsStore.shared.tts(in: modelContext)
            }
            .task {
                onDeviceStatus = await LocalProvider().availabilityReport()
            }
            .sheet(isPresented: $showsReadingStyle) {
                if let reader {
                    ReaderSettingsSheet(settings: reader)
                        .presentationDetents([.medium, .large])
                }
            }
            .sheet(isPresented: $showsListenSettings) {
                TTSSettingsSheet()
                    .presentationDetents([.medium, .large])
            }
            .alert("Reset all content?", isPresented: $confirmReset) {
                Button("Reset", role: .destructive) { resetAllContent() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This permanently deletes your books, versions, and highlights on this device.")
            }
            .alert("Content reset", isPresented: $resetDone) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Relaunch the app to reload the starter library.")
            }
        }
    }

    // MARK: - Sections

    @ViewBuilder
    private var readingSection: some View {
        if let reader {
            Section {
                Button {
                    showsReadingStyle = true
                } label: {
                    disclosureRow("Reading style",
                                  value: reader.useSystemTextSize == true
                                      ? reader.font.pickerName
                                      : "\(reader.font.pickerName) · \(Int(reader.fontSize))")
                }
                .accessibilityIdentifier("settings.readingStyle")
                Toggle("Bold word starts", isOn: Binding(
                    get: { reader.bionicReading },
                    set: { reader.bionicReading = $0; save() }
                ))
                Toggle("Use system text size", isOn: Binding(
                    get: { reader.useSystemTextSize ?? false },
                    set: { reader.useSystemTextSize = $0; save() }
                ))
            } header: {
                Text("Reading")
            } footer: {
                Text("Bold word starts anchors each word with a bold opening — a reading aid some people prefer.")
            }
        }
    }

    @ViewBuilder
    private var listeningSection: some View {
        if let tts {
            Section("Listening") {
                Button {
                    showsListenSettings = true
                } label: {
                    disclosureRow("Voice & playback",
                                  value: tts.useNeuralVoice && NeuralVoiceService.shared.isUsable
                                      ? String(localized: "Neural voice")
                                      : String(localized: "System voice"))
                }
                .accessibilityIdentifier("settings.listen")
            }
        }
    }

    @ViewBuilder
    private var speedSection: some View {
        if let speed {
            Section("Speed reading") {
                Stepper(value: Binding(
                    get: { speed.wpm },
                    set: { speed.wpm = $0; save() }
                ), in: 150...1200, step: 25) {
                    LabeledContent("Words per minute") {
                        Text("\(speed.wpm)").monospacedDigit()
                    }
                }
                Toggle("Pause at punctuation", isOn: Binding(
                    get: { speed.pauseAtPunctuation },
                    set: { speed.pauseAtPunctuation = $0; save() }
                ))
            }
        }
    }

    private var activitySection: some View {
        Section("Activity") {
            // ^[…](inflect: true) is Apple's automatic-grammar morphology —
            // translators write "1 day" and the system pluralises per
            // locale rules.
            LabeledContent("Current streak") {
                Text("^[\(stats.currentStreak) day](inflect: true)").monospacedDigit()
            }
            LabeledContent("This week") {
                Text(formatMinutes(stats.minutesThisWeek)).monospacedDigit()
            }
            LabeledContent("All time") {
                Text(formatMinutes(stats.minutesAllTime)).monospacedDigit()
            }
        }
    }

    @ViewBuilder
    private var cloudSection: some View {
        Section {
            if hasKey {
                LabeledContent("Anthropic API key") {
                    Label("In Keychain", systemImage: "checkmark.circle.fill")
                        .labelStyle(.titleAndIcon)
                        .foregroundStyle(.green)
                }
                Button("Remove key", role: .destructive) {
                    KeychainStore.shared.delete(.anthropicAPIKey)
                    hasKey = false
                }
            } else {
                SecureField("Anthropic API key", text: $apiKey)
                    .textContentType(.password)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.done)
                Button("Save key") {
                    KeychainStore.shared.write(.anthropicAPIKey, value: apiKey)
                    apiKey = ""
                    hasKey = true
                }
                .disabled(apiKey.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            LabeledContent("Spend this month") {
                Text(String(format: "$%.2f", monthlySpend)).monospacedDigit()
            }
        } header: {
            Text("Cloud remixes")
        } footer: {
            Text("Uses your own Anthropic account, billed by Anthropic — get a key at console.anthropic.com. The key stays in this device's Keychain. A cloud remix sends that book's text to Anthropic for that request only, and asks first. Everything else works without a key.")
        }
    }

    private var onDeviceSection: some View {
        Section {
            LabeledContent("Apple Intelligence") {
                Text(onDeviceStatus)
                    .foregroundStyle(onDeviceStatus == "Available" ? Color.green : Color.secondary)
            }
            Button {
                Task { await runOnDeviceTest() }
            } label: {
                HStack(spacing: 8) {
                    Text(testingOnDevice ? "Testing…" : "Test on-device model")
                    if testingOnDevice { ProgressView() }
                }
            }
            .disabled(testingOnDevice)
            if let result = onDeviceTestResult {
                Text(result)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        } header: {
            Text("On-device model")
        } footer: {
            Text("On-device handles short tasks and never leaves this device. Whole-book compression and re-style need a Claude API key; the on-device context window is too small.")
        }
    }

    // MARK: - Row helpers

    /// A tappable row that opens something: label, current value, chevron —
    /// the system's navigation-row look for a sheet-presenting button.
    private func disclosureRow(_ title: LocalizedStringKey, value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.primary)
            Spacer(minLength: 12)
            Text(value).foregroundStyle(.secondary).lineLimit(1)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }

    /// A row that leaves the app.
    private func linkRow(_ title: LocalizedStringKey) -> some View {
        HStack {
            Text(title).foregroundStyle(.primary)
            Spacer()
            Image(systemName: "arrow.up.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }

    private func save() {
        try? modelContext.save()
    }

    private var appVersion: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }

    /// Delete all user + catalog content and clear the seed flags so the
    /// starter library re-seeds on the next launch.
    private func resetAllContent() {
        try? modelContext.delete(model: Book.self)
        try? modelContext.delete(model: Annotation.self)
        try? modelContext.delete(model: Bookmark.self)
        try? modelContext.delete(model: ReadingProgress.self)
        try? modelContext.delete(model: BookVariant.self)
        try? modelContext.save()
        // Reclaim the on-disk blobs (covers, variant text, images, originals)
        // so they don't leak across resets.
        BookStore.shared.deleteAllBookFiles()
        for key in ["SummaryPacks.loadedSlugs-v2", "SeedBooks.completed-v1",
                    "CoverArt.seedBackfill-v1"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        resetDone = true
    }

    private func runOnDeviceTest() async {
        testingOnDevice = true
        defer { testingOnDevice = false }
        let provider = LocalProvider()
        let result = await provider.ping()
        onDeviceTestResult = result
        // Refresh status in case availability flipped (e.g. model just finished downloading).
        onDeviceStatus = await provider.availabilityReport()
    }

    @MainActor
    private func recomputeSpend() {
        let descriptor = FetchDescriptor<BookVariant>()
        let variants = (try? modelContext.fetch(descriptor)) ?? []
        let cal = Calendar.current
        let now = Date.now
        monthlySpend = variants
            .filter { cal.isDate($0.generatedAt, equalTo: now, toGranularity: .month) }
            .reduce(0) { $0 + $1.costUSD }
    }

    private func formatMinutes(_ mins: Int) -> String {
        if mins < 60 { return "\(mins) min" }
        let h = mins / 60
        let m = mins % 60
        return m == 0 ? "\(h) h" : "\(h)h \(m)m"
    }
}

/// Lightweight surface for the locally-stored MetricKit payloads — lets
/// the user see whether the app has captured any crashes/hangs and share
/// them out for a bug report. Apple delivers payloads in a daily batch,
/// so an empty list here usually just means "no incidents in the last
/// 24h", not "diagnostics aren't working".
private struct DiagnosticsRow: View {
    @State private var files: [URL] = []
    @State private var shareItem: URL?

    var body: some View {
        Group {
            if files.isEmpty {
                LabeledContent("Reports", value: String(localized: "None captured"))
            } else {
                ForEach(files, id: \.self) { url in
                    Button {
                        shareItem = url
                    } label: {
                        HStack {
                            Image(systemName: "doc.text")
                            Text(url.lastPathComponent)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Image(systemName: "square.and.arrow.up")
                                .foregroundStyle(.secondary)
                        }
                        .font(.callout)
                    }
                    .buttonStyle(.plain)
                }
                Button(role: .destructive) {
                    MetricsLog.clearAll()
                    refresh()
                } label: {
                    Label("Clear diagnostics", systemImage: "trash")
                }
            }
        }
        .onAppear { refresh() }
        .sheet(item: $shareItem) { url in
            ShareSheet(items: [url])
        }
    }

    private func refresh() {
        files = MetricsLog.storedFiles()
    }
}

/// Minimal UIActivityViewController bridge — used by DiagnosticsRow to
/// hand a payload file off to Mail / Messages / Files for a bug report.
private struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}
