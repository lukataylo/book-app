import SwiftUI
import SwiftData

/// Remixes — every version the reader has made of a book: shorter, longer,
/// in another voice, or with themes left out. Newest first.
struct RemixesView: View {
    /// Switches to the Summaries tab (from the empty state).
    var onBrowse: () -> Void = {}

    @Environment(\.modelContext) private var modelContext
    @Query(sort: \BookVariant.generatedAt, order: .reverse) private var variants: [BookVariant]
    @Query(sort: \Book.title) private var books: [Book]

    @State private var openVariant: BookVariant?
    @State private var remixSource: Book?
    @State private var pickingBook = false
    @State private var deleteCandidate: BookVariant?

    /// A remix is anything the reader generated — not the shipped summary
    /// and not its bundled quick take.
    static func isRemix(_ variant: BookVariant) -> Bool {
        variant.kind != .original
            && variant.label != SummaryPackLoader.quickTakeLabel
            && variant.book != nil
    }

    var body: some View {
        let remixes = variants.filter(Self.isRemix)

        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.Spacing.m) {
                    ScreenHeader(
                        eyebrow: Self.countLine(previewItems.isEmpty ? remixes.count : previewItems.count),
                        title: "Remixes"
                    ) {
                        GlassCircleButton(systemImage: "plus", label: "New remix") { pickingBook = true }
                    }
                    .padding(.bottom, Theme.Spacing.xs)

                    if !previewItems.isEmpty {
                        ForEach(previewItems) { item in
                            RemixRow(item: item).padding(.horizontal, Theme.Spacing.m)
                        }
                    } else if remixes.isEmpty {
                        emptyState
                    } else {
                        ForEach(remixes) { variant in
                            if let book = variant.book {
                                Button { openVariant = variant } label: {
                                    RemixRow(item: .init(variant: variant, book: book))
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button(role: .destructive) { deleteCandidate = variant } label: {
                                        Label("Delete remix", systemImage: "trash")
                                    }
                                }
                                .padding(.horizontal, Theme.Spacing.m)
                            }
                        }
                    }
                }
                .padding(.top, Theme.Spacing.xs)
                .padding(.bottom, Theme.Spacing.xxl)
            }
            .background(Theme.Palette.appBackground.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $pickingBook) {
                RemixBookPicker(books: books.filter { $0.originalVariant != nil }) { book in
                    pickingBook = false
                    remixSource = book
                }
            }
            .navigationDestination(item: $openVariant) { variant in
                if let book = variant.book {
                    ReaderView(book: book, variant: variant)
                }
            }
            .navigationDestination(item: $remixSource) { book in
                if let original = book.originalVariant {
                    TransformationStudioView(book: book, sourceVariant: original)
                }
            }
            .alert("Delete this remix?", isPresented: Binding(
                get: { deleteCandidate != nil },
                set: { if !$0 { deleteCandidate = nil } }
            )) {
                Button("Delete", role: .destructive) {
                    if let variant = deleteCandidate { delete(variant) }
                    deleteCandidate = nil
                }
                Button("Cancel", role: .cancel) { deleteCandidate = nil }
            } message: {
                Text("The original summary stays in your library.")
            }
        }
    }

    static func countLine(_ count: Int) -> String {
        count == 0 ? "Make it yours" : "\(count) \(count == 1 ? "remix" : "remixes")"
    }

    /// Sample rows for screenshots and design review (`-previewRemixes`);
    /// nothing is written to the store.
    private var previewItems: [RemixItem] {
        #if DEBUG
        guard CommandLine.arguments.contains("-previewRemixes") else { return [] }
        let pool = books.filter(\.isSummaryEdition)
        let samples: [(String, String)] = [
            ("Shorter", "5 pages · today"),
            ("New voice", "In the style of a bedtime story · yesterday"),
            ("Themes left out", "Without office politics, hiring · 3 days ago"),
            ("Longer", "40 pages · last week"),
            ("New voice", "In the style of a football commentator · last week")
        ]
        return samples.enumerated().compactMap { index, sample in
            guard index * 7 + 3 < pool.count else { return nil }
            return RemixItem(id: UUID(), book: pool[index * 7 + 3], kind: sample.0, detail: sample.1)
        }
        #else
        return []
        #endif
    }

    /// Three covers to stand on the empty card — the designs' own trio
    /// when the catalog has them.
    private var showcase: [Book] {
        let pool = books.filter(\.isSummaryEdition)
        let wanted = ["Deep Work", "Atomic Habits", "Thinking, Fast and Slow"]
        let picked = wanted.compactMap { name in pool.first { BookDetailView.shortTitle($0) == name } }
        return picked.count == 3 ? picked : Array(pool.prefix(3))
    }

    private var emptyState: some View {
        let covers = showcase
        return VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            ZStack(alignment: .topTrailing) {
                VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                    Image(systemName: "wand.and.stars")
                        .font(.system(.title, weight: .semibold))
                        .foregroundStyle(Theme.Palette.textPrimary)
                        .frame(height: 64, alignment: .topLeading)
                        .accessibilityHidden(true)
                    Text("Nothing remixed yet")
                        .font(.system(.title2, weight: .heavy))
                        .tracking(-0.3)
                        .foregroundStyle(Theme.Palette.textPrimary)
                    Text("Take any summary and make it shorter, longer, in another voice, or without the themes you don't care about. Your versions collect here.")
                        .font(.system(.subheadline))
                        .foregroundStyle(Theme.Palette.textPrimary.opacity(0.72))
                        .fixedSize(horizontal: false, vertical: true)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: Theme.Spacing.m) { emptyActions }
                        VStack(alignment: .leading, spacing: Theme.Spacing.s) { emptyActions }
                    }
                    .padding(.top, Theme.Spacing.xs)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Theme.Spacing.l)
                .tintedGlass(Color(hex: "7C4DFF"), cornerRadius: 28, strength: 0.3)

                if covers.count == 3 {
                    coverFan(covers)
                        .padding(.trailing, Theme.Spacing.l)
                        .offset(y: -34)                   // the covers rise above the glass
                        .accessibilityHidden(true)
                }
            }
            .padding(.top, 34)

            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                Text("Ways to remix").eyebrow()
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .padding(.horizontal, Theme.Spacing.xs)
                VStack(spacing: 0) {
                    ForEach(Array(Self.recipes.enumerated()), id: \.offset) { index, recipe in
                        Button { pickingBook = true } label: {
                            HStack(spacing: Theme.Spacing.m) {
                                Image(systemName: recipe.symbol)
                                    .font(.system(.body, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 36, height: 36)
                                    .background(recipe.tint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(recipe.title)
                                        .font(.system(.body, weight: .semibold))
                                        .foregroundStyle(Theme.Palette.textPrimary)
                                    Text(recipe.detail)
                                        .font(.system(.footnote))
                                        .foregroundStyle(Theme.Palette.textSecondary)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right")
                                    .font(.system(.footnote, weight: .semibold))
                                    .foregroundStyle(Theme.Palette.textSecondary.opacity(0.6))
                            }
                            .padding(.horizontal, Theme.Spacing.m)
                            .padding(.vertical, Theme.Spacing.s)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                        .accessibilityHint("Choose a book to remix")
                        if index < Self.recipes.count - 1 {
                            Divider().padding(.leading, Theme.Spacing.m + 36 + Theme.Spacing.m)
                        }
                    }
                }
                .padding(.vertical, Theme.Spacing.xxs)
                .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            }
        }
        .padding(.horizontal, Theme.Spacing.m)
    }

    @ViewBuilder
    private var emptyActions: some View {
        Button { pickingBook = true } label: {
            Text("Remix a summary")
                .font(.system(.callout, weight: .semibold))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, Theme.Spacing.l)
                .padding(.vertical, Theme.Spacing.s + 2)
                .background(Theme.Palette.accent, in: Capsule())
                .foregroundStyle(Theme.Palette.appBackground)
        }
        .buttonStyle(.plain)
        Button("Browse summaries", action: onBrowse)
            .font(.system(.callout, weight: .semibold))
            .foregroundStyle(Theme.Palette.textPrimary)
            .lineLimit(1)
            .fixedSize()
    }

    private func coverFan(_ covers: [Book]) -> some View {
        HStack(spacing: -12) {
            ForEach(Array(covers.enumerated()), id: \.offset) { index, book in
                BookCardView(book: book, width: 66, showsTitle: false)
                    .rotationEffect(.degrees(Double(index - 1) * 9), anchor: .bottom)
                    .offset(y: index == 1 ? -8 : 0)
                    .zIndex(index == 1 ? 1 : 0)
            }
        }
    }

    private struct Recipe {
        let title: String
        let detail: String
        let symbol: String
        let tint: Color
    }

    private static let recipes: [Recipe] = [
        .init(title: "Shorter", detail: "Only the essentials, in a few minutes", symbol: "arrow.down.right.and.arrow.up.left", tint: Color(hex: "2447C2")),
        .init(title: "Longer", detail: "More depth, more examples", symbol: "arrow.up.left.and.arrow.down.right", tint: Color(hex: "0B7F58")),
        .init(title: "New voice", detail: "Retold in a style you choose", symbol: "quote.bubble.fill", tint: Color(hex: "6B3FC9")),
        .init(title: "Leave themes out", detail: "Skip the parts you don't care about", symbol: "scissors", tint: Color(hex: "C92A21"))
    ]

    private func delete(_ variant: BookVariant) {
        let textURL = variant.book.map { BookStore.shared.variantTextURL(bookID: $0.id, variantID: variant.id) }
        modelContext.delete(variant)
        try? modelContext.save()
        if let textURL {
            Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: textURL) }
        }
    }
}

/// What a remix row shows.
struct RemixItem: Identifiable {
    let id: UUID
    let book: Book
    let kind: String
    let detail: String

    init(id: UUID, book: Book, kind: String, detail: String) {
        self.id = id
        self.book = book
        self.kind = kind
        self.detail = detail
    }

    @MainActor
    init(variant: BookVariant, book: Book) {
        self.init(id: variant.id, book: book,
                  kind: RemixRow.kindLabel(variant), detail: RemixRow.detailLine(variant))
    }
}

/// One remix: the book's cover, what was done to it, and when.
struct RemixRow: View {
    let item: RemixItem

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            BookCardView(book: item.book, width: 58, showsTitle: false)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.kind).eyebrow()
                    .foregroundStyle(Theme.Palette.textPrimary.opacity(0.6))
                Text(BookDetailView.shortTitle(item.book))
                    .font(.system(.headline, weight: .bold))
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .lineLimit(2)
                Text(item.detail)
                    .font(.system(.footnote))
                    .foregroundStyle(Theme.Palette.textPrimary.opacity(0.66))
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(.caption, weight: .bold))
                .foregroundStyle(Theme.Palette.textPrimary.opacity(0.5))
        }
        .padding(Theme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tintedGlass(LibraryView.tint(for: item.book.categoryTags.first ?? ""), cornerRadius: 24, strength: 0.26)
        .accessibilityElement(children: .combine)
    }

    static func kindLabel(_ variant: BookVariant) -> String {
        switch variant.kind {
        case .compressed:   return "Shorter"
        case .expanded:     return "Longer"
        case .styled:       return "New voice"
        case .themeOmitted: return "Themes left out"
        case .original:     return "Original"
        }
    }

    static func detailLine(_ variant: BookVariant) -> String {
        var parts: [String] = []
        switch variant.kind {
        case .styled where !variant.styleReference.isEmpty:
            parts.append("In the style of \(variant.styleReference)")
        case .themeOmitted where !variant.omittedThemes.isEmpty:
            parts.append("Without \(variant.omittedThemes.joined(separator: ", "))")
        case .compressed, .expanded:
            if variant.targetPages > 0 { parts.append("\(variant.targetPages) pages") }
        default: break
        }
        parts.append(variant.generatedAt.formatted(.relative(presentation: .named)))
        return parts.joined(separator: " · ")
    }
}

/// Sheet for choosing which book to remix.
private struct RemixBookPicker: View {
    let books: [Book]
    let onPick: (Book) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let shown = q.isEmpty ? books : books.filter {
            $0.title.lowercased().contains(q) || $0.author.lowercased().contains(q)
        }
        NavigationStack {
            List(shown) { book in
                Button { onPick(book) } label: {
                    HStack(spacing: Theme.Spacing.m) {
                        BookCardView(book: book, width: 36, showsTitle: false)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(BookDetailView.shortTitle(book))
                                .font(.system(.body, weight: .semibold))
                                .foregroundStyle(Theme.Palette.textPrimary)
                            Text(book.author)
                                .font(.system(.footnote))
                                .foregroundStyle(Theme.Palette.textSecondary)
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: "Find a book")
            .navigationTitle("Remix which book?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}
