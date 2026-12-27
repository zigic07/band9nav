import XCTest
import BlueBandCore
@testable import BlueBandMapCore

final class BandHUDTests: XCTestCase {
    /// The same bytes as apps/band/test/fixtures/hud-update.json, which the Band page's own test reads.
    private let vector = #"{"v":1,"id":"i-hud-1","src":"ios","type":"message","topic":"nav.update","body":{"scene":"no-map","seq":3,"x":96,"y":353,"heading":0,"maneuver":"right","distanceM":180,"street":"Nguyễn Thị Minh Khai","status":"navigating","destinationMode":"hidden","destinationX":0,"destinationY":0,"hud":{"view":"map","screen":"on","size":80,"speed":57,"limit":50,"over":true,"trip":"12 phút · 4,8 km","buzz":{"id":4,"pattern":"lll"}}}}"#

    func testGuidanceWithDisplayDataMatchesTheVectorTheBandPageReads() throws {
        let hud = BandHUD(view: .map, keepsScreenOn: true, signSize: 80, speed: .kilometersPerHour(57), limit: 50,
            isOverLimit: true, trip: "12 phút · 4,8 km", buzz: BandBuzz(id: 4, pattern: .speed))
        let update = try NavigationUpdate(scene: "no-map", seq: 3, x: 96, y: 353, maneuver: .right,
            distanceMeters: 180, street: "Nguyễn Thị Minh Khai", status: .navigating, hud: hud)

        let expected = try JSONDecoder().decode(ApplicationEnvelope.self, from: Data(vector.utf8))
        XCTAssertEqual(expected.topic, NavigationUpdate.topic)
        XCTAssertEqual(update.jsonBody(), expected.body)
    }

    func testPartsThatAreSwitchedOffAreLeftOut() throws {
        let hud = BandHUD(view: .text, keepsScreenOn: false, signSize: 64, speed: .hidden)

        XCTAssertEqual(hud.jsonBody(), ["view": .string("text"), "screen": .string("auto"), "size": .number(64)])
        let update = try NavigationUpdate(scene: "scene", seq: 1, x: 96, y: 353, maneuver: .straight,
            distanceMeters: 0, street: "", status: .navigating)
        XCTAssertNil(update.jsonBody()["hud"], "a Band app without the new layout must get the message it knows")
    }

    func testTheRedRingAndTheDisplayWithoutARouteUseTheNamesOfTheBandPage() {
        let hud = BandHUD(view: .map, keepsScreenOn: true, signSize: 80, speed: .kilometersPerHour(34), limit: 50, isRoadSign: true, isFree: true)

        XCTAssertEqual(hud.jsonBody(), ["view": .string("map"), "screen": .string("on"), "size": .number(80), "speed": .number(34),
            "limit": .number(50), "road": .bool(true), "free": .bool(true)])
        XCTAssertNil(BandHUD(view: .map, keepsScreenOn: true, signSize: 80, speed: .hidden, isRoadSign: true).jsonBody()["road"],
            "a ring belongs to a number")
    }

    func testAnUnknownSpeedIsToldApartFromNoSpeed() {
        XCTAssertEqual(BandHUD(view: .map, keepsScreenOn: true, signSize: 80, speed: .unknown).jsonBody()["speed"], .number(-1))
        XCTAssertNil(BandHUD(view: .map, keepsScreenOn: true, signSize: 80, speed: .hidden).jsonBody()["speed"])
        XCTAssertEqual(BandHUD(view: .map, keepsScreenOn: true, signSize: 80, speed: .kilometersPerHour(0)).jsonBody()["speed"], .number(0))
    }

    func testValuesStayInsideWhatThePageAccepts() {
        let high = BandHUD(view: .map, keepsScreenOn: true, signSize: 500, speed: .kilometersPerHour(900), limit: 900,
            trip: String(repeating: "Đ", count: 60)).jsonBody()
        XCTAssertEqual(high["size"], .number(86))
        XCTAssertEqual(high["speed"], .number(299))
        XCTAssertEqual(high["limit"], .number(299))
        guard case let .string(trip)? = high["trip"] else { return XCTFail("a long trip text must be shortened, not dropped") }
        XCTAssertEqual(trip, String(repeating: "Đ", count: 24))
        let low = BandHUD(view: .map, keepsScreenOn: true, signSize: 0, speed: .kilometersPerHour(-7), limit: 0).jsonBody()
        XCTAssertEqual(low["size"], .number(56))
        XCTAssertEqual(low["speed"], .number(0))
        XCTAssertNil(low["limit"], "zero is not a limit")
    }

    func testTheLargestGuidanceMessageFitsOneBandMessage() throws {
        let hud = BandHUD(view: .map, keepsScreenOn: true, signSize: 80, speed: .kilometersPerHour(299), limit: 299,
            isOverLimit: true, trip: String(repeating: "\"", count: 48), buzz: BandBuzz(id: 1_999_999_999, pattern: .speed))
        let update = try NavigationUpdate(scene: String(repeating: "s", count: 24), seq: 999_999, x: 191, y: 489,
            maneuver: .roundabout, headingBucket: 7, distanceMeters: 9_999_999, street: String(repeating: "\"", count: 48),
            status: .limitedMap, destinationMode: .edge, destinationX: 178, destinationY: 220, roundaboutExit: 12,
            roundaboutDirection: .straight, hud: hud)
        let message = try ApplicationEnvelope.message(id: "nav-0123456789012345678901", source: .ios,
            topic: NavigationUpdate.topic, body: update.jsonBody()).encoded()
        XCTAssertLessThanOrEqual(message.count, ApplicationEnvelope.maximumEncodedSize)
    }

    func testVibrationNumbersGrowAcrossRestartsAndNeverRepeat() {
        // The page plays each number once, and it may outlive the iPhone app that numbered the last one.
        var numbers = BandBuzzNumbers()
        XCTAssertEqual(numbers.next(secondsSince1970: 1_766_700_000.9), 1_766_700_000)
        XCTAssertEqual(numbers.next(secondsSince1970: 1_766_700_000.95), 1_766_700_001)
        XCTAssertEqual(numbers.next(secondsSince1970: 1_766_699_000), 1_766_700_002, "a clock set back must not silence the Band")
        XCTAssertEqual(numbers.next(secondsSince1970: 1_766_700_500), 1_766_700_500)
    }
}
