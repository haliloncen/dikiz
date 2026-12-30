import XCTest
@testable import Core

final class ByteBudgetTests: XCTestCase {
    func testTakesUntilNothingIsLeft() {
        var b = ByteBudget(10)
        XCTAssertTrue(b.take(4))
        XCTAssertFalse(b.take(7), "more than what is left")
        XCTAssertEqual(b.left, 6, "a refused amount is not taken")
        XCTAssertTrue(b.take(6), "exactly what is left")
        XCTAssertTrue(b.take(0))
        XCTAssertFalse(b.take(1))
    }

    func testExtremeAmounts() {
        var b = ByteBudget(.max)
        XCTAssertFalse(b.take(-1))
        XCTAssertFalse(b.take(.min))
        XCTAssertTrue(b.take(.max))
        XCTAssertFalse(b.take(.max))
        XCTAssertEqual(ByteBudget(-5).left, 0)
    }
}
