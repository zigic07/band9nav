import XCTest
@testable import BlueBandMapCore

final class BandApplicationKeeperTests: XCTestCase {
    func testAnAppThatAnswersIsLeftAlone() {
        var keeper = BandApplicationKeeper()
        for second in 0..<300 {
            keeper.asked(now: Double(second)); keeper.answered(now: Double(second) + 0.1)
            XCTAssertFalse(keeper.shouldOpen(now: Double(second) + 0.5))
        }
        XCTAssertFalse(keeper.shouldOpen(now: 2_000), "nothing was asked, so silence means nothing")
    }

    func testTheAppIsOpenedAgainEightSecondsAfterTheBandLeftIt() {
        var keeper = BandApplicationKeeper()
        keeper.left(now: 100)
        keeper.asked(now: 101); keeper.answered(now: 101.1)
        XCTAssertFalse(keeper.shouldOpen(now: 107.9), "a page in the background may still answer, and the rider may only read a message")
        XCTAssertTrue(keeper.shouldOpen(now: 108))
        XCTAssertFalse(keeper.shouldOpen(now: 109), "one request is on its way")
    }

    func testARiderWhoComesBackAloneIsNotDisturbed() {
        var keeper = BandApplicationKeeper()
        keeper.left(now: 100)
        keeper.returned(now: 105)
        XCTAssertFalse(keeper.shouldOpen(now: 200))
    }

    func testAnAppThatSaysNothingAnyMoreIsOpenedAgain() {
        var keeper = BandApplicationKeeper()
        keeper.asked(now: 50); keeper.asked(now: 55)
        XCTAssertFalse(keeper.shouldOpen(now: 61.9))
        XCTAssertTrue(keeper.shouldOpen(now: 62), "twelve seconds after the first question without an answer")
    }

    func testThreeRequestsWithoutSuccessAreEnough() {
        var keeper = BandApplicationKeeper(), opened: [Double] = []
        keeper.left(now: 0)
        for second in 0..<600 where keeper.shouldOpen(now: Double(second)) { opened.append(Double(second)) }
        XCTAssertEqual(opened, [8, 28, 48])
    }

    func testLeavingAgainWithinAMinuteIsTheRidersWish() {
        var keeper = BandApplicationKeeper()
        keeper.left(now: 0)
        XCTAssertTrue(keeper.shouldOpen(now: 8))
        keeper.returned(now: 10)
        keeper.left(now: 60)
        for second in 60..<600 { XCTAssertFalse(keeper.shouldOpen(now: Double(second))) }
        // The rider opened it: from now on it is kept open again.
        keeper.returned(now: 700)
        keeper.left(now: 705)
        XCTAssertTrue(keeper.shouldOpen(now: 713))
    }

    func testLeavingLaterIsNoWishAndTheAppReturnsEachTime() {
        var keeper = BandApplicationKeeper()
        for ride in 0..<5 {
            let start = Double(ride) * 100
            keeper.left(now: start)
            XCTAssertTrue(keeper.shouldOpen(now: start + 8))
            keeper.returned(now: start + 10)
        }
    }

    func testASilentAppCountsAsReturnedWithItsNextAnswer() {
        var keeper = BandApplicationKeeper()
        keeper.asked(now: 0)
        XCTAssertTrue(keeper.shouldOpen(now: 12))
        keeper.answered(now: 14)
        XCTAssertFalse(keeper.shouldOpen(now: 40))
        keeper.asked(now: 90)
        XCTAssertTrue(keeper.shouldOpen(now: 102), "76 seconds after it came back")
    }
}
