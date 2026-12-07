import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct ReaderSettingsSheet: View {
    /// `@Bindable` is the right wrapper for `@Observable` (`@Model`) classes
    /// — `$settings.theme` produces a `Binding<ReaderTheme>` that SwiftUI
    /// correctly observes for re-render. `@Binding` would compare class
    /// identity, miss property changes, and leave the UI stale.
    @Bindable var settings: ReaderSettings
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var persistTask: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    themeSwatches
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }

                Section {
                    Picker("Typeface", selection: $settings.font) {
                        ForEach(typefaces, id: \.self) { f in
                            // Typeface names are product names — plain
                            // `Text` so they are never translated.
                            Text(verbatim: f.pickerName).tag(f)
                        }
                    }
                    .onChange(of: settings.font) { _, _ in persist() }

                    Toggle("Use system text size", isOn: Binding(
                        get: { settings.useSystemTextSize ?? false },
                        set: { settings.useSystemTextSize = $0; persist() }
                    ))

                    if settings.useSystemTextSize != true {
                        Stepper(value: $settings.fontSize, in: 12...28, step: 1,
                                onEditingChanged: { _ in persist() }) {
                            LabeledContent("Size") {
                                Text("\(Int(settings.fontSize)) pt").monospacedDigit()
                            }
                        }
                        .onChange(of: settings.fontSize) { _, _ in persist() }
                    }
                } header: {
                    Text("Text")
                } footer: {
                    if settings.useSystemTextSize == true {
                        Text("The page follows the text size set in iOS Settings → Display & Brightness.")
                    }
                }

                Section {
                    Toggle("Bold word starts", isOn: $settings.bionicReading)
                        .onChange(of: settings.bionicReading) { _, _ in persist() }
                        .accessibilityIdentifier("reader.settings.bionic")
                } footer: {
                    Text("Anchors each word with a bold opening. A reading aid some people prefer, not a speed boost.")
                }

                Section("Layout") {
                    Picker("Margin", selection: $settings.margin) {
                        ForEach(ReaderMargin.allCases, id: \.self) { m in
                            Text(LocalizedStringKey(m.rawValue.capitalized)).tag(m)
                        }
                    }
                    .onChange(of: settings.margin) { _, _ in persist() }

                    HStack(spacing: 12) {
                        Text("Line spacing")
                        Spacer(minLength: 8)
                        Slider(value: $settings.lineSpacing, in: 1.3...2.0, step: 0.05,
                               onEditingChanged: { _ in persist() })
                            .frame(maxWidth: 160)
                        Text(String(format: "%.2f", settings.lineSpacing))
                            .monospacedDigit()
                            .frame(width: 40, alignment: .trailing)
                    }

                    HStack(spacing: 12) {
                        Text("Paragraph gap")
                        Spacer(minLength: 8)
                        Slider(value: $settings.paragraphSpacing, in: 4...32, step: 2,
                               onEditingChanged: { _ in persist() })
                            .frame(maxWidth: 160)
                        Text("\(Int(settings.paragraphSpacing))")
                            .monospacedDigit()
                            .frame(width: 40, alignment: .trailing)
                    }

                    Toggle("Drop caps at chapter starts", isOn: $settings.dropCaps)
                        .onChange(of: settings.dropCaps) { _, _ in persist() }
                }

                Section {
                    Picker("Scrolling", selection: Binding(
                        get: { settings.paginatedScroll ? "page" : "scroll" },
                        set: { settings.paginatedScroll = $0 == "page"; persist() }
                    )) {
                        Text("Continuous").tag("scroll")
                        Text("Page by page").tag("page")
                    }
                } footer: {
                    Text(settings.paginatedScroll
                         ? "Each scroll snaps to the next viewport, like turning a page."
                         : "Read at your own pace; the progress line tracks your place in the book.")
                }

                Section {
                    Picker("Progress shows", selection: $settings.progressIndicator) {
                        ForEach(ProgressIndicatorStyle.allCases, id: \.self) { style in
                            Text(LocalizedStringKey(style.displayName)).tag(style)
                        }
                    }
                    .onChange(of: settings.progressIndicator) { _, _ in persist() }
                } footer: {
                    Text(progressHelpText)
                }
            }
            .navigationTitle("Reading style")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    /// Four page swatches, each drawn in its own page and ink colours.
    private var themeSwatches: some View {
        HStack(spacing: 6) {
            ForEach(ReaderTheme.allCases, id: \.self) { theme in
                let selected = settings.theme == theme
                Button {
                    settings.theme = theme
                    persist()
                } label: {
                    VStack(spacing: 6) {
                        Text(verbatim: "Aa")
                            .font(.system(.title3, design: .serif, weight: .semibold))
                            .foregroundStyle(theme.inkColor)
                            .frame(maxWidth: .infinity, minHeight: 56)
                            .background(theme.pageColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5)
                            }
                            // Selection ring sits outside the swatch so it
                            // shows against every page colour.
                            .padding(3)
                            .overlay {
                                RoundedRectangle(cornerRadius: 19, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(selected ? 0.9 : 0), lineWidth: 2)
                            }
                        Text(LocalizedStringKey(theme.displayName))
                            .font(.caption.weight(selected ? .semibold : .regular))
                            .foregroundStyle(selected ? .primary : .secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(LocalizedStringKey(theme.displayName)))
                .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
                .accessibilityIdentifier("reader.settings.theme.\(theme.rawValue)")
            }
        }
    }

    /// Only typefaces this device can actually draw (plus whatever is
    /// currently selected, so the picker never shows a blank value).
    private var typefaces: [ReaderFont] {
        ReaderFont.allCases.filter { $0.isAvailable || $0 == settings.font }
    }

    /// Debounced save. The slider's binding fires writes on every drag
    /// frame, and a synchronous SwiftData save can stall the main thread
    /// for tens to hundreds of ms while CloudKit flushes — enough to make
    /// the sheet feel like it's hung. Coalesce to a single write a quarter
    /// second after the user stops touching the controls.
    private func persist() {
        persistTask?.cancel()
        persistTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            try? modelContext.save()
        }
    }

    private var progressHelpText: String {
        switch settings.progressIndicator {
        case .timeLeft:    return "How many minutes are left at 250 words / minute."
        case .pageCount:   return "Current page out of the book's estimated total."
        case .progressBar: return "A draggable bar to scrub through the book."
        }
    }
}

extension ReaderTheme {
    /// Page (background) colour of the reader in this theme.
    var pageColor: Color {
        switch self {
        case .light: return Color(hex: "FFFFFF")
        case .sepia: return Color(hex: "F4ECD8")
        case .dark:  return Color(hex: "111111")
        case .black: return .black
        }
    }

    /// Body text colour of the reader in this theme.
    var inkColor: Color {
        switch self {
        case .light: return Color(hex: "0A0A0A")
        case .sepia: return Color(hex: "433422")
        case .dark:  return Color(hex: "F0EBE3")
        case .black: return Color(hex: "EDEDED")
        }
    }
}

extension ReaderFont {
    /// Name shown in the typeface picker.
    var pickerName: String {
        switch self {
        case .system: return "San Francisco"
        case .serif:  return "New York"
        default:      return rawValue
        }
    }

    #if canImport(UIKit)
    private static let installedFamilies = Set(UIFont.familyNames)
    #endif

    /// Whether the typeface can be drawn on this device. The two system
    /// designs always can; named faces only when the font is installed.
    var isAvailable: Bool {
        switch self {
        case .system, .serif: return true
        default:
            #if canImport(UIKit)
            return Self.installedFamilies.contains(rawValue)
            #else
            return true
            #endif
        }
    }
}
