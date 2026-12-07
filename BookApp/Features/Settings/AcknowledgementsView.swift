import SwiftUI

/// Attribution + licenses. The app ships original summaries of real books and
/// three public-domain classics, plus open-source components — App Review
/// (Guideline 5.2) and the BSD licenses both expect these credited in-app.
struct AcknowledgementsView: View {
    var body: some View {
        Form {
            Section("Summary content") {
                Text("The \u{201C}Big Ideas in \u{2026}\u{201D} summaries are original works written for this app. They paraphrase the ideas of each book and are not affiliated with, authorized, or endorsed by the authors or publishers. If a summary resonates, please buy the full book; the author earned it.")
                    .font(.callout)
            }

            Section {
                license("Readium Swift Toolkit", "BSD-3-Clause")
                license("Kokoro-82M voice model (hexgrad)", "Apache-2.0")
                license("speech-swift (soniqo)", "Apache-2.0")
                license("swift-transformers (Hugging Face)", "Apache-2.0")
                license("SwiftSoup", "MIT")
                license("CryptoSwift", "Attribution")
                license("ZIPFoundation", "MIT")
                license("GCDWebServer", "BSD-3-Clause")
            } header: {
                Text("Open source")
            } footer: {
                Text("Full license texts are available in each project's repository.")
            }
        }
        .navigationTitle("Acknowledgements")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func license(_ name: String, _ license: String) -> some View {
        LabeledContent(name, value: license)
    }
}

#Preview {
    NavigationStack { AcknowledgementsView() }
}
