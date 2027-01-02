import Foundation
import XCTest

@testable import StowCore

final class NoteColorTests: XCTestCase {
    private let id = UUID(uuidString: "00000000-0000-0000-0000-000000000042")!
    private let time = Date(timeIntervalSince1970: 1_700_000_000)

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

    private func json(color: String) -> String {
        #"{\#(color)"createdAt":"2023-11-14T22:13:20Z","id":"00000000-0000-0000-0000-000000000042","#
            + #""isAlwaysOnTop":true,"isDetached":false,"markdown":"","updatedAt":"2023-11-14T22:13:20Z"}"#
    }

    func testAColorRoundTripsAndNoColorWritesNoKey() throws {
        let colored = Note(id: id, color: .blue, createdAt: time, updatedAt: time)
        XCTAssertEqual(try encode(colored), json(color: #""color":"blue","#))
        XCTAssertEqual(try decode(json(color: #""color":"blue","#)), colored)
        XCTAssertEqual(try encode(Note(id: id, createdAt: time, updatedAt: time)), json(color: ""))
    }

    func testAnUnknownColorReadsAsTheThemesAndKeepsTheNote() throws {
        for color in [#""color":"teal","#, #""color":3,"#, #""color":null,"#, #""color":{},"#] {
            let note = try decode(json(color: color))
            XCTAssertNil(note.color, color)
            XCTAssertEqual(note.id, id, color)
        }
    }

    func testEveryColorKeepsTextReadableInTheBundledThemes() throws {
        for theme in [AppearanceSettings.default, .graphite, .paper] {
            let colors = theme.colors
            let text = try XCTUnwrap(RGBColor(hex: colors.text))
            let muted = try XCTUnwrap(RGBColor(hex: colors.muted))
            for base in [colors.note, colors.background] {
                for color in NoteColor.allCases {
                    let hex = color.mixed(
                        into: base, text: colors.text, muted: colors.muted, isDark: theme.colorScheme == .dark)
                    let mixed = try XCTUnwrap(RGBColor(hex: hex))
                    XCTAssertNotEqual(hex, base, "\(theme.name) \(color)")
                    XCTAssertGreaterThanOrEqual(mixed.contrast(with: text), 4.5, "\(theme.name) \(color)")
                    XCTAssertGreaterThanOrEqual(mixed.contrast(with: muted), 3, "\(theme.name) \(color)")
                    let shown = try XCTUnwrap(
                        RGBColor(hex: NoteColor.readableMuted(colors.muted, on: hex, text: colors.text)))
                    XCTAssertGreaterThanOrEqual(mixed.contrast(with: shown), 4.5, "\(theme.name) \(color)")
                    XCTAssertNotEqual(shown.hex, colors.text, "\(theme.name) \(color)")
                }
            }
        }
    }

    func testMutedTextThatIsReadableStaysAsItIs() {
        XCTAssertEqual(NoteColor.readableMuted("#AAAAAA", on: "#000000", text: "#FFFFFF"), "#AAAAAA")
        XCTAssertEqual(NoteColor.readableMuted("gray", on: "#000000", text: "#FFFFFF"), "gray")
        // Text that is itself under 4.5:1 is as far as muted text can go.
        XCTAssertEqual(NoteColor.readableMuted("#787878", on: "#777777", text: "#666666"), "#666666")
    }

    func testAThemeAlreadyBelowTheFloorKeepsWhatItHad() throws {
        // Gray text on a gray note starts under 4.5:1; the mix never lowers it further.
        let base = "#777777"
        let start = try XCTUnwrap(RGBColor(hex: base)).contrast(with: try XCTUnwrap(RGBColor(hex: "#222222")))
        for color in NoteColor.allCases {
            let mixed = try XCTUnwrap(
                RGBColor(hex: color.mixed(into: base, text: "#222222", muted: "#222222", isDark: false)))
            XCTAssertGreaterThanOrEqual(mixed.contrast(with: try XCTUnwrap(RGBColor(hex: "#222222"))), start)
        }
        XCTAssertEqual(NoteColor.yellow.mixed(into: "teal", text: "#000000", muted: "#000000", isDark: false), "teal")
    }
}
