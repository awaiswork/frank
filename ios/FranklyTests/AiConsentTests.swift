import XCTest
@testable import Frankly

/// Nothing goes to Anthropic before the reader has agreed (`lib/aiConsent.test.ts`).
final class AiConsentTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "AiConsentTests"

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    func testStartsWithheldAndIsRememberedOnceGiven() {
        XCTAssertFalse(AiConsent.given(by: "user-a", in: defaults))
        AiConsent.give(for: "user-a", in: defaults)
        XCTAssertTrue(AiConsent.given(by: "user-a", in: defaults))
    }

    func testOnePersonAgreeingNeverCoversAnother() {
        AiConsent.give(for: "user-a", in: defaults)
        XCTAssertFalse(AiConsent.given(by: "user-b", in: defaults))
    }
}
