import XCTest

@testable import StowCore

final class SettingsQueryTests: XCTestCase {
    private let previews = [
        "Hide note previews", "Blurs folded notes on the board until the pointer rests on one.", "private", "Notes",
        "Privacy",
    ]

    func testEmptyTextMatchesEverythingAndSaysSo() {
        for text in ["", "  ", "\n\t"] {
            let query = SettingsQuery(text)
            XCTAssertTrue(query.isEmpty)
            XCTAssertTrue(query.matches(previews))
            XCTAssertTrue(query.matches([]))
        }
        XCTAssertFalse(SettingsQuery("hide").isEmpty)
    }

    func testEveryWordMustAppearInAnyTextAndOrder() {
        XCTAssertTrue(SettingsQuery("hide").matches(previews))
        XCTAssertTrue(SettingsQuery("  privacy   pointer hide ").matches(previews), "Words match across the texts")
        XCTAssertTrue(SettingsQuery("prev").matches(previews), "The start of a word finds it while typing")
        XCTAssertFalse(SettingsQuery("hide github").matches(previews))
        XCTAssertFalse(SettingsQuery("privacyhide").matches(previews), "A word never spans two texts")
        XCTAssertFalse(SettingsQuery("hide").matches([]))
    }

    func testCaseDiacriticsAndApostrophesDoNotMatter() {
        XCTAssertTrue(SettingsQuery("PRÉVIEWS").matches(previews))
        XCTAssertTrue(SettingsQuery("resume").matches(["Résumé"]))
        XCTAssertTrue(SettingsQuery("you've").matches(["Keep pull requests you’ve reviewed"]))
    }

    func testQueriesWithTheSameWordsAreEqual() {
        XCTAssertEqual(SettingsQuery("Hide  notes"), SettingsQuery("hide notes "))
        XCTAssertNotEqual(SettingsQuery("hide"), SettingsQuery("hide notes"))
    }
}
