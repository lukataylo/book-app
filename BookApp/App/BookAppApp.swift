import SwiftUI
import SwiftData
import UserNotifications

@main
struct BookAppApp: App {
    let container: ModelContainer?
    let containerError: String?
    /// XCUITests pass `-uitesting` so the app skips onboarding and lands
    /// straight on the library, which is the surface we want to drive.
    /// CommandLine.arguments is read once at launch — no runtime overhead
    /// once tests aren't running.
    @State private var onboardingDone: Bool = UserDefaults.standard
        .bool(forKey: OnboardingView.completedKey)
        || CommandLine.arguments.contains("-uitesting")

    init() {
        // Earlier builds scheduled a repeating daily-review reminder. That
        // feature is gone; clear any reminder still queued so it can't
        // keep firing. Removing pending requests never prompts the user.
        if !UserDefaults.standard.bool(forKey: "Cleanup.legacyRemindersCleared") {
            UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
            UserDefaults.standard.set(true, forKey: "Cleanup.legacyRemindersCleared")
        }
        // Try the CloudKit-backed container first; if that fails, the same
        // store without sync (so nothing the user has is lost from view);
        // in-memory only as a last resort. If nothing works we surface a recoverable error rather than
        // crashing — the user can at least read the message and reinstall.
        if let cloud = try? ModelContainer.bookApp() {
            self.container = cloud
            self.containerError = nil
        } else if let local = try? ModelContainer.bookAppLocal() {
            self.container = local
            self.containerError = nil
        } else if let mem = try? ModelContainer.bookAppPreview() {
            self.container = mem
            self.containerError = nil
        } else {
            self.container = nil
            self.containerError = "Shortleaf couldn't load its data store. Reinstalling the app usually fixes this. If the problem persists, file a bug at github.com/lukataylo/book-app/issues."
        }
        // Subscribe to MetricKit for crash + hang diagnostics. Apple
        // delivers payloads roughly once a day; we drop them into the
        // app's caches folder so the user can export them from Settings
        // without us shipping a third-party crash SDK.
        MetricsLog.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            if let container {
                ZStack {
                    RootTabView()
                        .tint(Theme.Palette.accent)
                        .background(Theme.Palette.appBackground.ignoresSafeArea())
                        .modelContainer(container)

                    if !onboardingDone {
                        OnboardingView(onFinish: { withAnimation(.smooth) { onboardingDone = true } })
                            .transition(.opacity)
                            .zIndex(1)
                    }
                }
            } else {
                ContainerErrorView(message: containerError ?? "Unknown error.")
            }
        }
    }
}

private struct ContainerErrorView: View {
    let message: String
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(Theme.Palette.textSecondary)
            Text("Couldn't start Shortleaf")
                .font(.system(.title2, design: .serif, weight: .semibold))
                .foregroundStyle(Theme.Palette.textPrimary)
            Text(message)
                .font(.body)
                .foregroundStyle(Theme.Palette.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.Palette.appBackground.ignoresSafeArea())
    }
}
