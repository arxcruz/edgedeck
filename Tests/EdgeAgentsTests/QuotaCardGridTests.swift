import XCTest
@testable import EdgeAgents

final class QuotaCardGridTests: XCTestCase {
    func testCardsThatFitAreAllShownAndGrow() {
        let grid = QuotaCardGrid(count: 5, in: CGSize(width: 934, height: 605))
        XCTAssertFalse(grid.isPaged)
        XCTAssertGreaterThanOrEqual(grid.perPage, 5)
        XCTAssertGreaterThan(grid.scale, 1.5)
    }

    func testCardsThatDoNotFitArePagedTwoByTwo() {
        let grid = QuotaCardGrid(count: 5, in: CGSize(width: 464, height: 265))
        XCTAssertTrue(grid.isPaged)
        XCTAssertEqual([grid.columns, grid.rows], [2, 2])
        XCTAssertGreaterThanOrEqual(grid.scale, 0.85)
    }

    func testCardsThatFitSlightlySmallerAreNotPaged() {
        let grid = QuotaCardGrid(count: 5, in: CGSize(width: 624, height: 265))
        XCTAssertFalse(grid.isPaged)
        XCTAssertEqual([grid.columns, grid.rows], [3, 2])
    }

    /// Whatever the size, a page never overflows its space, so no card is cut off.
    func testAPageNeverOverflows() {
        for count in 1...9 {
            for width in stride(from: 120.0, through: 1200, by: 40) {
                for height in stride(from: 60.0, through: 700, by: 20) {
                    let grid = QuotaCardGrid(count: count, in: CGSize(width: width, height: height))
                    let usedHeight = grid.cardSize.height * CGFloat(grid.rows) + 8 * CGFloat(grid.rows - 1) + (grid.isPaged ? 44 : 0)
                    let usedWidth = grid.cardSize.width * CGFloat(grid.columns) + 8 * CGFloat(grid.columns - 1)
                    XCTAssertLessThanOrEqual(usedHeight, height + 0.01, "\(count) in \(width)x\(height)")
                    XCTAssertLessThanOrEqual(usedWidth, width + 0.01, "\(count) in \(width)x\(height)")
                    XCTAssertEqual(grid.isPaged, grid.perPage < count)
                }
            }
        }
    }
}
