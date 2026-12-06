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
                actionRow
                if quickTake != nil { lengthPicker }
                statTiles
                remixSection
                if book.isSummaryEdition, !book.sourceAttribution.isEmpty {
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
        .task {
            if let original = book.originalVariant {
                originalProgress = currentProgress(for: original)
            }
        }
    }

    // MARK: - Hero

    private var hero: some View {
        BookCoverView(book: book)
            .frame(width: 176, height: 264)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .shadow(color: .black.opacity(0.28), radius: 22, x: 0, y: 16)
            .frame(maxWidth: .infinity)
            .padding(.top, Theme.Spacing.s)
            .padding(.bottom, Theme.Spacing.m)
            .background {
                // A soft wash of the shelf colour behind the cover.
                Circle()
                    .fill(tint.opacity(0.28))
                    .frame(width: 300, height: 300)
                    .blur(radius: 70)
            }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Self.shortTitle(book))
                    .font(.system(.largeTitle, design: .serif, weight: .bold))
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(book.isSummaryEdition
                     ? "The big ideas in the book by \(book.author)"
                     : book.author)
                    .font(.system(.body))
                    .foregroundStyle(Theme.Palette.textSecondary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(chips, id: \.self) { chip in
                        Text(chip).eyebrow()
                            .foregroundStyle(Theme.Palette.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(Theme.Palette.divider, lineWidth: 1)
                            )
                    }
                }
            }
            if book.isSummaryEdition {
                Label("Independent summary · not affiliated with the author or publisher", systemImage: "info.circle")
                    .font(.system(.caption2, weight: .medium))
                    .foregroundStyle(Theme.Palette.textSecondary)
            }
        }
    }

    private var chips: [String] {
        var out: [String] = []
        if book.isSummaryEdition, book.readMinutesEstimate > 0 {
            out.append("\(book.readMinutesEstimate) min")
        } else if book.totalPagesEstimate > 0 {
            out.append("\(book.totalPagesEstimate) pages")
        }
        out.append(contentsOf: book.categoryTags.prefix(2))
        out.append(contentsOf: book.detectedThemes.prefix(2))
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

    private var minutesLeft: Int {
        Int((Double(book.readMinutesEstimate) * (1 - originalProgress)).rounded(.up))
    }

    private var actionRow: some View {
        HStack(spacing: Theme.Spacing.s) {
            Button {
                if let v = primaryVariant { route = .reader(v.id, .read) }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "play.fill").font(.system(.footnote, weight: .bold))
                    Text(primaryLabel).font(.system(.headline, weight: .bold))
                }
                .foregroundStyle(Theme.Palette.appBackground)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(Theme.Palette.accent, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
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
                        .tintedGlass(tint, cornerRadius: 18)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Listen")
            }
        }
    }

    private var primaryLabel: String {
        if readsQuickTake { return "Start reading · 3 min" }
        if originalProgress > 0.005 {
            return minutesLeft > 0 && book.isSummaryEdition
                ? "Continue reading · \(minutesLeft) min left"
                : "Continue reading · \(Int(originalProgress * 100))%"
        }
        return book.isSummaryEdition && book.readMinutesEstimate > 0
            ? "Start reading · \(book.readMinutesEstimate) min"
            : "Start reading"
    }

    private var lengthPicker: some View {
        Picker("Length", selection: $readsQuickTake) {
            Text("Quick take · 3 min").tag(true)
            Text("Full summary · \(book.readMinutesEstimate) min").tag(false)
        }
        .pickerStyle(.segmented)
    }

    // MARK: - Three ways through the book

    private var statTiles: some View {
        let words = max(book.totalWordsEstimate, book.readMinutesEstimate * 230)
        let listenMinutes = max(1, Int((Double(words) / 160).rounded()))
        let speedMinutes = max(1, Int((Double(words) / 350).rounded()))
        return HStack(spacing: Theme.Spacing.s) {
            statTile("Read", value: "\(Int(originalProgress * 100))%",
                     note: originalProgress > 0.005 && book.isSummaryEdition ? "\(minutesLeft) min left" : "Not started",
                     progress: originalProgress, mode: .read)
            if book.format != .pdf {
                statTile("Listen", value: "\(listenMinutes) min", note: "Narrated aloud", progress: nil, mode: .listen)
                statTile("Speed", value: "\(speedMinutes) min", note: "At 350 wpm", progress: nil, mode: .speed)
            }
        }
    }

    private func statTile(_ label: String, value: String, note: String, progress: Double?, mode: ReaderMode) -> some View {
        Button {
            if let v = primaryVariant { route = .reader(v.id, mode) }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(label).eyebrow()
                    .foregroundStyle(Theme.Palette.textSecondary)
                Text(value)
                    .font(.system(.title3, weight: .bold))
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(note)
                    .font(.system(.caption))
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if let progress {
                    ProgressView(value: min(1, max(0, progress)))
                        .tint(Theme.Palette.textPrimary)
                        .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
            .padding(Theme.Spacing.s + 2)
            .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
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
            Text("Remixes").eyebrow()
                .foregroundStyle(Theme.Palette.textSecondary)
            VStack(spacing: 0) {
                ForEach(remixes, id: \.id) { variant in
                    Button { route = .reader(variant.id, .read) } label: {
                        row(title: variant.label.isEmpty ? variant.kind.displayName : variant.label,
                            subtitle: metadataLine(for: variant))
                    }
                    .buttonStyle(.plain)
                    Divider().padding(.leading, Theme.Spacing.m)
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
            .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private func row(title: String, subtitle: String, systemImage: String? = nil) -> some View {
        HStack(spacing: Theme.Spacing.m) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(.body, weight: .semibold))
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .frame(width: 28)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(.body, weight: .semibold))
                    .foregroundStyle(Theme.Palette.textPrimary)
                Text(subtitle)
                    .font(.system(.footnote))
                    .foregroundStyle(Theme.Palette.textSecondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(.caption, weight: .bold))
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
        Text(book.sourceAttribution)
            .font(.system(.caption2))
            .foregroundStyle(Theme.Palette.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.Spacing.m)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.m, style: .continuous)
                    .stroke(Theme.Palette.divider, lineWidth: 0.5)
            )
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

    private func formatWords(_ count: Int) -> String {
        if count >= 1_000_000 { return "\(count / 1_000_000)M words" }
        if count >= 1_000 { return "\(count / 1_000)k words" }
        return "\(count) words"
    }
}
