import SwiftUI
import SwiftData

/// Search tab — titles, authors, categories and themes across the whole
/// library. With nothing typed it offers the shelves to browse.
struct SearchView: View {
    @Query(sort: \Book.title) private var books: [Book]
    @State private var query = ""
    @State private var openCategory: String?

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let groups = LibraryView.buildCategoryGroups(books)

        NavigationStack {
            ScrollView {
                if q.isEmpty {
                    browse(groups)
                } else {
                    results(Self.matches(q, in: books), query: query)
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .background(Theme.Palette.appBackground.ignoresSafeArea())
            .navigationTitle("Search")
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Books, authors, themes")
            .navigationDestination(for: Book.self) { book in
                BookDetailView(book: book)
            }
            .navigationDestination(item: $openCategory) { category in
                CategoryShelfView(title: category, books: groups.first(where: { $0.0 == category })?.1 ?? [])
            }
        }
    }

    static func matches(_ q: String, in books: [Book]) -> [Book] {
        books.filter {
            $0.title.lowercased().contains(q)
            || $0.author.lowercased().contains(q)
            || $0.detectedThemes.contains(where: { $0.lowercased().contains(q) })
            || $0.categoryTags.contains(where: { $0.lowercased().contains(q) })
        }
    }

    private func browse(_ groups: [(String, [Book])]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text("Browse shelves").eyebrow()
                .foregroundStyle(Theme.Palette.textSecondary)
                .padding(.horizontal, Theme.Spacing.xs)
            ForEach(groups, id: \.0) { (category, list) in
                Button { openCategory = category } label: {
                    HStack {
                        Text(category)
                            .font(.system(.headline, weight: .bold))
                        Spacer()
                        Text("\(list.count)")
                            .font(.system(.subheadline, weight: .semibold))
                            .monospacedDigit()
                        Image(systemName: "chevron.right")
                            .font(.system(.caption, weight: .bold))
                    }
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .padding(.horizontal, Theme.Spacing.l)
                    .padding(.vertical, Theme.Spacing.m + 2)
                    .tintedGlass(LibraryView.tint(for: category), cornerRadius: 22)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(Theme.Spacing.m)
    }

    @ViewBuilder
    private func results(_ matches: [Book], query: String) -> some View {
        if matches.isEmpty {
            ContentUnavailableView.search(text: query)
                .padding(.top, Theme.Spacing.xxl)
        } else {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 104), spacing: Theme.Spacing.m)],
                alignment: .leading,
                spacing: Theme.Spacing.l
            ) {
                ForEach(matches) { book in
                    NavigationLink(value: book) {
                        BookCardView(book: book, width: 104)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(Theme.Spacing.l)
        }
    }
}
