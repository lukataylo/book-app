import SwiftUI
import SwiftData

struct RootTabView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var selection: Tab = .library

    enum Tab: Hashable { case library, remixes, settings, search }

    var body: some View {
        TabView(selection: $selection) {
            SwiftUI.Tab("Summaries", systemImage: "books.vertical.fill", value: Tab.library) {
                LibraryView()
            }
            SwiftUI.Tab("Remixes", systemImage: "wand.and.stars", value: Tab.remixes) {
                RemixesView(onBrowse: { selection = .library })
            }
            SwiftUI.Tab("Settings", systemImage: "gearshape.fill", value: Tab.settings) {
                SettingsView()
            }
            // The search role gives search its own button beside the bar.
            SwiftUI.Tab(value: Tab.search, role: .search) {
                SearchView()
            }
        }
        .task {
            // Summary catalog ("The Big Ideas in …") — per-slug idempotent,
            // so packs added in an update are seeded on next launch.
            await SummaryPackLoader.runIfNeeded(modelContext: modelContext)
            // Move legacy in-row blobs (Book.coverData,
            // BookVariant.contentText) onto disk. Idempotent, gated by
            // its own UserDefaults flag.
            BlobMigration.runIfNeeded(modelContext: modelContext)
            #if DEBUG
            // Dev convenience: any EPUB / PDF dropped into the simulator's
            // Documents/_seed/ folder gets imported on next launch.
            await DevSeed.runIfNeeded(modelContext: modelContext)
            #endif
        }
    }
}

#Preview {
    if let container = try? ModelContainer.bookAppPreview() {
        RootTabView().modelContainer(container)
    } else {
        Text("Preview container failed to load.")
    }
}
