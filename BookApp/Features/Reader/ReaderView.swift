import SwiftUI
import SwiftData
#if canImport(UIKit)
import UIKit
#endif

/// Reader UI — clean reflowable text with a glassy floating control bar,
/// tap-to-page zones, and a scroll-progress indicator at the top.
///
/// Block parser:
///   - lines starting with `# ` are rendered as chapter headings (large serif)
///   - everything else is body prose (chosen ReaderFont)
///   - empty lines become paragraph gaps
///
/// Page navigation:
///   - tap the left third of the screen → previous viewport
///   - tap the right third → next viewport
///   - tap the centre → toggle the controls (chrome on / off)
struct ReaderView: View {
    let book: Book
    let variant: BookVariant?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    /// Honour the system-wide Reduce Motion preference. Used to gate the
    /// animations on chrome show/hide, TTS follow-scroll, toast in/out
    /// and the scrubber thumb. Per Apple HIG: don't animate decoratively
    /// when the user has asked for less motion.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Honour Reduce Transparency: replace `.ultraThinMaterial` toast and
    /// the bottom-bar gradient fade with solid colours so the chrome is
    /// fully opaque for users who can't parse blurred backgrounds.
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var viewModel: ReaderViewModel?
    @State private var settings = ReaderSettings()
    @State private var showsChrome: Bool = true
    @State private var scrollProgress: Double = 0
    @State private var contentHeight: CGFloat = 1
    @State private var viewportHeight: CGFloat = 1
    @State private var scrollPosition = ScrollPosition()
    @State private var ttsEngine = TTSEngine.shared
    @State private var savedToast: String?
    @State private var toastTask: Task<Void, Never>?
    @State private var persistTask: Task<Void, Never>?
    @State private var mode: ReaderMode = .read
    // Speed-mode inline state
    @State private var speedWordIndex: Int = 0
    @State private var speedParagraphIndex: Int = 0
    @State private var speedIsRunning: Bool = false
    @State private var speedTickerTask: Task<Void, Never>?
    @State private var speedSettings = SpeedReaderSettings()
    /// Per-paragraph cache of the "bold word starts" attributed strings.
    @State private var bionicCache = BionicParagraphCache()
    @StateObject private var stats = ReadingStats.shared

    /// Mode to switch to once the book has loaded (e.g. Listen from the
    /// book page's headphones button).
    let initialMode: ReaderMode

    init(book: Book, variant: BookVariant? = nil, initialMode: ReaderMode = .read) {
        self.book = book
        self.variant = variant
        self.initialMode = initialMode
    }

    var body: some View {
        Group {
            if let vm = viewModel {
                if vm.isLoading {
                    // Body text lives on disk for migrated / freshly
                    // imported variants; show a spinner while
                    // `viewModel.load()` reads the file rather than
                    // flashing an empty scroll view at the user.
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Opening book…")
                            .font(.system(.footnote))
                            .foregroundStyle(textColor.opacity(0.6))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .task {
                        await vm.load()
                    }
                } else {
                    content(viewModel: vm)
                }
            } else {
                ProgressView()
                    .onAppear {
                        viewModel = ReaderViewModel(book: book, variant: variant)
                        ensureReaderSettings()
                    }
            }
        }
        .background(backgroundColor.ignoresSafeArea())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(showsChrome ? .visible : .hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)        // <- tab bar OFF in the reader
        .toolbar {
            // System back chevron is added automatically by NavigationStack —
            // we only customise the centre title so the parent screen's title
            // doesn't bleed in.
            ToolbarItem(placement: .principal) {
                VStack(spacing: 1) {
                    Text(book.title)
                        .font(.system(.footnote, weight: .semibold))
                        .foregroundStyle(textColor.opacity(0.9))
                        .lineLimit(1)
                    if let subtitle = chromeSubtitle {
                        Text(subtitle)
                            .font(.system(.caption2))
                            .foregroundStyle(textColor.opacity(0.55))
                            .lineLimit(1)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    viewModel?.sheet = .search
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .tint(textColor)
                .accessibilityLabel("Search in book")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    viewModel?.sheet = .markings
                } label: {
                    Image(systemName: "bookmark")
                }
                .tint(textColor)
                .accessibilityLabel("Highlights and bookmarks")
            }
        }
        // The reader draws its own theme-coloured edge fade under the bar,
        // so the system bar background stays out of the way.
        .toolbarBackground(.hidden, for: .navigationBar)
        .statusBarHidden(!showsChrome)
        .preferredColorScheme(settings.theme == .dark || settings.theme == .black ? .dark : .light)
        .onAppear { stats.start() }
        .onDisappear {
            stats.stop()
            // Speed mode is a foreground-only ticker (it scrolls the
            // reader). Without this, popping the reader leaves the task
            // running against orphaned `@State` storage and the next
            // open of a book gets a stuttering scroll from the ghost
            // ticker mutating viewModel.currentParagraph.
            stopSpeedTicker()
            // Cancel debounced background tasks that captured this
            // reader's session — leaving them running risks writing the
            // previous book's progress over the next reader's state, or
            // racing against a fresh `currentParagraph` value the user
            // hasn't actually scrolled to.
            persistTask?.cancel()
            persistTask = nil
            toastTask?.cancel()
            toastTask = nil
        }
    }

    @ViewBuilder
    private func content(viewModel: ReaderViewModel) -> some View {
        ZStack(alignment: .bottom) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: paragraphGap) {
                        ForEach(viewModel.blocks.indices, id: \.self) { idx in
                            blockView(
                                viewModel.blocks[idx].block,
                                isFirstAfterHeading: viewModel.blocks[idx].firstAfterHeading,
                                paragraphIndex: idx
                            )
                                .id(idx)
                        }
                        // Bottom spacer so content can scroll above the bar.
                        Color.clear.frame(height: 120)
                    }
                    .padding(.horizontal, settings.margin.horizontalPadding)
                    .padding(.top, Theme.Spacing.xxs)
                    .frame(maxWidth: 720, alignment: .leading)         // measure cap
                    .frame(maxWidth: .infinity, alignment: .center)    // centre on iPad
                    .scrollTargetLayout()
                }
                .modifier(PagingModifier(enabled: settings.paginatedScroll))
                // Keeps `scrollTo(_, anchor: .top)` targets (chapter jumps,
                // the paragraph being narrated) clear of the top edge fade.
                .contentMargins(.top, ReaderEdgeFade.length * 0.6, for: .scrollContent)
                .modifier(SystemEdgeEffectHidden())
                // Single source of truth for content/viewport sizes —
                // `onScrollGeometryChange` already fires whenever the
                // layout settles, so the previous `ContentHeightKey` +
                // GeometryReader pipeline was redundant work and produced
                // "Bound preference … updated multiple times per frame"
                // log spam.
                .scrollPositionTracking(
                    progress: $scrollProgress,
                    container: $viewportHeight,
                    contentHeight: $contentHeight
                )
                .scrollPosition($scrollPosition)
                .onChange(of: viewModel.currentParagraph) { _, newValue in
                    // Animated scroll for user-driven jumps (chapter list,
                    // search result tap, bookmark navigation). NOT used by
                    // speed mode — that has its own un-animated scroll
                    // hook on `speedParagraphIndex` because animating 5-20
                    // scrolls per second monopolises the gesture system
                    // and locks the tab pill against taps.
                    guard mode != .speed else { return }
                    withAnimation(reduceMotion ? nil : .default) {
                        proxy.scrollTo(newValue, anchor: .top)
                    }
                }
                .onChange(of: speedParagraphIndex) { _, newValue in
                    // Direct scroll, no animation — keeps the gesture
                    // recogniser responsive while the ticker fires.
                    guard mode == .speed else { return }
                    proxy.scrollTo(newValue, anchor: .top)
                }
                .onChange(of: ttsEngine.currentSourceParagraph) { _, newValue in
                    // Follow narration: when the engine moves to the next
                    // paragraph, animate-scroll the body so the highlighted
                    // paragraph sits near the top of the visible area.
                    // `.center` would have parked the new paragraph in the
                    // middle of the viewport — for any paragraph longer than
                    // a couple of lines that pushed the per-word cursor
                    // straight into the bottom-bar gradient, where the
                    // highlight is washed out and the icons obscure the text.
                    guard mode == .listen, let newValue else { return }
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                        proxy.scrollTo(newValue, anchor: ReaderMode.listenScrollAnchor)
                    }
                }
                .onAppear {
                    // Restore the last-read paragraph. Resume targets set
                    // by ReaderViewModel.init are silent — `.onChange`
                    // doesn't fire for the initial value, so we drive the
                    // scroll explicitly. Without animation the user lands
                    // there immediately rather than watching a 200-paragraph
                    // scroll roll past.
                    let target = viewModel.currentParagraph
                    if target > 0 {
                        DispatchQueue.main.async {
                            proxy.scrollTo(target, anchor: .top)
                        }
                    }
                }
                .onChange(of: scrollProgress) { _, newValue in
                    // Debounce progress writes — every observable scroll tick
                    // shouldn't pound the model context. We persist after the
                    // scroll has come to rest (handled by debounce task).
                    schedulePersistProgress(percent: newValue)
                }
            }

            // When the chrome is hidden the whole content area becomes a
            // tap target to bring it back. While chrome is visible we don't
            // attach gestures to the body so the bar's buttons receive every
            // touch cleanly.
            if !showsChrome {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                            showsChrome = true
                        }
                    }
            }

            // Soft edges: the text dissolves into the page colour (with a
            // light blur) at the top, and at the bottom whenever the
            // control bar — which carries its own fade — is hidden.
            GeometryReader { geo in
                VStack(spacing: 0) {
                    ReaderEdgeFade(edge: .top, color: backgroundColor,
                                   fadeLength: ReaderEdgeFade.length + 6,
                                   reduceTransparency: reduceTransparency)
                        .frame(height: geo.safeAreaInsets.top
                               + (reduceTransparency ? 0 : ReaderEdgeFade.length))
                    Spacer(minLength: 0)
                    if !showsChrome {
                        ReaderEdgeFade(edge: .bottom, color: backgroundColor,
                                       fadeLength: ReaderEdgeFade.length + 6,
                                       reduceTransparency: reduceTransparency)
                            .frame(height: geo.safeAreaInsets.bottom
                                   + (reduceTransparency ? 0 : ReaderEdgeFade.length))
                    }
                }
                .ignoresSafeArea()
            }
            .allowsHitTesting(false)

            if showsChrome {
                bottomBar(viewModel: viewModel)
                    .transition(reduceMotion
                        ? .opacity
                        : .move(edge: .bottom).combined(with: .opacity))
                    .zIndex(2)
            }

            if let toast = savedToast {
                Text(toast)
                    .font(.system(.footnote, weight: .semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background {
                        if reduceTransparency {
                            Capsule().fill(backgroundColor)
                                .overlay(Capsule().stroke(textColor.opacity(0.2), lineWidth: 0.5))
                        } else {
                            Capsule().fill(.ultraThinMaterial)
                        }
                    }
                    .padding(.bottom, showsChrome ? 150 : 40)
                    .transition(reduceMotion
                        ? .opacity
                        : .opacity.combined(with: .move(edge: .bottom)))
                    .zIndex(3)
                    .accessibilityLabel(toast)
            }
        }
        .sheet(item: Binding(
            get: { viewModel.sheet },
            set: { viewModel.sheet = $0 }
        )) { sheet in
            switch sheet {
            case .readerSettings:
                ReaderSettingsSheet(settings: settings)
                    .presentationDetents([.medium, .large])
                    .presentationBackground(.regularMaterial)
            case .ttsSettings:
                TTSSettingsSheet()
                    .presentationDetents([.medium, .large])
                    .presentationBackground(.regularMaterial)
            case .transformations:
                TransformationStudioView(book: book, sourceVariant: viewModel.currentVariant)
                    .presentationDetents([.medium, .large])
            case .chapters:
                ChapterListSheet(
                    chapters: viewModel.chapters.map {
                        ChapterListSheet.ChapterMark(title: $0.title, paragraphIndex: $0.paragraphIndex)
                    },
                    currentParagraph: viewModel.currentParagraph
                ) { chapter in
                    viewModel.currentParagraph = chapter.paragraphIndex
                }
                .presentationDetents([.medium, .large])
            case .search:
                SearchInBookSheet(paragraphs: viewModel.paragraphs) { idx in
                    viewModel.currentParagraph = idx
                }
                .presentationDetents([.medium, .large])
            case .markings:
                MarkingsSheet(book: book) { idx in
                    viewModel.currentParagraph = idx
                }
                .presentationDetents([.medium, .large])
            }
        }
    }

    // MARK: - Block model
    //
    // The block list (paragraph / heading / image classification + the
    // first-after-heading flag) lives on `ReaderViewModel` so it isn't
    // recomputed on every body re-render. The reader's body re-runs on
    // every settings tick (font size, line spacing, theme…), and rebuilding
    // the block list each time was the dominant cost when adjusting type
    // with a long book loaded.

    @ViewBuilder
    private func blockView(_ block: ReaderBlock, isFirstAfterHeading: Bool, paragraphIndex: Int?) -> some View {
        switch block {
        case .heading(let text):
            Text(text)
                .font(headingFont)
                .tracking(-0.3)
                .foregroundStyle(textColor)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, Theme.Spacing.m)
                .padding(.bottom, Theme.Spacing.xxs)
                .accessibilityAddTraits(.isHeader)
        case .image(let filename):
            inlineImage(filename: filename)
        case .paragraph(let text):
            paragraphView(text: text,
                          isFirstAfterHeading: isFirstAfterHeading,
                          paragraphIndex: paragraphIndex)
        }
    }

    /// Two rendering paths so the common case stays fast:
    ///
    /// - **Plain.** Most paragraphs, most of the time. We hand SwiftUI a
    ///   `Text(text)` with `.font` and `.foregroundStyle` modifiers; no
    ///   `AttributedString` allocation, no per-character iteration.
    /// - **Attributed.** Used only when the paragraph needs the drop cap
    ///   or is the active speed-reader paragraph (which paints a
    ///   per-word highlight). Both of those genuinely need
    ///   `AttributedString`, so we eat the cost — but only there.
    @ViewBuilder
    private func paragraphView(text: String,
                               isFirstAfterHeading: Bool,
                               paragraphIndex: Int?) -> some View {
        let needsDropCap = isFirstAfterHeading && settings.dropCaps
        let isActiveSpeedPara = mode == .speed && paragraphIndex == speedParagraphIndex
        let isActiveListenPara = mode == .listen
            && paragraphIndex != nil
            && paragraphIndex == ttsEngine.currentSourceParagraph
        // Bold word starts is a Read-mode aid; Speed and Listen paint their
        // own per-word emphasis and stay untouched.
        let needsBionic = settings.bionicReading && mode == .read
        let needsAttributed = needsDropCap || isActiveSpeedPara || isActiveListenPara || needsBionic

        Group {
            if needsAttributed {
                Text(paragraphAttributed(
                    text,
                    dropCap: needsDropCap,
                    bionic: needsBionic,
                    paragraphIndex: paragraphIndex,
                    isActiveListenPara: isActiveListenPara
                ))
            } else {
                Text(text)
                    .font(readerBodyFont)
                    .foregroundStyle(paragraphForeground)
            }
        }
        .lineSpacing(bodyLineSpacing)
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
        .contextMenu {
            Button {
                saveAnnotation(text: text)
            } label: {
                Label("Highlight", systemImage: "highlighter")
            }
            Button {
                if let idx = paragraphIndex {
                    saveBookmark(text: text, paragraphIndex: idx)
                }
            } label: {
                Label("Bookmark", systemImage: "bookmark")
            }
            Button {
                UIPasteboard.general.string = text
            } label: {
                Label("Copy paragraph", systemImage: "doc.on.doc")
            }
        }
    }

    /// Foreground for a non-active paragraph in the current mode. Speed
    /// mode dims everything that isn't the cursor's paragraph; everything
    /// else gets full text colour.
    private var paragraphForeground: Color {
        mode == .speed ? textColor.opacity(0.40) : textColor
    }

    /// Reader body font — switches between the in-app `fontSize` slider
    /// and the system Dynamic Type setting based on the user's preference
    /// in Reader Settings. Both branches respect the chosen font family.
    private var readerBodyFont: Font {
        if settings.useSystemTextSize == true {
            return Typography.readerDynamic(settings.font)
        }
        return Typography.reader(settings.font, size: settings.fontSize)
    }

    /// Chapter headings share the body's family where it has a bold face;
    /// they scale with the body size so large-text readers get large
    /// headings too.
    private var headingFont: Font {
        let size = settings.fontSize * 1.37
        if settings.useSystemTextSize == true {
            return .system(.title2, design: settings.font == .system ? .default : .serif, weight: .bold)
        }
        return .system(size: size, weight: .bold, design: settings.font == .system ? .default : .serif)
    }

    /// Extra leading between lines. The setting is a line-height multiple
    /// (1.5 = one and a half lines); a font's natural line height is
    /// already ~1.3× its size, so only the remainder is added.
    private var bodyLineSpacing: CGFloat {
        max(0, (settings.lineSpacing - 1.3) * settings.fontSize)
    }

    /// Space between blocks: the user's paragraph gap on top of half a
    /// line, so paragraphs always read as separate even at gap 4.
    private var paragraphGap: CGFloat {
        settings.paragraphSpacing + settings.fontSize * 0.5
    }

    /// Second line of the top bar: the chapter being read.
    private var chromeSubtitle: String? {
        guard let vm = viewModel, !vm.isLoading else { return nil }
        let chapters = vm.chapters
        guard !chapters.isEmpty else { return nil }
        let current = currentVisibleParagraphIndex(viewModel: vm)
        let idx = chapters.lastIndex(where: { $0.paragraphIndex <= current })
        guard let idx else { return book.author.isEmpty ? nil : book.author }
        return String(localized: "Chapter \(idx + 1) of \(chapters.count)",
                      comment: "Reader top bar: position among the book's chapters")
    }

    /// Render an inline EPUB image extracted on import. Goes through
    /// `InlineFigureImage`, which decodes the JPEG on a background task
    /// (preparingForDisplay can hang the main thread for 50–200 ms on
    /// older devices). Layout reserves space the moment the figure block
    /// is reached so the surrounding paragraphs don't jump when the
    /// bitmap arrives.
    @ViewBuilder
    private func inlineImage(filename: String) -> some View {
        let url = BookStore.shared.imagesFolder(for: book.id, create: false)
            .appendingPathComponent(filename)
        InlineFigureImage(url: url)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.m, style: .continuous))
            .padding(.vertical, Theme.Spacing.s)
            .accessibilityLabel("Figure")
    }

    /// Build the paragraph as an `AttributedString` so the body font, drop
    /// cap, and the speed-mode word/paragraph highlight share one `Text`.
    private func paragraphAttributed(_ text: String,
                                     dropCap: Bool,
                                     bionic: Bool = false,
                                     paragraphIndex: Int?,
                                     isActiveListenPara: Bool) -> AttributedString {
        // Bold word starts: same characters, so every index-based range
        // below (drop cap, highlights) still lines up with `text`. The
        // result is cached per paragraph — the body re-renders on every
        // scroll tick and the word walk is the only real cost here.
        if bionic, let idx = paragraphIndex {
            let signature = "\(settings.fontRaw)|\(settings.fontSize)|\(settings.useSystemTextSize == true)|\(settings.themeRaw)|\(dropCap)|\(viewModel?.currentVariant.id.uuidString ?? "")"
            if let hit = bionicCache.value(for: idx, signature: signature, text: text) { return hit }
            var built = BionicText.attributed(text, font: readerBodyFont, boldFont: readerBodyFont.bold())
            built.foregroundColor = textColor
            applyDropCap(to: &built, text: text, dropCap: dropCap)
            bionicCache.store(built, for: idx, signature: signature, text: text)
            return built
        }

        var attr = AttributedString(text)
        attr.font = readerBodyFont

        // Speed-mode dimming: paragraphs that aren't currently active fade
        // back so the eye lands on the cursor's paragraph.
        let inSpeed = mode == .speed
        let isActiveSpeedPara = inSpeed && paragraphIndex == speedParagraphIndex
        attr.foregroundColor = inSpeed
            ? (isActiveSpeedPara ? textColor : textColor.opacity(0.40))
            : textColor

        applyDropCap(to: &attr, text: text, dropCap: dropCap)

        // Highlight the active word within the active paragraph.
        if isActiveSpeedPara {
            applySpeedWordHighlight(to: &attr, in: text)
        }
        if isActiveListenPara {
            applyListenWordHighlight(to: &attr, in: text)
        }

        return attr
    }

    private func applyDropCap(to attr: inout AttributedString, text: String, dropCap: Bool) {
        guard dropCap, !text.isEmpty else { return }
        let firstStart = attr.startIndex
        let firstEnd   = attr.index(firstStart, offsetByCharacters: 1)
        attr[firstStart..<firstEnd].font = .system(
            size: settings.fontSize * 2.4,
            weight: .semibold,
            design: .serif
        )
    }

    /// Highlight the substring AVSpeechSynthesizer is currently speaking
    /// (reported via `currentRange`, in UTF-16 units relative to the
    /// engine's `currentText`). The reader's body text is identical to the
    /// engine's spoken text for this paragraph because both come from the
    /// same source string with `# ` headings stripped.
    private func applyListenWordHighlight(to attr: inout AttributedString, in source: String) {
        let range = ttsEngine.currentRange
        guard range.length > 0 else { return }
        // Engine reports the range against `currentText`; only highlight
        // when the body paragraph matches what's actually being spoken.
        // (Avoids painting a stale highlight on the previous paragraph
        // during the brief moment between paragraphs.)
        guard ttsEngine.currentText == source,
              let stringRange = Range(range, in: source),
              let attrStart = AttributedString.Index(stringRange.lowerBound, within: attr),
              let attrEnd = AttributedString.Index(stringRange.upperBound, within: attr)
        else { return }
        let attrRange = attrStart..<attrEnd
        // User-configured highlight (default: warm yellow). Force a near-
        // black foreground so the spoken word stays readable on the
        // tinted background regardless of the page theme.
        attr[attrRange].backgroundColor = Color(hex: ttsEngine.highlightColorHex)
        attr[attrRange].foregroundColor = Color(hex: "111111")
    }

    /// Walk the source string by whitespace boundaries and tag the word at
    /// `speedWordIndex` with a tinted background so the reader's eye
    /// follows along.
    private func applySpeedWordHighlight(to attr: inout AttributedString, in source: String) {
        var seen = 0
        var cursor = source.startIndex
        while cursor < source.endIndex {
            while cursor < source.endIndex, source[cursor].isWhitespace {
                cursor = source.index(after: cursor)
            }
            guard cursor < source.endIndex else { break }
            let wordStart = cursor
            while cursor < source.endIndex, !source[cursor].isWhitespace {
                cursor = source.index(after: cursor)
            }
            if seen == speedWordIndex {
                if let attrStart = AttributedString.Index(wordStart, within: attr),
                   let attrEnd   = AttributedString.Index(cursor,    within: attr) {
                    let range = attrStart..<attrEnd
                    attr[range].backgroundColor = textColor.opacity(0.18)
                    attr[range].foregroundColor = textColor
                }
                return
            }
            seen += 1
        }
    }

    // MARK: - Save actions

    /// Defer a SwiftData save to the next runloop tick so the in-flight
    /// gesture (highlight / bookmark / annotation) sees the toast and the
    /// context-menu dismiss animation *before* CloudKit's sync flush blocks
    /// the main actor for 50–300ms. The SwiftData model context is itself
    /// MainActor-bound so we can't move it off the main thread; what we
    /// can do is yield once so SwiftUI gets a chance to commit the frame
    /// first.
    private func deferredSave() {
        Task { @MainActor in
            await Task.yield()
            try? modelContext.save()
        }
    }

    private func saveAnnotation(text: String) {
        let annotation = Annotation(
            book: book,
            variantID: viewModel?.currentVariant.id,
            quotedText: String(text.prefix(800)),
            note: "",
            color: .yellow
        )
        modelContext.insert(annotation)
        deferredSave()
        showToast("Highlight saved")
    }

    private func saveBookmark(text: String, paragraphIndex: Int) {
        let snippet = String(text.prefix(140))
        let bm = Bookmark(
            book: book,
            variantID: viewModel?.currentVariant.id,
            paragraphIndex: paragraphIndex,
            label: "",
            snippet: snippet
        )
        modelContext.insert(bm)
        deferredSave()
        showToast("Bookmarked")
    }

    private func currentChapterTitle() -> String {
        guard let vm = viewModel else { return "" }
        let chapters = vm.chapters
        guard !chapters.isEmpty else { return "" }
        let current = max(0, vm.currentParagraph)
        return chapters.last(where: { $0.paragraphIndex <= current })?.title ?? ""
    }

    /// Debounced reading-progress persist. Cancels any in-flight write and
    /// queues a fresh one 600ms in the future. The locator is a paragraph
    /// index (`para:<n>`) rather than a scroll percent so a future open
    /// of this book lands on the exact paragraph the user was reading,
    /// even when the variant has been re-rendered at a different font
    /// size or margin.
    private func schedulePersistProgress(percent: Double) {
        guard let vm = viewModel else { return }
        persistTask?.cancel()
        let pct = max(0, min(1, percent))
        // Best-estimate paragraph from the visible scroll position. The
        // first paragraph at or above the viewport's top is a reasonable
        // resume target; this matches what the on-change scroll already
        // anchors to.
        let paragraph = max(0, currentVisibleParagraphIndex(viewModel: vm))
        persistTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            vm.updateProgress(
                percent: pct,
                locator: "para:\(paragraph)",
                in: modelContext
            )
        }
    }

    private func showToast(_ message: String) {
        // Cancel any in-flight dismiss task — rapid highlights would
        // otherwise pile up overlapping 1.5s sleepers, each of which still
        // ends up calling `savedToast = nil` and clobbering newer toasts.
        toastTask?.cancel()
        // Light success-style haptic on every save action. Cheap, native,
        // and matches Apple Books' feedback model.
        #if canImport(UIKit)
        let haptic = UINotificationFeedbackGenerator()
        haptic.notificationOccurred(.success)
        #endif
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { savedToast = message }
        toastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeIn(duration: 0.2)) { savedToast = nil }
        }
    }

    // MARK: - TTS controls

    /// Tap on Listen — reuse the user's saved voice + rate + pitch + sleep
    /// timer rather than starting from blank defaults each time.
    private func toggleListen(viewModel: ReaderViewModel) {
        let saved = SettingsStore.shared.tts(in: modelContext)
        ttsEngine.configure(settings: saved)
        ttsEngine.configureNowPlaying(
            title: book.title,
            author: book.author,
            coverData: book.coverImageData()
        )
        let bookID = book.id
        let variantID = viewModel.currentVariant.id
        ttsEngine.onParagraphChange = { [ttsEngine] _ in
            ttsEngine.persistResumePoint(bookID: bookID, variantID: variantID)
        }
        ttsEngine.togglePlayback(
            bookID: bookID,
            variantID: variantID,
            paragraphs: viewModel.paragraphs
        )
        // Capture the resume point once now too — the listener only fires on
        // paragraph *changes*, not on the initial start.
        ttsEngine.persistResumePoint(bookID: bookID, variantID: variantID)
    }

    // MARK: - Bottom bar

    /// The reader's controls, floating over the page: the text dissolves
    /// into the page colour behind them (a solid strip under Reduce
    /// Transparency), then
    ///   1. the Read · Speed · Listen pill,
    ///   2. the active mode's transport (Speed / Listen only),
    ///   3. where you are, the page tools, and a chevron to tuck it all away,
    ///   4. a hairline of progress through the book.
    @ViewBuilder
    private func bottomBar(viewModel: ReaderViewModel) -> some View {
        let isDark = settings.theme == .dark || settings.theme == .black
        let fade = ReaderEdgeFade.length + 38

        VStack(spacing: 10) {
            // Three-tab mode pill — always visible. Each tab switches the
            // reader into Read / Speed / Listen and triggers the right
            // side-effect (start/stop TTS, start the speed ticker, etc.).
            ModeTabPill(mode: $mode, ink: textColor)
                .onChange(of: mode) { _, newMode in
                    applyModeChange(to: newMode, viewModel: viewModel)
                }
                .task {
                    // The bar only exists once the book is loaded, so
                    // this is the first safe moment to honour it.
                    if mode == .read, initialMode != .read { mode = initialMode }
                }

            if mode != .read {
                modeControls(viewModel: viewModel, isDark: isDark)
                    .padding(.horizontal, 4)
                    .padding(.top, 4)
                    .frame(minHeight: 44)
            }

            HStack(spacing: 0) {
                progressRegion(isPlaying: false)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 6)
                    .padding(.trailing, 10)
                IconBarButton(systemImage: "textformat.size", ink: textColor,
                              accessibilityLabel: "Reader settings") {
                    viewModel.sheet = .readerSettings
                }
                IconBarButton(systemImage: "list.bullet", ink: textColor,
                              accessibilityLabel: "Chapters") {
                    viewModel.sheet = .chapters
                }
                IconBarButton(systemImage: "wand.and.stars", ink: textColor,
                              accessibilityLabel: "AI transformations") {
                    viewModel.sheet = .transformations
                }
                IconBarButton(systemImage: "chevron.down", ink: textColor.opacity(0.6),
                              accessibilityLabel: "Hide controls") {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                        showsChrome = false
                    }
                }
            }

            if settings.progressIndicator != .progressBar {
                ProgressBar(progress: scrollProgress, tint: textColor.opacity(0.75))
                    .frame(height: 3)
                    .padding(.horizontal, 6)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, reduceTransparency ? 12 : fade - 26)
        .padding(.bottom, 8)
        .background {
            ReaderEdgeFade(edge: .bottom, color: backgroundColor,
                           fadeLength: fade,
                           reduceTransparency: reduceTransparency)
                .ignoresSafeArea(edges: .bottom)
        }
    }

    @ViewBuilder
    private func modeControls(viewModel: ReaderViewModel, isDark: Bool) -> some View {
        switch mode {
        case .read:
            progressRegion(isPlaying: false)
        case .speed:
            speedControls(viewModel: viewModel, isDark: isDark)
        case .listen:
            listenControls(viewModel: viewModel, isDark: isDark)
        }
    }

    /// Inline speed-reading controls — the reader page above keeps showing
    /// the text with the active paragraph + word highlighted, auto-scrolling
    /// at the chosen WPM. No full-screen sheet takeover.
    @ViewBuilder
    private func speedControls(viewModel: ReaderViewModel, isDark: Bool) -> some View {
        VStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(speedSettings.wpm)")
                    .font(.system(.title2, weight: .bold))
                    .foregroundStyle(textColor)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text("words / min")
                    .font(.system(.caption, weight: .medium))
                    .foregroundStyle(textColor.opacity(0.55))

                Spacer(minLength: 6)

                // Quick presets — tap-and-go.
                ForEach([300, 500, 800], id: \.self) { wpm in
                    let selected = speedSettings.wpm == wpm
                    Button {
                        speedSettings.wpm = wpm
                        persistSpeedSettings()
                    } label: {
                        Text("\(wpm)")
                            .font(.system(.footnote, weight: .semibold))
                            .monospacedDigit()
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(textColor.opacity(selected ? 0.16 : 0.06)))
                            .foregroundStyle(textColor.opacity(selected ? 1 : 0.7))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(wpm) words per minute")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }

            HStack(spacing: 6) {
                // Live WPM slider — snaps to 25.
                Slider(
                    value: Binding(
                        get: { Double(speedSettings.wpm) },
                        set: {
                            speedSettings.wpm = Int(($0 / 25).rounded()) * 25
                            persistSpeedSettings()
                        }
                    ),
                    in: 150...1200,
                    step: 25
                )
                .tint(textColor)
                .padding(.trailing, 10)
                .accessibilityLabel("Words per minute")

                Button {
                    rewindSpeedSentence()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(textColor)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Rewind sentence")
                .accessibilityIdentifier("reader.speed.rewind")

                Button {
                    if speedIsRunning { stopSpeedTicker() }
                    else { startSpeedTicker(viewModel: viewModel) }
                } label: {
                    Image(systemName: speedIsRunning ? "pause.fill" : "play.fill")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(backgroundColor)
                        .frame(width: 50, height: 50)
                        .background(Circle().fill(textColor))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(speedIsRunning ? "Pause speed reading" : "Start speed reading")
                .accessibilityIdentifier("reader.speed.playPause")

                Button {
                    skipSpeedForward(viewModel: viewModel)
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(textColor)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Skip to next paragraph")
                .accessibilityIdentifier("reader.speed.skip")
            }
        }
    }

    @ViewBuilder
    private func listenControls(viewModel: ReaderViewModel, isDark: Bool) -> some View {
        HStack(spacing: 0) {
            Button {
                viewModel.sheet = .ttsSettings
            } label: {
                Image(systemName: "person.wave.2")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(textColor)
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(textColor.opacity(0.07)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Voice settings")
            .accessibilityIdentifier("reader.listen.voiceSettings")

            Spacer(minLength: 8)

            HStack(spacing: 18) {
                Button {
                    ttsEngine.skipBackward()
                } label: {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(textColor)
                        .frame(width: 48, height: 48)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Previous paragraph")
                .accessibilityIdentifier("reader.listen.previous")

                Button {
                    ttsEngine.togglePlayback(
                        bookID: book.id,
                        variantID: viewModel.currentVariant.id,
                        paragraphs: viewModel.paragraphs
                    )
                } label: {
                    Image(systemName: ttsEngine.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(backgroundColor)
                        .frame(width: 60, height: 60)
                        .background(Circle().fill(textColor))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(ttsEngine.isPlaying ? "Pause narration" : "Resume narration")
                .accessibilityIdentifier("reader.listen.playPause")

                Button {
                    ttsEngine.skipForward()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(textColor)
                        .frame(width: 48, height: 48)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Next paragraph")
                .accessibilityIdentifier("reader.listen.next")
            }

            Spacer(minLength: 8)

            Button {
                ttsEngine.cycleRate()
            } label: {
                Text(rateLabel(for: ttsEngine.currentRate))
                    .font(.system(.subheadline, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(textColor)
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(textColor.opacity(0.07)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Playback speed")
            .accessibilityValue(rateLabel(for: ttsEngine.currentRate))
            .accessibilityHint("Cycles through speed presets")
            .accessibilityIdentifier("reader.listen.rate")
        }
    }

    /// Side-effects of the user changing the active mode tab. Keeps the
    /// engine state and any sub-sheet in sync with the pill's selection.
    private func applyModeChange(to newMode: ReaderMode, viewModel: ReaderViewModel) {
        switch newMode {
        case .read:
            if ttsEngine.isPlaying { ttsEngine.pause() }
            stopSpeedTicker()
        case .listen:
            stopSpeedTicker()
            // Start narration when nothing is playing, or when the engine
            // is mid-narration for a *different* book — without the second
            // check, popping back to the library and opening another book
            // would leave the Listen tab pointing at the previous book.
            let bookID = book.id
            let variantID = viewModel.currentVariant.id
            if !ttsEngine.isPlaying || !ttsEngine.isLoadedFor(bookID: bookID, variantID: variantID) {
                toggleListen(viewModel: viewModel)
            }
        case .speed:
            if ttsEngine.isPlaying { ttsEngine.pause() }
            ensureSpeedSettings()
            // Anchor the speed cursor to the paragraph the user is roughly
            // looking at right now so they don't get yanked back to the top.
            speedParagraphIndex = currentVisibleParagraphIndex(viewModel: viewModel)
            speedWordIndex = 0
            startSpeedTicker(viewModel: viewModel)
        }
    }

    // MARK: - Speed mode

    private func ensureSpeedSettings() {
        speedSettings = SettingsStore.shared.speed(in: modelContext)
    }

    private func persistSpeedSettings() {
        // Slider changes fire many times per drag — debounce-ish: just queue
        // the save off the immediate render path.
        Task { @MainActor in
            try? modelContext.save()
        }
    }

    private func currentVisibleParagraphIndex(viewModel: ReaderViewModel) -> Int {
        let count = viewModel.paragraphs.count
        guard count > 0 else { return 0 }
        let pct = scrollProgress.clamped()
        return min(count - 1, max(0, Int(pct * Double(count))))
    }

    private func startSpeedTicker(viewModel: ReaderViewModel) {
        speedTickerTask?.cancel()
        speedIsRunning = true
        // Capture the paragraph list locally so the closure isn't reaching
        // back into the view's identity on every tick.
        let paragraphs = viewModel.paragraphs
        guard !paragraphs.isEmpty else {
            speedIsRunning = false
            return
        }
        speedTickerTask = Task { @MainActor in
            while speedIsRunning && !Task.isCancelled {
                let baseIntervalMs = 60_000 / max(60, speedSettings.wpm)
                var dwellMs = baseIntervalMs
                let word = currentSpeedWord(in: paragraphs)
                if speedSettings.pauseAtPunctuation {
                    if word.hasSuffix(",") || word.hasSuffix(";") { dwellMs += speedSettings.commaPauseMS }
                    if word.hasSuffix(".") || word.hasSuffix("?") || word.hasSuffix("!") { dwellMs += speedSettings.periodPauseMS }
                }
                // Clamp before the UInt64 conversion: a negative dwell
                // (corrupted SwiftData / user-set zero pause values plus
                // a weird wpm) would trap on UInt64(negative).
                let safeDwellMs = max(16, dwellMs)
                try? await Task.sleep(nanoseconds: UInt64(safeDwellMs) * 1_000_000)
                guard !Task.isCancelled else { break }
                advanceSpeedWord(in: paragraphs)
            }
        }
    }

    private func stopSpeedTicker() {
        speedTickerTask?.cancel()
        speedTickerTask = nil
        speedIsRunning = false
    }

    private func currentSpeedWord(in paragraphs: [String]) -> String {
        guard let paragraph = paragraphs[safe: speedParagraphIndex] else { return "" }
        let words = paragraph.split(whereSeparator: { $0.isWhitespace })
        return words[safe: speedWordIndex].map(String.init) ?? ""
    }

    private func advanceSpeedWord(in paragraphs: [String]) {
        guard let paragraph = paragraphs[safe: speedParagraphIndex] else {
            speedIsRunning = false
            return
        }
        let words = paragraph.split(whereSeparator: { $0.isWhitespace })
        if speedWordIndex + 1 < words.count {
            speedWordIndex += 1
            return
        }
        // End of paragraph — advance to the next non-empty one. Skip
        // headings and inline-image marker paragraphs, neither of which
        // are read aloud or word-stepped.
        var nextIdx = speedParagraphIndex + 1
        while nextIdx < paragraphs.count {
            let candidate = paragraphs[nextIdx]
            let isImage = candidate.hasPrefix("[img:") && candidate.hasSuffix("]")
            if candidate.split(whereSeparator: { $0.isWhitespace }).isEmpty == false
                && !candidate.hasPrefix("# ")
                && !isImage {
                break
            }
            nextIdx += 1
        }
        if nextIdx < paragraphs.count {
            speedParagraphIndex = nextIdx
            speedWordIndex = 0
            // The dedicated `.onChange(of: speedParagraphIndex)` handler
            // in `content(viewModel:)` un-animatedly scrolls the new
            // paragraph into view. We deliberately do NOT also write to
            // `viewModel.currentParagraph` here — doing that fired the
            // animated scroll handler 5-20 times per second, which
            // hijacked SwiftUI's gesture system and made the mode-tab
            // pill unresponsive once Speed was running.
        } else {
            speedIsRunning = false
        }
    }

    private func skipSpeedForward(viewModel: ReaderViewModel) {
        let paragraphs = viewModel.paragraphs
        guard !paragraphs.isEmpty else { return }
        var nextIdx = speedParagraphIndex + 1
        while nextIdx < paragraphs.count {
            let p = paragraphs[nextIdx]
            let isImage = p.hasPrefix("[img:") && p.hasSuffix("]")
            if p.hasPrefix("# ") || isImage {
                nextIdx += 1
            } else {
                break
            }
        }
        guard nextIdx < paragraphs.count else { return }
        speedParagraphIndex = nextIdx
        speedWordIndex = 0
        // Scroll happens via the dedicated speedParagraphIndex onChange.
    }

    private func rewindSpeedSentence() {
        guard let vm = viewModel else { return }
        let words = vm.paragraphs[safe: speedParagraphIndex]?
            .split(whereSeparator: { $0.isWhitespace }) ?? []
        var i = min(speedWordIndex - 1, words.count - 1)
        while i > 0, let w = words[safe: i].map(String.init) {
            if w.hasSuffix(".") || w.hasSuffix("?") || w.hasSuffix("!") { break }
            i -= 1
        }
        if i <= 0, speedParagraphIndex > 0 {
            speedParagraphIndex -= 1
            speedWordIndex = 0
            // Scroll happens via the dedicated speedParagraphIndex onChange.
        } else {
            speedWordIndex = max(0, i)
        }
        _ = vm  // viewModel is still required to compute `paragraphs` above
    }

    @ViewBuilder
    private func progressRegion(isPlaying: Bool) -> some View {
        if isPlaying, !ttsEngine.currentText.isEmpty {
            // While narrating, replace the indicator with the snippet being
            // read. Skip controls live in the next row.
            Text(ttsEngine.currentText.replacingOccurrences(of: "\n", with: " "))
                .font(.system(.footnote, design: .serif, weight: .regular))
                .foregroundStyle(textColor.opacity(0.92))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            switch settings.progressIndicator {
            case .timeLeft:
                Text(timeLeftText())
                    .font(.system(.footnote, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(textColor.opacity(0.6))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            case .pageCount:
                Text(pageCountText())
                    .font(.system(.footnote, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(textColor.opacity(0.6))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            case .progressBar:
                ScrubBar(
                    progress: scrollProgress,
                    tint: textColor.opacity(0.85),
                    track: textColor.opacity(0.12)
                ) { newProgress in
                    seek(to: newProgress)
                }
            }
        }
    }

    private func rateLabel(for rate: Double) -> String {
        // Map AVSpeech rate (0.0-1.0, default 0.5) to playback-speed style.
        switch Float(rate) {
        case ..<0.45: return "0.8×"
        case ..<0.55: return "1×"
        case ..<0.65: return "1.3×"
        default:      return "1.6×"
        }
    }

    /// Jump the reader's scroll position to the given 0-1 progress.
    private func seek(to progress: Double) {
        let clamped = max(0, min(1, progress))
        let total = max(1, contentHeight - viewportHeight)
        let targetY = clamped * Double(total)
        scrollPosition.scrollTo(y: targetY)
        scrollProgress = clamped
    }

    private func timeLeftText() -> String {
        let pct = scrollProgress.clamped()
        let totalWords = book.totalWordsEstimate
        if totalWords > 250 {
            let remaining = max(0, Double(totalWords) * (1.0 - pct))
            let mins = Int(remaining / 250)
            if mins == 0 {
                return String(localized: "Almost done", comment: "Reader bottom indicator when <1 minute remains")
            }
            if mins < 60 {
                return String(localized: "\(mins) min left",
                              comment: "Reader bottom indicator: minutes remaining at 250 wpm")
            }
            let h = mins / 60
            let m = mins % 60
            if m == 0 {
                return String(localized: "\(h) h left",
                              comment: "Reader bottom indicator: hours remaining (whole hours)")
            }
            return String(localized: "\(h)h \(m)m left",
                          comment: "Reader bottom indicator: hours and minutes remaining")
        }
        return pageCountText()
    }

    private func pageCountText() -> String {
        let pct = scrollProgress.clamped()
        let pages = max(1, book.totalPagesEstimate)
        let currentPage = max(1, Int(pct * Double(pages)).clampedToPages(pages))
        return String(localized: "Page \(currentPage) of \(pages)",
                      comment: "Reader bottom indicator: current page out of total")
    }


    // MARK: - Theming helpers

    private var backgroundColor: Color { settings.theme.pageColor }

    private var textColor: Color { settings.theme.inkColor }

    @MainActor
    private func ensureReaderSettings() {
        // Settings are app-wide singletons; SettingsStore caches the
        // resolved instance so repeated reader opens don't pay the
        // FetchDescriptor cost.
        settings = SettingsStore.shared.reader(in: modelContext)
    }

}

// MARK: - Mode pill

/// The three reading modes — the unified UI for "Read / Speed / Listen".
enum ReaderMode: String, CaseIterable, Hashable {
    case read, speed, listen

    var systemImage: String {
        switch self {
        case .read:   return "book"
        case .speed:  return "bolt.fill"
        case .listen: return "headphones"
        }
    }

    var label: String {
        switch self {
        case .read:   return "Read"
        case .speed:  return "Speed"
        case .listen: return "Listen"
        }
    }

    /// Anchor used by the listen-mode follow-scroll. Lives as a static
    /// so a unit test can pin the value without instantiating the
    /// view. `.top` keeps the active paragraph above the bottom-bar
    /// gradient — historical `.center` parked the per-word cursor in
    /// the faded/icon-obscured strip at the bottom of the viewport.
    static let listenScrollAnchor: UnitPoint = .top
}

/// Three-segment selectable pill on glass — "Read / Speed / Listen". The
/// selected segment gets a quiet ink wash, the way the system tab bar
/// marks its selection, so the page stays the loudest thing on screen.
private struct ModeTabPill: View {
    @Binding var mode: ReaderMode
    /// The reader theme's text colour.
    let ink: Color

    var body: some View {
        HStack(spacing: 0) {
            ForEach(ReaderMode.allCases, id: \.self) { tab in
                let selected = mode == tab
                Button {
                    if !selected {
                        #if canImport(UIKit)
                        // Apple's tab-style selection feedback. Nothing
                        // fires when the user re-taps the active tab.
                        UISelectionFeedbackGenerator().selectionChanged()
                        #endif
                    }
                    mode = tab
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tab.systemImage)
                            .font(.system(size: 13, weight: .semibold))
                        Text(tab.label)
                            .font(.system(.subheadline, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .foregroundStyle(ink.opacity(selected ? 1 : 0.55))
                    .background {
                        if selected {
                            Capsule().fill(ink.opacity(0.11))
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(tab.label) mode")
                .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
                .accessibilityIdentifier("reader.mode.\(tab.rawValue)")
            }
        }
        .padding(4)
        .readerChromeGlass(in: Capsule(), ink: ink)
    }
}

/// Plain round-icon control — the page tools in the bottom row.
private struct IconBarButton: View {
    let systemImage: String
    let ink: Color
    let accessibilityLabel: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(ink.opacity(0.85))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }
}

private extension View {
    /// Floating reader chrome: Liquid Glass where the system has it, a
    /// frosted material with a hairline rim before that. Both turn opaque
    /// on their own under Reduce Transparency.
    @ViewBuilder
    func readerChromeGlass<S: Shape>(in shape: S, ink: Color) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self
                .background {
                    shape.fill(.regularMaterial)
                        .shadow(color: .black.opacity(0.10), radius: 14, x: 0, y: 6)
                }
                .overlay(shape.stroke(ink.opacity(0.10), lineWidth: 0.5))
        }
    }
}

// MARK: - Edge fades

/// The soft edge of the page: scrolling text blurs and dissolves into the
/// reader theme's page colour instead of being cut off by a bar. `fadeLength`
/// points at the inner side fade; everything beyond is solid page colour.
/// Under Reduce Transparency it is a plain opaque strip with a hairline.
struct ReaderEdgeFade: View {
    enum Edge { case top, bottom }
    /// Default length of the dissolve, in points.
    static let length: CGFloat = 34

    let edge: Edge
    let color: Color
    let fadeLength: CGFloat
    let reduceTransparency: Bool

    var body: some View {
        GeometryReader { geo in
            let height = max(1, geo.size.height)
            let fade = min(1, fadeLength / height)
            let solid = 1 - fade
            let outer: UnitPoint = edge == .top ? .top : .bottom
            let inner: UnitPoint = edge == .top ? .bottom : .top
            if reduceTransparency {
                color.overlay(alignment: edge == .top ? .bottom : .top) {
                    Rectangle().fill(.primary.opacity(0.12)).frame(height: 0.5)
                }
            } else {
                ZStack {
                    // Blur first (so glyphs smear before they vanish)…
                    EdgeBlur(fadesToward: edge == .top ? .bottom : .top,
                             fadeFraction: fade)
                    // …then the page colour takes over.
                    LinearGradient(stops: [
                        .init(color: color, location: 0),
                        .init(color: color.opacity(0.96), location: solid),
                        .init(color: color.opacity(0.74), location: solid + fade * 0.35),
                        .init(color: color.opacity(0.34), location: solid + fade * 0.70),
                        .init(color: color.opacity(0), location: 1),
                    ], startPoint: outer, endPoint: inner)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// A light, untinted blur whose strength tapers to nothing toward one edge.
/// SwiftUI materials carry a grey tint that shows as a band on sepia and
/// dark pages, so this drives a `UIVisualEffectView` part-way into its blur
/// (a paused property animator — public API) and masks it with a gradient.
private struct EdgeBlur: UIViewRepresentable {
    enum Direction { case top, bottom }
    /// The side on which the blur has faded out completely.
    let fadesToward: Direction
    /// Share of the height, at the `fadesToward` side, over which it tapers.
    let fadeFraction: CGFloat

    func makeUIView(context: Context) -> PartialBlurView {
        let view = PartialBlurView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: PartialBlurView, context: Context) {
        view.configure(fadesTowardTop: fadesToward == .top, fadeFraction: fadeFraction)
    }

    final class PartialBlurView: UIVisualEffectView {
        /// How far into the full system blur to go: enough to smear
        /// glyphs, little enough that the material's tint stays invisible.
        private static let intensity: CGFloat = 0.22

        private var animator: UIViewPropertyAnimator?
        private let gradientMask = GradientMaskView()

        init() {
            super.init(effect: nil)
            mask = gradientMask
            // A paused animator is reset when the app is backgrounded.
            NotificationCenter.default.addObserver(
                self, selector: #selector(appWillEnterForeground),
                name: UIApplication.willEnterForegroundNotification, object: nil)
        }

        @objc private func appWillEnterForeground() {
            if window != nil { rebuild() }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        func configure(fadesTowardTop: Bool, fadeFraction: CGFloat) {
            let layer = gradientMask.gradient
            let f = max(0.01, min(1, fadeFraction))
            layer.colors = [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
            layer.startPoint = CGPoint(x: 0.5, y: fadesTowardTop ? 1 : 0)
            layer.endPoint = CGPoint(x: 0.5, y: fadesTowardTop ? 0 : 1)
            layer.locations = [0, NSNumber(value: Double(1 - f * 0.85)), 1]
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { rebuild() } else { tearDown() }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            gradientMask.frame = bounds
        }

        private func tearDown() {
            animator?.stopAnimation(true)
            animator = nil
        }

        private func rebuild() {
            tearDown()
            effect = nil
            let animator = UIViewPropertyAnimator(duration: 1, curve: .linear) { [weak self] in
                self?.effect = UIBlurEffect(style: .regular)
            }
            animator.pausesOnCompletion = true
            animator.fractionComplete = Self.intensity
            self.animator = animator
        }
    }

    final class GradientMaskView: UIView {
        override class var layerClass: AnyClass { CAGradientLayer.self }
        var gradient: CAGradientLayer { layer as! CAGradientLayer }
    }
}

/// The reader paints its own edge fade in the page colour, so the system's
/// scroll-edge effect under the navigation bar is switched off where it
/// exists (it would tint sepia and dark pages grey).
private struct SystemEdgeEffectHidden: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectHidden(true, for: .all)
        } else {
            content
        }
    }
}

// MARK: - Scroll progress

private struct ProgressBar: View {
    let progress: Double
    let tint: Color
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(tint.opacity(0.14))
                Capsule()
                    .fill(tint)
                    .frame(width: max(geo.size.height, geo.size.width * progress.clamped()))
            }
        }
    }
}

private extension Double {
    func clamped() -> Double { Swift.max(0, Swift.min(1, self)) }
}

private extension Int {
    func clampedToPages(_ total: Int) -> Int { Swift.max(1, Swift.min(total, self)) }
}

/// Slim scrubbable progress bar. Pannable thumb, taps jump to position.
/// 4pt tall when idle, 6pt while dragging.
private struct ScrubBar: View {
    let progress: Double
    let tint: Color
    let track: Color
    let onChange: (Double) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDragging: Bool = false
    @State private var dragValue: Double = 0

    var body: some View {
        GeometryReader { geo in
            let displayed = isDragging ? dragValue : progress
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(track)
                Capsule()
                    .fill(tint)
                    .frame(width: max(0, geo.size.width * displayed))
                Circle()
                    .fill(tint)
                    .frame(width: isDragging ? 14 : 10, height: isDragging ? 14 : 10)
                    .offset(x: max(0, min(geo.size.width - 5, geo.size.width * displayed - 5)))
            }
            .frame(height: isDragging ? 6 : 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle().inset(by: -10))   // generous hit area
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        isDragging = true
                        let pct = max(0, min(1, v.location.x / geo.size.width))
                        dragValue = pct
                    }
                    .onEnded { _ in
                        onChange(dragValue)
                        isDragging = false
                    }
            )
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isDragging)
        }
        .frame(height: 16)        // total clickable height
    }
}

/// Conditional paging behaviour — applies `.scrollTargetBehavior(.paging)`
/// only when `enabled`. Default `.viewAligned` is implicit when off.
private struct PagingModifier: ViewModifier {
    let enabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.scrollTargetBehavior(.paging)
        } else {
            content
        }
    }
}

/// Tracks vertical scroll progress (0…1) plus the viewport height so the
/// reader can page-flip by one viewport on tap.
private extension View {
    func scrollPositionTracking(
        progress: Binding<Double>,
        container: Binding<CGFloat>,
        contentHeight: Binding<CGFloat>
    ) -> some View {
        self.modifier(ScrollProgressModifier(
            progress: progress,
            container: container,
            contentHeight: contentHeight
        ))
    }
}

private struct ScrollProgressModifier: ViewModifier {
    @Binding var progress: Double
    @Binding var container: CGFloat
    @Binding var contentHeight: CGFloat

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: ScrollGeo.self) { geo in
                ScrollGeo(
                    offset: geo.contentOffset.y,
                    contentSize: geo.contentSize.height,
                    containerSize: geo.containerSize.height
                )
            } action: { _, newValue in
                // Equality guard the bindings — SwiftUI fires
                // onScrollGeometryChange whenever any of the three values
                // change, but we only need to push back what's actually
                // different. Without this guard, paging through a long
                // book triggered redundant state-write storms that
                // surfaced as "multiple times per frame" warnings.
                let total = max(1, newValue.contentSize - newValue.containerSize)
                let nextProgress = Double(newValue.offset) / Double(total)
                if abs(progress - nextProgress) > 0.0005 {
                    progress = nextProgress
                }
                if container != newValue.containerSize {
                    container = newValue.containerSize
                }
                if contentHeight != newValue.contentSize {
                    contentHeight = newValue.contentSize
                }
            }
    }

    private struct ScrollGeo: Equatable {
        var offset: CGFloat
        var contentSize: CGFloat
        var containerSize: CGFloat
    }
}
