import Testing
import Foundation
@testable import BookApp

/// Privacy invariants of the model router.
@Suite("LLMRouter")
struct LLMRouterTests {

    /// Import tagging runs in the background with no prompt, so it must
    /// never have a cloud model in its plan.
    @Test func categoryTaggingIsOnDeviceOnly() async {
        let plan = await LLMRouter().plan(for: .categoryTagging, sourceTokens: 500)
        #expect(plan == [.appleFoundation])
        #expect(!plan.contains { $0.providerID == .anthropic })
    }

    /// Every user-initiated task tries on-device first.
    @Test func transformationsTryOnDeviceFirst() async {
        let router = LLMRouter()
        for task: LLMTask in [.compression(targetRatio: 0.2), .expansion(targetRatio: 2), .expansion(targetRatio: 4), .styleTransfer(reference: "plain"), .themeOmission(themes: ["war"]), .shortSummary] {
            #expect(await router.plan(for: task, sourceTokens: 50_000).first == .appleFoundation)
        }
    }
}
