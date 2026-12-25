import XCTest
import BlueBandCore
@testable import BlueBandMapCore

final class BandDisplaySettingsTests: XCTestCase {
    func testDefaultsLightTheScreenAndWarnBeforeTurnsAndOverTheLimit() {
        let settings = BandDisplaySettings()
        XCTAssertTrue(settings.keepsScreenOn)
        XCTAssertTrue(settings.reopensApplication)
        XCTAssertEqual(settings.signSize, .large)
        XCTAssertEqual(settings.mapTheme, .dark)
        XCTAssertEqual(settings.alerts, RideAlerts.Settings(speedLimit: 50, speedTolerance: 5, speedVibrates: true, turnDistanceMeters: 200))
    }

    func testSwitchesTurnTheirWarningsOff() {
        var settings = BandDisplaySettings()
        settings.warnsOverLimit = false
        settings.vibratesBeforeTurns = false
        XCTAssertNil(settings.alerts.speedLimit)
        XCTAssertNil(settings.alerts.turnDistanceMeters)
    }

    func testSavedSettingsSurviveARoundTrip() throws {
        var settings = BandDisplaySettings()
        settings.speedLimit = 60; settings.speedTolerance = 10; settings.speedCorrection = -3
        settings.view = .text; settings.mapTheme = .automatic; settings.signSize = .medium
        settings.showsSpeed = false; settings.turnDistanceMeters = 300; settings.keepsScreenOn = false
        XCTAssertEqual(try JSONDecoder().decode(BandDisplaySettings.self, from: JSONEncoder().encode(settings)), settings)
    }

    func testSettingsFromAnotherVersionKeepWhatIsStillUnderstood() throws {
        // Stage 1 may read what a later version saved, and the other way round.
        let saved = Data(#"{"speedLimit":60,"mapTheme":"satellite","view":7,"keepsScreenOn":"yes","later":true}"#.utf8)
        var expected = BandDisplaySettings()
        expected.speedLimit = 60
        XCTAssertEqual(try JSONDecoder().decode(BandDisplaySettings.self, from: saved), expected)
        XCTAssertEqual(try JSONDecoder().decode(BandDisplaySettings.self, from: Data("{}".utf8)), BandDisplaySettings())
    }

    func testTheLogTellsWhatWasSet() {
        var settings = BandDisplaySettings()
        XCTAssertEqual(settings.summary, "view=map theme=dark sign=80 screen=on limit=50+5 correction=0 turn=200 buzzSpeed=true trip=true reopen=true")
        settings.view = .text; settings.showsLimit = false; settings.showsSpeed = false; settings.warnsOverLimit = false
        settings.vibratesBeforeTurns = false; settings.keepsScreenOn = false
        XCTAssertEqual(settings.summary, "view=text theme=dark sign=80 screen=auto limit=hidden speed=hidden warning=off correction=0 turn=off buzzSpeed=true trip=true reopen=true")
    }

    func testNumbersStayInTheirRange() throws {
        let low = try JSONDecoder().decode(BandDisplaySettings.self, from: Data(
            #"{"speedLimit":-5,"speedTolerance":-1,"speedCorrection":-99,"turnDistanceMeters":0}"#.utf8))
        XCTAssertEqual([low.speedLimit, low.speedTolerance, low.speedCorrection, low.turnDistanceMeters], [5, 0, -10, 50])
        let high = try JSONDecoder().decode(BandDisplaySettings.self, from: Data(
            #"{"speedLimit":900,"speedTolerance":99,"speedCorrection":99,"turnDistanceMeters":9999}"#.utf8))
        XCTAssertEqual([high.speedLimit, high.speedTolerance, high.speedCorrection, high.turnDistanceMeters], [120, 20, 10, 500])
    }

    func testTheMapIsLightOnlyByDayWhenItFollowsTheClock() {
        XCTAssertEqual((0..<24).filter { BandDisplaySettings.MapTheme.automatic.isLight(hour: $0) }, Array(6..<18))
        XCTAssertTrue(BandDisplaySettings.MapTheme.light.isLight(hour: 23))
        XCTAssertFalse(BandDisplaySettings.MapTheme.dark.isLight(hour: 12))
    }

    func testAPageIntroducesItselfAndAnOlderOneSaysNothing() {
        let page = BandPage(hello: ["hud": .number(1), "build": .number(47), "page": .string("p-1"), "hidden": .bool(true)])
        XCTAssertTrue(page.showsRide)
        XCTAssertEqual(page.build, 47)
        XCTAssertEqual(page.id, "p-1")
        XCTAssertTrue(page.isHidden)
        for body: [String: JSONValue] in [[:], ["hud": .string("1")], ["hud": .number(0), "page": .string("")], ["hud": .number(.nan)]] {
            let old = BandPage(hello: body)
            XCTAssertFalse(old.showsRide)
            XCTAssertNil(old.build)
            XCTAssertNil(old.id)
            XCTAssertFalse(old.isHidden)
        }
    }
}
