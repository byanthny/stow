import Foundation
import XCTest

@testable import StowCore

final class NoteOrderTests: XCTestCase {
    private let ids = (1...6).map { UUID(uuidString: "00000000-0000-0000-0000-00000000000\($0)")! }

    private func moved(_ index: Int, _ move: NoteMove, listed: [Int]) -> [Int] {
        noteOrder(ids, moving: ids[index], move, listed: listed.map { ids[$0] }).map { ids.firstIndex(of: $0)! }
    }

    func testMovesPassTheListedNeighborAndLeaveOtherNotesInPlace() {
        // Notes 1 and 3 aren't listed: hidden, or under a card.
        let listed = [0, 2, 4, 5]
        XCTAssertEqual(moved(4, .up, listed: listed), [0, 1, 4, 2, 3, 5])
        XCTAssertEqual(moved(2, .down, listed: listed), [0, 1, 3, 4, 2, 5])
        XCTAssertEqual(moved(5, .top, listed: listed), [5, 0, 1, 2, 3, 4])
        XCTAssertEqual(moved(0, .up, listed: listed), [0, 1, 2, 3, 4, 5], "The first note stays")
        XCTAssertEqual(moved(0, .top, listed: listed), [0, 1, 2, 3, 4, 5])
        XCTAssertEqual(moved(5, .down, listed: listed), [0, 1, 2, 3, 4, 5], "The last note stays")
        XCTAssertEqual(moved(1, .up, listed: listed), [0, 1, 2, 3, 4, 5], "A note that isn't listed stays")
    }

    func testNotesNotListedKeepTheirOrderAmongThemselves() {
        let listed = [0, 2, 4]
        for (index, move) in [(4, NoteMove.top), (0, .down), (2, .up)] {
            let order = moved(index, move, listed: listed)
            XCTAssertEqual(order.filter { [1, 3, 5].contains($0) }, [1, 3, 5])
        }
    }

    func testADropPlacesTheNoteOnTheTargetsSideItCameFrom() {
        func dropped(_ index: Int, onto target: Int) -> [Int] {
            noteOrder(ids, moving: ids[index], onto: ids[target]).map { ids.firstIndex(of: $0)! }
        }
        XCTAssertEqual(dropped(1, onto: 4), [0, 2, 3, 4, 1, 5])
        XCTAssertEqual(dropped(4, onto: 1), [0, 4, 1, 2, 3, 5])
        XCTAssertEqual(dropped(2, onto: 2), [0, 1, 2, 3, 4, 5])
        XCTAssertEqual(noteOrder(ids, moving: UUID(), onto: ids[0]), ids)
    }
}
