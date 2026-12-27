import XCTest
@testable import BlueBandMapCore

/// The expected values were read from the page itself: its layout functions were run with the same input.
final class BandFaceTests: XCTestCase {
    private func face(
        _ distance: Int, _ street: String, maneuver: NavigationManeuver = .right, status: NavigationStatus = .navigating,
        trip: String = "", limit: Int? = nil, speed: BandHUD.Speed = .hidden, isOver: Bool = false, isRoad: Bool = false,
        isFree: Bool = false, size: Int = 80, view: BandHUD.View = .map
    ) throws -> BandFace {
        let hud = BandHUD(view: view, keepsScreenOn: true, signSize: size, speed: speed, limit: limit, isOverLimit: isOver,
                          isRoadSign: isRoad, isFree: isFree, trip: trip)
        return BandFace(try NavigationUpdate(scene: "scene", seq: 1, x: 96, y: 353, maneuver: maneuver, distanceMeters: distance,
                                             street: street, status: status, hud: hud))
    }

    func testTheMapViewIsLaidOutAsOnTheBand() throws {
        let usual = try face(150, "Lê Lợi", trip: "2 phút · 560 m", limit: 50, speed: .kilometersPerHour(34), isRoad: true)
        XCTAssertFalse(usual.isTextView)
        XCTAssertEqual(usual.maneuver, .right)
        XCTAssertEqual(usual.distance, .init("150 m", size: 35))
        XCTAssertEqual(usual.street, .init("Lê Lợi", size: 23))
        XCTAssertEqual(usual.line, .init("2 phút · 560 m", size: 14))
        XCTAssertFalse(usual.isStatus)
        XCTAssertEqual(usual.signs, [
            .init(kind: .roadLimit, text: "50", left: 10, top: 56, size: 80, rim: 8, textSize: 44),
            .init(kind: .speed, text: "34", left: 10, top: 140, size: 80, rim: 4, textSize: 41, unitSize: 12),
        ])

        let fast = try face(99, "Đường Nguyễn Thị Minh Khai", trip: "1 g 05 · 32 km", limit: 120, speed: .kilometersPerHour(100),
                            isOver: true, size: 64)
        XCTAssertEqual(fast.distance, .init("99 m", size: 35))
        XCTAssertEqual(fast.street, .init("Nguyễn Thị Minh Khai", size: 13))
        XCTAssertEqual(fast.signs, [
            .init(kind: .limit, text: "120", left: 10, top: 56, size: 64, rim: 6, textSize: 25),
            .init(kind: .speeding, text: "100", left: 10, top: 124, size: 64, rim: 4, textSize: 24, unitSize: 10),
        ])
    }

    func testLongNamesAndDistancesAreShortenedLikeOnTheBand() throws {
        let number = try face(1250, "đường 3 Tháng 2", trip: "12 phút · 4,8 km", limit: 50, speed: .unknown)
        XCTAssertEqual(number.distance, .init("1,3 km", size: 32))
        XCTAssertEqual(number.street, .init("đường 3 Tháng 2", size: 16), "before a number the word belongs to the name")
        XCTAssertEqual(number.line, .init("12 phút · 4,8 km", size: 12))
        XCTAssertEqual(number.signs.last?.text, "--")

        XCTAssertEqual(try face(104, "Cách Mạng Tháng Tám nối dài").street, .init("Cách Mạng Tháng Tám…", size: 13))
        XCTAssertEqual(try face(104, "").distance, .init("100 m", size: 35))
        XCTAssertEqual(try face(23456, "").distance, .init("23,5 km", size: 27))
        XCTAssertEqual(try face(995, "", view: .text).distance.text, "1 km")
        XCTAssertEqual(try face(2000, "").distance.text, "2 km")
        XCTAssertEqual(try face(2000, "").street, .init("", size: 23))
    }

    func testAStatusTakesTheLineOfTheTrip() throws {
        let rerouting = try face(104, "Lê Lợi", status: .rerouting, trip: "2 phút · 560 m", speed: .kilometersPerHour(7))
        XCTAssertEqual(rerouting.line, .init("Đang tìm lại đường", size: 11))
        XCTAssertTrue(rerouting.isStatus)
        XCTAssertEqual(rerouting.signs, [.init(kind: .speed, text: "7", left: 10, top: 56, size: 80, rim: 4, textSize: 41, unitSize: 12)])
        XCTAssertEqual(try face(104, "", status: .gpsLow).line.text, "GPS yếu")
        XCTAssertEqual(try face(104, "", status: .limitedMap).line.text, "Thiếu bản đồ")

        let arrived = try face(0, "Lê Lợi", maneuver: .arrive, status: .arrived, limit: 50, speed: .kilometersPerHour(0))
        XCTAssertEqual(arrived.distance, .init("Đã đến", size: 32))
        XCTAssertEqual(arrived.line, .init("Đã đến nơi", size: 14))
    }

    func testTheTextViewPutsTheSignsSideBySide() throws {
        let both = try face(150, "Lê Lợi", trip: "2 phút · 560 m", limit: 50, speed: .kilometersPerHour(34), isRoad: true, view: .text)
        XCTAssertTrue(both.isTextView)
        XCTAssertEqual(both.distance, .init("150 m", size: 46))
        XCTAssertEqual(both.street, .init("Lê Lợi", size: 24))
        XCTAssertEqual(both.line, .init("2 phút · 560 m", size: 18))
        XCTAssertEqual(both.signs, [
            .init(kind: .roadLimit, text: "50", left: 8, top: 56, size: 84, rim: 8, textSize: 46),
            .init(kind: .speed, text: "34", left: 100, top: 56, size: 84, rim: 4, textSize: 44, unitSize: 13),
        ])

        let one = try face(2000, "Đường Nguyễn Thị Minh Khai nối dài thêm", speed: .kilometersPerHour(34), view: .text)
        XCTAssertEqual(one.street, .init("Nguyễn Thị Minh Khai nối…", size: 18))
        XCTAssertEqual(one.signs, [.init(kind: .speed, text: "34", left: 46, top: 56, size: 100, rim: 4, textSize: 52, unitSize: 16)])
        XCTAssertEqual(try face(995, "Xa lộ Hà Nội", limit: 100, view: .text).signs,
                       [.init(kind: .limit, text: "100", left: 46, top: 56, size: 100, rim: 10, textSize: 40)])
    }

    func testWithoutARouteThereIsNoTurn() throws {
        let free = try face(0, "Không dẫn đường", maneuver: .straight, limit: 50, speed: .kilometersPerHour(34), isFree: true)
        XCTAssertNil(free.maneuver)
        XCTAssertEqual(free.distance.text, "")
        XCTAssertEqual(free.street.text, "Không dẫn đường")
    }

    func testAnOldPageShowsOnlyTheGuidance() throws {
        let old = BandFace(try NavigationUpdate(scene: "scene", seq: 1, x: 96, y: 353, maneuver: .left, distanceMeters: 80,
                                                street: "Lê Lợi", status: .navigating))
        XCTAssertFalse(old.isTextView)
        XCTAssertEqual(old.signs, [])
        XCTAssertEqual(old.line.text, "")
    }

    func testTheSampleFollowsTheSettings() {
        var settings = BandDisplaySettings()
        settings.speedLimit = 60
        settings.signSize = .medium
        let map = BandFace.sample(settings)
        XCTAssertFalse(map.isTextView)
        XCTAssertEqual(map.signs.map(\.text), ["60", "34"])
        XCTAssertEqual(map.signs.map(\.size), [64, 64])
        XCTAssertEqual(map.signs.map(\.kind), [.roadLimit, .speed])
        XCTAssertFalse(map.line.text.isEmpty)

        settings.view = .text
        settings.speedLimit = 5
        settings.showsRoadSign = false
        settings.showsTrip = false
        let text = BandFace.sample(settings)
        XCTAssertTrue(text.isTextView)
        XCTAssertEqual(text.signs.map(\.kind), [.limit, .speed], "the sample never speeds")
        XCTAssertEqual(text.line.text, "")
        settings.showsLimit = false
        settings.showsSpeed = false
        XCTAssertEqual(BandFace.sample(settings).signs, [])
    }
}
