import SwiftUI

/// One category of books standing in a coloured glass tray. The tray sits
/// in front of the lower part of the covers, so they show through the
/// tinted glass as the row scrolls; the tray's base carries the category
/// name and count and opens the full category.
struct GlassShelf: View {
    let title: String
    let books: [Book]
    let tint: Color
    var progressMap: [UUID: Double] = [:]
    let onSelect: (Book) -> Void
    var onLongPress: ((Book, BookCardAction) -> Void)?
    var onSeeAll: (() -> Void)?

    /// Three covers and the edge of a fourth fit a phone's width, so the
    /// row reads as scrollable.
    private let coverWidth: CGFloat = 104
    /// How far the glass rises over the bottom of the covers.
    private let overlap: CGFloat = 28
    @ScaledMetric(relativeTo: .caption) private var labelHeight: CGFloat = 44

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .bottom, spacing: 12) {
                    ForEach(books) { book in
                        Button { onSelect(book) } label: {
                            BookCardView(book: book, width: coverWidth, showsTitle: false,
                                         progress: progressMap[book.id] ?? 0)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if let onLongPress {
                                Button { onLongPress(book, .edit) } label: {
                                    Label("Edit metadata", systemImage: "pencil")
                                }
                                Button(role: .destructive) { onLongPress(book, .delete) } label: {
                                    Label("Delete book", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, Theme.Spacing.m + 12)
                .padding(.top, 12)                       // room for the cover shadow
                .padding(.bottom, labelHeight + 6)       // covers stand just above the label
            }

            tray
        }
    }

    private var tray: some View {
        ZStack(alignment: .bottom) {
            // The glass itself never takes touches — covers behind its
            // upper part stay tappable.
            Color.clear
                .frame(height: overlap + labelHeight)
                .frame(maxWidth: .infinity)
                .tintedGlass(tint, cornerRadius: 24, strength: 0.42)
                .overlay(alignment: .bottom) {
                    // Saturated lip along the base of the tray.
                    Capsule().fill(tint).frame(height: 3).padding(.horizontal, 26)
                }
                .allowsHitTesting(false)

            Button { onSeeAll?() } label: {
                HStack(spacing: 6) {
                    Text(title).eyebrow()
                        .lineLimit(1)
                    Spacer()
                    Text("\(books.count)")
                        .font(.system(.footnote, weight: .bold))
                        .monospacedDigit()
                    Image(systemName: "chevron.right")
                        .font(.system(.caption2, weight: .bold))
                }
                .foregroundStyle(Theme.Palette.textPrimary)
                .padding(.horizontal, 22)
                .frame(height: labelHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(onSeeAll == nil)
            .accessibilityLabel("\(title), \(books.count) books")
            .accessibilityHint("Shows the whole shelf")
        }
        .padding(.horizontal, Theme.Spacing.m)
    }
}

/// Every book in one category, as a grid.
struct CategoryShelfView: View {
    let title: String
    let books: [Book]
    var progressMap: [UUID: Double] = [:]

    var body: some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 104), spacing: Theme.Spacing.m, alignment: .top)],
                alignment: .leading,
                spacing: Theme.Spacing.l
            ) {
                ForEach(books) { book in
                    NavigationLink(value: book) {
                        BookCardView(book: book, width: 104, progress: progressMap[book.id] ?? 0)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(Theme.Spacing.l)
        }
        .background(Theme.Palette.appBackground.ignoresSafeArea())
        .navigationTitle(title)
    }
}

/// Actions offered from a long-press on a book.
enum BookCardAction { case edit, delete }
