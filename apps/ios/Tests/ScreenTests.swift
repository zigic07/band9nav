import CoreGraphics
import CoreLocation
import SwiftUI
import UIKit
import XCTest
import BlueBandCore
import BlueBandMapCore
@testable import BlueBandMap

/// Every screen in its important states, drawn on the iPhone of the test. The pictures are kept with the results for
/// people to look at; the tests only ask that something is drawn. The town and all that happens in it are invented.
extension AppModelPickerTests {
    // MARK: - The three tabs

    func testScreensOfAFirstStart() async throws {
        for dark in [false, true] {
            let model = makeModel(central: PickerCentral(), authMode: .missing, location: Town.stillPhone(), defaults: try Town.settings())
            let stage = try Stage(model, dark: dark)
            defer { stage.close() }
            for tab in AppRouter.Tab.allCases {
                stage.router.tab = tab
                try await keep("first-start-\(tab.rawValue)", of: stage)
            }
        }
    }

    func testScreensOfAConnectedBand() async throws {
        let model = try makeActivationModel(LaunchBandScript(installed: [band9Identity]))
        await model.connect(to: BandCandidate(id: Town.band.id, name: Town.band.name, rssi: -48))
        await waitUntil { model.rpkState == .ready }
        model.consume(.received(RideSender.hello("p-1")))
        let stage = try Stage(model)
        defer { stage.close() }
        try await keep("connected-watch", of: stage)
        stage.router.settingsPath = [.bandInfo]
        stage.router.tab = .settings
        try await keep("connected-info", of: stage)
        await model.disconnect()
    }

    func testEveryPageOfTheSettings() async throws {
        let pages: [AppRouter.Page] = [.display, .mapTheme, .signs, .speed, .vibration, .vehicle, .vietmapKeys, .authKey, .help, .tools, .about]
        let ride = try makeTownRide()
        ride.model.consume(.connected)
        ride.introduce("p-1")
        let stage = try Stage(ride.model)
        defer { stage.close() }
        for page in pages {
            stage.router.open(page)
            try await keep("page-\(page)", of: stage)
        }
        ride.model.bandDisplay.view = .text
        ride.model.bandDisplay.mapTheme = .dark
        let night = try Stage(ride.model, dark: true)
        defer { night.close() }
        for page in [AppRouter.Page.display, .signs, .tools] {
            night.router.open(page)
            try await keep("page-\(page)", of: night)
        }
    }

    // MARK: - From the search to the arrival

    func testScreensOfTheWayToARoute() async throws {
        let ride = try makeTownRide(), model = ride.model
        let stage = try Stage(model)
        defer { stage.close() }
        stage.router.tab = .navigate
        await waitUntil { ride.manager.updating }
        ride.move(0, 0, speed: 0)
        try await keep("map-without-destination", of: stage)
        stage.router.sheet = .placeSearch
        try await Task.sleep(for: .milliseconds(300))
        model.placeQuery = "cho ben thanh"
        await waitUntil({ !model.placeSuggestions.isEmpty }, timeout: .seconds(5))
        try await keep("search", of: stage)
        let market = try XCTUnwrap(model.placeSuggestions.first), picked = await model.selectPlace(market)
        XCTAssertTrue(picked)
        stage.router.sheet = nil
        try await keep("destination", of: stage)
        model.findRoutes()
        await waitUntil { model.routeOffer != nil }
        try await keep("routes-without-band", of: stage)
        model.consume(.connected)
        ride.introduce("p-1")
        model.pickRoute(1)
        try await keep("routes", of: stage)
        for (name, look) in [("night", Stage.Look(dark: true)), ("small", Stage.Look(size: CGSize(width: 375, height: 667))),
                             ("large-text", Stage.Look(textSize: .accessibility2))] {
            let other = try Stage(model, look)
            defer { other.close() }
            other.router.tab = .navigate
            try await keep("routes-\(name)", of: other)
        }
    }

    func testScreensOfARide() async throws {
        let ride = try makeTownRide(), model = ride.model
        let stage = try Stage(model)
        defer { stage.close() }
        stage.router.tab = .navigate
        await ride.start(page: "p-1", destination: Town.destination)
        try await keep("ride-begins", of: stage)
        ride.move(0, 0.003, speed: 9, course: 90)
        await waitUntil({ model.feed.shown?.distanceMeters ?? 0 > 0 && model.routePreviewPNG != nil }, timeout: .seconds(5))
        ride.move(0, 0.0044, speed: 15, course: 90)
        await waitUntil { (100...220).contains(model.feed.shown?.distanceMeters ?? 0) }
        try await keep("ride", of: stage)
        stage.router.sheet = .steps
        try await keep("ride-steps", of: stage)
        stage.router.sheet = nil
        for tab in [AppRouter.Tab.watch, .settings] {
            stage.router.tab = tab
            try await keep("ride-\(tab.rawValue)", of: stage)
        }
        stage.router.stop(model, thenDisconnect: true)
        try await keep("ride-question", of: stage)
        stage.router.question = nil
        model.bandDisplay.mapTheme = .dark
        model.bandDisplay.view = .text
        for (name, look) in [("night-text", Stage.Look(dark: true)), ("small", Stage.Look(size: CGSize(width: 375, height: 667)))] {
            let other = try Stage(model, look)
            defer { other.close() }
            other.router.tab = .navigate
            try await keep("ride-\(name)", of: other)
        }
        stage.router.tab = .navigate
        ride.move(0.012, 0.018, speed: 3, course: 90)
        await waitUntil { model.navigationState == .arrived }
        try await keep("arrived", of: stage)
    }

    func testScreensOfTrouble() async throws {
        let ride = try makeTownRide(), model = ride.model
        let stage = try Stage(model)
        defer { stage.close() }
        await ride.start(page: "p-1", destination: Town.destination)
        ride.move(0, 0.003, speed: 9, course: 90)
        await waitUntil { model.feed.shown != nil }
        model.consume(.disconnected)
        try await keep("lost-watch", of: stage)
        stage.router.tab = .navigate
        try await keep("lost-navigate", of: stage)
        model.consume(.trustRejected)
        stage.router.tab = .watch
        try await keep("changed-app-watch", of: stage)
        stage.router.sheet = .bandPicker
        try await keep("band-picker", of: stage)
        stage.router.sheet = nil
        ride.manager.authorization = .denied
        ride.location.locationManagerDidChangeAuthorization(ride.manager)
        model.applicationStateChanged("active")
        stage.router.tab = .navigate
        try await keep("no-permission-navigate", of: stage)
    }

    func testScreensWithLargeText() async throws {
        let ride = try makeTownRide()
        ride.model.consume(.connected)
        ride.introduce("p-1")
        let stage = try Stage(ride.model, Stage.Look(textSize: .accessibility2))
        defer { stage.close() }
        try await keep("large-text-watch", of: stage)
        stage.router.tab = .settings
        try await keep("large-text-settings", of: stage)
        stage.router.open(.display)
        try await keep("large-text-display", of: stage)
    }

    // MARK: - The large map

    /// With the library itself and a style from a file; nothing is asked from the provider.
    func testTheLargeMapHasItsLinesBelowTheNamesAlsoAfterItsColoursChanged() async throws {
        let ride = try makeTownRide(), model = ride.model
        model.bandDisplay.mapTheme = .light
        let stage = try Stage(model)
        defer { stage.close() }
        stage.router.tab = .navigate
        await waitUntil { ride.manager.updating }
        ride.move(0, 0, speed: 0)
        model.destinationLatitudeInput = Town.destination.0
        model.destinationLongitudeInput = Town.destination.1
        model.saveDestination()
        model.findRoutes()
        await waitUntil { model.routeOffer != nil }
        let lines = ["alternatives", "active", "travelled"].flatMap { ["bb-\($0)-casing", "bb-\($0)-line"] }
        let whole = ["background", "street", "street-primary"] + lines + ["names"]
        await waitUntil({ stage.layers == whole && stage.colour(of: "bb-active-line") == "#1f74ee" }, timeout: .seconds(20))
        XCTAssertEqual(stage.layers, whole)
        XCTAssertEqual(stage.colour(of: "bb-active-line"), "#1f74ee")
        XCTAssertEqual(stage.colour(of: "street-primary"), "#ffe08a", "the provider's style is dark")
        XCTAssertTrue(stage.hasShape("bb-active") && stage.hasShape("bb-alternatives"))
        XCTAssertFalse(stage.hasShape("bb-travelled"))
        await waitUntil { stage.trackingMode == 0 } // the whole routes, instead of the rider
        XCTAssertTrue((11...16).contains(stage.zoom), "\(stage.zoom)")

        model.bandDisplay.mapTheme = .dark
        await waitUntil({ stage.layers == whole && stage.colour(of: "bb-active-line") == "#168cff" }, timeout: .seconds(20))
        XCTAssertEqual(stage.layers, whole)
        XCTAssertEqual(stage.colour(of: "bb-active-line"), "#168cff")
        XCTAssertEqual(stage.colour(of: "street-primary"), "#60738f", "as it was delivered")
        XCTAssertTrue(stage.hasShape("bb-active"), "the style that was loaded again got the lines too")

        await ride.start(page: "p-1", destination: nil)
        ride.move(0, 0.003, speed: 9, course: 90)
        await waitUntil({ stage.trackingMode == 3 && stage.hasShape("bb-travelled") }, timeout: .seconds(5))
        XCTAssertEqual(stage.trackingMode, 3, "with the course at the top")
        XCTAssertEqual(stage.direction, 90, accuracy: 5)
        XCTAssertEqual(stage.zoom, 17, accuracy: 0.5)
        XCTAssertEqual(stage.locationManagerName, "FedLocationManager", "a GPS manager of the library would end the guidance on a locked iPhone")
        XCTAssertFalse(UserDefaults.standard.bool(forKey: MapOpening.key), "it was drawn")
        model.stopNavigation()
    }

    func testAMapThatEndedTheAppIsNotOpenedAgainByItself() throws {
        let settings = try Town.settings()
        let first = MapOpening(defaults: settings)
        XCTAssertFalse(first.isHeld)
        first.began()
        // Here the app ends, and nothing has said that the map was drawn.
        let second = MapOpening(defaults: settings)
        XCTAssertTrue(second.isHeld)
        second.ended()
        XCTAssertTrue(MapOpening(defaults: settings).isHeld, "leaving the tab tells nothing about the map")
        second.release()
        XCTAssertFalse(second.isHeld)
        XCTAssertFalse(MapOpening(defaults: settings).isHeld)
        second.began()
        second.ended()
        XCTAssertFalse(MapOpening(defaults: settings).isHeld)
    }

    // MARK: - Words and signs

    func testEverySignIsKnownToTheSystem() {
        for symbol in Symbol.allCases { XCTAssertNotNil(UIImage(systemName: symbol.rawValue), symbol.rawValue) }
    }

    func testAMessageLeadsToWhereItIsSolved() async throws {
        let model = try makeRide().model
        model.consume(.trustRejected)
        XCTAssertEqual(ErrorCard.Remedy(for: try XCTUnwrap(model.errorMessage)), .resetFingerprint)
        XCTAssertEqual(ErrorCard.Remedy(for: "Hãy lưu AuthKey trước."), .page(.authKey))
        XCTAssertEqual(ErrorCard.Remedy(for: "Service/API key không đúng"), .page(.vietmapKeys))
        XCTAssertEqual(ErrorCard.Remedy(for: "Hãy bật Vị trí trong Cài đặt của iPhone."), .systemSettings)
        XCTAssertNil(ErrorCard.Remedy(for: "Vòng không phản hồi."))
    }

    func testTheLinkIsNamedInPlainWords() async throws {
        let ride = try makeRide()
        XCTAssertEqual(ride.model.bandLink, .off)
        XCTAssertEqual(ride.model.bandPageText, "—")
        ride.model.consume(.connected)
        ride.introduce("p-1")
        XCTAssertEqual(ride.model.bandLink, .on)
        XCTAssertEqual(ride.model.bandLinkText, "App trên vòng: Đã xác thực")
        XCTAssertEqual(ride.model.bandPageText, "Bản v47")
        ride.model.consume(.disconnected)
        XCTAssertEqual(ride.model.bandLink, .lost)
        XCTAssertEqual(ride.model.bandPageText, "—")
    }

    func testASecondTapOnATabLeadsBackToItsFirstPage() {
        let router = AppRouter()
        router.sheet = .placeSearch
        router.open(.vietmapKeys)
        XCTAssertNil(router.sheet, "the page would open behind it")
        XCTAssertEqual(router.tab, .settings)
        router.choose(.watch)
        XCTAssertEqual(router.settingsPath, [.vietmapKeys], "it is still open when the owner comes back")
        router.choose(.settings)
        XCTAssertEqual(router.settingsPath, [.vietmapKeys])
        router.choose(.settings)
        XCTAssertEqual(router.settingsPath, [])
    }

    // MARK: - Tools

    private func makeTownRide() throws -> Ride {
        let style = try Town.styleFile()
        return try makeRide(
            routeTransport: TownTransport(), placeTransport: TownTransport(), remembered: Town.band,
            // Blank, so that nothing goes to the provider when the app prepares its map.
            tileMapKey: " ", mapStyle: { _ in style }, render: { try Town.picture(of: $0) }
        )
    }

    private func keep(_ name: String, of stage: Stage, file: StaticString = #filePath, line: UInt = #line) async throws {
        let image = try await stage.picture()
        let attachment = XCTAttachment(data: try XCTUnwrap(image.jpegData(compressionQuality: 0.8)), uniformTypeIdentifier: "public.jpeg")
        attachment.name = "screen-\(name)\(stage.look.dark ? "-dark" : "")"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertGreaterThan(Stage.colours(in: image), 8, "\(name) is blank", file: file, line: line)
    }
}

/// The app in a window of its own.
@MainActor
private final class Stage {
    struct Look {
        var dark = false
        var textSize = DynamicTypeSize.large
        /// Nil for the whole screen.
        var size: CGSize?
    }

    let router = AppRouter()
    let look: Look
    private let window: UIWindow

    convenience init(_ model: AppModel, dark: Bool) throws { try self.init(model, Look(dark: dark)) }

    init(_ model: AppModel, _ look: Look = Look()) throws {
        self.look = look
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        if let size = look.size { window.frame = CGRect(origin: .zero, size: size) }
        window.overrideUserInterfaceStyle = look.dark ? .dark : .light
        window.rootViewController = UIHostingController(
            rootView: ContentView(model: model, router: router).environment(\.scenePhase, .active).dynamicTypeSize(look.textSize)
        )
        window.makeKeyAndVisible()
    }

    func close() {
        window.isHidden = true
        window.rootViewController = nil
    }

    /// The screen after it has settled.
    func picture() async throws -> UIImage {
        try await Task.sleep(for: .milliseconds(900))
        // The map draws with OpenGL, which a picture of the window may leave out.
        var stills: [UIImageView] = []
        for view in views(where: { NSStringFromClass(type(of: $0)) == "GLKView" }) {
            guard let image = view.perform(NSSelectorFromString("snapshot"))?.takeUnretainedValue() as? UIImage else { continue }
            let still = UIImageView(image: image)
            still.frame = view.frame
            view.superview?.insertSubview(still, aboveSubview: view)
            stills.append(still)
        }
        defer { for still in stills { still.removeFromSuperview() } }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        return UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
    }

    /// How many different colours a small copy of the picture has.
    static func colours(in image: UIImage) -> Int {
        let width = 60, height = 130
        guard let source = image.cgImage,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return 0 }
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        var seen = Set<Int>()
        for pixel in 0..<(width * height) {
            let red = Int(bytes[pixel * 4]) / 8, green = Int(bytes[pixel * 4 + 1]) / 8, blue = Int(bytes[pixel * 4 + 2]) / 8
            seen.insert(red * 1_024 + green * 32 + blue)
        }
        return seen.count
    }

    private func views(where matches: (UIView) -> Bool) -> [UIView] {
        var found: [UIView] = [], rest: [UIView] = [window]
        while let view = rest.popLast() {
            if matches(view) { found.append(view) }
            rest += view.subviews
        }
        return found
    }

    // MARK: The map library, which the tests do not link: everything is asked by name.

    private var map: UIView? { views { NSStringFromClass(type(of: $0)).hasSuffix("MGLMapView") }.first }
    private var style: NSObject? { map?.value(forKey: "style") as? NSObject }

    private func layer(_ name: String) -> NSObject? {
        (style?.value(forKey: "layers") as? [NSObject])?.first { $0.value(forKey: "identifier") as? String == name }
    }

    var layers: [String] { (style?.value(forKey: "layers") as? [NSObject] ?? []).compactMap { $0.value(forKey: "identifier") as? String } }
    var zoom: Double { (map?.value(forKey: "zoomLevel") as? NSNumber)?.doubleValue ?? -1 }
    var direction: Double { (map?.value(forKey: "direction") as? NSNumber)?.doubleValue ?? -1 }
    /// 0 stands still, 1 follows, 3 follows with the course at the top.
    var trackingMode: Int { (map?.value(forKey: "userTrackingMode") as? NSNumber)?.intValue ?? -1 }
    var locationManagerName: String? {
        (map?.value(forKey: "locationManager") as? NSObject).map { String(describing: type(of: $0)) }
    }

    func hasShape(_ source: String) -> Bool {
        let sources = style?.value(forKey: "sources") as? Set<NSObject> ?? []
        return sources.first { $0.value(forKey: "identifier") as? String == source }?.value(forKey: "shape") != nil
    }

    func colour(of layer: String) -> String? {
        guard let color = (self.layer(layer)?.value(forKey: "lineColor") as? NSExpression)?.constantValue as? UIColor else { return nil }
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        guard color.getRed(&red, green: &green, blue: &blue, alpha: nil) else { return nil }
        return String(format: "#%02x%02x%02x", Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded()))
    }
}

/// Streets on a grid around 0,0, and three ways from there to a market.
private enum Town {
    static let destination = ("0.012", "0.018")
    static let band = RememberedBand(id: UUID(uuidString: "70000000-0000-0000-0000-000000000009")!, name: "Xiaomi Smart Band 9", lastConnectedAt: Date())

    static func settings() throws -> UserDefaults { try XCTUnwrap(UserDefaults(suiteName: "screens-" + UUID().uuidString)) }

    @MainActor static func stillPhone() -> ForegroundLocationClient {
        ForegroundLocationClient(manager: TestLocationManager(), makeBackgroundActivity: { nil }, servicesEnabled: { true })
    }

    /// What the Band gets as its map.
    @MainActor static func picture(of request: VietmapSnapshotRequest) throws -> VietmapSnapshotOutput {
        let renderer = ImageRenderer(content: SampleTown(isLight: request.isLight).frame(width: 192, height: 490))
        renderer.scale = 2
        let configuration = try VietmapSnapshotConfiguration.make(request)
        return VietmapSnapshotOutput(image: try XCTUnwrap(renderer.cgImage), retainedFillLayers: 0, retainedLineLayers: 0,
            retainedSymbolLayers: 0, zoom: configuration.zoom, styleLoadMilliseconds: 0, snapshotMilliseconds: 0,
            cacheState: "fixture", configuration: configuration)
    }

    /// The style of the large map, dark like the one of the provider.
    static func styleFile() throws -> URL {
        func streets(_ isPrimary: Bool) -> [String: Any] {
            var lines: [[[Double]]] = []
            for number in 0...20 where (number % 5 == 0) == isPrimary {
                let place = Double(number) * 0.002 - 0.01
                lines.append([[-0.01, place], [0.03, place]])
                lines.append([[place, -0.01], [place, 0.03]])
            }
            let geometry: [String: Any] = ["type": "MultiLineString", "coordinates": lines]
            let feature: [String: Any] = ["type": "Feature", "properties": [String: Any](), "geometry": geometry]
            return ["type": "geojson", "data": feature]
        }
        let layers: [[String: Any]] = [
            ["id": "background", "type": "background", "paint": ["background-color": "#050e16"]],
            ["id": "street", "type": "line", "source": "streets", "paint": ["line-color": "#2f4057", "line-width": 6] as [String: Any]],
            ["id": "street-primary", "type": "line", "source": "avenues", "paint": ["line-color": "#60738f", "line-width": 11] as [String: Any]],
            ["id": "names", "type": "symbol", "source": "streets", "layout": ["symbol-placement": "line"]],
        ]
        let style: [String: Any] = [
            "version": 8, "name": "town", "sources": ["streets": streets(false), "avenues": streets(true)], "layers": layers,
        ]
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("town-\(UUID().uuidString).json")
        try JSONSerialization.data(withJSONObject: style).write(to: file)
        return file
    }

    private struct Way { let minutes: Double, corners: [(latitude: Double, longitude: Double)], streets: [String] }

    private static let ways = [
        Way(minutes: 8, corners: [(0, 0), (0, 0.006), (0.012, 0.006), (0.012, 0.018)], streets: ["Nguyễn Huệ", "Lê Lợi", "Phan Bội Châu"]),
        Way(minutes: 9, corners: [(0, 0), (0, 0.018), (0.012, 0.018)], streets: ["Nguyễn Huệ", "Hàm Nghi"]),
        Way(minutes: 12, corners: [(0, 0), (0.014, 0), (0.014, 0.02), (0.012, 0.02), (0.012, 0.018)],
            streets: ["Đồng Khởi", "Lý Tự Trọng", "Trương Định", "Phan Bội Châu"]),
    ]

    static func routes(_ count: Int) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["code": "OK", "paths": ways.prefix(count).map(path)] as [String: Any])
    }

    private static func path(_ way: Way) -> [String: Any] {
        var points = [way.corners[0]], instructions: [[String: Any]] = [], total = 0.0, before = (north: 0.0, east: 0.0)
        for (index, street) in way.streets.enumerated() {
            let from = way.corners[index], to = way.corners[index + 1], first = points.count - 1
            let leg = (north: to.latitude - from.latitude, east: to.longitude - from.longitude)
            let parts = Int((max(abs(leg.north), abs(leg.east)) / 0.002).rounded())
            for part in 1...parts {
                let share = Double(part) / Double(parts)
                points.append((from.latitude + leg.north * share, from.longitude + leg.east * share))
            }
            let meters = hypot(leg.north, leg.east) * 111_195, turn = before.north * leg.east - before.east * leg.north
            let heading = Int((atan2(leg.east, leg.north) * 180 / .pi + 360).rounded()) % 360
            instructions.append(["distance": meters, "heading": heading, "sign": turn == 0 ? 0 : turn > 0 ? 2 : -2,
                                 "interval": [first, points.count - 1], "street_name": street])
            total += meters
            before = leg
        }
        instructions.append(["distance": 0, "heading": 0, "sign": 4, "interval": [points.count - 1, points.count - 1], "street_name": ""])
        return ["distance": total, "time": way.minutes * 60_000, "points_encoded": true, "points": encoded(points), "instructions": instructions]
    }

    /// The provider's way to write a line: differences in 1/100,000 degree, five bits per letter.
    private static func encoded(_ points: [(latitude: Double, longitude: Double)]) -> String {
        var letters: [UInt8] = [], last = (latitude: 0, longitude: 0)
        func write(_ value: Int) {
            var rest = value < 0 ? ~(value << 1) : value << 1
            while rest >= 32 { letters.append(UInt8((32 | rest & 31) + 63)); rest >>= 5 }
            letters.append(UInt8(rest + 63))
        }
        for point in points {
            let place = (latitude: Int((point.latitude * 100_000).rounded()), longitude: Int((point.longitude * 100_000).rounded()))
            write(place.latitude - last.latitude)
            write(place.longitude - last.longitude)
            last = place
        }
        return String(decoding: letters, as: UTF8.self)
    }
}

/// Answers for the route, the search and the picked place.
private struct TownTransport: MapHTTPTransport {
    func execute(_ request: MapHTTPRequest) async throws -> MapHTTPResponse {
        let items = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let body: Data = switch request.url.path {
        case let path where path.contains("autocomplete"):
            Data(#"[{"ref_id":"a","name":"Chợ Bến Thành","address":"Phường Bến Thành","display":"Chợ Bến Thành,Phường Bến Thành","distance":2.4},{"ref_id":"b","name":"Ga Bến Thành","address":"Quảng trường Quách Thị Trang, Phường Bến Thành","display":"Ga Bến Thành,Phường Bến Thành","distance":0.65}]"#.utf8)
        case let path where path.contains("place"):
            Data(#"{"display":"Chợ Bến Thành,Phường Bến Thành","name":"Chợ Bến Thành","address":"Phường Bến Thành","lat":0.012,"lng":0.018}"#.utf8)
        default:
            try Town.routes(items.contains { $0.name == "alternative" } ? 3 : 1)
        }
        return MapHTTPResponse(statusCode: 200, headers: ["Content-Type": "application/json"], body: body)
    }
}
