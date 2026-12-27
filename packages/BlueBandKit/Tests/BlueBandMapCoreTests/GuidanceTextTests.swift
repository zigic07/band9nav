import XCTest
@testable import BlueBandMapCore

final class GuidanceTextTests: XCTestCase {
    func testEachTurnHasItsWords() {
        XCTAssertEqual(GuidanceText.action(.left), "Rẽ trái")
        XCTAssertEqual(GuidanceText.action(.right), "Rẽ phải")
        XCTAssertEqual(GuidanceText.action(.uTurn), "Quay đầu")
        XCTAssertEqual(GuidanceText.action(.straight), "Đi thẳng")
        XCTAssertEqual(GuidanceText.action(.arrive), "Đến nơi")
        XCTAssertEqual(GuidanceText.action(.roundabout), "Vào vòng xoay")
        XCTAssertEqual(GuidanceText.action(.roundabout, roundaboutExit: 2), "Vòng xoay, lối ra thứ 2")
        XCTAssertEqual(GuidanceText.action(.left, roundaboutExit: 2), "Rẽ trái")
    }

    func testTheStreetIsNamedWhereThereIsOne() {
        XCTAssertEqual(GuidanceText.street("Lê Lợi", after: .right), "vào Lê Lợi")
        XCTAssertEqual(GuidanceText.street("Lê Lợi", after: .roundabout), "vào Lê Lợi")
        XCTAssertEqual(GuidanceText.street("Lê Lợi", after: .straight), "trên Lê Lợi")
        XCTAssertEqual(GuidanceText.street("  ", after: .right), "")
        XCTAssertEqual(GuidanceText.street("Lê Lợi", after: .arrive), "", "At the end the street is known")
    }

    func testDistanceAndTimeAreWrittenAsOnTheBand() {
        XCTAssertEqual(RideTrip.distance(148), "150 m")
        XCTAssertEqual(RideTrip.distance(1_260), "1,3 km")
        XCTAssertEqual(RideTrip.time(130), "3 phút")
        XCTAssertEqual(RideTrip.time(3_900), "1 g 05")
        XCTAssertNil(RideTrip.distance(.nan))
        XCTAssertNil(RideTrip.time(-1))
    }
}
