import SwiftUI
import SwiftData

/// The Remix studio. Pushed from BookDetailView.
///
/// The user composes a remix by switching on any combination of:
///   • **Shorter / Longer** — a new target length
///   • **Another voice**    — rewrite in a described style
///   • **Leave out**        — drop content matching specific themes
///
/// The options combine and run together in a single pipeline (the engine
/// already supports combined directives in `PromptTemplates.transformChunk`).
struct TransformationStudioView: View {
    let book: Book
    let sourceVariant: BookVariant

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    // Length
    @State private var changeLength: Bool
    @State private var targetPages: Double

    /// Opens on "Shorter" at about half the original, the most common ask.
    init(book: Book, sourceVariant: BookVariant) {
        self.book = book
        self.sourceVariant = sourceVariant
        let pages = book.totalPagesEstimate
        _changeLength = State(initialValue: pages >= 2)
        _targetPages = State(initialValue: Double(max(1, pages / 2)))
    }

    // Style
    @State private var changeStyle: Bool = false
    @State private var styleReference: String = ""

    // Themes
    @State private var omitThemes: Bool = false
    @State private var omittedThemes: [String] = []
    @State private var customThemeDraft: String = ""
    @FocusState private var customThemeFieldFocused: Bool

    // Model + run
    @State private var modelOverride: LLMModel?
    @State private var estimate: CostEstimate?
    @State private var progress: TransformationProgress?
    @State private var isRunning: Bool = false
    @State private var errorText: String?
    // Cached chunk count + input tokens — computed once on appear off the
    // main thread so a 280K-char source doesn't block the sheet animation
    // and every typed character of styleReference doesn't re-chunk.
    @State private var cachedInputTokens: Int = 0
    @State private var cachedChunkCount: Int = 0
    @State private var sourceLoading: Bool = true
    /// Body text loaded once from `sourceVariant.loadText()`. Populated
    /// asynchronously because new variants store the body on disk
    /// rather than in the SwiftData row.
    @State private var cachedSourceText: String = ""
    /// Filled in on appear from `LocalProvider().isAvailable()`. When true,
    /// "Auto" defaults to Apple FM and the studio shows "Free · on-device".
    @State private var localAvailable: Bool = false
    /// Holds the active run task so Cancel can stop a long on-device run.
    @State private var runTask: Task<Void, Never>?
    /// Drives the one-time cloud-consent gate (Guideline 5.1.2(i)). Set when
    /// the resolved model is an Anthropic cloud model and consent hasn't yet
    /// been granted; clearing it via "Allow" records consent and runs.
    @State private var showCloudConsent: Bool = false

    @FocusState private var styleFieldFocused: Bool
    @State private var showDetails: Bool = false

    private var tint: Color { CoverArt.tint(for: book.categoryTags) }

    private let engine = TransformationEngine()
    // Descriptive style presets rather than the names of living authors —
    // productizing "rewrite in the style of <named author>" invites
    // right-of-publicity / false-endorsement claims (see content-legal-review).
    // Users can still type any reference of their own in the free field.
    private let suggestedAuthors = [
        "Spare and literary", "Warm and narrative",
        "Punchy and direct", "Academic and precise", "Vivid and sensory",
        "Plain and clear", "Conversational", "Playful and witty",
        "Lyrical", "Journalistic"
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                intro
                optionGrid
                if changeLength { lengthCard }
                if changeStyle { voiceCard }
                if omitThemes { themesCard }
                writtenBySection
                if let progress {
                    progressCard(progress)
                }
            }
            .padding(.horizontal, Theme.Spacing.l)
            .padding(.top, Theme.Spacing.xs)
            .padding(.bottom, Theme.Spacing.l)
            .animation(.snappy(duration: 0.25), value: changeLength)
            .animation(.snappy(duration: 0.25), value: changeStyle)
            .animation(.snappy(duration: 0.25), value: omitThemes)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Theme.Palette.appBackground.ignoresSafeArea())
        .navigationTitle("Remix")
        .navigationBarTitleDisplayMode(.large)
        .toolbar(.hidden, for: .tabBar)
        .modifier(BottomActionBar { runCTA })
        .alert("Couldn't make this remix", isPresented: Binding(
            get: { errorText != nil },
            set: { if !$0 { errorText = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
        .alert("Send this book to Anthropic?", isPresented: $showCloudConsent) {
            Button("Cancel", role: .cancel) {}
            Button("Allow") {
                CloudConsent.grant()
                beginRun()
            }
        } message: {
            Text("This remix runs in the cloud. The text of this book will be sent to Anthropic (api.anthropic.com) using your own Claude API key. Remixes made on your iPhone never leave it. You'll only be asked once.")
        }
        .task {
            // Detect Apple Intelligence availability before chunking so the
            // chunk size matches the model the engine will pick.
            let provider = LocalProvider()
            let available = await provider.isAvailable()
            await MainActor.run {
                self.localAvailable = available
                self.engine.localAvailableHint = available
            }
            await loadSourceTokens()
        }
        // styleReference and omittedThemes don't affect tokens or pricing —
        // they only flow into the prompt body. We skip recomputing the
        // estimate when those change so typing doesn't thrash any state.
        .onChange(of: changeLength)   { _, _ in recomputeEstimate() }
        .onChange(of: targetPages)    { _, _ in recomputeEstimate() }
        .onChange(of: changeStyle)    { _, _ in recomputeEstimate() }
        .onChange(of: omitThemes)     { _, _ in recomputeEstimate() }
        .onChange(of: modelOverride)  { _, _ in recomputeEstimate() }
    }

    // MARK: - Intro

    private var intro: some View {
        Text("Make a new version of \(Text(BookDetailView.shortTitle(book)).fontWeight(.semibold).foregroundStyle(Theme.Palette.textPrimary)). The original stays as it is.")
            .font(.system(.body))
            .foregroundStyle(Theme.Palette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Options

    private var originalPages: Int { book.totalPagesEstimate }
    private var isShorter: Bool { changeLength && Int(targetPages) < originalPages }
    private var isLonger: Bool { changeLength && Int(targetPages) > originalPages }

    /// Pages the slider can reach in each direction. Shorter stops a page
    /// under the original, Longer starts a page over it, so the slider can
    /// never land on "same length".
    private var shorterRange: ClosedRange<Double>? {
        guard originalPages >= 2 else { return nil }
        let low = max(1, originalPages / 5)
        let high = originalPages - 1
        return low < high ? Double(low)...Double(high) : nil
    }

    private var longerRange: ClosedRange<Double>? {
        guard originalPages >= 1 else { return nil }
        return Double(originalPages + 1)...Double(max(originalPages + 2, originalPages * 4))
    }

    private var optionGrid: some View {
        Grid(horizontalSpacing: Theme.Spacing.s, verticalSpacing: Theme.Spacing.s) {
            GridRow {
                optionTile("Shorter", "The core in less time", on: isShorter, enabled: shorterRange != nil) {
                    if isShorter {
                        changeLength = false
                    } else if let range = shorterRange {
                        targetPages = min(max(Double(originalPages / 2), range.lowerBound), range.upperBound)
                        changeLength = true
                    }
                }
                optionTile("Longer", "More examples and detail", on: isLonger, enabled: longerRange != nil) {
                    if isLonger {
                        changeLength = false
                    } else if let range = longerRange {
                        targetPages = min(max(Double(originalPages * 2), range.lowerBound), range.upperBound)
                        changeLength = true
                    }
                }
            }
            GridRow {
                optionTile("Another voice", "Rewrite it in a style you choose", on: changeStyle) {
                    changeStyle.toggle()
                }
                optionTile("Leave out", "Skip themes you don't need", on: omitThemes) {
                    omitThemes.toggle()
                }
            }
        }
        .disabled(isRunning)
    }

    private func optionTile(_ title: String, _ note: String, on: Bool, enabled: Bool = true,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title)
                        .font(.system(.headline, weight: .bold))
                    Spacer(minLength: 4)
                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                        .font(.system(.body, weight: .medium))
                        .opacity(on ? 1 : 0.28)
                }
                Text(note)
                    .font(.system(.footnote))
                    .opacity(on ? 0.75 : 0.6)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(on ? Theme.Palette.appBackground : Theme.Palette.textPrimary)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(14)
            .background(on ? Theme.Palette.accent : Theme.Palette.surface,
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .opacity(enabled ? 1 : 0.45)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title). \(note)")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    // MARK: - Length

    /// Summaries are measured in minutes, imported books in pages.
    private func lengthText(pages: Int) -> String {
        if book.isSummaryEdition, book.readMinutesEstimate > 0, originalPages > 0 {
            let minutes = Double(pages) / Double(originalPages) * Double(book.readMinutesEstimate)
            return "\(max(1, Int(minutes.rounded()))) min"
        }
        return pages == 1 ? "1 page" : "\(pages) pages"
    }

    /// "8-minute" / "30-page", for the button.
    private func lengthAdjective(pages: Int) -> String {
        let text = lengthText(pages: pages)
        if text.hasSuffix(" min") { return text.replacingOccurrences(of: " min", with: "-minute") }
        return text.replacingOccurrences(of: " pages", with: "-page").replacingOccurrences(of: " page", with: "-page")
    }

    private var lengthCard: some View {
        let range = (isLonger ? longerRange : shorterRange) ?? 1...2
        let span = range.upperBound - range.lowerBound
        return card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Length").eyebrow()
                        .foregroundStyle(Theme.Palette.textSecondary)
                    Spacer()
                    Text(lengthText(pages: Int(targetPages)))
                        .font(.system(.title2, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(Theme.Palette.textPrimary)
                        .contentTransition(.numericText())
                }
                Slider(value: $targetPages, in: range, step: span > 80 ? 5 : 1)
                    .tint(tint)
                    .accessibilityLabel("Length")
                    .accessibilityValue(lengthText(pages: Int(targetPages)))
                HStack {
                    Text(lengthText(pages: Int(range.lowerBound)))
                    Spacer()
                    Text(isLonger
                         ? lengthText(pages: Int(range.upperBound))
                         : "Original is \(lengthText(pages: originalPages))")
                }
                .font(.system(.caption, weight: .medium))
                .foregroundStyle(Theme.Palette.textSecondary)
                if isLonger {
                    Text("Original is \(lengthText(pages: originalPages)). A longer version adds explanation and examples, written by the model.")
                        .font(.system(.caption))
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .disabled(isRunning)
    }

    private func directionLabel() -> String {
        if Int(targetPages) < book.totalPagesEstimate { return "Shorter" }
        if Int(targetPages) > book.totalPagesEstimate { return "Longer" }
        return "Same length"
    }

    // MARK: - Voice

    private var voiceCard: some View {
        card {
            VStack(alignment: .leading, spacing: 12) {
                Text("Voice").eyebrow()
                    .foregroundStyle(Theme.Palette.textSecondary)
                TextField("Describe a voice", text: $styleReference)
                    .focused($styleFieldFocused)
                    .submitLabel(.done)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(Theme.Palette.appBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        // Roll the dice: a random voice from the pool,
                        // re-rolling past the current pick so the tap
                        // always visibly changes something.
                        Button {
                            styleReference = suggestedAuthors
                                .filter { $0 != styleReference }
                                .randomElement() ?? suggestedAuthors[0]
                        } label: {
                            chipLabel(on: false) {
                                Label("Surprise me", systemImage: "dice")
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Pick a random voice")
                        ForEach(suggestedAuthors, id: \.self) { name in
                            Button {
                                styleReference = name
                            } label: {
                                chipLabel(on: styleReference == name) { Text(name) }
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(styleReference == name ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, Theme.Spacing.m)
                }
                .padding(.horizontal, -Theme.Spacing.m)

                Text("Every key idea stays. Only the way it is told changes.")
                    .font(.system(.caption))
                    .foregroundStyle(Theme.Palette.textSecondary)
            }
        }
        .disabled(isRunning)
    }

    private func chipLabel<L: View>(on: Bool, @ViewBuilder _ label: () -> L) -> some View {
        label()
            .font(.system(.subheadline, weight: .medium))
            .lineLimit(1)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .foregroundStyle(on ? Theme.Palette.appBackground : Theme.Palette.textPrimary)
            .background(on ? Theme.Palette.accent : Theme.Palette.appBackground, in: Capsule())
            .contentShape(Capsule())
    }

    // MARK: - Themes

    @ViewBuilder
    private var themesCard: some View {
        // Themes the user typed in themselves — they live only in
        // `omittedThemes` until added to the book. We surface them as
        // chips alongside auto-detected themes so the UX is consistent.
        let detected = book.detectedThemes
        let custom = omittedThemes.filter { !detected.contains($0) }

        card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Leave out").eyebrow()
                        .foregroundStyle(Theme.Palette.textSecondary)
                    Spacer()
                    if !omittedThemes.isEmpty {
                        Text("\(omittedThemes.count) chosen")
                            .font(.system(.caption, weight: .medium))
                            .foregroundStyle(Theme.Palette.textSecondary)
                    }
                }
                if !detected.isEmpty || !custom.isEmpty {
                    ChipFlowLayout(spacing: 8) {
                        ForEach(detected, id: \.self) { theme in
                            themeChip(theme, isCustom: false)
                        }
                        ForEach(custom, id: \.self) { theme in
                            themeChip(theme, isCustom: true)
                        }
                    }
                }
                customThemeField
                Text(detected.isEmpty
                     ? "Type a theme and the remix will skip it."
                     : "Tap the themes to skip, or add your own.")
                    .font(.system(.caption))
                    .foregroundStyle(Theme.Palette.textSecondary)
            }
        }
        .disabled(isRunning)
    }

    @ViewBuilder
    private func themeChip(_ theme: String, isCustom: Bool) -> some View {
        let on = omittedThemes.contains(theme)
        Button {
            if on { omittedThemes.removeAll { $0 == theme } }
            else  { omittedThemes.append(theme) }
        } label: {
            chipLabel(on: on) {
                HStack(spacing: 5) {
                    if on { Image(systemName: "xmark").font(.system(.caption2, weight: .bold)) }
                    Text(theme).strikethrough(on)
                    if isCustom {
                        // Pencil hint distinguishes user-typed chips from
                        // auto-detected ones — clarifies that deleting one
                        // from `omittedThemes` makes it disappear entirely.
                        Image(systemName: "pencil")
                            .font(.system(.caption2, weight: .semibold))
                            .opacity(0.6)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(theme)
        .accessibilityValue(on ? "Left out" : "Kept")
    }

    @ViewBuilder
    private var customThemeField: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus")
                .font(.system(.footnote, weight: .semibold))
                .foregroundStyle(Theme.Palette.textSecondary)
            TextField("Add a theme", text: $customThemeDraft)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($customThemeFieldFocused)
                .submitLabel(.done)
                .onSubmit(addCustomTheme)
            if !customThemeDraft.isEmpty {
                Button("Add", action: addCustomTheme)
                    .font(.system(.subheadline, weight: .semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.Palette.textPrimary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Theme.Palette.appBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func addCustomTheme() {
        let trimmed = customThemeDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        // Dedupe case-insensitively against both detected + already-added.
        let alreadyKnown = (book.detectedThemes + omittedThemes)
            .contains { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
        if !alreadyKnown {
            omittedThemes.append(trimmed)
        } else if !omittedThemes.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            // Already detected but user re-typed — flip it on.
            if let match = book.detectedThemes.first(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
                omittedThemes.append(match)
            }
        }
        customThemeDraft = ""
        customThemeFieldFocused = true
    }

    // MARK: - Written by (model, time, cost)

    private func modelName(_ model: LLMModel) -> String {
        model == .appleFoundation ? "Apple Intelligence" : model.displayName
    }

    private var writtenBySection: some View {
        let isLocal = estimate.map { $0.model.providerID != .anthropic } ?? localAvailable
        return VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text("Written by").eyebrow()
                .foregroundStyle(Theme.Palette.textSecondary)
                .padding(.leading, 4)
            VStack(spacing: 0) {
                HStack {
                    Text("Model")
                        .foregroundStyle(Theme.Palette.textPrimary)
                    Spacer()
                    Picker("Model", selection: $modelOverride) {
                        Text("Automatic").tag(Optional<LLMModel>.none)
                        Text("On this iPhone").tag(Optional(LLMModel.appleFoundation))
                        Text("Claude Haiku 4.5").tag(Optional(LLMModel.claudeHaiku4_5))
                        Text("Claude Sonnet 4.6").tag(Optional(LLMModel.claudeSonnet4_6))
                        Text("Claude Opus 4.7").tag(Optional(LLMModel.claudeOpus4_7))
                    }
                    .pickerStyle(.menu)
                    .tint(Theme.Palette.textSecondary)
                    .padding(.trailing, -10)
                }
                .padding(.vertical, 5)
                .disabled(isRunning)

                if sourceLoading {
                    Divider()
                    HStack(spacing: 8) {
                        Text("Working out time and cost…")
                            .foregroundStyle(Theme.Palette.textSecondary)
                        Spacer()
                        ProgressView()
                    }
                    .padding(.vertical, 12)
                } else if let e = estimate {
                    estimateRows(e)
                }
            }
            .font(.system(.body))
            .padding(.horizontal, Theme.Spacing.m)
            .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))

            Label {
                Text(isLocal
                     ? "Made on this iPhone with Apple Intelligence. Nothing leaves your device."
                     : "Made in the cloud: the book's text goes to Anthropic with your own Claude API key. You're asked before the first one.")
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: isLocal ? "iphone" : "cloud")
            }
            .font(.system(.caption))
            .foregroundStyle(Theme.Palette.textSecondary)
            .padding(.horizontal, 4)
        }
    }

    @ViewBuilder
    private func estimateRows(_ e: CostEstimate) -> some View {
        let isLocal = e.model.providerID == .foundationModels || e.model.providerID == .mlx
        let estimatedSecs = isLocal ? Double(e.chunkCount) * 8.0 : Double(e.chunkCount) * 1.5
        if modelOverride == nil {
            Divider()
            row("Uses", modelName(e.model))
        }
        Divider()
        row("Time", "About \(formatDuration(estimatedSecs))")
        Divider()
        if isLocal {
            row("Cost", "Free", emphasize: true)
        } else {
            row("Cost", "About " + String(format: "$%.2f", max(0.01, e.usd)), emphasize: true)
        }
        Divider()
        Button {
            withAnimation(.snappy(duration: 0.2)) { showDetails.toggle() }
        } label: {
            HStack {
                Text("Details").foregroundStyle(Theme.Palette.textSecondary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(.footnote, weight: .semibold))
                    .foregroundStyle(Theme.Palette.textSecondary.opacity(0.6))
                    .rotationEffect(.degrees(showDetails ? 90 : 0))
            }
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(showDetails ? "Expanded" : "Collapsed")
        if showDetails {
            Divider()
            row("Sections", "\(e.chunkCount)")
            Divider()
            row("Tokens in", formatTokens(e.inputTokens))
            Divider()
            row("Tokens out", "About \(formatTokens(e.estOutputTokens))")
        }
    }

    private func formatDuration(_ seconds: Double) -> String {
        if seconds < 60 { return "\(max(1, Int(seconds))) sec" }
        let mins = Int(seconds / 60)
        if mins < 60 { return "\(mins) min" }
        let h = mins / 60
        let m = mins % 60
        return m == 0 ? "\(h) hr" : "\(h)h \(m)m"
    }

    private func progressCard(_ p: TransformationProgress) -> some View {
        let modelIsLocal = (estimate?.model.providerID ?? .anthropic) != .anthropic
        return card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Remixing").eyebrow()
                        .foregroundStyle(Theme.Palette.textSecondary)
                    Spacer()
                    if p.estimatedSecondsRemaining > 0 {
                        Text("About \(formatDuration(p.estimatedSecondsRemaining)) left")
                            .font(.system(.caption, weight: .medium))
                            .foregroundStyle(Theme.Palette.textSecondary)
                    }
                }
                ProgressView(value: Double(p.chunkIndex), total: Double(max(1, p.chunkCount)))
                    .tint(tint)
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Section \(p.chunkIndex) of \(p.chunkCount)")
                            .font(.system(.subheadline, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(Theme.Palette.textPrimary)
                        Text(modelIsLocal ? "Free · on this iPhone" : String(format: "$%.3f spent so far", p.costUSD))
                            .font(.system(.caption))
                            .monospacedDigit()
                            .foregroundStyle(Theme.Palette.textSecondary)
                    }
                    Spacer()
                    Button("Cancel", role: .destructive) { cancelRun() }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                }
            }
        }
    }

    private func row(_ label: String, _ value: String, emphasize: Bool = false) -> some View {
        HStack {
            Text(label).foregroundStyle(Theme.Palette.textPrimary)
            Spacer()
            Text(value)
                .monospacedDigit()
                .fontWeight(emphasize ? .semibold : .regular)
                .foregroundStyle(emphasize ? Theme.Palette.textPrimary : Theme.Palette.textSecondary)
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.Spacing.m)
            .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
    }

    // MARK: - Run CTA

    private var runCTA: some View {
        Button {
            startRun()
        } label: {
            HStack(spacing: 10) {
                if isRunning {
                    ProgressView().tint(Theme.Palette.appBackground)
                    Text("Remixing…")
                } else {
                    Text(canRun ? generateLabel() : blockedLabel)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .font(.system(.headline, weight: .bold))
            .padding(.horizontal, Theme.Spacing.m)
            .frame(maxWidth: .infinity, minHeight: 56)
            // Inverted ink — visible in dark mode, with a clearly-dimmed
            // disabled state in both schemes.
            .background(Theme.Palette.accent.opacity(canRun || isRunning ? 1 : 0.3),
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .foregroundStyle(Theme.Palette.appBackground)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!canRun || isRunning)
    }

    /// Says what is still missing rather than just greying out.
    private var blockedLabel: String {
        if changeStyle, styleReference.trimmingCharacters(in: .whitespaces).isEmpty { return "Describe a voice to continue" }
        if omitThemes, omittedThemes.isEmpty { return "Pick a theme to leave out" }
        return "Choose what to change"
    }

    private func generateLabel() -> String {
        let hasStyle = changeStyle && !styleReference.trimmingCharacters(in: .whitespaces).isEmpty
        let hasThemes = omitThemes && !omittedThemes.isEmpty
        let hasLength = changeLength && Int(targetPages) != book.totalPagesEstimate
        if hasLength, !hasStyle, !hasThemes {
            return "Make the \(lengthAdjective(pages: Int(targetPages))) version"
        }
        var parts: [String] = []
        if hasLength { parts.append(directionLabel().lowercased()) }
        if hasStyle { parts.append("new voice") }
        if hasThemes { parts.append(omittedThemes.count == 1 ? "1 theme out" : "\(omittedThemes.count) themes out") }
        if parts.isEmpty { return "Make remix" }
        return "Make remix · \(parts.joined(separator: ", "))"
    }

    private var canRun: Bool {
        if isRunning { return false }
        let lengthChange = changeLength && Int(targetPages) != book.totalPagesEstimate
        let styleChange  = changeStyle && !styleReference.trimmingCharacters(in: .whitespaces).isEmpty
        let themeChange  = omitThemes && !omittedThemes.isEmpty
        return lengthChange || styleChange || themeChange
    }

    // MARK: - Pipeline glue

    private var ratio: Double {
        guard book.totalPagesEstimate > 0 else { return 1 }
        if !changeLength { return 1 }
        return targetPages / Double(book.totalPagesEstimate)
    }

    private var resolvedKind: VariantKind {
        if changeStyle, !styleReference.isEmpty { return .styled }
        if omitThemes,  !omittedThemes.isEmpty  { return .themeOmitted }
        if changeLength {
            return Int(targetPages) < book.totalPagesEstimate ? .compressed : .expanded
        }
        return .original
    }

    private var transformRequest: TransformationRequest {
        TransformationRequest(
            kind: resolvedKind,
            targetRatio: ratio,
            styleReference: changeStyle ? styleReference : "",
            omittedThemes: omitThemes ? omittedThemes : [],
            modelOverride: modelOverride
        )
    }

    /// One-time chunking pass on the source text. Runs off the main thread
    /// so a long book (~280K tokens for The Republic) doesn't stall the
    /// sheet's appearance animation.
    private func loadSourceTokens() async {
        // Source body lives on disk for migrated / freshly imported
        // variants — `loadText()` resolves both old and new layouts.
        let source = await sourceVariant.loadText()
        self.cachedSourceText = source
        let result: (tokens: Int, count: Int) = await Task.detached(priority: .userInitiated) {
            let chunks = Chunker.chunk(source)
            let tokens = chunks.reduce(0) { $0 + $1.approxTokens }
            return (tokens, chunks.count)
        }.value
        await MainActor.run {
            self.cachedInputTokens = result.tokens
            self.cachedChunkCount = result.count
            self.sourceLoading = false
            self.recomputeEstimate()
        }
    }

    /// Cheap recompute — uses the cached chunk count + token total, just
    /// updates the price math when length / kind / model selection changes.
    private func recomputeEstimate() {
        guard cachedInputTokens > 0 else { return }
        let req = transformRequest
        let outputTokens = max(1, Int(Double(cachedInputTokens) * req.targetRatio))
        let model = req.modelOverride ?? defaultModelLocal(for: req)
        // Chunk count varies by model context window. Recompute from the
        // cached input-token total rather than re-chunking the source.
        let (maxTok, _) = TransformationEngine.chunkSize(for: model)
        let chunks = max(1, Int((Double(cachedInputTokens) / Double(maxTok)).rounded(.up)))
        let price = model.price
        let usd = (Double(cachedInputTokens) * price.inputPerM
                   + Double(outputTokens) * price.outputPerM) / 1_000_000
        estimate = CostEstimate(
            inputTokens: cachedInputTokens,
            estOutputTokens: outputTokens,
            model: model,
            usd: usd,
            chunkCount: chunks
        )
    }

    /// Apple-Intelligence-aware default. When the device has on-device
    /// inference, all transformations route through it for free. Otherwise
    /// falls back to the cost-aware Claude routing.
    private func defaultModelLocal(for request: TransformationRequest) -> LLMModel {
        if localAvailable { return .appleFoundation }
        switch request.kind {
        case .styled:        return .claudeOpus4_7
        case .expanded where request.targetRatio >= 3: return .claudeOpus4_7
        case .compressed where request.targetRatio >= 0.30: return .appleFoundation
        default:             return .claudeSonnet4_6
        }
    }

    private func estimateInputTokens() -> Int {
        cachedInputTokens > 0 ? cachedInputTokens : Chunker.tokenEstimate(cachedSourceText)
    }

    private func formatTokens(_ n: Int) -> String {
        if n >= 1_000_000 { return String(format: "%.1fM", Double(n) / 1_000_000) }
        if n >= 1_000     { return "\(n / 1_000)k" }
        return "\(n)"
    }

    /// The model the engine will actually use for this run — mirrors the
    /// estimate's routing so the consent gate keys off the real provider.
    private var resolvedModel: LLMModel {
        transformRequest.modelOverride ?? defaultModelLocal(for: transformRequest)
    }

    private func startRun() {
        // Guideline 5.1.2(i): name the third party and get explicit consent
        // before any book text is transmitted. Cloud (Anthropic) runs only;
        // on-device transforms never trigger the gate.
        if resolvedModel.providerID == .anthropic, !CloudConsent.granted {
            showCloudConsent = true
            return
        }
        beginRun()
    }

    private func beginRun() {
        runTask?.cancel()
        runTask = Task { @MainActor in
            await run()
        }
    }

    private func cancelRun() {
        runTask?.cancel()
        runTask = nil
        isRunning = false
        progress = nil
    }

    private func run() async {
        isRunning = true
        defer {
            isRunning = false
            runTask = nil
        }
        // `loadSourceTokens` populates `cachedSourceText` on appear, but
        // a user could mash Run before that finishes. Make sure the
        // engine sees the actual body (legacy or disk-backed) either way.
        let sourceText: String
        if !cachedSourceText.isEmpty {
            sourceText = cachedSourceText
        } else {
            sourceText = await sourceVariant.loadText()
            cachedSourceText = sourceText
        }
        do {
            _ = try await engine.run(
                on: book,
                sourceText: sourceText,
                sourceVariant: sourceVariant,
                request: transformRequest,
                context: modelContext,
                progress: { p in self.progress = p }
            )
            dismiss()
        } catch is CancellationError {
            errorText = nil
            progress = nil
        } catch LLMError.consentRequired {
            // On-device couldn't serve this run and cloud is the fallback:
            // ask before anything is sent. "Allow" starts the run again.
            progress = nil
            showCloudConsent = true
        } catch {
            errorText = error.localizedDescription
        }
    }
}

// MARK: - Bottom action bar

/// Pins the main button to the bottom. On iOS 26 it is a system bar, so
/// content fades out under it the way it does under a toolbar; earlier
/// systems get the classic frosted strip.
private struct BottomActionBar<Bar: View>: ViewModifier {
    @ViewBuilder var bar: () -> Bar

    func body(content: Content) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            content.safeAreaBar(edge: .bottom) {
                bar()
                    .padding(.horizontal, Theme.Spacing.l)
                    .padding(.vertical, Theme.Spacing.xs)
            }
        } else {
            content.safeAreaInset(edge: .bottom) {
                bar()
                    .padding(.horizontal, Theme.Spacing.l)
                    .padding(.vertical, Theme.Spacing.s)
                    .background(.bar)
            }
        }
    }
}

// MARK: - ChipFlowLayout (chip wrap)

/// Lays chips out left to right and wraps onto new lines. Shared with the
/// book page's chips.
struct ChipFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var rowWidth: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalHeight: CGFloat = 0
        var widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            if rowWidth + size.width > maxWidth, rowWidth > 0 {
                totalHeight += rowHeight + spacing
                rowWidth = 0
                rowHeight = 0
            }
            rowWidth += size.width + spacing
            widest = max(widest, rowWidth - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        totalHeight += rowHeight
        return CGSize(width: maxWidth.isFinite ? maxWidth : widest, height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
