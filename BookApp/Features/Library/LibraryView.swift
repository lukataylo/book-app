import SwiftUI
import SwiftData

/// Summaries — the home tab. A continue card, then one coloured glass
/// shelf per category. Search lives in its own tab.
struct LibraryView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Book.lastOpenedAt, order: .reverse) private var books: [Book]
    @Query(sort: \ReadingProgress.updatedAt, order: .reverse) private var allProgress: [ReadingProgress]

    @State private var presentingPicker = false
    @State private var selectedBook: Book?
    @State private var resumeBook: Book?
    @State private var openCategory: String?
    @State private var importErrorMessage: String?
    @State private var deleteCandidate: Book?
    @State private var editingBook: Book?

    /// Shelf name for books the user imported themselves.
    static let importsShelf = "Your books"

    var body: some View {
        // Derived collections are computed once per body pass.
        let progress = Self.buildProgressMap(allProgress)
        let groups = Self.buildCategoryGroups(books)
        let resume = Self.firstResumeCandidate(allProgress)

        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                    ScreenHeader(eyebrow: Self.countLine(books: books, shelves: groups.count), title: "Summaries") {
                        GlassCircleButton(systemImage: "plus", label: "Import a book") { presentingPicker = true }
                    }
                    if books.isEmpty {
                        emptyState
                    } else {
                        if let resume {
                            continueCard(book: resume.book, percent: resume.percent)
                                .padding(.horizontal, Theme.Spacing.m)
                        }
                        ForEach(groups, id: \.0) { (category, list) in
                            GlassShelf(
                                title: category,
                                books: list,
                                tint: Self.tint(for: category),
                                progressMap: progress,
                                onSelect: { selectedBook = $0 },
                                onLongPress: { book, action in handleCardAction(book: book, action: action) },
                                onSeeAll: { openCategory = category }
                            )
                        }
                    }
                }
                .padding(.top, Theme.Spacing.xs)
                .padding(.bottom, Theme.Spacing.xxl)
            }
            .background(Theme.Palette.appBackground.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $presentingPicker) {
                DocumentPickerView { urls in
                    Task { await importPicked(urls) }
                }
            }
            .navigationDestination(item: $selectedBook) { book in
                BookDetailView(book: book)
            }
            .navigationDestination(for: Book.self) { book in
                BookDetailView(book: book)
            }
            .navigationDestination(item: $openCategory) { category in
                CategoryShelfView(
                    title: category,
                    books: groups.first(where: { $0.0 == category })?.1 ?? [],
                    progressMap: progress
                )
            }
            // One-tap resume: the continue card opens the reader directly.
            .navigationDestination(item: $resumeBook) { book in
                if let original = book.originalVariant {
                    if book.format == .pdf {
                        PDFReaderView(book: book, variant: original)
                    } else {
                        ReaderView(book: book, variant: original)
                    }
                }
            }
            .alert("Couldn't import", isPresented: Binding(
                get: { importErrorMessage != nil },
                set: { if !$0 { importErrorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(importErrorMessage ?? "")
            }
            .alert("Delete this book?", isPresented: Binding(
                get: { deleteCandidate != nil },
                set: { if !$0 { deleteCandidate = nil } }
            )) {
                Button("Delete", role: .destructive) {
                    if let b = deleteCandidate { performDelete(b) }
                    deleteCandidate = nil
                }
                Button("Cancel", role: .cancel) { deleteCandidate = nil }
            } message: {
                Text("\(deleteCandidate?.title ?? "This book") and its versions and highlights will be removed from this device.")
            }
            .sheet(item: $editingBook) { book in
                EditBookMetadataSheet(book: book)
                    .presentationDetents([.medium, .large])
            }
        }
    }

    // MARK: - Derived data

    private struct ContinueCandidate {
        let book: Book
        let percent: Double
        let updatedAt: Date
    }

    private static func buildProgressMap(_ all: [ReadingProgress]) -> [UUID: Double] {
        var map: [UUID: Double] = [:]
        for p in all {
            guard let bookID = p.book?.id else { continue }
            map[bookID] = max(map[bookID] ?? 0, p.percent)
        }
        return map
    }

    /// Imports first (their own shelf), then categories, biggest first.
    /// Books within a shelf are in title order so shelves don't reshuffle
    /// every time one is opened.
    static func buildCategoryGroups(_ books: [Book]) -> [(String, [Book])] {
        var buckets: [String: [Book]] = [:]
        for book in books {
            let shelf = book.isSummaryEdition ? (book.categoryTags.first ?? "More ideas") : importsShelf
            buckets[shelf, default: []].append(book)
        }
        return buckets
            .map { ($0.key, $0.value.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }) }
            .sorted { a, b in
                if (a.0 == importsShelf) != (b.0 == importsShelf) { return a.0 == importsShelf }
                if a.1.count != b.1.count { return a.1.count > b.1.count }
                return a.0 < b.0
            }
    }

    static func tint(for category: String) -> Color {
        category == importsShelf ? Color(hex: "64748B") : CoverArt.glassTint(for: [category])
    }

    static func countLine(books: [Book], shelves: Int) -> String {
        let summaries = books.filter(\.isSummaryEdition).count
        let imports = books.count - summaries
        var parts = ["\(summaries) summaries"]
        if imports > 0 { parts.append("\(imports) of your own") }
        parts.append("\(shelves) \(shelves == 1 ? "shelf" : "shelves")")
        return parts.joined(separator: " · ")
    }

    private static func firstResumeCandidate(_ all: [ReadingProgress]) -> ContinueCandidate? {
        // `allProgress` already arrives sorted by updatedAt desc — so the
        // first valid hit is the most recent one. Avoids a full sort.
        for p in all {
            if let book = p.book, p.percent > 0.005 {
                return ContinueCandidate(book: book, percent: p.percent, updatedAt: p.updatedAt)
            }
        }
        return nil
    }

    // MARK: - Continue

    private static let continueCoverWidth: CGFloat = 86

    private func continueCard(book: Book, percent: Double) -> some View {
        let tint = CoverArt.glassTint(for: book.categoryTags)
        let minutesLeft = Int((Double(book.readMinutesEstimate) * (1 - percent)).rounded(.up))
        return Button { resumeBook = book } label: {
            ZStack(alignment: .bottomLeading) {
                HStack(spacing: Theme.Spacing.m) {
                    Color.clear.frame(width: Self.continueCoverWidth, height: 1)   // the cover stands here
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Continue").eyebrow()
                            .foregroundStyle(Theme.Palette.textPrimary.opacity(0.6))
                        Text(BookDetailView.shortTitle(book))
                            .font(.system(.title3, weight: .heavy))
                            .tracking(-0.3)
                            .foregroundStyle(Theme.Palette.textPrimary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text(minutesLeft > 0
                             ? "\(Int(percent * 100))% · \(minutesLeft) min left"
                             : "\(Int(percent * 100))% read")
                            .font(.system(.footnote, weight: .medium))
                            .foregroundStyle(Theme.Palette.textPrimary.opacity(0.66))
                        ProgressView(value: min(1, max(0, percent)))
                            .tint(Theme.Palette.textPrimary)
                            .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "play.fill")
                        .font(.system(.body, weight: .bold))
                        .foregroundStyle(Theme.Palette.appBackground)
                        .frame(width: 48, height: 48)
                        .background(Theme.Palette.textPrimary, in: Circle())
                }
                .padding(Theme.Spacing.m)
                .frame(minHeight: 108)
                .fixedSize(horizontal: false, vertical: true)
                .tintedGlass(tint, cornerRadius: 28, strength: 0.42)

                BookCardView(book: book, width: Self.continueCoverWidth, showsTitle: false)
                    .padding(.leading, Theme.Spacing.m)
                    .padding(.bottom, Theme.Spacing.m)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Continue \(book.title), \(Int(percent * 100)) percent read")
    }

    // MARK: - Card actions

    private func handleCardAction(book: Book, action: BookCardAction) {
        switch action {
        case .edit:   editingBook = book
        case .delete: deleteCandidate = book
        }
    }

    private func performDelete(_ book: Book) {
        // Delete the SwiftData record on the main actor (cheap), then move
        // the on-disk folder removal off the main thread — it can be slow
        // for image-heavy books and we don't want the alert dismiss to
        // hitch.
        let bookID = book.id
        modelContext.delete(book)
        try? modelContext.save()
        Task.detached(priority: .utility) {
            let folder = BookStore.shared.bookFolder(for: bookID, create: false)
            try? FileManager.default.removeItem(at: folder)
        }
    }

    // MARK: - Empty state

    private var emptyState: some View {
        VStack(spacing: Theme.Spacing.m) {
            Image(systemName: "books.vertical")
                .font(.system(.largeTitle, weight: .light))
                .foregroundStyle(Theme.Palette.textSecondary)
            Text("Setting up your shelves")
                .font(.system(.title3, weight: .bold))
                .foregroundStyle(Theme.Palette.textPrimary)
            Text("The summaries appear here in a moment. You can also import an EPUB or PDF.")
                .font(.system(.subheadline))
                .foregroundStyle(Theme.Palette.textSecondary)
                .multilineTextAlignment(.center)
            Button { presentingPicker = true } label: {
                Label("Import a book", systemImage: "square.and.arrow.down")
                    .font(.system(.callout, weight: .semibold))
                    .padding(.horizontal, Theme.Spacing.l)
                    .padding(.vertical, Theme.Spacing.s + 2)
                    .background(Theme.Palette.accent, in: Capsule())
                    .foregroundStyle(Theme.Palette.appBackground)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(Theme.Spacing.xl)
        .tintedGlass(Color(hex: "64748B"), cornerRadius: 28, strength: 0.12)
        .padding(.horizontal, Theme.Spacing.m)
    }

    @MainActor
    private func importPicked(_ urls: [URL]) async {
        guard !urls.isEmpty else { return }
        let service = ImportService(modelContext: modelContext)
        for url in urls {
            do {
                _ = try await service.importBook(from: url)
            } catch {
                importErrorMessage = error.localizedDescription
            }
        }
    }
}


#Preview {
    if let container = try? ModelContainer.bookAppPreview() {
        LibraryView().modelContainer(container)
    } else {
        Text("Preview container failed to load.")
    }
}
