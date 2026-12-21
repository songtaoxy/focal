import Testing
@testable import FocalCore
import FocalDesign

@Suite("Focal M0 Baseline Tests")
struct FocalCoreBaselineTests {
    @Test("TaskStatus round-trips all five DSL tokens")
    func taskStatusDSLTokenRoundTrip() {
        for status in TaskStatus.allCases {
            #expect(TaskStatus(dslToken: status.dslToken) == status)
        }
        #expect(TaskStatus(dslToken: "[?]") == nil)
    }

    @Test("AnchorID validates 6-char lowercase Crockford Base32")
    func anchorIDValidatesLowercaseCrockfordBase32() {
        let valid = AnchorID(rawValue: "0a9z7k")
        #expect(valid != nil)
        #expect(valid?.markdownToken == "^0a9z7k")

        #expect(AnchorID(rawValue: "0A9Z7K") == nil)
        #expect(AnchorID(rawValue: "0a9z7i") == nil)
        #expect(AnchorID(rawValue: "0a9z7l") == nil)
        #expect(AnchorID(rawValue: "0a9z7o") == nil)
        #expect(AnchorID(rawValue: "0a9z7u") == nil)
        #expect(AnchorID(rawValue: "short") == nil)
        #expect(AnchorID(rawValue: "toolong1") == nil)
    }

    @Test("FocalSurfaceTokens expose baseline geometry metrics")
    func designTokensExposeBaselineMetrics() {
        #expect(FocalSurfaceTokens.cardCornerRadius == 12)
        #expect(FocalSurfaceTokens.darkTopHairlineWidth == 0.5)
    }
}
