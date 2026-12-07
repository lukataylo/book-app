import SwiftUI

/// The app's glass language: frosted material surfaces with a hairline
/// stroke and a soft lift. Used for elevated, floating content — knowledge
/// cards, the continue-reading card, badges, toasts, bottom bars — while
/// flat lists stay on `Theme.Palette.surface`. No gradients anywhere.
struct GlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat = Theme.Radius.xl

    func body(content: Content) -> some View {
        content
            // Shadow lives on the background shape, not the composed view —
            // a shadow after a translucent material makes every non-opaque
            // subview (glyphs, symbols) cast its own.
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .shadow(color: .black.opacity(0.06), radius: 16, x: 0, y: 8)
            }
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Theme.Palette.divider, lineWidth: 0.5)
            )
    }
}

extension View {
    func glassCard(cornerRadius: CGFloat = Theme.Radius.xl) -> some View {
        modifier(GlassCardModifier(cornerRadius: cornerRadius))
    }
}

// MARK: - Coloured glass

extension View {
    /// Tinted glass surface — the shelf trays and feature cards. Real
    /// Liquid Glass where the system has it (it refracts whatever scrolls
    /// behind, so book covers show through the tray); a tinted material
    /// with a light rim everywhere else.
    @ViewBuilder
    func tintedGlass(_ tint: Color, cornerRadius: CGFloat = 24, strength: Double = 0.32) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(iOS 26.0, macOS 26.0, *) {
            self.glassEffect(.clear.tint(tint.opacity(strength)), in: shape)
        } else {
            self
                .background {
                    shape.fill(.ultraThinMaterial)
                        .overlay(shape.fill(tint.opacity(strength * 0.75)))
                }
                .overlay(shape.strokeBorder(.white.opacity(0.35), lineWidth: 0.75))
        }
    }

    /// Small uppercase label used above titles and on shelf trays.
    func eyebrow() -> some View {
        self.font(.system(.caption, weight: .bold))
            .tracking(1.4)
            .textCase(.uppercase)
    }
}

/// Screen heading used by the top-level tabs: a quiet count line over a
/// heavy title, with an optional round glass button level with the title.
struct ScreenHeader<Accessory: View>: View {
    let eyebrow: String
    let title: String
    @ViewBuilder var accessory: () -> Accessory

    init(eyebrow: String, title: String, @ViewBuilder accessory: @escaping () -> Accessory) {
        self.eyebrow = eyebrow
        self.title = title
        self.accessory = accessory
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: Theme.Spacing.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text(eyebrow)
                    .eyebrow()
                    .foregroundStyle(Theme.Palette.textSecondary)
                Text(title)
                    .font(.system(.largeTitle, weight: .heavy))
                    .tracking(-0.8)
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            accessory()
        }
        .padding(.leading, Theme.Spacing.l)
        .padding(.trailing, Theme.Spacing.m)
    }
}

extension ScreenHeader where Accessory == EmptyView {
    init(eyebrow: String, title: String) {
        self.init(eyebrow: eyebrow, title: title) { EmptyView() }
    }
}

/// Round glass button for a screen's one primary action (import, new
/// remix) — the system's own glass where it exists.
struct GlassCircleButton: View {
    let systemImage: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(.title3, weight: .semibold))
                .foregroundStyle(Theme.Palette.textPrimary)
                .frame(width: 48, height: 48)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .chromeGlass(in: Circle())
        .accessibilityLabel(label)
    }
}

extension View {
    /// Untinted system glass for chrome that floats over content.
    @ViewBuilder
    func chromeGlass<S: Shape>(in shape: S) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: shape)
        } else {
            self
                .background(.regularMaterial, in: shape)
                .overlay(shape.stroke(Theme.Palette.divider, lineWidth: 0.5))
        }
    }
}
