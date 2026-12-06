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
                        eyebrow: remixes.isEmpty ? "Make it yours" : "\(remixes.count) \(remixes.count == 1 ? "remix" : "remixes")",
                        title: "Remixes"
                    )
                    .padding(.bottom, Theme.Spacing.xs)

                    if remixes.isEmpty {
                        emptyState
                    } else {
                        ForEach(remixes) { variant in
                            if let book = variant.book {
                                Button { openVariant = variant } label: {
                                    RemixRow(variant: variant, book: book)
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
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { pickingBook = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("New remix")
                }
            }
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

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            Image(systemName: "wand.and.stars")
                .font(.system(.largeTitle, weight: .regular))
                .foregroundStyle(Theme.Palette.textPrimary)
            Text("Nothing remixed yet")
                .font(.system(.title2, weight: .bold))
                .foregroundStyle(Theme.Palette.textPrimary)
            Text("Take any summary and make it shorter, longer, in another voice, or without the themes you don't care about. Your versions collect here.")
                .font(.system(.subheadline))
                .foregroundStyle(Theme.Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Theme.Spacing.s) {
                Button { pickingBook = true } label: {
                    Text("Remix a summary")
                        .font(.system(.callout, weight: .semibold))
                        .padding(.horizontal, Theme.Spacing.l)
                        .padding(.vertical, Theme.Spacing.s + 2)
                        .background(Theme.Palette.accent, in: Capsule())
                        .foregroundStyle(Theme.Palette.appBackground)
                }
                Button("Browse summaries", action: onBrowse)
                    .font(.system(.callout, weight: .semibold))
                    .foregroundStyle(Theme.Palette.textPrimary)
            }
            .padding(.top, Theme.Spacing.xs)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Spacing.l)
        .tintedGlass(Color(hex: "6B3FC9"), cornerRadius: 28, strength: 0.22)
        .padding(.horizontal, Theme.Spacing.m)
    }

    private func delete(_ variant: BookVariant) {
        let textURL = variant.book.map { BookStore.shared.variantTextURL(bookID: $0.id, variantID: variant.id) }
        modelContext.delete(variant)
        try? modelContext.save()
        if let textURL {
            Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: textURL) }
        }
    }
}

/// One remix: the book's cover, what was done to it, and when.
private struct RemixRow: View {
    let variant: BookVariant
    let book: Book

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            BookCardView(book: book, width: 58, showsTitle: false)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(Self.kindLabel(variant)).eyebrow()
                    .foregroundStyle(Theme.Palette.textSecondary)
                Text(BookDetailView.shortTitle(book))
                    .font(.system(.headline, weight: .bold))
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .lineLimit(2)
                Text(Self.detailLine(variant))
                    .font(.system(.footnote))
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(.caption, weight: .bold))
                .foregroundStyle(Theme.Palette.textSecondary)
        }
        .padding(Theme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tintedGlass(CoverArt.tint(for: book.categoryTags), cornerRadius: 24, strength: 0.22)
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
