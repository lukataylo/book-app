import SwiftUI

/// First-launch walkthrough. Shown by `BookAppApp` when
/// `UserDefaults["Onboarding.completed-v1"]` is false. Three swipeable panels:
/// what Shortleaf is → read / listen / speed-read → remix.
/// Dismissing the last panel writes the flag so it never appears again on
/// this device. (Restoring iCloud state on a fresh install can re-trigger
/// this — that's intentional, since a refresher is cheap.)
///
/// Text and controls use the adaptive palette so every panel is legible in
/// light and dark mode; colour comes only from the artwork — poster covers
/// and tinted glass, the same accents the shelves use.
struct OnboardingView: View {
    let onFinish: () -> Void
    @State private var page: Int = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let pages: [Panel] = [
        Panel(
            art: .shelf,
            tint: Color(hex: "FFC527"),
            title: "Big ideas in fifteen minutes",
            blurb: "Shortleaf is a shelf of original summaries of great non-fiction. Each one comes with a three-minute quick take for when you're short on time."
        ),
        Panel(
            art: .modes,
            tint: Color(hex: "2236FF"),
            title: "Read, listen or speed-read",
            blurb: "Open any summary on the page, have it read aloud by a natural voice that runs on your iPhone, or take it one word at a time when you're in a hurry."
        ),
        Panel(
            art: .remix,
            tint: Color(hex: "FF5226"),
            title: "Remix it your way",
            blurb: "Make a summary shorter or longer, retell it in another voice, or leave out themes you don't need. Remixes are made on your iPhone with Apple Intelligence, or with your own Claude API key if you allow it."
        )
    ]

    var body: some View {
        ZStack {
            Theme.Palette.appBackground.ignoresSafeArea()

            VStack(spacing: 0) {
                HStack {
                    Text("Shortleaf")
                        .font(.system(.headline, design: .serif, weight: .bold))
                        .foregroundStyle(Theme.Palette.textPrimary)
                    Spacer()
                    Button("Skip") { complete() }
                        .font(.system(.subheadline, weight: .semibold))
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .opacity(page == pages.count - 1 ? 0 : 1)
                        .disabled(page == pages.count - 1)
                }
                .padding(.horizontal, Theme.Spacing.l)
                .padding(.top, Theme.Spacing.s)

                TabView(selection: $page) {
                    ForEach(Array(pages.enumerated()), id: \.offset) { idx, panel in
                        panelView(panel)
                            .tag(idx)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(maxHeight: .infinity)

                pageIndicator
                    .padding(.bottom, Theme.Spacing.l)

                primaryButton
                    .padding(.horizontal, Theme.Spacing.l)
                    .padding(.bottom, Theme.Spacing.m)
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.45), value: page)
    }

    @ViewBuilder
    private func panelView(_ panel: Panel) -> some View {
        ViewThatFits(in: .vertical) {
            panelContent(panel, artHeight: 300)
            panelContent(panel, artHeight: 210)
            ScrollView { panelContent(panel, artHeight: 170) }
        }
    }

    private func panelContent(_ panel: Panel, artHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: Theme.Spacing.s)
            artwork(panel)
                .frame(maxWidth: .infinity)
                .frame(height: artHeight)
                .accessibilityHidden(true)
            Spacer(minLength: Theme.Spacing.l)
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                Text(panel.title)
                    .font(.system(.largeTitle, design: .serif, weight: .bold))
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(panel.blurb)
                    .font(.system(.body))
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, Theme.Spacing.l)
            .padding(.bottom, Theme.Spacing.l)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Artwork

    @ViewBuilder
    private func artwork(_ panel: Panel) -> some View {
        GeometryReader { geo in
            let h = geo.size.height
            // Everything is sized to fit inside the side margins, whatever
            // the height the panel was given.
            let w = geo.size.width - Theme.Spacing.l * 2
            ZStack {
                Ellipse()
                    .fill(panel.tint.opacity(0.26))
                    .frame(width: w * 0.8, height: h * 0.6)
                    .blur(radius: 44)
                switch panel.art {
                case .shelf: shelfArt(height: h, width: w, tint: panel.tint)
                case .modes: modesArt(height: h, width: w, tint: panel.tint)
                case .remix: remixArt(height: h, width: w, tint: panel.tint)
                }
            }
            .frame(width: geo.size.width, height: h)
        }
    }

    /// Three catalog jackets standing on a glass shelf.
    private func shelfArt(height h: CGFloat, width w: CGFloat, tint: Color) -> some View {
        // Three jackets (two at 86%), two gaps and the tray's padding.
        let coverW = min(h * 0.62 * 2 / 3, w / 3.14)
        return HStack(alignment: .bottom, spacing: coverW * 0.06) {
            cover("Deep Work", "Cal Newport", width: coverW * 0.86)
            cover("Atomic Habits", "James Clear", width: coverW)
                .zIndex(1)
            cover("Sapiens", "Yuval Noah Harari", width: coverW * 0.86)
        }
        .padding(.bottom, coverW * 0.13)
        .padding(.top, coverW * 0.16)
        .padding(.horizontal, coverW * 0.15)
        .tintedGlass(tint, cornerRadius: 28, strength: 0.30)
    }

    private func cover(_ title: String, _ author: String, width: CGFloat) -> some View {
        PosterCoverView(title: title, author: author)
            .frame(width: width, height: width * 1.5)
            .clipShape(RoundedRectangle(cornerRadius: width * 0.07, style: .continuous))
            .shadow(color: .black.opacity(0.22), radius: 10, x: 0, y: 8)
    }

    /// The three ways through a summary, as the tiles on the book page.
    private func modesArt(height h: CGFloat, width w: CGFloat, tint: Color) -> some View {
        let side = min(h * 0.36, 104, w / 3.5)
        return HStack(spacing: side * 0.16) {
            modeTile("book", "Read", side: side, tint: Color(hex: "12B76A")).offset(y: side * 0.18)
            modeTile("headphones", "Listen", side: side * 1.14, tint: tint).offset(y: -side * 0.12)
            modeTile("bolt.fill", "Speed", side: side, tint: Color(hex: "FF5226")).offset(y: side * 0.18)
        }
    }

    private func modeTile(_ symbol: String, _ label: String, side: CGFloat, tint: Color) -> some View {
        VStack(spacing: side * 0.10) {
            Image(systemName: symbol)
                .font(.system(size: side * 0.34, weight: .semibold))
            Text(label)
                .font(.system(size: side * 0.115, weight: .bold))
                .tracking(1.2)
                .textCase(.uppercase)
        }
        .foregroundStyle(Theme.Palette.textPrimary)
        .frame(width: side, height: side * 1.18)
        .tintedGlass(tint, cornerRadius: side * 0.26, strength: 0.30)
    }

    /// One jacket and the four ways to remix it.
    private func remixArt(height h: CGFloat, width w: CGFloat, tint: Color) -> some View {
        let coverW = min(h * 0.62 * 2 / 3, w * 0.36)
        let chip = coverW * 0.125
        return HStack(spacing: coverW * 0.16) {
            cover("Thinking, Fast and Slow", "Daniel Kahneman", width: coverW)
                .rotationEffect(.degrees(-4))
            VStack(alignment: .leading, spacing: chip * 0.62) {
                remixChip("Shorter", size: chip, on: true)
                remixChip("Longer", size: chip, on: false)
                remixChip("Another voice", size: chip, on: true)
                remixChip("Leave out", size: chip, on: false)
            }
        }
        .padding(.vertical, h * 0.07)
        .padding(.horizontal, coverW * 0.24)
        .tintedGlass(tint, cornerRadius: 28, strength: 0.24)
    }

    private func remixChip(_ text: String, size: CGFloat, on: Bool) -> some View {
        Text(text)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(on ? Theme.Palette.appBackground : Theme.Palette.textPrimary)
            .padding(.horizontal, size * 0.95)
            .padding(.vertical, size * 0.52)
            .background(on ? Theme.Palette.accent : Theme.Palette.surface, in: Capsule())
    }

    // MARK: - Controls

    private var pageIndicator: some View {
        HStack(spacing: 8) {
            ForEach(0..<pages.count, id: \.self) { i in
                Capsule()
                    .fill(i == page ? Theme.Palette.textPrimary : Theme.Palette.textSecondary.opacity(0.35))
                    .frame(width: i == page ? 22 : 7, height: 7)
                    .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: page)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Page \(page + 1) of \(pages.count)")
    }

    private var primaryButton: some View {
        Button {
            if page < pages.count - 1 {
                page += 1
            } else {
                complete()
            }
        } label: {
            Text(page < pages.count - 1 ? "Continue" : "Start reading")
                .font(.system(.headline, weight: .bold))
                // Inverse of the button fill so it's legible in both modes:
                // light → dark fill + light text; dark → light fill + dark text.
                .foregroundStyle(Theme.Palette.appBackground)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(Theme.Palette.accent, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func complete() {
        UserDefaults.standard.set(true, forKey: OnboardingView.completedKey)
        onFinish()
    }

    static let completedKey = "Onboarding.completed-v1"

    private enum Art { case shelf, modes, remix }

    private struct Panel {
        let art: Art
        let tint: Color
        let title: String
        let blurb: String
    }
}
