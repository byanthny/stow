import Foundation
import XCTest

@testable import StowCore

final class NoteLinkTests: XCTestCase {
    private let id = UUID(uuidString: "00000000-0000-0000-0000-000000000042")!
    private let time = Date(timeIntervalSince1970: 1_700_000_000)
    private let reference = PullRequestReference(owner: "Example", repository: "Desktop", number: 27)

    private func encode(_ note: Note) throws -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(note), as: UTF8.self)
    }

    private func decode(_ json: String) throws -> Note {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Note.self, from: Data(json.utf8))
    }

    private func json(link: String) -> String {
        #"{"createdAt":"2023-11-14T22:13:20Z","id":"00000000-0000-0000-0000-000000000042","isAlwaysOnTop":true,"#
            + #""isDetached":false,"markdown":"",\#(link)"updatedAt":"2023-11-14T22:13:20Z"}"#
    }

    func testPullRequestLinksKeepTheirExactBytes() throws {
        let note = Note(id: id, pullRequest: reference, createdAt: time, updatedAt: time)
        let expected = json(
            link: #""pullRequest":{"host":"github.com","number":27,"owner":"Example","repository":"Desktop"},"#)
        XCTAssertEqual(try encode(note), expected)
        XCTAssertEqual(try decode(expected), note)
        XCTAssertEqual(try encode(Note(id: id, createdAt: time, updatedAt: time)), json(link: ""))
    }

    func testWebAndModuleItemLinksRoundTrip() throws {
        let web = try XCTUnwrap(WebLink("https://example.com/spec"))
        let webNote = Note(id: id, link: .web(web), createdAt: time, updatedAt: time)
        let webJSON = String(json(link: "").dropLast()) + #","webLink":{"url":"https:\/\/example.com\/spec"}}"#
        XCTAssertEqual(try encode(webNote), webJSON)
        XCTAssertEqual(try decode(webJSON), webNote)
        XCTAssertNil(webNote.pullRequest)

        let item = ModuleItemLink(moduleID: "org.stow.sample", itemID: "sample-2", title: "Synthetic item two")
        let itemNote = Note(id: id, link: .moduleItem(item), createdAt: time, updatedAt: time)
        let itemJSON = json(
            link: #""moduleItem":{"itemID":"sample-2","moduleID":"org.stow.sample","title":"Synthetic item two"},"#)
        XCTAssertEqual(try encode(itemNote), itemJSON)
        XCTAssertEqual(try decode(itemJSON), itemNote)
    }

    func testBadWebAndModuleItemValuesDropOnlyTheLink() throws {
        let bad = [
            #""webLink":{"url":"javascript:alert(1)"},"#,
            #""webLink":{"url":"https:\/\/user:secret@example.com"},"#,
            #""webLink":{"url":42},"#,
            #""webLink":"https:\/\/example.com","#,
            #""moduleItem":{"moduleID":"org.stow.sample"},"#,
            #""moduleItem":{"itemID":"","moduleID":"org.stow.sample"},"#,
            #""moduleItem":[],"#,
        ]
        for link in bad {
            let note = try decode(json(link: link))
            XCTAssertNil(note.link, link)
            XCTAssertEqual(note.id, id, link)
        }
    }

    func testMalformedPullRequestLinksStillRejectTheNote() {
        for link in [#""pullRequest":{"owner":"example"},"#, #""pullRequest":"example/desktop#27","#] {
            XCTAssertThrowsError(try decode(json(link: link)), link)
        }
    }

    func testLinkKeysAreReadInOrderAndAnInvalidOneFallsThrough() throws {
        let pullRequest = #""pullRequest":{"host":"github.com","number":27,"owner":"Example","repository":"Desktop"},"#
        let item = #""moduleItem":{"itemID":"sample-2","moduleID":"org.stow.sample"},"#
        let web = #""webLink":{"url":"https:\/\/example.com\/spec"},"#
        XCTAssertEqual(try decode(json(link: pullRequest + item + web)).link, .pullRequest(reference))
        XCTAssertEqual(
            try decode(json(link: item + web)).link,
            .moduleItem(ModuleItemLink(moduleID: "org.stow.sample", itemID: "sample-2")))
        let badItem = #""moduleItem":{"itemID":"sample-2"},"#
        XCTAssertEqual(
            try decode(json(link: badItem + web)).link, .web(try XCTUnwrap(WebLink("https://example.com/spec"))))
    }

    func testAnOlderDecoderReadsTheNewOutput() throws {
        struct OlderNote: Decodable {
            var id: UUID
            var markdown: String
            var pullRequest: PullRequestReference?
            var isDetached: Bool
            var isAlwaysOnTop: Bool
            var frame: WindowFrame?
            var createdAt: Date
            var updatedAt: Date
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let web = try XCTUnwrap(WebLink("https://example.com/spec"))
        for note in [
            Note(id: id, link: .web(web), createdAt: time, updatedAt: time),
            Note(id: id, pullRequest: reference, createdAt: time, updatedAt: time),
        ] {
            let older = try decoder.decode(OlderNote.self, from: Data(try encode(note).utf8))
            XCTAssertEqual(older.id, id)
            XCTAssertEqual(older.pullRequest, note.pullRequest)
        }
    }

    func testWebLinksNeedHTTPAHostNoUserInfoAndAtMost2048Bytes() {
        XCTAssertNotNil(WebLink("https://example.com/docs?q=1#top"))
        XCTAssertNotNil(WebLink("http://example.com"))
        XCTAssertNil(WebLink("ftp://example.com"))
        XCTAssertNil(WebLink("https://"))
        XCTAssertNil(WebLink("https://user@example.com"))
        XCTAssertNil(WebLink("not a link"))
        let prefix = "https://example.com/"
        XCTAssertNotNil(WebLink(prefix + String(repeating: "a", count: 2048 - prefix.utf8.count)))
        XCTAssertNil(WebLink(prefix + String(repeating: "a", count: 2049 - prefix.utf8.count)))
        // The saved form is percent-encoded, so it must fit too.
        XCTAssertNil(WebLink(prefix + String(repeating: "é", count: 900)))
    }

    func testSettingThePullRequestReplacesOrClearsOnlyAPullRequestLink() throws {
        let web = try XCTUnwrap(WebLink("https://example.com/spec"))
        var note = Note(id: id, link: .web(web))
        note.pullRequest = nil
        XCTAssertEqual(note.link, .web(web))
        note.pullRequest = reference
        XCTAssertEqual(note.link, .pullRequest(reference))
        note.pullRequest = nil
        XCTAssertNil(note.link)
    }

    func testAnAddressBecomesAPullRequestOrWebLink() throws {
        XCTAssertEqual(NoteLink(address: " https://github.com/Example/Desktop/pull/27 "), .pullRequest(reference))
        XCTAssertEqual(
            NoteLink(address: "https://example.com/spec"), .web(try XCTUnwrap(WebLink("https://example.com/spec"))))
        XCTAssertNil(NoteLink(address: "example.com"))
        XCTAssertNil(NoteLink(address: "https://user:secret@example.com"))
    }

    func testCopyWithLinkAddsTheAddressAfterABlankLine() throws {
        let web = NoteLink.web(try XCTUnwrap(WebLink("https://example.com/spec")))
        XCTAssertEqual(textWithLink("Read this.\n\n", link: web), "Read this.\n\nhttps://example.com/spec")
        XCTAssertEqual(textWithLink("  ", link: web), "https://example.com/spec")
        XCTAssertEqual(
            textWithLink("Review", link: .pullRequest(reference)),
            "Review\n\nhttps://github.com/Example/Desktop/pull/27")
        XCTAssertEqual(textWithLink("Plain", link: nil), "Plain")
        let item = NoteLink.moduleItem(ModuleItemLink(moduleID: "org.stow.sample", itemID: "1"))
        XCTAssertEqual(textWithLink("Plain", link: item), "Plain\n\n\(item.label)", "A link with no address is named")
        for text in ["Read this.\n\n", "Plain"] {
            XCTAssertTrue(secretHolds(textWithLink(text, link: web), text: text))
            XCTAssertTrue(secretHolds(text, text: text))
        }
        XCTAssertFalse(secretHolds(textWithLink("Plain", link: web), text: "Plai"))
        XCTAssertFalse(secretHolds(textWithLink(" ", link: web), text: " "))
        XCTAssertEqual(web.label, "example.com/spec")
        XCTAssertEqual(NoteLink.web(try XCTUnwrap(WebLink("https://example.com/"))).label, "example.com")
    }

    @MainActor
    func testBackupsRoundTripWebLinks() throws {
        let web = try XCTUnwrap(WebLink("https://example.com/spec"))
        var state = AppState()
        state.notes = [Note(id: id, markdown: "Synthetic", link: .web(web), createdAt: time, updatedAt: time)]
        let restored = try StowBackup.decode(StowBackup.encode(state, createdAt: time))
        XCTAssertEqual(restored.notes.first?.link, .web(web))
    }
}
