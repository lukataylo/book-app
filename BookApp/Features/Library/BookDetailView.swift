import SwiftUI
import SwiftData

#if canImport(UIKit)
import UIKit
#endif

/// Intermediary detail screen between Library → Reader.
///
/// Shows the book hero, reading-progress, and every variant the user has
/// generated (Original + any compressed / expanded / styled / theme-omitted
/// versions). Tapping a variant opens the reader. The "Generate variant"
/// CTA opens the Transformation Studio.
struct BookDetailView: View {
    @Bindable var book: Book

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    private enum Destination: Hashable {
        case reader(UUID, ReaderMode)   // variant id, mode to open in
        case transform(UUID)            // source variant id
    }
    @State private var route: Destination?
    /// Reading progress of the variant the main button opens.
    @State private var originalProgress: Double = 0
    /// Which length the main button opens: the full summary or the quick take.
    @State private var readsQuickTake = false

    private var tint: Color { CoverArt.tint(for: book.categoryTags) }

    /// "The Big Ideas in Deep Work" → "Deep Work". Imported books keep
    /// their own title.
    static func shortTitle(_ book: Book) -> String {
        let prefix = "The Big Ideas in "
        guard book.isSummaryEdition, book.title.hasPrefix(prefix) else { return book.title }
        return String(book.title.dropFirst(prefix.count))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                hero
                titleBlock
                VStack(spacing: Theme.Spacing.s) {
                    actionRow
                    if quickTake != nil { lengthPicker }
                }
                statTiles
                remixSection
                if book.isSummaryEdition {
                    attributionFooter
                }
            }
            .padding(.horizontal, Theme.Spacing.l)
            .padding(.bottom, Theme.Spacing.xxl)
        }
        .background(Theme.Palette.appBackground.ignoresSafeArea())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .navigationDestination(item: $route) { dest in
            switch dest {
            case .reader(let id, let mode):
                if let v = (book.variants ?? []).first(where: { $0.id == id }) {
                    // PDFs open in PDFKit for the original (layout, images,
                    // page geometry); remixes of a PDF are plain text.
                    if book.format == .pdf, v.kind == .original {
                        PDFReaderView(book: book, variant: v)
                    } else {
                        ReaderView(book: book, variant: v, initialMode: mode)
                    }
                }
            case .transform(let id):
                if let v = (book.variants ?? []).first(where: { $0.id == id }) {
                    TransformationStudioView(book: book, sourceVariant: v)
                }
            }
        }
        // Runs on first appearance and again when coming back from the
        // reader, so the button and the Read tile never show stale progress.
        .onAppear { refreshProgress() }
        .onChange(of: readsQuickTake) { _, _ in refreshProgress() }
    }

    private func refreshProgress() {
        originalProgress = primaryVariant.map(currentProgress(for:)) ?? 0
    }

    // MARK: - Hero

    private var hero: some View {
        BookCoverView(book: book)
            .frame(width: 176, height: 264)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(color: .black.opacity(0.22), radius: 18, x: 0, y: 14)
            .background {
                // The cover's own colours, blurred into a halo — so the
                // glow always belongs to the jacket in front of it.
                BookCoverView(book: book)
                    .frame(width: 176, height: 264)
                    .scaleEffect(1.15)
                    .blur(radius: 56)
                    .opacity(0.42)
                    .offset(y: 18)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, Theme.Spacing.s)
            .padding(.bottom, Theme.Spacing.s)
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Self.shortTitle(book))
                    .font(.system(.largeTitle, design: .serif, weight: .bold))
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .lineLimit(4)
                    .minimumScaleFactor(0.75)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(.body))
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !chips.isEmpty {
                ChipFlowLayout(spacing: 8) {
                    ForEach(chips, id: \.self) { chip in
                        Text(chip).eyebrow()
                            .lineLimit(1)
                            .foregroundStyle(Theme.Palette.textPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Theme.Palette.surface, in: Capsule())
                            .overlay(Capsule().strokeBorder(Theme.Palette.divider, lineWidth: 1))
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var subtitle: String {
        if book.isSummaryEdition {
            return book.author.isEmpty ? "The big ideas in the book" : "The big ideas in the book by \(book.author)"
        }
        return book.author
    }

    private var chips: [String] {
        var out: [String] = []
        if book.isSummaryEdition, book.readMinutesEstimate > 0 {
            out.append("\(book.readMinutesEstimate) min")
        } else if book.totalPagesEstimate > 0 {
            out.append("\(book.totalPagesEstimate) pages")
        }
        out.append(contentsOf: book.categoryTags.prefix(2))
        if let theme = book.detectedThemes.first { out.append(theme) }
        return out
    }

    // MARK: - Read / listen

    private var quickTake: BookVariant? {
        (book.variants ?? []).first { $0.label == SummaryPackLoader.quickTakeLabel }
    }

    /// The variant the main button opens.
    private var primaryVariant: BookVariant? {
        readsQuickTake ? (quickTake ?? book.originalVariant) : book.originalVariant
    }

    /// Reading time of whatever the main button opens. Zero for imported
    /// books, which carry no reading-time estimate.
    private var selectedMinutes: Int {
        guard book.isSummaryEdition else { return 0 }
        return readsQuickTake ? Self.quickTakeMinutes : book.readMinutesEstimate
    }

    private static let quickTakeMinutes = 3

    private var minutesLeft: Int {
        Int((Double(selectedMinutes) * (1 - originalProgress)).rounded(.up))
    }

    private var hasStarted: Bool { originalProgress > 0.005 }
    private var hasFinished: Bool { originalProgress > 0.995 }

    private var actionRow: some View {
        HStack(spacing: Theme.Spacing.s) {
            Button {
                if let v = primaryVariant { route = .reader(v.id, .read) }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "play.fill").font(.system(.footnote, weight: .bold))
                    Text(primaryLabel)
                        .font(.system(.headline, weight: .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .padding(.horizontal, Theme.Spacing.m)
                .foregroundStyle(Theme.Palette.appBackground)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(Theme.Palette.accent, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            .buttonStyle(.plain)

            if book.format != .pdf {
                Button {
                    if let v = primaryVariant { route = .reader(v.id, .listen) }
                } label: {
                    Image(systemName: "headphones")
                        .font(.system(.title3, weight: .semibold))
                        .foregroundStyle(Theme.Palette.textPrimary)
                        .frame(width: 56, height: 56)
                        .tintedGlass(tint, cornerRadius: 20, strength: 0.22)
                        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Listen")
            }
        }
    }

    private var primaryLabel: String {
        if hasFinished { return "Read again" + (selectedMinutes > 0 ? " · \(selectedMinutes) min" : "") }
        if hasStarted {
            return minutesLeft > 0
                ? "Continue reading · \(minutesLeft) min left"
                : "Continue reading · \(Int(originalProgress * 100))%"
        }
        return selectedMinutes > 0 ? "Start reading · \(selectedMinutes) min" : "Start reading"
    }

    private var lengthPicker: some View {
        Picker("Length", selection: $readsQuickTake) {
            Text("Quick take · \(Self.quickTakeMinutes) min").tag(true)
            Text("Full summary · \(book.readMinutesEstimate) min").tag(false)
        }
        .pickerStyle(.segmented)
        .controlSize(.large)
    }

    // MARK: - Three ways through the book

    /// Word count of whatever the main button opens; the Listen and Speed
    /// times are worked out from it, so they are estimates.
    private var selectedWords: Int {
        if book.isSummaryEdition, readsQuickTake { return Self.quickTakeMinutes * 230 }
        return max(book.totalWordsEstimate, book.readMinutesEstimate * 230)
    }

    private var statTiles: some View {
        let words = selectedWords
        return HStack(alignment: .top, spacing: Theme.Spacing.s) {
            statTile("Read", value: readValue, note: readNote,
                     progress: hasStarted ? originalProgress : nil, mode: .read)
            if book.format != .pdf, words > 0 {
                statTile("Listen", value: Self.duration(words: words, perMinute: 160),
                         note: "Read aloud", progress: nil, mode: .listen)
                statTile("Speed", value: Self.duration(words: words, perMinute: 350),
                         note: "At 350 wpm", progress: nil, mode: .speed)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Before the first page there is no percentage worth showing, so the
    /// tile leads with the length instead.
    private var readValue: String {
        if hasFinished { return "Done" }
        if hasStarted { return "\(Int(originalProgress * 100))%" }
        if selectedMinutes > 0 { return "\(selectedMinutes) min" }
        if book.totalPagesEstimate > 0 { return "\(book.totalPagesEstimate) pages" }
        return "New"
    }

    private var readNote: String {
        if hasFinished { return "Finished" }
        if hasStarted {
            if minutesLeft > 0 { return "\(minutesLeft) min left" }
            return book.totalPagesEstimate > 0 ? "of \(book.totalPagesEstimate) pages" : "In progress"
        }
        return "Not started"
    }

    private static func duration(words: Int, perMinute: Double) -> String {
        let minutes = max(1, Int((Double(words) / perMinute).rounded()))
        if minutes < 60 { return "\(minutes) min" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h) hr" : "\(h)h \(m)m"
    }

    private func statTile(_ label: String, value: String, note: String, progress: Double?, mode: ReaderMode) -> some View {
        Button {
            if let v = primaryVariant { route = .reader(v.id, mode) }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(label).eyebrow()
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .lineLimit(1)
                Text(value)
                    .font(.system(.title3, weight: .bold))
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(note)
                    .font(.system(.caption))
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let progress {
                    ProgressView(value: min(1, max(0, progress)))
                        .tint(Theme.Palette.textPrimary)
                        .padding(.top, 5)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
            .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the book in \(label) mode")
    }

    // MARK: - Remixes

    private var remixes: [BookVariant] {
        (book.variants ?? [])
            .filter(RemixesView.isRemix)
            .sorted { $0.generatedAt > $1.generatedAt }
    }

    private var remixSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text(remixes.isEmpty ? "Make it yours" : "Your remixes").eyebrow()
                .foregroundStyle(Theme.Palette.textSecondary)
                .padding(.leading, 4)
            VStack(spacing: 0) {
                ForEach(remixes, id: \.id) { variant in
                    Button { route = .reader(variant.id, .read) } label: {
                        row(title: variant.label.isEmpty ? variant.kind.displayName : variant.label,
                            subtitle: metadataLine(for: variant),
                            systemImage: "text.book.closed")
                    }
                    .buttonStyle(.plain)
                    Divider().padding(.leading, 68)
                }
                Button {
                    if let original = book.originalVariant { route = .transform(original.id) }
                } label: {
                    row(title: "Remix this book",
                        subtitle: "Shorter, longer, another voice, or leave themes out",
                        systemImage: "wand.and.stars")
                }
                .buttonStyle(.plain)
            }
            .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
    }

    private func row(title: String, subtitle: String, systemImage: String) -> some View {
        HStack(spacing: Theme.Spacing.m) {
            Image(systemName: systemImage)
                .font(.system(.body, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 36, height: 36)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(.body, weight: .semibold))
                    .foregroundStyle(Theme.Palette.textPrimary)
                Text(subtitle)
                    .font(.system(.footnote))
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(.footnote, weight: .semibold))
                .foregroundStyle(Theme.Palette.textSecondary.opacity(0.6))
        }
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.vertical, 14)
        .contentShape(Rectangle())
    }

    private func metadataLine(for v: BookVariant) -> String {
        var parts: [String] = []
        if v.targetPages > 0 { parts.append("\(v.targetPages) pages") }
        if !v.modelUsed.isEmpty {
            parts.append(LLMModel(rawValue: v.modelUsed)?.displayName ?? v.modelUsed)
        }
        parts.append(v.generatedAt.formatted(.relative(presentation: .named)))
        return parts.joined(separator: " · ")
    }

    // MARK: - Attribution (summary editions)

    private var attributionFooter: some View {
        Label {
            Text(book.sourceAttribution.isEmpty
                 ? "An independent summary. Not affiliated with the author or publisher."
                 : book.sourceAttribution)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "info.circle")
        }
        .font(.system(.caption))
        .foregroundStyle(Theme.Palette.textSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }

    // MARK: - Helpers

    private func currentProgress(for variant: BookVariant) -> Double {
        let bookID = book.id
        let variantID = variant.id
        let descriptor = FetchDescriptor<ReadingProgress>(
            predicate: #Predicate { $0.book?.id == bookID && $0.variantID == variantID }
        )
        return (try? modelContext.fetch(descriptor).first?.percent) ?? 0
    }
}
