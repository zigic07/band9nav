import Combine
import CoreLocation
import Foundation
import UIKit
import BlueBandCore
import BlueBandMapCore
import BlueBandProtocol

enum RPKState: Equatable, Sendable { case locked, waiting, ready, failed(String) }
enum EchoDelivery: String, Equatable, Sendable { case sent, acknowledged, failed, received }
enum LiveNavigationState: Equatable, Sendable {
    case idle, waitingForGPS, routing, transferring, navigating, gpsLow, limitedMap, rerouting, arrived
    case failed(String)
}
enum NavigationRuntimeError: Swift.Error { case bandDisplayFailed(String) }

/// Limits for "Kích hoạt app trên vòng" (ADR 0025). The Android hold and the settle time are the
/// ones Navil uses.
struct BandActivationTiming: Sendable {
    var androidHold: Duration = .seconds(3)
    var settle: Duration = .seconds(1)
    var linkLimit: Duration = .seconds(20)
    var answerLimit: Duration = .seconds(8)
}

struct EchoEntry: Identifiable, Equatable, Sendable {
    let id: String
    let source: ApplicationEnvelope.Source
    let text: String
    var delivery: EchoDelivery
}

@MainActor
final class AppModel: ObservableObject {
    static let fixedNavigationMarker = ScreenPoint(x: 96, y: 353)
    private struct SnapshotRefreshRequest {
        let route: RoutePlan
        let progress: RouteProgress
        let location: CLLocation
        let tileMapKey: String
        let bearingDegrees: Double
        /// Without a route: only the streets around the rider.
        var isFree = false
        var isLight = false
        var queuedAt = Date()
    }
    private struct PreparedSnapshot {
        let request: SnapshotRefreshRequest
        let snapshot: VietmapSnapshotOutput
        let encoded: SnapshotImageOutput
        let asset: RenderAsset
        let preview: RenderNavigationPreview
        let startedAt: Date
        let readyAt: Date
    }
    @Published private(set) var importedKeyCandidates: [MiFitnessBandKey] = []
    @Published private(set) var keyImportMessage: String?
    @Published var authKeyInput = ""
    @Published var tileMapKeyInput = ""
    @Published var serviceKeyInput = ""
    @Published var destinationLatitudeInput: String
    @Published var destinationLongitudeInput: String
    // Band 9 fork: destination search (Vietmap Autocomplete v4 + Place v4).
    @Published var placeQuery = ""
    @Published private(set) var placeSuggestions: [PlaceSuggestion] = []
    @Published private(set) var placeSearchMessage: String?
    @Published private(set) var isSearchingPlaces = false
    @Published private(set) var resolvingPlaceID: String?
    @Published private(set) var destinationName: String
    /// The "latitude,longitude" text `destinationName` was picked for; hand-edited coordinates drop the name.
    private var destinationNameOwner: String
    private var placeSearchTask: Task<Void, Never>?
    private var placeSearchGeneration = 0
    private var placeSearchIsActive = false
    @Published var echoInput = "PING"
    @Published private(set) var hasSavedKey = false
    @Published private(set) var hasServiceKey = false
    @Published private var mapKey: String?
    var hasTileMapKey: Bool { mapKey != nil }
    /// For the large map on the iPhone. The address contains the key: neither may be logged.
    var mapStyleURL: URL? { mapKey.flatMap(mapStyle) }
    @Published private(set) var candidates: [BandCandidate] = []
    @Published private(set) var rememberedBand: RememberedBand?
    @Published private(set) var sessionState: SessionState = .idle
    @Published private(set) var rpkState: RPKState = .locked
    @Published private(set) var snapshot = BandSnapshot()
    @Published private(set) var events: [EchoEntry] = []
    @Published private(set) var navigationState: LiveNavigationState = .idle
    @Published private(set) var routePreviewPNG: Data?
    @Published private(set) var routePreviewTiles: (viewport: CorridorViewport, images: [CorridorCell: UIImage], isLight: Bool)?
    @Published private(set) var navigationStart: GeoPoint?
    @Published private(set) var navigationDestination: GeoPoint?
    @Published private(set) var navigationRouteDistanceMeters: Int?
    @Published private(set) var navigationAlternativePathCount: Int?
    @Published private(set) var navigationInstructions: [RouteInstruction] = []
    private var navigationDebugLog = NavigationDebugLog()
    /// Not published, because every line would redraw every screen. The log page asks for it once a second.
    var navigationDebugEntries: [NavigationDebugEntry] { navigationDebugLog.entries }
    /// Sign-ins and quick-app packets; unlike the navigation log it is not reset by a new navigation.
    @Published private(set) var bandLog: [BandLogEntry] = []
    @Published private(set) var errorMessage: String?
    @Published private(set) var locationNeedsSettings = false
    @Published private(set) var lastMapFixAgeMilliseconds: Int?
    @Published private(set) var latencyViolations = 0
    @Published private(set) var isNavigationRunning = false
    @Published private(set) var automaticTestStatus = ""
    @Published private(set) var observedRPK = "Chưa đọc phiên bản"
    @Published private(set) var preparedPerformanceTrace: Data?
    @Published private(set) var preparedTraceID: UUID?
    /// What the owner chose for the Band; saved and sent at once (ADR 0027).
    @Published var bandDisplay: BandDisplaySettings { didSet { bandDisplayChanged(from: oldValue) } }
    /// The page that runs on the Band; nil until it has introduced itself.
    @Published private(set) var bandPage: BandPage?
    @Published private(set) var vibrationTestMessage: String?
    /// For the map, the banner and the picture of the Band on the iPhone.
    let feed = RideFeed()
    @Published var routeVehicle: RouteVehicle { didSet { routeVehicleChanged(from: oldValue) } }
    /// The routes that the owner looks at before a ride.
    @Published private(set) var routeOffer: RouteOffer?
    @Published private(set) var isFindingRoutes = false
    @Published private(set) var routeMessage: String?
    /// Map and speed on the Band while no ride is guided (ADR 0028).
    @Published private(set) var isFreeDriving = false
    /// The Band ended the link. Only `reconnect()` or `disconnect()` leave this state.
    @Published private(set) var isLinkLost = false
    /// When battery, model and firmware were read; the Band is asked once per connection.
    @Published private(set) var proofReadAt: Date?
    private var navigationReplay: NavigationReplay?
    private var automaticRunID: UUID?
    private var automaticFinishTask: Task<Void, Never>?
    private var automaticHealthTask: Task<Void, Never>?
    private var exportOwner = UUID()
    private var probeRPKMatches = false
    private var automaticPreflight = false
    private var automaticTurnFixes: Set<Int> = []
    private var automaticArrivalAcknowledged = false
    private var automaticFullFlow = false
    private var automaticDraining = false
    private var automaticZoomOverride: Double?

    let performanceTrace: PerformanceTraceRecorder
    private let performanceFixes: PerformanceFixTracker
    @Published var performanceEnabled = true
    @Published var performanceVisualMarker = false
    @Published var performanceCaseID = ""
    @Published var performanceGPSSource: NavigationMeasurement.GPSSource = .unknown
    @Published var performanceMapMode: NavigationMeasurement.MapMode = .automatic
    @Published private(set) var activeMeasurement: NavigationMeasurement?
    @Published private(set) var performanceDiagnosticsStatus = "Chưa chụp chẩn đoán"
    private var performanceProbeRequest: String?
    private var transportProbeRequest: String?
    private var performanceProbeSession: String?
    private var performanceProbeDeadline: TimeInterval = 0
    private var performanceProbeTask: Task<Void, Never>?
    private var performanceProbeTimeoutTask: Task<Void, Never>?
    private var receivedResourceProbe = false
    private var receivedTransportProbe = false
    private var receivedCallbackProbe = false
    private var requiresCallbackProbe = false

    private let keyStore: any AuthKeyStoreProtocol
    private let vietmapKeyStore: any VietmapKeyStoreProtocol
    private let bandStore: any RememberedBandStoreProtocol
    private let trustedRPKStore: any TrustedRPKStore
    private let central: any BandCentralProtocol
    private let session: BandSession
    private let routeClient: VietmapRouteClient
    private let placeClient: VietmapPlaceClient
    private let snapshotRenderer: VietmapSnapshotRenderer
    private let snapshotRender: @MainActor (VietmapSnapshotRequest) async throws -> VietmapSnapshotOutput
    private let cellRender: @Sendable (VietmapSnapshotRequest, VietmapSnapshotConfiguration, CorridorCell) async throws -> Data
    private let usesCPURenderer: Bool
    private let replayFactory: @MainActor (Bool) -> NavigationReplay
    private var corridorWarmTask: Task<Void, Never>?
    private let locationClient: ForegroundLocationClient
    private let renderCoordinator: RouteCardRenderCoordinator
    private let routeCardSender: any RouteCardSessionSending
    private let corridorLink: CorridorLink
    private let updateClock: any BlueBandClock
    private let defaults: UserDefaults
    private let scanDuration: Duration
    private var scanGeneration = 0
    private var eventTask: Task<Void, Never>?
    private let activationTiming: BandActivationTiming
    private var activationTask: Task<Void, Never>?
    private var connectionTask: Task<Void, Swift.Error>?
    private var connectedBand: BandCandidate?
    private var routeSearchTask: Task<Void, Never>?
    private let routeFixLimit: Duration
    private let mapStyle: @MainActor (String) -> URL?
    private var navigationTask: Task<Void, Never>?
    private var navigationGeneration = 0
    private var rerouteTask: Task<Void, Never>?
    private var pendingReroute: (route: RoutePlan, origin: GeoPoint)?
    private var applicationState = "active"
    private var displayedFixTimestamp: Date?
    private var updateTask: Task<Void, Never>?
    private var updateCoalescer = NavigationUpdateCoalescer()
    private var updateSequence = 0
    private var activeSceneID: String?
    private var activeSnapshotConfiguration: VietmapSnapshotConfiguration?
    private var activeSnapshotAnchor: GeoPoint?
    private var lastSnapshotRefreshStartedAt: Date?
    private var snapshotRetryAfter = Date.distantPast
    private var navigationStartedMilliseconds = AppModel.nowMilliseconds()
    private var lastGPSHealth = ""
    private var navigationScreenIsActive = false
    private var gpsWaitMilliseconds = 0
    private var routeRequestMilliseconds = 0
    private var pendingSnapshotRefresh: SnapshotRefreshRequest?
    private var snapshotRefreshTask: Task<Void, Never>?
    private var nextSnapshotPreparation: Task<PreparedSnapshot, Swift.Error>?
    private var snapshotIsTransmitting = false
    private var lastMapDisplayedAt: Date?
    private var guidanceBearingPolicy = GuidanceBearingPolicy()
    private var corridorPlane: VietmapSnapshotConfiguration?
    private var corridorRoute: RoutePlan?
    private var corridorLatest: SnapshotRefreshRequest?
    private var pendingCorridorCells: SnapshotRefreshRequest?
    private var pendingCorridorView: SnapshotRefreshRequest?
    private var corridorTask: Task<Void, Never>?
    private var corridorViewTask: Task<Void, Never>?
    private var corridorCloseTask: Task<Void, Never>?
    private var corridorGeneration = 0
    private var corridorUnavailable = false
    /// A page that has just started may still be busy; the ride asks again later.
    private var corridorRetryAt = 0.0
    private var corridorLastReset = "none"
    private var corridorCellProgress: [CorridorCell: RouteProgress] = [:]
    private var corridorCellImages: [CorridorCell: UIImage] = [:]
    private var corridorIsLight = false

    private let uptime: @MainActor () -> Double
    private let heartbeat: Duration
    private var heartbeatTask: Task<Void, Never>?
    private var ride = RideDisplay()
    /// Stands for the picture in guidance as long as the Band shows none.
    private var rideScene = ""
    private var latestFix: SnapshotRefreshRequest?
    private var latestFixAt = 0.0
    private var latestStatus = NavigationStatus.navigating
    private var lastGuidanceAt = 0.0
    private var lastMapPosition: GeoPoint?
    private var startupStatus: (text: String, sentAt: Double)?
    private var stopDelivery: Task<Void, Never>?
    private var keeper = BandApplicationKeeper()
    private var lastConnectedAt: Double?
    /// How long the Band keeps showing how a ride ended, before map and speed return without a route.
    private let freePauses: (stop: Duration, arrival: Duration)
    private var freeDrivingStart: Task<Void, Never>?
    /// The last direction in which the rider without a route really moved.
    private var freeBearing: Double?
    /// Where they have been, and since when.
    private var freePlace: (point: GeoPoint?, since: Double) = (nil, 0)
    private var hasAskedForPage = false
    // Work that was cancelled may end later than its successor starts, and then must not touch it.
    private var updateOwner = 0
    private var snapshotOwner = 0

    init(
        keyStore: any AuthKeyStoreProtocol,
        vietmapKeyStore: any VietmapKeyStoreProtocol,
        bandStore: any RememberedBandStoreProtocol,
        trustedRPKStore: any TrustedRPKStore,
        central: any BandCentralProtocol,
        session: BandSession,
        routeClient: VietmapRouteClient,
        placeClient: VietmapPlaceClient? = nil,
        snapshotRenderer: VietmapSnapshotRenderer,
        locationClient: ForegroundLocationClient,
        routeCardSession: (any RouteCardSessionSending)? = nil,
        snapshotRender: (@MainActor (VietmapSnapshotRequest) async throws -> VietmapSnapshotOutput)? = nil,
        cellRender: (@Sendable (VietmapSnapshotRequest, VietmapSnapshotConfiguration, CorridorCell) async throws -> Data)? = nil,
        updateClock: any BlueBandClock = ContinuousBlueBandClock(),
        defaults: UserDefaults = .standard,
        scanDuration: Duration = .seconds(15),
        performanceTrace: PerformanceTraceRecorder? = nil,
        replayFactory: @escaping @MainActor (Bool) -> NavigationReplay = { NavigationReplay(fullFlow: $0) },
        activation: BandActivationTiming = BandActivationTiming(),
        uptime: @escaping @MainActor () -> Double = { ProcessInfo.processInfo.systemUptime },
        heartbeat: Duration = .seconds(1),
        freePauses: (stop: Duration, arrival: Duration) = (.seconds(5), .seconds(30)),
        routeFixLimit: Duration = .seconds(15),
        mapStyle: @escaping @MainActor (String) -> URL? = { VietmapSnapshotRenderer.styleURL(tileMapKey: $0) }
    ) {
        activationTiming = activation
        self.uptime = uptime
        self.heartbeat = heartbeat
        self.freePauses = freePauses
        self.routeFixLimit = routeFixLimit
        self.mapStyle = mapStyle
        routeVehicle = defaults.string(forKey: Self.routeVehicleKey).flatMap(RouteVehicle.init) ?? .motorcycle
        bandDisplay = defaults.data(forKey: Self.bandDisplayKey)
            .flatMap { try? JSONDecoder().decode(BandDisplaySettings.self, from: $0) } ?? BandDisplaySettings()
        let trace = performanceTrace ?? PerformanceTraceRecorder(directory:
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("PerformanceTraces", isDirectory: true))
        self.performanceTrace = trace
        self.performanceFixes = PerformanceFixTracker(trace: trace)
        Task { await session.setPerformanceObserver { event, metrics in
            let request: String? = { if case let .string(value)? = metrics["requestId"] { return value }; return nil }()
            trace.record(event, requestID: request, metrics: metrics)
        } }
        self.keyStore = keyStore
        self.vietmapKeyStore = vietmapKeyStore
        self.bandStore = bandStore
        self.trustedRPKStore = trustedRPKStore
        self.central = central
        self.session = session
        self.routeClient = routeClient
        self.placeClient = placeClient ?? VietmapPlaceClient(transport: URLSessionHTTPTransport())
        self.snapshotRenderer = snapshotRenderer
        self.snapshotRender = snapshotRender ?? { try await snapshotRenderer.render($0) }
        let cpuRenderer = snapshotRenderer.backgroundRenderer
        Task { await cpuRenderer.setPerformanceObserver {
            guard let ownedTrace = trace.activeSessionID else { return nil }
            return { event, metrics in
                trace.record(event, expectedSessionID: ownedTrace, metrics: metrics)
            }
        } }
        self.cellRender = cellRender ?? { try await cpuRenderer.renderCell($0, plane: $1, cell: $2) }
        self.usesCPURenderer = cellRender == nil
        self.replayFactory = replayFactory
        self.locationClient = locationClient
        self.updateClock = updateClock
        self.defaults = defaults
        self.scanDuration = scanDuration
        let sender = routeCardSession ?? BandSessionRouteCardSender(session: session)
        self.routeCardSender = sender
        self.corridorLink = CorridorLink { try await sender.sendAwaitingAcknowledgement(topic: $0, body: $1) }
        self.renderCoordinator = RouteCardRenderCoordinator(session: sender, transferWindow: 4)
        destinationLatitudeInput = defaults.string(forKey: "destinationLatitude") ?? ""
        destinationLongitudeInput = defaults.string(forKey: "destinationLongitude") ?? ""
        destinationName = defaults.string(forKey: "destinationName") ?? ""
        destinationNameOwner = defaults.string(forKey: "destinationNameOwner") ?? ""
        rememberedBand = bandStore.load()
        do { hasSavedKey = try keyStore.load() != nil }
        catch { errorMessage = "Không đọc được AuthKey trong Keychain." }
        loadVietmapKeyHealth()
        locationClient.onHealthChange = { [weak self] in
            guard let self, navigationReplay == nil else { return }
            if locationNeedsSettings != locationClient.needsSettings { locationNeedsSettings = locationClient.needsSettings }
            // Every fix calls this. Only what changes is worth a line.
            guard lastGPSHealth != locationClient.lastEvent else { return }
            lastGPSHealth = locationClient.lastEvent
            logNavigation("gps.health", locationClient.diagnostic)
        }
        locationClient.onFixObserved = { [weak self] location, accepted, reason in
            guard let self, navigationReplay == nil else { return }
            performanceFixes.received(timestamp: location.timestamp, accuracy: location.horizontalAccuracy,
                speed: location.speed, accepted: accepted, reason: reason)
            if reason != "invalidOrOld" { feed.moved(to: location) }
        }
        Task { [weak self, changes = session.log.changes] in
            for await _ in changes {
                guard let self else { return }
                bandLog = self.session.log.snapshot()
            }
        }
        corridorLink.onDisplay = { [weak self] view, seq in self?.corridorDisplayed(view, sequence: seq) }
        corridorLink.onViewRequest = { [weak self] view, seq, timestamp, missing in
            guard let self else { return }
            if automaticRunID != nil, let fixID = performanceFixes.identifier(timestamp) {
                let phase: NavigationMeasurement.Phase = automaticTurnFixes.contains(fixID)
                    ? .turn : missing > 0 ? .coverage : .cached
                self.performanceTrace.record("measurement.phase", fixID: fixID,
                    metrics: ["phase": .string(phase.rawValue), "basis": .string("viewport-request")])
            }
            self.performanceTrace.record("map.view.request", fixID: performanceFixes.identifier(timestamp),
                scene: activeSceneID, epoch: corridorLink.epoch, viewSequence: seq,
                metrics: ["x": .number(Double(view.x)), "y": .number(Double(view.y)), "missingCells": .number(Double(missing))])
        }
        feed.offer(nil, destination: destination)
    }

    var pickerCandidates: [BandCandidate] { BandCandidateOrdering.order(candidates, remembered: rememberedBand) }

    func saveKey() {
        errorMessage = nil
        do {
            try keyStore.save(AuthKey(hex: authKeyInput))
            authKeyInput = ""
            hasSavedKey = true
        } catch is AuthKey.ValidationError {
            errorMessage = "AuthKey phải có đúng 32 ký tự hex. Giá trị không được ghi log."
        } catch { errorMessage = "Không lưu được AuthKey vào Keychain." }
    }

    func deleteKey() {
        do { try keyStore.delete(); authKeyInput = ""; hasSavedKey = false }
        catch { errorMessage = "Không xóa được AuthKey khỏi Keychain." }
    }

    // Band 9 fork: read the AuthKey from the Mi Fitness folder the user picked in Files.
    func importMiFitnessKeys(from url: URL) {
        errorMessage = nil
        keyImportMessage = nil
        importedKeyCandidates = []
        do {
            let keys = try MiFitnessKeyReader.load(from: url)
            if keys.count == 1, let only = keys.first {
                useImportedKey(only)
            } else {
                importedKeyCandidates = keys
                keyImportMessage = "Tìm thấy \(keys.count) khóa. Chọn đúng band của bạn."
            }
        } catch MiFitnessKeyReader.Failure.noManifest {
            keyImportMessage = "Không thấy VirtualDevice_registerList/manifest.sqlite. Hãy chọn đúng thư mục Mi Fitness trong “Trên iPhone”."
        } catch MiFitnessKeyReader.Failure.noKeys(let details) {
            keyImportMessage = "Không tìm thấy encryptKey. Mở Mi Fitness, đồng bộ band rồi thử lại. (\(details))"
        } catch {
            keyImportMessage = "Không đọc được dữ liệu Mi Fitness."
        }
    }

    func useImportedKey(_ candidate: MiFitnessBandKey) {
        errorMessage = nil
        do {
            try keyStore.save(AuthKey(hex: candidate.hex))
            authKeyInput = ""
            hasSavedKey = true
            importedKeyCandidates = []
            keyImportMessage = "Đã lưu AuthKey của \(candidate.label)."
        } catch {
            keyImportMessage = "Không lưu được AuthKey vào Keychain."
        }
    }

    func saveVietmapKey(_ kind: VietmapKeyKind) {
        errorMessage = nil
        do {
            let value = kind == .tileMap ? tileMapKeyInput : serviceKeyInput
            try vietmapKeyStore.save(value, kind: kind)
            if kind == .tileMap { tileMapKeyInput = ""; mapKey = loadVietmapKey(.tileMap) }
            else { serviceKeyInput = ""; hasServiceKey = true }
            if kind == .tileMap { updateNavigationPrewarming() }
        } catch { errorMessage = "Không lưu được cấu hình Vietmap vào Keychain." }
    }

    func deleteVietmapKey(_ kind: VietmapKeyKind) {
        do {
            try vietmapKeyStore.delete(kind)
            if kind == .tileMap { tileMapKeyInput = ""; mapKey = nil }
            else { serviceKeyInput = ""; hasServiceKey = false }
            if kind == .tileMap { updateNavigationPrewarming() }
        } catch { errorMessage = "Không xóa được cấu hình Vietmap khỏi Keychain." }
    }

    func saveDestination() {
        guard destination != nil else {
            errorMessage = "Tọa độ đích không hợp lệ."
            return
        }
        defaults.set(destinationLatitudeInput, forKey: "destinationLatitude")
        defaults.set(destinationLongitudeInput, forKey: "destinationLongitude")
        errorMessage = nil
        if routeOffer?.destination != destination { dropRouteOffer() }
    }

    /// From the field for coordinates. False when the text names no place.
    func setDestination(coordinates text: String) -> Bool {
        guard !isNavigationRunning, let point = GeoPoint(text: text) else { return false }
        setDestination(point, name: "")
        return true
    }

    /// The "x" in the search field.
    func clearDestination() {
        guard !isNavigationRunning else { return }
        destinationLatitudeInput = ""
        destinationLongitudeInput = ""
        destinationName = ""
        destinationNameOwner = ""
        for key in ["destinationLatitude", "destinationLongitude", "destinationName", "destinationNameOwner"] {
            defaults.removeObject(forKey: key)
        }
        dropRouteOffer()
    }

    // MARK: - Choice of routes

    private static let routeVehicleKey = "routeVehicle"

    private func routeVehicleChanged(from old: RouteVehicle) {
        guard routeVehicle != old else { return }
        defaults.set(routeVehicle.rawValue, forKey: Self.routeVehicleKey)
        let isLooking = routeOffer != nil || isFindingRoutes
        dropRouteOffer()
        if isLooking { findRoutes() }
    }

    /// Asks for up to three routes. Only on request: every answer counts against the owner's provider key.
    func findRoutes() {
        guard !isNavigationRunning else { return }
        dropRouteOffer()
        guard let destination else { routeMessage = "Hãy chọn điểm đến trước."; return }
        guard let serviceKey = loadVietmapKey(.service) else {
            routeMessage = "Hãy lưu Vietmap Service/API key trong Cài đặt trước."
            return
        }
        let vehicle = routeVehicle
        isFindingRoutes = true
        routeSearchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                guard let start = try await recentPlace() else {
                    isFindingRoutes = false
                    routeMessage = "Chưa có vị trí GPS đủ chính xác. Hãy ra chỗ thoáng rồi thử lại."
                    return
                }
                let routes = try await routeClient.routes(
                    origin: start.geoPoint, destination: destination, serviceKey: serviceKey,
                    headingDegrees: Self.initialRouteHeading(courseDegrees: start.course, speedMetersPerSecond: start.speed),
                    vehicle: vehicle
                )
                try Task.checkCancellation()
                isFindingRoutes = false
                routeOffer = RouteOffer(routes: routes, origin: start.geoPoint, destination: destination,
                                        vehicle: vehicle, loadedAt: uptime())
                feed.offer(routeOffer, destination: destination)
            } catch {
                guard !Task.isCancelled else { return }
                isFindingRoutes = false
                routeMessage = Self.failureText(Self.navigationErrorCode(for: error))
            }
        }
    }

    func pickRoute(_ index: Int) {
        routeOffer?.pick(index)
        feed.offer(routeOffer, destination: destination)
    }

    private func dropRouteOffer() {
        routeSearchTask?.cancel()
        routeSearchTask = nil
        isFindingRoutes = false
        routeOffer = nil
        routeMessage = nil
        feed.offer(nil, destination: destination)
    }

    /// The open map keeps the GPS running, so this mostly answers at once.
    private func recentPlace() async throws -> CLLocation? {
        let deadline = ContinuousClock.now + routeFixLimit
        while true {
            if let location = locationClient.recentLocation() { return location }
            guard ContinuousClock.now < deadline else { return nil }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    // MARK: - Band 9 fork: destination search

    /// The saved destination as the user should read it: the picked place, else its coordinates.
    var destinationLabel: String? {
        guard destination != nil else { return nil }
        if !destinationName.isEmpty, destinationNameOwner == destinationCoordinateKey { return destinationName }
        return destinationLatitudeInput + ", " + destinationLongitudeInput
    }

    /// The picked place without its address, and the address; or only the coordinates.
    var destinationTitle: (name: String, address: String)? {
        guard let label = destinationLabel else { return nil }
        guard !destinationName.isEmpty, label == destinationName, let comma = label.firstIndex(of: ",") else { return (label, "") }
        return (String(label[..<comma]), label[label.index(after: comma)...].trimmingCharacters(in: .whitespaces))
    }

    private var destinationCoordinateKey: String { destinationLatitudeInput + "," + destinationLongitudeInput }

    /// The search screen keeps GPS warm so nearby places rank first; it never starts navigation.
    func placeSearchActive(_ active: Bool) {
        placeSearchIsActive = active
        if !active { cancelPlaceSearch() }
        updateNavigationPrewarming()
    }

    func placeQueryChanged() {
        placeSearchTask?.cancel()
        placeSearchGeneration += 1
        // New text supersedes a pick that is still being resolved.
        resolvingPlaceID = nil
        let owner = placeSearchGeneration
        let text = placeQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= VietmapPlaceClient.minimumQueryLength else {
            placeSuggestions = []
            placeSearchMessage = nil
            isSearchingPlaces = false
            return
        }
        guard let serviceKey = loadVietmapKey(.service) else {
            placeSuggestions = []
            isSearchingPlaces = false
            placeSearchMessage = "Hãy lưu Vietmap Service/API key trong Cài đặt trước khi tìm."
            return
        }
        let focus = locationClient.searchBiasLocation?.geoPoint
        isSearchingPlaces = true
        placeSearchTask = Task { @MainActor [weak self] in
            // Debounce typing: one provider request per pause, never one per keystroke.
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            guard let self, owner == placeSearchGeneration else { return }
            do {
                let found = try await placeClient.suggestions(text: text, focus: focus, serviceKey: serviceKey)
                guard owner == placeSearchGeneration, !Task.isCancelled else { return }
                placeSuggestions = found
                placeSearchMessage = found.isEmpty ? "Không tìm thấy địa điểm phù hợp." : nil
            } catch {
                guard owner == placeSearchGeneration, !Task.isCancelled else { return }
                placeSuggestions = []
                placeSearchMessage = Self.placeSearchFailure(error)
            }
            isSearchingPlaces = false
        }
    }

    /// Resolves the picked suggestion to coordinates and saves it as the destination.
    func selectPlace(_ suggestion: PlaceSuggestion) async -> Bool {
        guard !isNavigationRunning else {
            placeSearchMessage = "Hãy dừng điều hướng trước khi đổi điểm đến."
            return false
        }
        guard let serviceKey = loadVietmapKey(.service) else {
            placeSearchMessage = "Hãy lưu Vietmap Service/API key trong Cài đặt trước khi tìm."
            return false
        }
        placeSearchTask?.cancel()
        placeSearchGeneration += 1
        let owner = placeSearchGeneration
        isSearchingPlaces = false
        placeSearchMessage = nil
        resolvingPlaceID = suggestion.id
        defer { if owner == placeSearchGeneration { resolvingPlaceID = nil } }
        do {
            let place = try await placeClient.place(refID: suggestion.refID, serviceKey: serviceKey)
            guard owner == placeSearchGeneration else { return false }
            setDestination(place.coordinate, name: suggestion.display.isEmpty ? place.display : suggestion.display)
            placeQuery = ""
            placeSuggestions = []
            return true
        } catch {
            guard owner == placeSearchGeneration else { return false }
            placeSearchMessage = Self.placeSearchFailure(error)
            return false
        }
    }

    private func setDestination(_ point: GeoPoint, name: String) {
        destinationLatitudeInput = Self.coordinateText(point.latitude)
        destinationLongitudeInput = Self.coordinateText(point.longitude)
        destinationName = name
        destinationNameOwner = destinationCoordinateKey
        defaults.set(destinationName, forKey: "destinationName")
        defaults.set(destinationNameOwner, forKey: "destinationNameOwner")
        saveDestination()
    }

    private func cancelPlaceSearch() {
        placeSearchTask?.cancel()
        placeSearchTask = nil
        placeSearchGeneration += 1
        isSearchingPlaces = false
        resolvingPlaceID = nil
    }

    private static func coordinateText(_ value: Double) -> String {
        String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    // The provider key never appears in these messages or in any log line.
    private static func placeSearchFailure(_ error: Swift.Error) -> String {
        guard let failure = error as? VietmapPlaceClient.Error else {
            return "Không kết nối được Vietmap. Kiểm tra mạng rồi thử lại."
        }
        switch failure {
        case .httpStatus(401):
            return "Vietmap từ chối API key (401). Kiểm tra Service/API key trong Cài đặt."
        case .httpStatus(423):
            return "Vietmap báo hết hạn mức hoặc key chưa bật dịch vụ tìm kiếm (423). Cần Service key, không phải TileMap key."
        case .httpStatus(429):
            return "Đang tìm quá nhanh (429). Chờ vài giây rồi thử lại."
        case let .httpStatus(code):
            return "Vietmap trả lỗi HTTP \(code)."
        case .invalidResponse:
            return "Vietmap trả dữ liệu không đọc được."
        case .invalidRequest:
            return "Từ khóa tìm kiếm không hợp lệ."
        }
    }

    func scan() async {
        guard sessionState == .idle else { return }
        errorMessage = nil
        candidates = []
        scanGeneration += 1
        let generation = scanGeneration
        sessionState = .scanning
        let timeout = Task { @MainActor [weak self, scanDuration] in
            do { try await Task.sleep(for: scanDuration) } catch { return }
            await self?.stopScan(generation: generation)
        }
        await withTaskCancellationHandler {
            defer { timeout.cancel() }
            do {
                for try await batch in await central.scan() {
                    guard generation == scanGeneration, !Task.isCancelled else { break }
                    candidates = batch
                }
            } catch {
                if !Task.isCancelled { errorMessage = safeMessage(for: error) }
            }
            if Task.isCancelled { await stopScan(generation: generation); return }
            if generation == scanGeneration, sessionState == .scanning { sessionState = .idle }
        } onCancel: {
            timeout.cancel()
            Task { @MainActor [weak self] in await self?.stopScan(generation: generation) }
        }
    }

    func stopScan(clear: Bool = false) async { await stopScan(generation: scanGeneration, clear: clear) }

    private func stopScan(generation: Int, clear: Bool = false) async {
        guard generation == scanGeneration else { return }
        scanGeneration += 1
        await central.stopScan()
        if clear { candidates = [] }
        if sessionState == .scanning { sessionState = .idle }
    }

    func connect(to candidate: BandCandidate) async {
        guard sessionState == .idle || sessionState == .scanning else { return }
        guard let key = loadAuthKeyForConnection() else { return }
        if sessionState == .scanning { await stopScan() }
        errorMessage = nil
        // Without a limit a Band that is out of reach would block the app until it comes back.
        let opening = Task { try await openSession(with: candidate, key: key, linkLimit: activationTiming.linkLimit) }
        connectionTask = opening
        do {
            try await opening.value
            connectionTask = nil
            await openBandApplication()
        } catch {
            // `disconnect()` has withdrawn it and puts the state back itself.
            guard !opening.isCancelled else { return }
            connectionTask = nil
            await session.disconnect()
            sessionState = .idle
            rpkState = .locked
            errorMessage = safeMessage(for: error)
        }
    }

    /// One tap for the Band of last time, without looking for others first.
    func connectToRememberedBand() async {
        guard let rememberedBand else { return }
        await connect(to: BandCandidate(id: rememberedBand.id, name: rememberedBand.name, rssi: nil))
    }

    /// After the Band ended the link: closes what is left of it and connects again.
    func reconnect() async {
        guard isLinkLost, let band = connectedBand else { return }
        await disconnect()
        await connect(to: band)
    }

    /// The owner has read it. While the Band app is being opened the same text ends the wait for it.
    func dismissError() {
        guard !isOpeningBandApplication, !isStartingNavigation, activationTask == nil else { return }
        errorMessage = nil
    }

    private func loadAuthKeyForConnection() -> AuthKey? {
        do {
            if let key = try keyStore.load() { return key }
            errorMessage = "Hãy lưu AuthKey trước khi kết nối."
        } catch { errorMessage = "Không đọc được AuthKey trong Keychain." }
        return nil
    }

    private func openSession(with candidate: BandCandidate, key: AuthKey, linkLimit: Duration? = nil) async throws {
        sessionState = .connecting
        isLinkLost = false
        try await session.connect(candidate: candidate, authKey: key, linkLimit: linkLimit)
        sessionState = .readingDeviceProof
        snapshot = try await session.requestProofData()
        proofReadAt = Date()
        let band = RememberedBand(id: candidate.id, name: candidate.name, lastConnectedAt: Date())
        bandStore.save(band)
        rememberedBand = band
        connectedBand = candidate
        sessionState = .waitingForRpk
        rpkState = .waiting
        listenForEvents()
    }

    /// Band 9 fork: a Band paired with an iPhone hides third-party app icons, so the phone opens
    /// BlueBandMap on the Band itself (20/0 list on first launch, then 20/4 launch). Calling this
    /// again while connected re-opens the app if the user closed it on the Band; if it is already
    /// open, the Band ignores 20/4.
    @Published private(set) var isOpeningBandApplication = false
    @Published private(set) var isStartingNavigation = false
    /// Also true after the Band ended the link, until the owner disconnects.
    private var isBandConnected: Bool { sessionState == .waitingForRpk || sessionState == .applicationReady }

    @discardableResult
    func openBandApplication() async -> BandApplicationLaunchResult? {
        guard !isOpeningBandApplication, isBandConnected else { return nil }
        isOpeningBandApplication = true
        errorMessage = nil
        defer { isOpeningBandApplication = false }
        do {
            let result = try await session.launchApplication()
            switch result {
            case .launched:
                performanceTrace.record("band.application.launch")
            case .notInstalled:
                errorMessage = "Chưa thấy BlueBandMap trên vòng. Hãy cài file .rpk của BlueBandMap bằng AstroBox rồi kết nối lại."
            case .noAnswer:
                // An app that is already open answers without the list, or is refused with its own message.
                if errorMessage == nil, rpkState != .ready { errorMessage = Self.missingListMessage }
            }
            return result
        } catch {
            errorMessage = await unlessDisconnected("Không gửi được lệnh mở app tới vòng.")
            return nil
        }
    }

    /// `message`, unless the Band has ended the link, which then is the reason. Nil when the owner did.
    private func unlessDisconnected(_ message: String) async -> String? {
        let isLinkOver = await session.state() == .idle
        guard isBandConnected else { return nil }
        return isLinkOver
            ? "Mất kết nối với vòng. Hãy xuất Debug log, rồi ngắt kết nối và kết nối lại." : message
    }

    /// Like G Navigation: starting navigation sends a launch first so BlueBandMap returns to the
    /// foreground even when the user closed it on the Band while keeping the BLE session alive.
    func startNavigationOpeningBandApplication() async {
        guard !isNavigationRunning, !isStartingNavigation else { return }
        if case let .failed(reason) = rpkState {
            if errorMessage == nil { errorMessage = reason }
            return
        }
        guard isBandConnected else {
            startNavigation()
            return
        }
        isStartingNavigation = true
        defer {
            isStartingNavigation = false
            updateFreeDriving()
        }

        let wasReady = rpkState == .ready
        if let result = await openBandApplication(), result != .launched, rpkState != .ready {
            return
        }
        guard errorMessage == nil else { return }

        if !wasReady {
            guard await waitForBandApplication(limit: .seconds(8)) else {
                if errorMessage == nil {
                    errorMessage = await unlessDisconnected("BlueBandMap trên vòng chưa sẵn sàng. Hãy thử lại.")
                }
                return
            }
        }
        guard sessionState != .idle, rpkState == .ready else { return }
        startNavigation()
    }

    /// Waits until the app answers, is refused (which shows a message), or has no link to answer on.
    /// The session is asked for the link, because it may have ended before anything listened for it.
    private func waitForBandApplication(limit: Duration) async -> Bool {
        let deadline = ContinuousClock.now + limit
        while rpkState != .ready, errorMessage == nil, !Task.isCancelled, ContinuousClock.now < deadline,
              await session.state() != .idle {
            try? await Task.sleep(for: .milliseconds(200))
        }
        return rpkState == .ready
    }

    /// Band 9 fork: what the activation is doing right now, nil when it is not running.
    @Published private(set) var bandActivationStatus: String?
    // An answer from the Band app makes these three obsolete.
    private static let missingListMessage =
        "Vòng chưa trả về danh sách app nên chưa gửi được lệnh mở. Bấm “Mở app trên vòng” để thử lại."
    private static let silentApplicationMessage =
        "Đã thử kích hoạt nhưng BlueBandMap trên vòng chưa trả lời. Hãy xuất Debug log để kiểm tra."
    private static let failedVisitMessage =
        "Lượt xác thực Android không thành công nên chưa kích hoạt được. "
        + "Hãy đóng hẳn Mi Fitness, để iPhone sát vòng rồi thử lại. Nếu vẫn vậy, hãy xuất Debug log."

    /// Firmware 2.3.98 is reported to open an app that an iPhone installed only after it has seen
    /// one Android sign-in (ADR 0025). Signs in as Android once, always returns as an iPhone, then
    /// opens BlueBandMap.
    func activateBandApplication() async {
        guard activationTask == nil, !isOpeningBandApplication, !isStartingNavigation, !isNavigationRunning,
              isBandConnected, let band = connectedBand, let key = loadAuthKeyForConnection() else { return }
        let task = Task { await runActivation(band: band, key: key) }
        activationTask = task
        await task.value
        activationTask = nil
        bandActivationStatus = nil
        updateFreeDriving()
    }

    /// Cancelled only by `disconnect()`, which then also puts the state back to idle.
    private func runActivation(band: BandCandidate, key: AuthKey) async {
        errorMessage = nil
        bandActivationStatus = "Đang xác thực như máy Android…"
        await closeSession()
        guard !Task.isCancelled else { return }
        sessionState = .connecting
        var isVisited = true
        do {
            try await session.visitAsAndroid(
                candidate: band, authKey: key,
                hold: activationTiming.androidHold, linkLimit: activationTiming.linkLimit
            )
        } catch { isVisited = false }
        guard !Task.isCancelled else { return }

        bandActivationStatus = "Đang quay lại iPhone…"
        guard await returnAsIPhone(band: band, key: key) else { return }
        try? await Task.sleep(for: activationTiming.settle)
        guard !Task.isCancelled else { return }
        // The app is already open and was refused; opening it again would hide the reason.
        if case .failed = rpkState { return }

        bandActivationStatus = "Đang mở BlueBandMap…"
        let result = await openBandApplication()
        if result == .launched { _ = await waitForBandApplication(limit: activationTiming.answerLimit) }
        guard !Task.isCancelled, rpkState != .ready else { errorMessage = nil; return }
        // These already show why the app is not open.
        if case .failed = rpkState { return }
        guard result == .launched || !isVisited, result != .notInstalled else { return }
        errorMessage = await unlessDisconnected(isVisited ? Self.silentApplicationMessage : Self.failedVisitMessage)
    }

    /// Tried twice: the Band should not be left with an Android sign-in as the last one it saw.
    private func returnAsIPhone(band: BandCandidate, key: AuthKey) async -> Bool {
        for attempt in 1...2 {
            do {
                try await openSession(with: band, key: key, linkLimit: activationTiming.linkLimit)
                return !Task.isCancelled
            } catch {
                await session.disconnect()
                guard !Task.isCancelled else { return false }
                if attempt == 1 {
                    try? await Task.sleep(for: activationTiming.settle)
                    guard !Task.isCancelled else { return false }
                }
            }
        }
        sessionState = .idle
        rpkState = .locked
        errorMessage = "Chưa nối lại được với vòng sau khi kích hoạt. "
            + "Hãy để iPhone sát vòng, đóng hẳn Mi Fitness rồi bấm Kết nối."
        return false
    }

    func disconnect() async {
        guard sessionState != .idle else { return }
        if let connectionTask {
            connectionTask.cancel()
            await session.disconnect()
            _ = await connectionTask.result
            self.connectionTask = nil
        }
        if let activationTask {
            activationTask.cancel()
            // A write that the Band never answers ends only when the session closes.
            await session.disconnect()
            await activationTask.value
        }
        await closeSession()
        sessionState = .idle
        // Once more, because a connection attempt that was just ending can have changed it meanwhile.
        rpkState = .locked
    }

    private func closeSession() async {
        // Closing takes a while when the Band is out of range, and nothing may start for it meanwhile.
        rpkState = .locked
        isLinkLost = false
        endFreeDriving(tellsBand: false)
        stopNavigation()
        sessionState = .disconnecting
        eventTask?.cancel()
        renderCoordinator.disconnected()
        forgetBandPage()
        await session.disconnect()
    }

    /// The automatic test counts as a running navigation, but nobody is guided.
    var isTestRunning: Bool { isNavigationRunning && automaticRunID != nil }

    func startAutomaticNavigationTest(fullFlow: Bool = false) {
        guard !isNavigationRunning else { return }
        automaticRunID = UUID()
        automaticFullFlow = fullFlow
        automaticDraining = false
        automaticZoomOverride = fullFlow ? 17 : nil
        navigationReplay = replayFactory(fullFlow)
        automaticTestStatus = "Đang kiểm tra RPK 0.7.0 (40)…"
        locationClient.stopPrewarming()
        locationClient.stop()
        locationNeedsSettings = false
        startNavigation()
    }

    func startNavigation() {
        guard !isNavigationRunning else { return }
        // Without the message that ends it, or the Band would go dark right before the ride.
        endFreeDriving(tellsBand: false)
        defer { updateFreeDriving() }
        exportOwner = UUID()
        preparedPerformanceTrace = nil; preparedTraceID = nil
        let intentUptime = ProcessInfo.processInfo.systemUptime
        cancelPerformanceProbe()
        resetNavigationDebug()
        performanceFixes.reset()
        automaticTurnFixes.removeAll()
        automaticArrivalAcknowledged = false
        let automatic = automaticRunID != nil
        let measurement = NavigationMeasurement(caseID: automatic ? "auto-" + UUID().uuidString.prefix(8).lowercased() : performanceCaseID,
            gpsSource: automatic ? .replay : performanceGPSSource,
            mapMode: performanceMapMode, visualMarker: performanceVisualMarker)
        activeMeasurement = measurement
        corridorUnavailable = measurement.mapMode == .full
        if performanceEnabled || automatic {
            var metadata = measurement.metadata
            metadata["build"] = .string(BlueBandProduct.versionAndBuild)
            metadata["firmware"] = .string(snapshot.firmware ?? "unknown")
            metadata["transferWindow"] = .number(4)
            metadata["inAppReplay"] = .bool(automatic)
            metadata["replayProfile"] = .string(automaticFullFlow ? "full-flow-v1" : automatic ? "provider-route" : "none")
            metadata["bandDisplay"] = .string(bandDisplay.summary)
            performanceTrace.start(metadata: metadata)
            performanceTrace.record("navigation.intent", metrics: ["sampleUptimeMs": .number(intentUptime * 1000),
                "intentAdmissionDelayMs": .number((ProcessInfo.processInfo.systemUptime - intentUptime) * 1000)])
        }
        guard rpkState == .ready else {
            navigationState = .failed("RPK_NOT_READY")
            errorMessage = Self.failureText("RPK_NOT_READY")
            logNavigation("navigation.rejected", "reason=RPK_NOT_READY")
            if automatic { rejectAutomaticTest("RPK_NOT_READY") }
            else { performanceTrace.end(reason: "rejected-rpk-not-ready") }
            return
        }
        guard let destination = automatic ? (automaticFullFlow ? NavigationReplay.fullFlowRoute.points.last : NavigationReplay.destination) : destination,
              let serviceKey = loadVietmapKey(.service) else {
            navigationState = .failed("CONFIG_MISSING")
            errorMessage = Self.failureText("CONFIG_MISSING")
            logNavigation("navigation.rejected", "reason=CONFIG_MISSING")
            if automatic { rejectAutomaticTest("CONFIG_MISSING") }
            else { performanceTrace.end(reason: "rejected-config-missing") }
            return
        }
        if !automatic { saveDestination() }
        let offer = automatic ? nil : routeOffer, vehicle = automatic ? .motorcycle : routeVehicle
        isNavigationRunning = true
        automaticPreflight = automatic
        capturePerformanceDiagnostics()
        navigationDestination = destination
        feed.begin(destination: destination)
        let tileMapAvailability = loadVietmapKey(.tileMap)?.isEmpty == false ? "present" : "absent"
        logNavigation(
            "navigation.start",
            "destination=\(NavigationDebugFormatter.coordinateSummary(destination)) " +
            "serviceKey=present tileMapKey=\(tileMapAvailability) vehicle=\(vehicle.rawValue) \(bandDisplay.summary)"
        )
        navigationGeneration += 1
        snapshotRetryAfter = .distantPast
        let generation = navigationGeneration
        beginRide(generation: generation)
        navigationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            if usesCPURenderer, let key = loadVietmapKey(.tileMap) {
                await snapshotRenderer.backgroundRenderer.prewarm(tileMapKey: key, owner: generation)
                guard generation == navigationGeneration, !Task.isCancelled else { return }
            }
            if automatic {
                while performanceProbeSession != nil {
                    do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
                    guard generation == navigationGeneration else { return }
                }
                guard generation == navigationGeneration, !Task.isCancelled else { return }
                guard receivedResourceProbe && receivedTransportProbe && probeRPKMatches &&
                        (!requiresCallbackProbe || receivedCallbackProbe) else {
                    rejectAutomaticTest("TEST_DIAGNOSTICS_INCOMPLETE")
                    return
                }
                automaticPreflight = false
                performanceTrace.record("automatic.preflight.ready")
                startReplay(generation: generation)
            }
            await runNavigation(
                destination: destination,
                serviceKey: serviceKey,
                tileMapKey: loadVietmapKey(.tileMap) ?? "",
                offer: offer,
                vehicle: vehicle,
                generation: generation
            )
        }
    }

    func stopNavigation(reason: String = "stopped") {
        // The last ride has arrived long ago, and the Band shows map and speed without a route again.
        guard !isFreeDriving else {
            navigationState = .idle
            clearFeed()
            return
        }
        performanceTrace.record("navigation.stop.requested", metrics: ["reason": .string(reason)])
        let wasAutomatic = automaticRunID != nil, wasRunning = isNavigationRunning
        if isNavigationRunning { endRideOnBand() }
        automaticFinishTask?.cancel(); automaticFinishTask = nil
        automaticHealthTask?.cancel(); automaticHealthTask = nil
        automaticPreflight = false
        cancelPerformanceProbe()
        cancelNavigationWork()
        navigationReplay?.stop(); navigationReplay = nil
        automaticRunID = nil
        automaticFullFlow = false; automaticDraining = false; automaticZoomOverride = nil
        isNavigationRunning = false
        navigationState = .idle
        clearFeed()
        performanceTrace.record("navigation.stopped", metrics: ["reason": .string(reason)])
        performanceTrace.end(reason: reason)
        if wasAutomatic {
            automaticTestStatus = "Đã dừng (\(reason)); đang chuẩn bị log…"
            prepareAutomaticExport(reason: reason)
        }
        updateNavigationPrewarming()
        updateFreeDriving(after: wasRunning ? freePauses.stop : .zero)
    }

    /// The iPhone leaves the ride: its map shows the destination again, and the routes that are still offered.
    private func clearFeed() {
        feed.end()
        feed.offer(routeOffer, destination: destination)
    }

    private func cancelNavigationWork() {
        navigationGeneration += 1
        corridorWarmTask?.cancel(); corridorWarmTask = nil
        if usesCPURenderer {
            let owner = navigationGeneration, renderer = snapshotRenderer.backgroundRenderer
            Task { await renderer.stopPreparation(owner: owner) }
        }
        invalidateCorridor(keepMap: false)
        corridorUnavailable = false
        rerouteTask?.cancel()
        rerouteTask = nil
        pendingReroute = nil
        renderCoordinator.cancel()
        cancelSnapshots()
        lastMapDisplayedAt = nil
        navigationTask?.cancel()
        navigationTask = nil
        resetUpdates()
        heartbeatTask?.cancel()
        heartbeatTask = nil
        locationClient.stop()
        forgetMap()
        snapshotRetryAfter = .distantPast
        routePreviewPNG = nil
    }

    private func forgetMap() {
        activeSceneID = nil
        activeSnapshotConfiguration = nil
        activeSnapshotAnchor = nil
        lastSnapshotRefreshStartedAt = nil
        guidanceBearingPolicy = GuidanceBearingPolicy()
    }

    private func rejectAutomaticTest(_ code: String) {
        guard automaticRunID != nil else { return }
        performanceTrace.record("automatic.preflight.failed", metrics: ["code": .string(code)])
        stopNavigation(reason: code)
        navigationState = .failed(code)
        errorMessage = code == "TEST_RPK_MISMATCH"
            ? "Band báo \(observedRPK). Test cần RPK 0.7.0 (40); hãy cài đúng file rồi mở lại app Band."
            : "Test chưa bắt đầu (\(code)). Log đã được giữ để kiểm tra."
    }

    private func startReplay(generation: Int) {
        guard let replay = navigationReplay else { return }
        var previousCourse: Double?
        automaticTestStatus = automaticFullFlow ? "Đang test full luồng ~5 phút · tuyến giả lập · không cần di chuyển"
            : "Đang chạy tuyến tự động · 10 m/s · không cần di chuyển"
        replay.onFixObserved = { [weak self, weak replay] fix in
            guard let self, let replay, generation == navigationGeneration else { return }
            performanceFixes.received(timestamp: fix.timestamp, accuracy: fix.horizontalAccuracy,
                speed: fix.speed, accepted: true, reason: "in-app-replay")
            if fix.speed > 0 {
                if let previousCourse, let id = performanceFixes.identifier(fix.timestamp) {
                    let delta = abs((fix.course - previousCourse + 540).truncatingRemainder(dividingBy: 360) - 180)
                    if delta >= 30 {
                        automaticTurnFixes.insert(id)
                        performanceTrace.record("measurement.phase", fixID: id,
                            metrics: ["phase": .string("turn"), "basis": .string("replay-course-change")])
                    }
                }
                previousCourse = fix.course
            }
            performanceTrace.record("replay.fix", fixID: performanceFixes.identifier(fix.timestamp), metrics: [
                "scheduledElapsedMs": .number(replay.lastScheduledElapsedSeconds * 1000),
                "emittedElapsedMs": .number(replay.lastEmittedElapsedSeconds * 1000)])
        }
        replay.onPhase = { [weak self] phase in
            guard let self, generation == navigationGeneration else { return }
            performanceTrace.record("automatic.phase", metrics: ["phase": .string(phase)])
            if automaticFullFlow {
                if phase == "zoomOut" { automaticZoomOverride = 16 }
                if phase == "zoomIn" { automaticZoomOverride = 17 }
                if phase == "drain" {
                    automaticDraining = true
                    corridorWarmTask?.cancel(); corridorWarmTask = nil
                    cancelSnapshots()
                    resetUpdates()
                    renderCoordinator.cancel(); invalidateCorridor()
                    automaticTestStatus = "Đang ngừng phát dữ liệu 10 giây để đo callback; sau đó tự lưu log…"
                    if performanceProbeSession == nil { capturePerformanceDiagnostics() }
                } else if phase != "fullFlowComplete" {
                    automaticTestStatus = "Test full luồng · \(phase) · tự dừng sau khoảng 5 phút"
                }
            }
            if phase == "timeout" { navigationState = .failed("TEST_TIMEOUT") }
        }
        replay.onFinished = { [weak self] in
            guard let self, generation == navigationGeneration else { return }
            // Arrival must be consumed by runNavigation before teardown. Only the
            // hard deadline can interrupt an independently stuck route/render task.
            if navigationState == .failed("TEST_TIMEOUT") { beginAutomaticFinish(reason: "TEST_TIMEOUT") }
            else if automaticFullFlow { beginAutomaticFinish(reason: "full-flow-complete") }
        }
        markMeasurementPhase(.startup)
        replay.start()
        startAutomaticHealthSampling()
    }

    private func startAutomaticHealthSampling() {
        guard let owner = automaticRunID else { return }
        automaticHealthTask?.cancel()
        automaticHealthTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
                guard let self, automaticRunID == owner, automaticFinishTask == nil else { return }
                // One bounded probe pair at a time, including while route/render
                // work is suspended. Do not accumulate queued diagnostics.
                if performanceProbeSession == nil {
                    performanceTrace.record("automatic.health.sample")
                    capturePerformanceDiagnostics()
                }
            }
        }
    }

    private func failAutomaticLink(_ reason: String) {
        guard automaticRunID != nil else { return }
        performanceTrace.record("automatic.health.failed", metrics: ["reason": .string(reason)])
        // The peer is unavailable: stop/export locally without another final
        // probe. stopNavigation invalidates every owner before late replies.
        stopNavigation(reason: reason)
        navigationState = .failed(reason)
        errorMessage = "Test đã dừng vì mất phản hồi từ Band. Lưu log để kiểm tra."
    }

    private func beginAutomaticFinish(reason: String) {
        guard let owner = automaticRunID, automaticFinishTask == nil else { return }
        automaticHealthTask?.cancel(); automaticHealthTask = nil
        navigationReplay?.stop()
        // Freeze scene producers before draining arrival: an ACK for a retired
        // scene proves receipt only and the Band can legitimately ignore it.
        rerouteTask?.cancel(); rerouteTask = nil; pendingReroute = nil
        cancelSnapshots()
        renderCoordinator.cancel()
        invalidateCorridor()
        automaticFinishTask = Task { @MainActor [weak self] in
            guard let self else { return }
            // Let a queued terminal nav.update reach its normal acknowledgement,
            // with a hard bound independent of sender cancellation cooperation.
            if reason == "arrived" {
                let deadline = ProcessInfo.processInfo.systemUptime + 3
                while updateTask != nil && ProcessInfo.processInfo.systemUptime < deadline {
                    do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
                    guard automaticRunID == owner else { return }
                }
                performanceTrace.record("automatic.arrival.delivery", metrics: ["drained": .bool(updateTask == nil),
                    "acknowledged": .bool(automaticArrivalAcknowledged)])
            }
            guard automaticRunID == owner, !Task.isCancelled else { return }
            // Quiesce producers before the final probe, without awaiting a stuck task.
            cancelNavigationWork()
            cancelPerformanceProbe()
            automaticTestStatus = "Đã kết thúc tuyến; đang lấy chẩn đoán cuối (tối đa 8 giây)…"
            capturePerformanceDiagnostics()
            while performanceProbeSession != nil {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
                guard automaticRunID == owner else { return }
            }
            guard automaticRunID == owner, !Task.isCancelled else { return }
            performanceTrace.record("automatic.finished", metrics: ["reason": .string(reason),
                "endDiagnosticsComplete": .bool(receivedResourceProbe && receivedTransportProbe &&
                    (!requiresCallbackProbe || receivedCallbackProbe))])
            stopNavigation(reason: reason)
            if reason.hasPrefix("failed:") || reason == "TEST_TIMEOUT" { navigationState = .failed(reason) }
        }
    }

    private func prepareAutomaticExport(reason: String) {
        let owner = exportOwner
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let data = try await performanceTrace.export()
                guard exportOwner == owner else { return }
                preparedPerformanceTrace = data
                automaticTestStatus = "Test đã dừng (\(reason)). Lưu file kết quả để gửi phân tích."
                preparedTraceID = owner
            } catch {
                guard exportOwner == owner else { return }
                automaticTestStatus = "Đã dừng nhưng chưa đọc được trace; hãy thử Export debug log."
            }
        }
    }

    func navigationScreenActive(_ active: Bool) {
        navigationScreenIsActive = active
        updateNavigationPrewarming()
    }

    func applicationStateChanged(_ state: String) {
        applicationState = state
        updateCorridorPreview()
        locationClient.applicationActive(state == "active")
        snapshotRenderer.setApplicationActive(state == "active")
        updateNavigationPrewarming()
        logNavigation("app.state", state)
        updateFreeDriving()
    }

    private func updateNavigationPrewarming() {
        let isOpen = navigationReplay == nil && applicationState == "active"
        // The map on the iPhone shows the rider, and the search ranks what is near first.
        if isOpen, navigationScreenIsActive || placeSearchIsActive { locationClient.startPrewarming() }
        else { locationClient.stopPrewarming() }
        if isOpen, navigationScreenIsActive, rpkState == .ready, let key = loadVietmapKey(.tileMap) {
            snapshotRenderer.prewarm(tileMapKey: key, owner: navigationGeneration)
        } else { snapshotRenderer.stopPrewarming() }
    }

    private func runNavigation(
        destination: GeoPoint, serviceKey: String, tileMapKey: String, offer: RouteOffer?, vehicle: RouteVehicle, generation: Int
    ) async {
        defer {
            if generation == navigationGeneration {
                if automaticRunID != nil {
                    beginAutomaticFinish(reason: navigationStateCode)
                } else {
                cancelPerformanceProbe()
                performanceTrace.end(reason: navigationStateCode)
                invalidateCorridor()
                locationClient.stop()
                rerouteTask?.cancel()
                rerouteTask = nil
                pendingReroute = nil
                cancelSnapshots()
                heartbeatTask?.cancel()
                heartbeatTask = nil
                navigationTask = nil
                isNavigationRunning = false
                let hasArrived = navigationState == .arrived
                if hasArrived { feed.arrived() } else {
                    // An update that still waits would light the Band again. The last one after an arrival has to go out.
                    resetUpdates()
                    endRideOnBand()
                    clearFeed()
                }
                updateFreeDriving(after: hasArrived ? freePauses.arrival : freePauses.stop)
                }
            }
        }
        guard generation == navigationGeneration, !Task.isCancelled else { return }
        let gpsStarted = Self.nowMilliseconds()
        navigationState = .waitingForGPS
        sendStartupStatus("locating")
        logNavigation("gps.wait", "requiredAccuracyM=25")
        do {
            var iterator = (navigationReplay?.locations() ?? locationClient.locations()).makeAsyncIterator()
            var first = navigationReplay != nil ? navigationReplay?.recentLocation() : locationClient.recentLocation()
            if first == nil {
                while let location = try await iterator.next() {
                    guard !Task.isCancelled else { return }
                    if location.horizontalAccuracy <= 25 { first = location; break }
                    navigationState = .gpsLow
                    sendStartupStatus("gpsLow")
                    logNavigation("gps.low", "accuracyM=\(Int(location.horizontalAccuracy.rounded()))")
                }
            }
            guard !Task.isCancelled else { return }
            guard var first else { throw ForegroundLocationClient.Error.unavailable }
            gpsWaitMilliseconds = max(0, Self.nowMilliseconds() - gpsStarted)
            if performanceFixes.identifier(first.timestamp) == nil {
                performanceFixes.received(timestamp: first.timestamp, accuracy: first.horizontalAccuracy,
                    speed: first.speed, accepted: true, reason: "cached")
            }
            navigationStart = first.geoPoint
            logNavigation(
                "gps.fix",
                "start=\(NavigationDebugFormatter.coordinateSummary(first.geoPoint)) " +
                "accuracyM=\(Int(first.horizontalAccuracy.rounded()))"
            )
            let refusal = offer?.refusal(destination: destination, vehicle: vehicle, location: first.geoPoint,
                metersPerSecond: first.speed, courseDegrees: first.course, now: uptime())
            var route: RoutePlan
            if let offer, refusal == nil {
                logNavigation("route.offer", "used=\(offer.pickedIndex + 1)/\(offer.routes.count)")
                route = offer.picked
                adopt(route)
            } else {
                if let refusal { logNavigation("route.offer", "refused=\(refusal.rawValue)") }
                route = try await makeRoute(
                    from: first, to: destination, serviceKey: serviceKey,
                    heading: Self.initialRouteHeading(courseDegrees: first.course, speedMetersPerSecond: first.speed),
                    vehicle: vehicle, picked: offer.map { ($0.picked, nil) }, generation: generation
                )
            }
            try checkNavigationOwner(generation)
            routeOffer = nil
            first = (navigationReplay != nil ? navigationReplay?.recentLocation() : locationClient.recentLocation()) ?? first
            navigationReplay?.follow(route: route)
            var tracker = RouteProgressTracker()
            var progress = tracker.update(route: route, location: first.geoPoint,
                horizontalAccuracyMeters: first.horizontalAccuracy, metersPerSecond: first.speed, courseDegrees: first.course)
            var selection = GuidancePresentationPolicy.select(
                route: route,
                progress: progress,
                horizontalAccuracyMeters: first.horizontalAccuracy
            )
            let initialRouteBearing = GuidancePresentationPolicy.stationaryBearing(
                route: route,
                progress: progress,
                selection: selection
            )
            var bearing = guidanceBearingPolicy.update(
                horizontalAccuracyMeters: first.horizontalAccuracy,
                speedMetersPerSecond: first.speed,
                courseDegrees: first.course,
                routeBearingDegrees: initialRouteBearing,
                confirmedBearingDegrees: initialRouteBearing,
                secondsSinceRefresh: .infinity
            )
            var fix = SnapshotRefreshRequest(route: route, progress: progress, location: first,
                tileMapKey: tileMapKey, bearingDegrees: bearing.bearingDegrees)
            follow(fix, selection: selection)
            scheduleRefresh(fix, reason: "initial")
            var lastReroute = Date.distantPast
            var routeOrigin = refusal == nil ? offer?.origin ?? navigationStart ?? first.geoPoint : navigationStart ?? first.geoPoint
            var lastGoodLocation = first.geoPoint
            sendNavigationUpdate(fix, status: .navigating)

            while let location = try await iterator.next() {
                try checkNavigationOwner(generation)
                if let replacement = pendingReroute {
                    pendingReroute = nil
                    route = replacement.route
                    routeOrigin = replacement.origin
                    tracker = RouteProgressTracker()
                    activeSnapshotAnchor = nil
                    lastMapPosition = nil
                }
                progress = tracker.update(route: route, location: location.geoPoint,
                    horizontalAccuracyMeters: location.horizontalAccuracy, metersPerSecond: location.speed,
                    courseDegrees: location.course)
                let goodFix = location.horizontalAccuracy >= 0 && location.horizontalAccuracy <= 25
                if goodFix { lastGoodLocation = location.geoPoint }
                let displayedLocation = goodFix ? location.geoPoint : lastGoodLocation
                selection = GuidancePresentationPolicy.select(
                    route: route,
                    progress: progress,
                    horizontalAccuracyMeters: location.horizontalAccuracy
                )
                let routeBearing = GuidancePresentationPolicy.stationaryBearing(
                    route: route,
                    progress: progress,
                    selection: selection
                )
                bearing = guidanceBearingPolicy.update(
                    horizontalAccuracyMeters: location.horizontalAccuracy,
                    speedMetersPerSecond: location.speed,
                    courseDegrees: location.course,
                    routeBearingDegrees: routeBearing,
                    confirmedBearingDegrees: activeSnapshotConfiguration?.heading ?? routeBearing,
                    secondsSinceRefresh: lastSnapshotRefreshStartedAt.map { Date().timeIntervalSince($0) } ?? .infinity
                )
                fix = SnapshotRefreshRequest(route: route, progress: progress, location: location,
                    tileMapKey: tileMapKey, bearingDegrees: bearing.bearingDegrees)
                follow(fix, selection: selection)
                if !automaticFullFlow && goodFix && Self.meters(location.geoPoint, destination) <= 25 {
                    navigationState = .arrived
                    sendNavigationUpdate(fix, status: .arrived)
                    return
                }
                // From the same place the provider would only give the same route again.
                if progress.shouldReroute, rerouteTask == nil, Date().timeIntervalSince(lastReroute) >= 15,
                   Self.meters(routeOrigin, location.geoPoint) >= 20 {
                    navigationState = .rerouting
                    sendNavigationUpdate(fix, status: .rerouting)
                    lastReroute = Date()
                    // Without a choice of the owner any road will do.
                    let picked = offer == nil ? nil : (route, progress as RouteProgress?)
                    rerouteTask = Task { @MainActor [weak self] in
                        guard let self else { return }
                        defer { if generation == navigationGeneration { rerouteTask = nil } }
                        do {
                            let replacement = try await makeRoute(
                                from: location, to: destination, serviceKey: serviceKey,
                                heading: Self.routeHeading(courseDegrees: location.course),
                                vehicle: vehicle, picked: picked, generation: generation
                            )
                            try checkNavigationOwner(generation)
                            pendingReroute = (replacement, location.geoPoint)
                        } catch is CancellationError {
                        } catch {
                            guard generation == navigationGeneration else { return }
                            logNavigation("route.reroute.failed", "code=\(Self.navigationErrorCode(for: error))")
                        }
                    }
                }
                let status: NavigationStatus = progress.status == .gpsLow ? .gpsLow : .navigating
                let instruction = selection?.instruction
                let markerPoint = activeSnapshotConfiguration?.point(for: displayedLocation)
                let nextManeuverVisible = instruction.flatMap {
                    route.points.indices.contains($0.interval.upperBound)
                        ? activeSnapshotConfiguration?.point(for: route.points[$0.interval.upperBound]) : nil
                }.map { (0..<192).contains(Int($0.x)) && (0..<490).contains(Int($0.y)) } ?? false
                let refreshContext = SnapshotRefreshContext(
                    marker: markerPoint.map { ScreenPoint(x: Int($0.x.rounded()), y: Int($0.y.rounded())) },
                    safeViewport: SnapshotRefreshPolicy.defaultSafeViewport,
                    distanceFromAnchorMeters: activeSnapshotAnchor.map { Self.meters($0, displayedLocation) } ?? .infinity,
                    secondsSinceLastRefresh: lastSnapshotRefreshStartedAt.map { Date().timeIntervalSince($0) } ?? .infinity,
                    nextManeuverVisible: nextManeuverVisible
                )
                let viewportShouldRefresh = SnapshotRefreshPolicy.shouldRefresh(refreshContext)
                let refreshReason = status == .gpsLow ? "gpsLow" :
                    bearing.shouldRefresh ? "bearing" : viewportShouldRefresh ? "viewport" : "none"
                // GPS also reports every second at a standstill. The map of this place is then on the
                // Band or on its way, and is not sent again.
                let hasMapOfPlace = (activeSnapshotAnchor != nil || snapshotRefreshTask != nil) &&
                    lastMapPosition.map { Self.meters($0, displayedLocation) < SnapshotRefreshPolicy.movementMeters } ?? false
                // Keep the newest fix even inside the cooldown. The drain waits until due,
                // so the final fix is not lost if the user stops before another callback.
                if status != .gpsLow && (bearing.shouldRefresh || !hasMapOfPlace && (viewportShouldRefresh ||
                    refreshContext.distanceFromAnchorMeters >= 1 || snapshotRefreshTask != nil)) {
                    scheduleRefresh(fix, reason: refreshReason)
                }
                setRideState(Self.state(status))
                sendNavigationUpdate(fix, status: status)
                let routeDistance = progress.distanceFromRouteMeters.isFinite
                    ? String(Int(progress.distanceFromRouteMeters.rounded())) : "unknown"
                logNavigation(
                    "guidance.fix",
                    "ageMs=\(Int(max(0, Date().timeIntervalSince(location.timestamp) * 1_000).rounded())) accuracyM=\(Int(max(0, location.horizontalAccuracy).rounded())) " +
                    "speedMps=\(String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), location.speed)) course=\(Int(location.course.rounded())) " +
                    "routeDistanceM=\(routeDistance) segment=\(progress.matchedSegmentIndex) fraction=\(String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), progress.matchedFraction)) " +
                    "instruction=\(selection?.instructionIndex ?? -1) remainingM=\(Int((selection?.distanceMeters ?? 0).rounded())) " +
                    "bearing=\(Int(bearing.bearingDegrees.rounded())) source=\(bearing.source.rawValue) delta=\(Int(bearing.deltaDegrees.rounded())) refresh=\(refreshReason)"
                )
            }
        } catch is CancellationError {
            return
        } catch {
            guard generation == navigationGeneration else { return }
            let code = Self.navigationErrorCode(for: error)
            navigationState = .failed(code)
            errorMessage = Self.failureText(code)
            logNavigation("navigation.failed", "code=\(code) \(Self.navigationErrorDetail(for: error))")
        }
    }

    /// Says why there is no guidance yet, once or as a reminder after a minute.
    private func sendStartupStatus(_ status: String) {
        let now = uptime()
        if let startupStatus, startupStatus.text == status, now - startupStatus.sentAt < 60 { return }
        startupStatus = (status, now)
        var body: [String: JSONValue] = ["status": .string(status)]
        // The page may have been open long before this connection.
        if bandPage == nil { body["hello"] = .bool(true) }
        let message = body, generation = navigationGeneration, ended = stopDelivery, sender = routeCardSender
        Task { @MainActor [weak self] in
            await ended?.value
            guard self?.navigationGeneration == generation else { return }
            // Guidance may have been faster than the answer to the stop. This would cover it again.
            guard self?.latestFix == nil || self?.showsRide != true else { return }
            _ = try? await sender.sendAwaitingAcknowledgement(topic: "nav.status", body: message)
        }
    }

    // MARK: - Band display (ADR 0027)

    private static let bandDisplayKey = "bandDisplay"

    /// Automatic tests keep the messages they were written for.
    private var showsRide: Bool { bandPage?.showsRide == true && automaticRunID == nil }
    /// The text view covers the map, so pictures would only keep the link busy.
    private var sendsMap: Bool { !(showsRide && bandDisplay.view == .text) }
    private var mapIsLight: Bool {
        showsRide && bandDisplay.mapTheme.isLight(hour: Calendar.current.component(.hour, from: Date()))
    }

    private func bandDisplayChanged(from old: BandDisplaySettings) {
        guard bandDisplay != old else { return }
        if let data = try? JSONEncoder().encode(bandDisplay) { defaults.set(data, forKey: Self.bandDisplayKey) }
        logNavigation("band.display", bandDisplay.summary)
        updateFreeDriving()
        guard isNavigationRunning || isFreeDriving, showsRide else { return }
        repeatGuidance()
        if bandDisplay.view != old.view || bandDisplay.mapTheme != old.mapTheme { applyMapSettings() }
    }

    private func applyMapSettings() {
        if sendsMap, let latestFix { scheduleRefresh(latestFix, reason: "setting") } else { stopMap() }
    }

    private func stopMap() {
        cancelSnapshots()
        renderCoordinator.cancel()
        invalidateCorridor()
        lastMapPosition = nil
    }

    private func beginRide(generation: Int) {
        resetUpdates()
        // A ride that arrived or failed leaves its map behind, and guidance for it would keep it on the Band.
        forgetMap()
        ride = RideDisplay()
        rideScene = "nav-" + UUID().uuidString.prefix(8).lowercased()
        latestFix = nil
        latestStatus = .navigating
        lastMapPosition = nil
        startupStatus = nil
        corridorRetryAt = 0
        keeper = BandApplicationKeeper()
        if bandPage?.isHidden == true { keeper.left(now: uptime()) }
        heartbeatTask?.cancel()
        heartbeatTask = automaticRunID != nil ? nil : Task { @MainActor [weak self, heartbeat] in
            while true {
                do { try await Task.sleep(for: heartbeat) } catch { return }
                guard let self, generation == navigationGeneration else { return }
                beat()
            }
        }
    }

    private func follow(_ fix: SnapshotRefreshRequest, selection: GuidanceSelection?) {
        latestFix = fix
        latestFixAt = uptime()
        // A mast instead of satellites gives the same rough place again and again; that is no bike at a standstill.
        let place = (0...25).contains(fix.location.horizontalAccuracy) ? fix.location.geoPoint : nil
        let date = Date().timeIntervalSince1970
        if fix.isFree {
            ride.roam(at: place, metersPerSecond: fix.location.speed, settings: bandDisplay, now: latestFixAt, secondsSince1970: date)
        } else {
            ride.follow(route: fix.route, progress: fix.progress, selection: selection, location: place,
                metersPerSecond: fix.location.speed, settings: bandDisplay, now: latestFixAt, secondsSince1970: date)
            feed.follow(route: fix.route, progress: fix.progress, location: fix.location, bearingDegrees: fix.bearingDegrees)
        }
    }

    /// Every change redraws the screens of the iPhone, and without a route there is no ride whose state could change.
    private func setRideState(_ state: LiveNavigationState) {
        if !isFreeDriving, navigationState != state { navigationState = state }
    }

    /// What has to happen without a new fix: the Band may have left the app, and the GPS may be silent.
    private func beat() {
        let now = uptime()
        // A Band that may turn its screen off also leaves the app by itself; opening it again would fight that.
        if bandDisplay.reopensApplication, bandDisplay.keepsScreenOn, !isResting, !isOpeningBandApplication,
           keeper.shouldOpen(now: now) {
            logNavigation("band.reopen", "reason=\(bandPage?.isHidden == true ? "left" : "silent")")
            Task { [session] in _ = try? await session.launchApplication() }
        }
        guard showsRide, updateTask == nil else { return }
        guard latestFix != nil else {
            if !isResting, let startupStatus { sendStartupStatus(startupStatus.text) }
            return
        }
        // The page takes the speed away after a few seconds without an update.
        guard now - lastGuidanceAt >= 2.5 else { return }
        if now - latestFixAt > 10, latestStatus == .navigating {
            latestStatus = .gpsLow
            setRideState(.gpsLow)
        }
        repeatGuidance()
    }

    private func repeatGuidance() {
        if let latestFix { sendNavigationUpdate(latestFix, status: latestStatus) }
    }

    /// Lets the Band turn its screen off again. Pages up to version 46 do not know this message.
    private func endRideOnBand() {
        guard rpkState == .ready, showsRide else { return }
        stopDelivery = Task { [sender = routeCardSender] in
            _ = try? await sender.sendAwaitingAcknowledgement(topic: "nav.stop", body: [:])
        }
    }

    private func bandPageIntroduced(_ page: BandPage) {
        let previous = bandPage, now = uptime()
        bandPage = page
        if page.isHidden { keeper.left(now: now) } else { keeper.returned(now: now) }
        if page != previous { logNavigation("band.page", Self.summary(of: page)) }
        if let previous, previous.id != page.id {
            bandPageRestarted()
        } else if previous?.showsRide != true, showsRide, isNavigationRunning {
            repeatGuidance()
            if !sendsMap || mapIsLight { applyMapSettings() }
        }
        updateFreeDriving()
    }

    /// The app on the Band started again: it has neither the picture nor what was on its way there.
    private func bandPageRestarted() {
        renderCoordinator.pageRestarted()
        guard isNavigationRunning || isFreeDriving, automaticRunID == nil else { return }
        logNavigation("band.page.restarted", "")
        if latestFix == nil, let reason = startupStatus?.text {
            startupStatus = nil
            sendStartupStatus(reason)
        }
        resetUpdates()
        cancelSnapshots()
        corridorCloseTask?.cancel()
        corridorCloseTask = nil
        invalidateCorridor(tellsBand: false)
        corridorUnavailable = (isFreeDriving ? performanceMapMode : activeMeasurement?.mapMode) == .full
        corridorRetryAt = 0
        activeSceneID = nil
        activeSnapshotConfiguration = nil
        activeSnapshotAnchor = nil
        snapshotRetryAfter = .distantPast
        repeatGuidance()
        if let latestFix { scheduleRefresh(latestFix, reason: "page") }
    }

    private func forgetBandPage() {
        bandPage = nil
        hasAskedForPage = false
        lastConnectedAt = nil
        vibrationTestMessage = nil
    }

    private static func summary(of page: BandPage) -> String {
        "build=\(page.build.map(String.init) ?? "unknown") ride=\(page.showsRide) hidden=\(page.isHidden)"
    }

    /// Lets the owner feel the vibration of a warning, also without navigation.
    func testBandVibration(_ pattern: BandBuzz.Pattern = .speed) async {
        guard rpkState == .ready else { vibrationTestMessage = "Hãy kết nối với vòng trước."; return }
        guard bandPage?.showsRide != false else {
            vibrationTestMessage = "App trên vòng là bản cũ nên chưa rung được. Hãy cài file .rpk mới."
            return
        }
        vibrationTestMessage = "Đang gửi…"
        // The page may have been open long before this connection and not have introduced itself yet.
        let isKnown = bandPage != nil
        var body: [String: JSONValue] = ["status": .string("test"),
            "buzz": ride.trial(pattern, secondsSince1970: Date().timeIntervalSince1970).jsonValue]
        if !isKnown { body["hello"] = .bool(true) }
        do {
            _ = try await routeCardSender.sendAwaitingAcknowledgement(topic: "nav.status", body: body)
            vibrationTestMessage = isKnown ? "Đã gửi, vòng phải rung \(pattern == .speed ? "ba" : "hai") nhịp."
                : "Đã gửi. Nếu vòng không rung thì app trên vòng là bản cũ, hãy cài file .rpk mới."
        } catch {
            vibrationTestMessage = "Vòng chưa trả lời. Hãy bấm “Mở app trên vòng” rồi thử lại."
        }
    }

    // MARK: - Map and speed without a route (ADR 0028)

    private static let freeStreet = "Không dẫn đường"
    private static let freeZoom = 16.0
    /// Stands in where a map needs a route. It is never drawn.
    private static let noRoute = RoutePlan(points: [GeoPoint(latitude: 0, longitude: 0), GeoPoint(latitude: 0, longitude: 0.001)],
                                           instructions: [], distanceMeters: 0)

    private var mayDriveFreely: Bool {
        bandDisplay.showsWithoutRoute && rpkState == .ready && !isNavigationRunning && activationTask == nil && automaticRunID == nil
    }
    /// Nobody has moved for ten minutes. The Band may then turn its screen off, and is not brought back to the app.
    private var isResting: Bool { isFreeDriving && uptime() - freePlace.since > 600 }

    /// Starts or ends the display without a route. Belongs after everything that decides about it.
    private func updateFreeDriving(after pause: Duration = .zero) {
        guard mayDriveFreely, bandPage?.showsRide != false else { endFreeDriving(tellsBand: true); return }
        guard bandPage != nil else { askForPage(); return }
        // iOS starts no GPS from the background.
        guard !isFreeDriving, freeDrivingStart == nil, !isStartingNavigation, applicationState == "active" else { return }
        // The last word of a ride may still be on its way, and wants to be read.
        let last = updateTask, ended = stopDelivery
        freeDrivingStart = Task { @MainActor [weak self] in
            await last?.value
            await ended?.value
            do { try await Task.sleep(for: pause) } catch { return }
            guard let self, !Task.isCancelled else { return }
            freeDrivingStart = nil
            guard mayDriveFreely, showsRide, !isStartingNavigation, applicationState == "active" else { return }
            beginFreeDriving()
        }
    }

    /// The page may have been open long before this connection, and then has not introduced itself.
    private func askForPage() {
        guard !hasAskedForPage else { return }
        hasAskedForPage = true
        Task { @MainActor [weak self, sender = routeCardSender] in
            let answer = try? await sender.sendAwaitingAcknowledgement(topic: "nav.status",
                body: ["status": .string("page"), "hello": .bool(true)])
            if answer == nil { self?.hasAskedForPage = false }
        }
    }

    private func beginFreeDriving() {
        navigationGeneration += 1
        snapshotRetryAfter = .distantPast
        corridorUnavailable = performanceMapMode == .full
        isFreeDriving = true
        freeBearing = nil
        freePlace = (nil, uptime())
        let generation = navigationGeneration, key = loadVietmapKey(.tileMap) ?? ""
        beginRide(generation: generation)
        logNavigation("free.start", bandDisplay.summary)
        navigationTask = Task { @MainActor [weak self] in await self?.runFreeDriving(tileMapKey: key, generation: generation) }
    }

    private func endFreeDriving(tellsBand: Bool) {
        freeDrivingStart?.cancel()
        freeDrivingStart = nil
        guard isFreeDriving else { return }
        logNavigation("free.stop", "")
        if tellsBand { endRideOnBand() }
        isFreeDriving = false
        cancelNavigationWork()
        clearFeed()
        updateNavigationPrewarming()
    }

    private func runFreeDriving(tileMapKey: String, generation: Int) async {
        if usesCPURenderer, !tileMapKey.isEmpty {
            await snapshotRenderer.backgroundRenderer.prewarm(tileMapKey: tileMapKey, owner: generation)
            guard generation == navigationGeneration, !Task.isCancelled else { return }
        }
        if locationClient.recentLocation() == nil { sendStartupStatus("locating") }
        do {
            for try await location in locationClient.locations() {
                guard generation == navigationGeneration, !Task.isCancelled else { return }
                roam(to: location, tileMapKey: tileMapKey)
            }
        } catch {
            guard generation == navigationGeneration else { return }
            logNavigation("free.failed", "code=\(Self.navigationErrorCode(for: error))")
        }
        guard generation == navigationGeneration, !Task.isCancelled else { return }
        endFreeDriving(tellsBand: true)
    }

    private func roam(to location: CLLocation, tileMapKey: String) {
        let point = location.geoPoint, isKnown = (0...25).contains(location.horizontalAccuracy)
        if isKnown, freePlace.point.map({ Self.meters($0, point) > 30 }) ?? true { freePlace = (point, uptime()) }
        let isMoving = isKnown && location.speed >= 1
        if isMoving, freeBearing == nil, (0...360).contains(location.course) { freeBearing = location.course }
        let held = freeBearing ?? 0
        let bearing = guidanceBearingPolicy.update(
            horizontalAccuracyMeters: location.horizontalAccuracy,
            speedMetersPerSecond: location.speed,
            courseDegrees: location.course,
            routeBearingDegrees: held,
            confirmedBearingDegrees: activeSnapshotConfiguration?.heading ?? held,
            secondsSinceRefresh: lastSnapshotRefreshStartedAt.map { Date().timeIntervalSince($0) } ?? .infinity
        )
        if bearing.source == .course { freeBearing = bearing.bearingDegrees }
        let status: NavigationStatus = isKnown ? .navigating : .gpsLow
        let fix = SnapshotRefreshRequest(route: Self.noRoute, progress: .free(at: point, status: status), location: location,
            tileMapKey: tileMapKey, bearingDegrees: bearing.bearingDegrees, isFree: true)
        follow(fix, selection: nil)
        // The GPS of a standing rider wanders by a few metres.
        let step = isMoving ? SnapshotRefreshPolicy.movementMeters : 5
        let hasMapOfPlace = (activeSnapshotAnchor != nil || snapshotRefreshTask != nil) &&
            lastMapPosition.map { Self.meters($0, point) < step } ?? false
        if isKnown, !tileMapKey.isEmpty, bearing.shouldRefresh || !hasMapOfPlace {
            scheduleRefresh(fix, reason: bearing.shouldRefresh ? "bearing" : "place")
        }
        sendNavigationUpdate(fix, status: status)
    }

    private static func ahead(of point: GeoPoint, bearingDegrees: Double, meters: Double) -> GeoPoint {
        let angle = bearingDegrees * .pi / 180
        return GeoPoint(latitude: point.latitude + meters * cos(angle) / 111_132,
                        longitude: point.longitude + meters * sin(angle) / (111_320 * max(0.01, cos(point.latitude * .pi / 180))))
    }

    private func resetUpdates() {
        updateOwner += 1
        updateTask?.cancel()
        updateTask = nil
        updateCoalescer.reset()
    }

    private func cancelSnapshots() {
        snapshotOwner += 1
        snapshotRefreshTask?.cancel()
        snapshotRefreshTask = nil
        nextSnapshotPreparation?.cancel()
        nextSnapshotPreparation = nil
        pendingSnapshotRefresh = nil
        snapshotIsTransmitting = false
    }

    private func makeRoute(
        from location: CLLocation,
        to destination: GeoPoint,
        serviceKey: String,
        heading: Int?,
        vehicle: RouteVehicle,
        picked: (route: RoutePlan, progress: RouteProgress?)?,
        generation: Int
    ) async throws -> RoutePlan {
        navigationState = .routing
        let started = Self.nowMilliseconds()
        logNavigation(
            "route.request",
            "origin=\(NavigationDebugFormatter.coordinateSummary(location.geoPoint)) " +
            "destination=\(NavigationDebugFormatter.coordinateSummary(destination)) " +
            "heading=\(heading.map(String.init) ?? "unknown") " +
            "speedMps=\(location.speed.isFinite ? String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), location.speed) : "unknown")"
        )
        let route: RoutePlan
        if automaticFullFlow {
            route = NavigationReplay.fullFlowRoute
            performanceTrace.record("automatic.route", metrics: ["source": .string("synthetic-full-flow-v1")])
        } else if let picked {
            let routes = try await routeClient.routes(origin: location.geoPoint, destination: destination,
                serviceKey: serviceKey, headingDegrees: heading, vehicle: vehicle)
            guard let kept = RouteChoice.replacement(for: picked.route, after: picked.progress, among: routes) else {
                throw VietmapRouteClient.Error.invalidResponse
            }
            route = kept
        } else {
            route = try await routeClient.route(origin: location.geoPoint, destination: destination,
                serviceKey: serviceKey, headingDegrees: heading, vehicle: vehicle)
        }
        try checkNavigationOwner(generation)
        routeRequestMilliseconds += max(0, Self.nowMilliseconds() - started)
        adopt(route)
        return route
    }

    private func adopt(_ route: RoutePlan) {
        navigationRouteDistanceMeters = Int(route.distanceMeters.rounded())
        navigationAlternativePathCount = route.alternativePathCount
        navigationInstructions = route.instructions
        logNavigation(
            "route.response",
            "distanceM=\(navigationRouteDistanceMeters ?? 0) points=\(route.points.count) " +
            "instructions=\(route.instructions.count) paths=\(route.alternativePathCount)"
        )
        performanceTrace.record("route.identity", metrics: ["routeHash": .string(PerformanceFixTracker.routeFingerprint(route.points)),
            "points": .number(Double(route.points.count)), "distanceM": .number(route.distanceMeters)])
    }

    private func prepareSnapshot(
        _ request: SnapshotRefreshRequest,
        generation: Int
    ) async throws -> PreparedSnapshot {
        let route = request.route, progress = request.progress, location = request.location
        try checkNavigationOwner(generation)
        guard !renderCoordinator.requiresReconnect else {
            throw NavigationRuntimeError.bandDisplayFailed("TRANSFER_RECONNECT_REQUIRED")
        }
        let prepareUptime = ProcessInfo.processInfo.systemUptime
        performanceTrace.record("map.prepare.start", fixID: performanceFixes.identifier(location.timestamp))
        let snapshotStartedAt = Date()
        lastSnapshotRefreshStartedAt = snapshotStartedAt
        logNavigation("map.render.start", "session=\(generation) fixAgeMs=\(Int(max(0, Date().timeIntervalSince(location.timestamp) * 1000))) app=\(applicationState)")
        let selection = shownTurn(request)
        let instruction = selection?.instruction ?? route.instructions.first { $0.interval.upperBound >= progress.pointIndex }
        let snapshot = try await snapshotRender(mapRequest(request))
        try checkNavigationOwner(generation)
        let renderDone = ProcessInfo.processInfo.systemUptime
        let encoded = try SnapshotImageEncoder.encode(snapshot.image, isLight: request.isLight)
        performanceTrace.record("map.prepare.end", fixID: performanceFixes.identifier(location.timestamp), metrics: [
            "renderMs": .number((renderDone - prepareUptime) * 1000),
            "encodeMs": .number((ProcessInfo.processInfo.systemUptime - renderDone) * 1000),
            "styleMs": .number(Double(snapshot.styleLoadMilliseconds)), "cache": .string(snapshot.cacheState),
            "bytes": .number(Double(encoded.data.count))])
        let asset = try RenderAsset(
            kind: .raster,
            format: encoded.format,
            formatVersion: RenderProtocol.formatVersion,
            width: RenderProtocol.viewportWidth,
            height: RenderProtocol.viewportHeight,
            data: encoded.data,
            primitives: 0
        )
        logNavigation(
            "map.rendered",
            "cache=\(snapshot.cacheState) bytes=\(asset.byteCount) format=\(encoded.format.rawValue) jpegQuality=\(encoded.jpegQuality ?? 0) " +
            "palette=\(encoded.colorCount) pixelBlock=\(encoded.pixelBlockSize) zoom=\(Int(snapshot.zoom)) " +
            "layers=\(snapshot.retainedFillLayers)/\(snapshot.retainedLineLayers)/\(snapshot.retainedSymbolLayers) " +
            "styleMs=\(snapshot.styleLoadMilliseconds) snapshotMs=\(snapshot.snapshotMilliseconds) encodeMs=\(encoded.durationMilliseconds)"
        )
        let safeMask = BandDisplaySafeMask.current
        let marker = Self.fixedNavigationMarker
        let destination = destinationPresentation(
            status: .navigating,
            marker: marker,
            mask: safeMask,
            configuration: snapshot.configuration
        )
        let preview = try RenderNavigationPreview(
            maneuver: instruction?.maneuver ?? .straight,
            distanceMeters: max(0, Int((selection?.distanceMeters ?? 0).rounded())),
            street: request.isFree ? Self.freeStreet : instruction?.streetName ?? "",
            x: marker.x,
            y: marker.y,
            headingBucket: 0,
            destinationMode: destination.mode,
            destinationX: destination.point.x,
            destinationY: destination.point.y,
            roundaboutExit: instruction?.roundaboutExit,
            roundaboutDirection: instruction?.roundaboutDirection
        )
        return PreparedSnapshot(request: request, snapshot: snapshot, encoded: encoded,
            asset: asset, preview: preview, startedAt: snapshotStartedAt, readyAt: Date())
    }

    private func publish(_ prepared: PreparedSnapshot, generation: Int) async throws {
        try checkNavigationOwner(generation)
        let request = prepared.request
        let snapshot = prepared.snapshot, asset = prepared.asset, encoded = prepared.encoded
        // Warm only the camera actually being transmitted. Speculative snapshots
        // must not invalidate the atlas backing the current corridor.
        if usesCPURenderer, mayOpenCorridor, corridorPlane == nil, !automaticDraining,
           let firstCell = (try? CorridorViewport(x: 0, y: 0))?.visibleCells.first {
            corridorWarmTask?.cancel()
            let renderer = snapshotRenderer.backgroundRenderer, source = mapRequest(request)
            corridorWarmTask = Task {
                _ = try? await renderer.renderCell(source, plane: snapshot.configuration,
                    cell: firstCell)
            }
        }
        let location = request.location, progress = request.progress, bearingDegrees = request.bearingDegrees
        let snapshotStartedAt = prepared.startedAt
        let transferStartedAt = Date()
        setRideState(.transferring)
        logNavigation("map.transfer.start", "session=\(generation) bytes=\(asset.byteCount)")
        await renderCoordinator.start(asset: asset, diagnostics: RouteCardRenderDiagnostics(
            gpsWaitMilliseconds: gpsWaitMilliseconds,
            routeRequestMilliseconds: routeRequestMilliseconds,
            styleLoadMilliseconds: snapshot.styleLoadMilliseconds,
            snapshotMilliseconds: snapshot.snapshotMilliseconds,
            paletteReductionMilliseconds: encoded.durationMilliseconds,
            paletteSize: encoded.colorCount,
            retainedFillLayers: snapshot.retainedFillLayers,
            retainedLineLayers: snapshot.retainedLineLayers,
            retainedSymbolLayers: snapshot.retainedSymbolLayers,
            cacheState: snapshot.cacheState
        ), preview: prepared.preview)
        try checkNavigationOwner(generation)
        guard case .displayed = renderCoordinator.state,
              let sceneID = renderCoordinator.lastDisplayedSceneID else {
            throw NavigationRuntimeError.bandDisplayFailed(renderCoordinator.failureCode ?? "BAND_RESULT_MISSING")
        }
        performanceFixes.confirmed(timestamp: location.timestamp, mode: "full", appState: applicationState, scene: sceneID)
        activeSceneID = sceneID
        routePreviewPNG = asset.data
        routePreviewTiles = nil
        lastMapFixAgeMilliseconds = Int(max(0, Date().timeIntervalSince(location.timestamp) * 1000))
        displayedFixTimestamp = location.timestamp
        if lastMapFixAgeMilliseconds! >= 1_000 { latencyViolations += 1 }
        activeSnapshotConfiguration = snapshot.configuration
        activeSnapshotAnchor = progress.matchedLocation ?? location.geoPoint
        setRideState(.navigating)
        logNavigation(
            "band.displayed",
            "scene=\(sceneID) status=\(navigationStateCode) bearing=\(Int(bearingDegrees.rounded())) " +
            "fixAgeMs=\(Int(max(0, Date().timeIntervalSince(location.timestamp) * 1_000).rounded())) " +
            "publishMs=\(Int(max(0, Date().timeIntervalSince(snapshotStartedAt) * 1_000).rounded()))"
        )
        let displayedAt = Date(), metrics = renderCoordinator.lastRunRecord?.metrics
        func milliseconds(_ interval: TimeInterval) -> Int { Int(max(0, interval * 1000).rounded()) }
        logNavigation("map.pipeline",
            "queueMs=\(milliseconds(prepared.startedAt.timeIntervalSince(request.queuedAt))) " +
            "prepareMs=\(milliseconds(prepared.readyAt.timeIntervalSince(prepared.startedAt))) " +
            "encodeMs=\(encoded.durationMilliseconds) readyWaitMs=\(milliseconds(transferStartedAt.timeIntervalSince(prepared.readyAt))) " +
            "transferMs=\(metrics?.transferMilliseconds ?? 0) txToDisplayMs=\(milliseconds(displayedAt.timeIntervalSince(transferStartedAt))) " +
            "legacyPrepareMs=\(metrics?.bandWriteMilliseconds ?? 0) legacyValidateMs=\(metrics?.bandDecodeMilliseconds ?? 0) " +
            "frameGapMs=\(lastMapDisplayedAt.map { milliseconds(displayedAt.timeIntervalSince($0)) } ?? 0)")
        lastMapDisplayedAt = displayedAt
    }

    private func scheduleRefresh(_ fix: SnapshotRefreshRequest, reason: String) {
        guard !automaticDraining, sendsMap else { return }
        var request = fix
        request.isLight = mapIsLight
        request.queuedAt = Date()
        lastMapPosition = fix.location.geoPoint
        if corridorPlane != nil {
            if acceptsCorridor(request) {
                queueCorridor(request)
                return
            }
            invalidateCorridor()
        }
        let queued = snapshotRefreshTask != nil
        pendingSnapshotRefresh = request
        logNavigation(
            "map.refresh.scheduled",
            "reason=\(reason) bearing=\(Int(request.bearingDegrees.rounded())) " +
            "fixAgeMs=\(Int(max(0, Date().timeIntervalSince(request.location.timestamp) * 1_000).rounded())) queued=\(queued)"
        )
        if snapshotRefreshTask != nil {
            prepareNextSnapshotIfNeeded(generation: navigationGeneration)
            return
        }
        let generation = navigationGeneration, owner = snapshotOwner
        snapshotRefreshTask = Task { @MainActor [weak self] in
            await self?.drainSnapshotRefreshes(generation: generation, owner: owner)
        }
    }

    private func prepareNextSnapshotIfNeeded(generation: Int) {
        guard snapshotIsTransmitting, nextSnapshotPreparation == nil, pendingSnapshotRefresh != nil,
              !renderCoordinator.requiresReconnect else { return }
        nextSnapshotPreparation = Task { @MainActor [weak self] in
            guard let self else { throw CancellationError() }
            let delay = max(0, 1 - (lastSnapshotRefreshStartedAt.map { Date().timeIntervalSince($0) } ?? 1))
            if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
            try checkNavigationOwner(generation)
            guard let request = pendingSnapshotRefresh else { throw CancellationError() }
            // Leave the request available for guidance/retry while this single slot prepares.
            return try await prepareSnapshot(request, generation: generation)
        }
    }

    private func reusable(_ prepared: PreparedSnapshot, for latest: SnapshotRefreshRequest) -> Bool {
        guard prepared.request.route == latest.route, prepared.request.isLight == latest.isLight,
              prepared.request.tileMapKey == latest.tileMapKey else { return false }
        if prepared.request.location.timestamp == latest.location.timestamp { return true }
        let angle = abs(prepared.request.bearingDegrees - latest.bearingDegrees)
        return Date().timeIntervalSince(prepared.request.location.timestamp) <= 1.5 &&
            Self.meters(prepared.request.location.geoPoint, latest.location.geoPoint) <= 10 &&
            min(angle, 360 - angle) <= 15 &&
            prepared.request.progress.pointIndex == latest.progress.pointIndex
    }

    private func drainSnapshotRefreshes(generation: Int, owner: Int) async {
        func isCurrent() -> Bool { generation == navigationGeneration && owner == snapshotOwner }
        defer { if isCurrent() { snapshotRefreshTask = nil } }
        while !Task.isCancelled, isCurrent(), pendingSnapshotRefresh != nil {
            let delay = max(0, snapshotRetryAfter.timeIntervalSinceNow,
                            nextSnapshotPreparation == nil ? 1 - (lastSnapshotRefreshStartedAt.map { Date().timeIntervalSince($0) } ?? 1) : 0)
            do { if delay > 0 { try await Task.sleep(for: .seconds(delay)) } } catch { return }
            if renderCoordinator.requiresReconnect {
                guard renderCoordinator.canRecoverWithoutReconnect else { break }
                logNavigation("map.resume.start", "reset interrupted Band frame")
                let recovered = await renderCoordinator.prepareForRefresh()
                guard isCurrent(), !Task.isCancelled else { return }
                logNavigation("map.resume.result", recovered ? "ready" : "waiting")
                if !recovered {
                    snapshotRetryAfter = Date().addingTimeInterval(5)
                    continue
                }
            }
            guard isCurrent(), !Task.isCancelled, var request = pendingSnapshotRefresh else { return }
            do {
                let closing = corridorCloseTask
                corridorCloseTask = nil
                await closing?.value
                try checkNavigationOwner(generation)
                var prepared: PreparedSnapshot?
                if let task = nextSnapshotPreparation {
                    let candidate = try await task.value
                    try checkNavigationOwner(generation)
                    nextSnapshotPreparation = nil
                    request = pendingSnapshotRefresh ?? request
                    if reusable(candidate, for: request) { prepared = candidate }
                    else { logNavigation("map.prepared.discard", "newer GPS or route superseded prepared camera") }
                }
                if let prepared, prepared.request.location.timestamp != request.location.timestamp {
                    // Keep the newer pending fix for the next frame and current guidance.
                    request = prepared.request
                } else { pendingSnapshotRefresh = nil }
                let frame: PreparedSnapshot
                if let prepared { frame = prepared }
                else { frame = try await prepareSnapshot(request, generation: generation) }
                try checkNavigationOwner(generation)
                if let latest = pendingSnapshotRefresh, latest.route != frame.request.route {
                    logNavigation("map.prepared.discard", "reroute superseded prepared frame")
                    continue
                }
                snapshotIsTransmitting = true
                prepareNextSnapshotIfNeeded(generation: generation)
                try await publish(frame, generation: generation)
                snapshotIsTransmitting = false
                // Rendering and BLE await while GPS advances. Bind the newest
                // guidance to the newly displayed scene, never replay the old fix.
                sendNavigationUpdate(latestFix ?? request, status: .navigating)
                if await startCorridor(frame, generation: generation) { return }
            } catch is CancellationError {
                guard isCurrent() else { return }
                snapshotIsTransmitting = false
                nextSnapshotPreparation?.cancel()
                nextSnapshotPreparation = nil
                if Task.isCancelled { break }
                // The SDK is cancelled when iOS becomes inactive. Keep the final fix
                // for the CPU path even if movement stops before another GPS callback.
                if pendingSnapshotRefresh == nil { pendingSnapshotRefresh = request }
            } catch {
                guard isCurrent() else { return }
                snapshotIsTransmitting = false
                nextSnapshotPreparation?.cancel()
                nextSnapshotPreparation = nil
                snapshotRetryAfter = Date().addingTimeInterval(5)
                // The Band does not have the map of this place, so the next fix asks again, also at a standstill.
                activeSnapshotAnchor = nil
                if renderCoordinator.canRecoverWithoutReconnect && pendingSnapshotRefresh == nil {
                    pendingSnapshotRefresh = request
                }
                setRideState(.limitedMap)
                sendNavigationUpdate(latestFix ?? request, status: .limitedMap)
                logNavigation("map.refresh.failed", "code=\(Self.navigationErrorCode(for: error)) \(Self.navigationErrorDetail(for: error))")
            }
        }
    }

    private func mapRequest(_ request: SnapshotRefreshRequest) -> VietmapSnapshotRequest {
        let route = request.route, progress = request.progress
        if request.isFree {
            let place = progress.matchedLocation ?? request.location.geoPoint
            return VietmapSnapshotRequest(route: route, matchedPosition: place,
                overlayGeometry: RouteOverlayGeometry(subdued: [], traveled: [], active: [], context: []),
                headingDegrees: request.bearingDegrees,
                nextManeuver: Self.ahead(of: place, bearingDegrees: request.bearingDegrees, meters: 300),
                tileMapKey: request.tileMapKey, profile: .colors16Labels, zoomOverride: Self.freeZoom, isLight: request.isLight)
        }
        let selection = GuidancePresentationPolicy.select(route: route, progress: progress,
            horizontalAccuracyMeters: request.location.horizontalAccuracy)
        let instruction = selection?.instruction ?? route.instructions.first { $0.interval.upperBound >= progress.pointIndex }
        let end = min(instruction?.interval.upperBound ?? route.points.count - 1, route.points.count - 1)
        return VietmapSnapshotRequest(route: route, matchedPosition: progress.matchedLocation ?? request.location.geoPoint,
            overlayGeometry: selection.map { RouteOverlayGeometry.make(route: route, progress: progress, selection: $0) } ??
                RouteOverlayGeometry(subdued: route.points, traveled: Array(route.points.prefix(progress.pointIndex + 1)),
                    active: Array(route.points.dropFirst(progress.pointIndex)), context: []),
            headingDegrees: request.bearingDegrees,
            nextManeuver: GuidancePresentationPolicy.forwardPoint(route: route, progress: progress, selection: selection) ?? route.points[end],
            tileMapKey: request.tileMapKey, profile: .colors16Labels, zoomOverride: automaticZoomOverride,
            isLight: request.isLight)
    }

    private func corridorViewport(_ request: SnapshotRefreshRequest, plane: VietmapSnapshotConfiguration) throws -> CorridorViewport {
        let point = plane.point(for: request.progress.matchedLocation ?? request.location.geoPoint)
        let x = (96 - point.x).rounded(), y = (353 - point.y).rounded()
        guard x.isFinite, y.isFinite, abs(x) <= 32768, abs(y) <= 32768 else { throw CorridorViewport.Error.invalidOffset }
        return try CorridorViewport(x: Int(x), y: Int(y))
    }

    private func acceptsCorridor(_ request: SnapshotRefreshRequest) -> Bool {
        func reject(_ code: String) -> Bool {
            corridorLastReset = code
            logNavigation("map.stream.reset", "reason=\(code)")
            return false
        }
        guard let plane = corridorPlane, corridorRoute == request.route else { return reject("route") }
        guard corridorIsLight == request.isLight else { return reject("theme") }
        if let failure = corridorLink.failure { return reject(failure) }
        guard let desired = try? VietmapSnapshotConfiguration.make(mapRequest(request)),
              let view = try? corridorViewport(request, plane: plane) else { return reject("offset") }
        guard desired.zoom == plane.zoom else { return reject("zoom-\(Int(plane.zoom))-\(Int(desired.zoom))") }
        let angle = abs(desired.heading - plane.heading)
        guard min(angle, 360 - angle) <= 15 else { return reject("heading-\(Int(min(angle, 360 - angle)))") }
        if let displayed = corridorLink.displayedViewport,
           max(abs(view.x - displayed.x), abs(view.y - displayed.y)) > 128 { return reject("coverage-jump") }
        return true
    }

    private var mayOpenCorridor: Bool { !corridorUnavailable && uptime() >= corridorRetryAt }

    private func startCorridor(_ frame: PreparedSnapshot, generation: Int) async -> Bool {
        guard mayOpenCorridor, let scene = activeSceneID else { return false }
        corridorPlane = frame.snapshot.configuration
        corridorRoute = frame.request.route
        corridorIsLight = frame.request.isLight
        corridorLatest = pendingSnapshotRefresh ?? frame.request
        guard let candidate = corridorLatest, acceptsCorridor(candidate) else {
            corridorPlane = nil; corridorRoute = nil
            return false
        }
        let owner = corridorGeneration
        let enabled = await corridorLink.open(scene: scene, knowsCells: showsRide)
        guard generation == navigationGeneration, owner == corridorGeneration, !Task.isCancelled else { return false }
        let latest = corridorLatest ?? frame.request
        guard enabled else {
            // A page that draws the ride knows the moving map and was only busy. An older one may not know it at all.
            if showsRide { corridorRetryAt = uptime() + 20 } else { corridorUnavailable = true }
            corridorLastReset = corridorLink.failure ?? "capability"
            invalidateCorridor()
            if latest.location.timestamp != frame.request.location.timestamp { pendingSnapshotRefresh = latest }
            logNavigation("map.stream.fallback", "peer did not confirm corridor capability; keep full-frame refresh")
            return false
        }
        nextSnapshotPreparation?.cancel(); nextSnapshotPreparation = nil
        pendingSnapshotRefresh = nil
        guard acceptsCorridor(latest) else {
            invalidateCorridor(); pendingSnapshotRefresh = latest
            return false
        }
        logNavigation("map.stream.open", "scene=\(scene) cell=128 files=30 resident=24")
        queueCorridor(latest)
        return true
    }

    private func queueCorridor(_ request: SnapshotRefreshRequest) {
        corridorLatest = request
        pendingCorridorCells = request; pendingCorridorView = request
        guard corridorLink.ready else { return }
        let owner = corridorGeneration
        if corridorViewTask == nil {
            corridorViewTask = Task { @MainActor [weak self] in
                guard let self else { return }
                defer { if owner == corridorGeneration { corridorViewTask = nil } }
                while let fix = pendingCorridorView, let plane = corridorPlane,
                      owner == corridorGeneration, !Task.isCancelled {
                    pendingCorridorView = nil
                    guard let view = try? corridorViewport(fix, plane: plane) else { fallbackCorridor(fix, code: "offset"); return }
                    let config = plane.window(CGRect(x: -view.x, y: -view.y, width: 192, height: 490))
                    let destination = destinationPresentation(status: .navigating, marker: Self.fixedNavigationMarker,
                        mask: .current, configuration: config)
                    let sent = await corridorLink.sendView(view, destinationMode: destination.mode,
                        destination: destination.point, fixTimestamp: fix.location.timestamp)
                    guard owner == corridorGeneration, !Task.isCancelled else { return }
                    if !sent { fallbackCorridor(fix, code: corridorLink.failure ?? "view"); return }
                }
            }
        }
        if corridorTask == nil {
            corridorTask = Task { @MainActor [weak self] in await self?.drainCorridor(owner: owner) }
        }
    }

    private func drainCorridor(owner: Int) async {
        defer { if owner == corridorGeneration { corridorTask = nil } }
        updates: while let fix = pendingCorridorCells, let plane = corridorPlane,
                       owner == corridorGeneration, !Task.isCancelled {
            pendingCorridorCells = nil
            do {
                let view = try corridorViewport(fix, plane: plane), request = mapRequest(fix)
                // Band pins coverage at admission. A slow view ACK must not
                // block cell progress by awaiting the whole latest-only worker.
                guard owner == corridorGeneration, !Task.isCancelled else { return }
                let missing = view.visibleCells.filter { !corridorLink.cachedCells.contains($0.key) }
                for cell in missing {
                    if pendingCorridorCells != nil { continue updates }
                    try await sendCorridorCell(cell, request: request, progress: fix.progress, plane: plane, owner: owner, fixID: performanceFixes.identifier(fix.location.timestamp))
                }
                if pendingCorridorCells != nil { continue updates }
                guard await corridorLink.waitForDisplay() else { throw NavigationRuntimeError.bandDisplayFailed("CORRIDOR_DECODE") }
                // Fill the forward margin before recoloring: new GPS supersedes
                // work at each cell boundary and otherwise can starve prefetch.
                let forward = plane.point(for: request.nextManeuver)
                let target = ScreenPoint(x: Int(max(-100000, min(100000, forward.x))), y: Int(max(-100000, min(100000, forward.y))))
                for cell in view.prioritizedCells(toward: target) where !corridorLink.cachedCells.contains(cell.key) {
                    if pendingCorridorCells != nil { continue updates }
                    try await sendCorridorCell(cell, request: request, progress: fix.progress, plane: plane, owner: owner, fixID: performanceFixes.identifier(fix.location.timestamp))
                }
                // Without a route there is no line whose colour changes behind the rider.
                if fix.isFree { continue updates }
                for cell in view.visibleCells where !missing.contains(cell) {
                    if pendingCorridorCells != nil { continue updates }
                    if routePixelsChanged(in: cell, progress: fix.progress, request: request, plane: plane) {
                        try await sendCorridorCell(cell, request: request, progress: fix.progress, plane: plane, owner: owner, fixID: performanceFixes.identifier(fix.location.timestamp))
                    }
                }
            } catch {
                guard owner == corridorGeneration, !Task.isCancelled else { return }
                fallbackCorridor(corridorLatest ?? fix, code: corridorLink.failure ?? Self.navigationErrorCode(for: error))
                return
            }
        }
    }

    private func routePixelsChanged(in cell: CorridorCell, progress: RouteProgress, request: VietmapSnapshotRequest,
                                    plane: VietmapSnapshotConfiguration) -> Bool {
        guard let prior = corridorCellProgress[cell], let from = prior.matchedLocation, let to = progress.matchedLocation else { return true }
        if from == to && prior.matchedSegmentIndex == progress.matchedSegmentIndex { return false }
        let low = min(prior.matchedSegmentIndex, progress.matchedSegmentIndex)
        let high = max(prior.matchedSegmentIndex, progress.matchedSegmentIndex)
        let middle = low < high ? Array(request.route.points[(low + 1)...high]) : []
        let path = ([from] + middle + [to]).map { point -> ScreenPoint in
            let p = plane.point(for: point)
            return ScreenPoint(x: Int(max(-100000, min(100000, p.x)).rounded()), y: Int(max(-100000, min(100000, p.y)).rounded()))
        }
        return cell.intersectsRouteChange(path)
    }

    private func sendCorridorCell(_ cell: CorridorCell, request: VietmapSnapshotRequest, progress: RouteProgress,
                                  plane: VietmapSnapshotConfiguration, owner: Int, fixID: Int?) async throws {
        let cellStarted = ProcessInfo.processInfo.systemUptime
        let started = Date()
        let bytes = try await cellRender(request, plane, cell)
        let cellPrepared = ProcessInfo.processInfo.systemUptime
        let prepared = Date()
        guard owner == corridorGeneration, !Task.isCancelled else { throw CancellationError() }
        performanceTrace.record("map.cell.prepare", fixID: fixID, epoch: corridorLink.epoch,
            metrics: ["cell": .string(cell.key), "cellBytes": .number(Double(bytes.count)),
                "prepareMs": .number((cellPrepared - cellStarted) * 1000)])
        guard owner == corridorGeneration, !Task.isCancelled else { throw CancellationError() }
        guard await corridorLink.sendCell(cell, data: bytes) else { throw NavigationRuntimeError.bandDisplayFailed("CORRIDOR_CELL") }
        guard owner == corridorGeneration, !Task.isCancelled else { throw CancellationError() }
        performanceTrace.record("map.cell.sent", fixID: fixID, epoch: corridorLink.epoch,
            metrics: ["cell": .string(cell.key), "linkMs": .number((ProcessInfo.processInfo.systemUptime - cellPrepared) * 1000)])
        corridorCellProgress[cell] = progress
        corridorCellProgress = corridorCellProgress.filter { corridorLink.cachedCells.contains($0.key.key) }
        if let image = UIImage(data: bytes), image.size == CGSize(width: 128, height: 128) {
            corridorCellImages[cell] = image
        }
        // The final decode/view callback can precede sendCell's return. Retry
        // publication here once the last confirmed cell is available locally.
        updateCorridorPreview()
        logNavigation("map.cell.ready", "cell=\(cell.key) encodedBytes=\(bytes.count) prepareMs=\(Int(prepared.timeIntervalSince(started) * 1000)) linkMs=\(Int(Date().timeIntervalSince(prepared) * 1000)) totalMs=\(Int(Date().timeIntervalSince(started) * 1000)) files=\(corridorLink.cachedCells.count)")
    }

    private func corridorDisplayed(_ view: CorridorViewport, sequence: Int) {
        guard let plane = corridorPlane, let timestamp = corridorLink.displayedFixTimestamp else { return }
        updateCorridorPreview()
        activeSnapshotConfiguration = plane.window(CGRect(x: -view.x, y: -view.y, width: 192, height: 490))
        displayedFixTimestamp = timestamp
        performanceFixes.confirmed(timestamp: timestamp, mode: "corridor", appState: applicationState,
            scene: activeSceneID, epoch: corridorLink.epoch, viewSequence: sequence)
        let now = Date(), age = Int(max(0, now.timeIntervalSince(timestamp) * 1000))
        lastMapFixAgeMilliseconds = age
        if age >= 1000 { latencyViolations += 1 }
        logNavigation("map.stream.displayed", "seq=\(sequence) offset=\(view.x),\(view.y) fixAgeMs=\(age) frameGapMs=\(lastMapDisplayedAt.map { Int(now.timeIntervalSince($0) * 1000) } ?? 0)")
        lastMapDisplayedAt = now
    }

    private func updateCorridorPreview() {
        corridorCellImages = corridorCellImages.filter { corridorLink.cachedCells.contains($0.key.key) }
        guard applicationState == "active", let view = corridorLink.displayedViewport,
              view.visibleCells.allSatisfy({ corridorCellImages[$0] != nil }) else { return }
        let visible = Set(view.visibleCells)
        routePreviewTiles = (view, corridorCellImages.filter { visible.contains($0.key) }, corridorIsLight)
    }

    private func fallbackCorridor(_ request: SnapshotRefreshRequest, code: String) {
        corridorLastReset = code
        invalidateCorridor()
        logNavigation("map.stream.fallback", "code=\(code)")
        scheduleRefresh(request, reason: "corridor-recovery")
    }

    private func invalidateCorridor(keepMap: Bool = true, tellsBand: Bool = true) {
        corridorGeneration += 1
        corridorTask?.cancel(); corridorTask = nil
        corridorViewTask?.cancel(); corridorViewTask = nil
        corridorPlane = nil; corridorRoute = nil; corridorLatest = nil
        corridorCellProgress.removeAll()
        corridorCellImages.removeAll()
        if !keepMap { routePreviewTiles = nil }
        pendingCorridorCells = nil; pendingCorridorView = nil
        let old = corridorLink.epoch
        corridorLink.reset()
        if let old, tellsBand {
            let sender = routeCardSender, preceding = corridorCloseTask
            corridorCloseTask = Task {
                await preceding?.value
                _ = try? await sender.sendAwaitingAcknowledgement(topic: "map.stream.close", body: ["epoch": .string(old), "retain": .bool(keepMap)])
            }
        }
    }

    func markMeasurementPhase(_ phase: NavigationMeasurement.Phase) {
        performanceTrace.record("measurement.phase", metrics: ["phase": .string(phase.rawValue)])
    }

    func markVisibleProblem() {
        performanceTrace.record("measurement.observation", metrics: ["visibleProblem": .bool(true)])
    }

    func capturePerformanceDiagnostics() {
        guard performanceProbeTask == nil, let ownedSession = performanceTrace.activeSessionID else { return }
        let request = "perf-" + UUID().uuidString.prefix(12).lowercased()
        performanceProbeRequest = request
        transportProbeRequest = request + "-t"
        performanceProbeSession = ownedSession
        performanceProbeDeadline = ProcessInfo.processInfo.systemUptime + 8
        receivedResourceProbe = false; receivedTransportProbe = false
        receivedCallbackProbe = false; requiresCallbackProbe = false
        probeRPKMatches = false
        performanceDiagnosticsStatus = "Đang chờ chẩn đoán từ Band…"
        let sender = routeCardSender, visual = activeMeasurement?.visualMarker ?? false
        performanceProbeTask = Task { @MainActor in
            async let resource: String? = try? sender.sendAwaitingAcknowledgement(topic: "diagnostics.get",
                body: ["request": .string(request), "visual": .bool(visual)])
            async let transport: String? = try? sender.sendAwaitingAcknowledgement(topic: "diagnostics.get",
                body: ["request": .string(request + "-t"), "transport": .bool(true)])
            _ = await (resource, transport)
        }
        // The deadline must not await a Bluetooth write or its acknowledgement. A sender
        // can ignore cancellation, so it also must not own or release a successor's guard.
        performanceProbeTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled, let self,
                  performanceProbeSession == ownedSession, performanceProbeRequest == request,
                  performanceTrace.activeSessionID == ownedSession else { return }
            performanceDiagnosticsStatus = "Thiếu chẩn đoán; giữ trace để kiểm tra"
            performanceTrace.record("measurement.probe.incomplete", expectedSessionID: ownedSession,
                metrics: ["resourceReceived": .bool(receivedResourceProbe), "transportReceived": .bool(receivedTransportProbe),
                    "callbacksReceived": .bool(receivedCallbackProbe), "callbacksRequired": .bool(requiresCallbackProbe)])
            let runningAutomaticProbe = automaticRunID != nil && !automaticPreflight && automaticFinishTask == nil
            cancelPerformanceProbe()
            if runningAutomaticProbe { failAutomaticLink("TEST_BAND_DIAGNOSTICS_TIMEOUT") }
        }
    }

    private func cancelPerformanceProbe() {
        performanceProbeTask?.cancel(); performanceProbeTask = nil
        performanceProbeTimeoutTask?.cancel(); performanceProbeTimeoutTask = nil
        performanceProbeSession = nil
        performanceProbeRequest = nil
        transportProbeRequest = nil
    }

    private func completePerformanceProbeIfReady() {
        guard receivedResourceProbe && receivedTransportProbe && (!requiresCallbackProbe || receivedCallbackProbe) else { return }
        performanceDiagnosticsStatus = "Đã nhận đủ chẩn đoán Band"
        cancelPerformanceProbe()
    }

    private func recordPerformanceReply(_ envelope: ApplicationEnvelope) {
        guard envelope.src == .band, let body = envelope.body else { return }
        if envelope.topic == "diagnostics.report" {
            guard performanceProbeSession == performanceTrace.activeSessionID, performanceProbeSession != nil,
                  ProcessInfo.processInfo.systemUptime <= performanceProbeDeadline else { return }
            if body["request"] == transportProbeRequest.map(JSONValue.string) {
                if body["callbacks"] != nil {
                    if let metrics = NativeCallbackDiagnostics.validated(body["callbacks"]) {
                        performanceTrace.record("band.callbacks", source: "band", requestID: transportProbeRequest, metrics: metrics)
                        receivedCallbackProbe = true
                        completePerformanceProbeIfReady()
                    } else { performanceTrace.record("band.callbacks.invalid", source: "band") }
                    return
                }
                guard let metrics = NativeTransportDiagnostics.validated(body["transport"]) else {
                    performanceTrace.record("band.transport.invalid", source: "band"); return
                }
                performanceTrace.record("band.transport", source: "band", requestID: transportProbeRequest, metrics: metrics)
                receivedTransportProbe = true
                completePerformanceProbeIfReady()
                return
            }
            guard body["request"] == performanceProbeRequest.map(JSONValue.string) else { return }
        }
        if envelope.topic == "diagnostics.report", body["request"] == performanceProbeRequest.map(JSONValue.string) {
            let keys = Set(["rpk", "versionName", "perfVersion", "phase", "offset", "received", "sendCode"])
            let metrics = body.filter { keys.contains($0.key) }
            performanceTrace.record("band.identity", source: "band", metrics: metrics)
            if case let .number(build)? = body["rpk"], build.isFinite, (0...1_000_000).contains(build) {
                let version: String = { if case let .string(v)? = body["versionName"] { return v }; return "unknown" }()
                observedRPK = "\(version) (\(Int(build)))"
            }
            probeRPKMatches = body["rpk"] == .number(40) && body["versionName"] == .string("0.7.0")
            if automaticPreflight && !probeRPKMatches {
                rejectAutomaticTest("TEST_RPK_MISMATCH")
                return
            }
        }
        guard let topic = envelope.topic, ["diagnostics.report", "map.stream.state", "map.cell.result", "map.cell.decoded", "render.result"].contains(topic),
              case let .object(perf)? = body["perf"], perf["v"] == .number(1) else { return }
        if topic == "diagnostics.report", body["request"] != performanceProbeRequest.map(JSONValue.string) { return }
        func text(_ key: String) -> String? { if case let .string(value)? = body[key] { return value }; return nil }
        guard case .bool? = perf["clockValid"], perf.allSatisfy({ key, value in
            switch key {
            case "v": return value == .number(1)
            case "clockValid": if case .bool = value { return true }; return false
            case "nativeMemory": return value == .null
            case "writeMs", "decodeMs", "applyMs", "cleanupMs":
                if value == .null { return true }
                if case let .number(n) = value { return n.isFinite && (0...60_000).contains(n) }; return false
            case "files", "nodes", "pendingDeletes", "inFlight":
                if case let .number(n) = value { return n.isFinite && (0...65_535).contains(n) && n.rounded() == n }; return false
            default: return false
            }
        }) else { performanceTrace.record("band.telemetry.invalid"); return }
        if topic.hasPrefix("map."), text("epoch") == nil || text("epoch") != corridorLink.epoch { return }
        if topic == "render.result", !renderCoordinator.ownsPerformanceResult(run: text("runId"), scene: text("sceneId")) { return }
        var metrics = perf; metrics["topic"] = .string(topic)
        if let cell = text("cell") { metrics["cell"] = .string(cell) }
        let seq: Int? = { if case let .number(value)? = body["displayedSeq"], value.isFinite,
            value >= 0, value <= 2147483647, value.rounded() == value { return Int(value) }; return nil }()
        performanceTrace.record("band.telemetry", source: "band", scene: text("sceneId"), epoch: text("epoch"),
            viewSequence: seq, requestID: text("request"), metrics: metrics)
        if topic == "diagnostics.report" {
            receivedResourceProbe = ["files", "nodes", "pendingDeletes"].allSatisfy { perf[$0] != nil }
                && body["perfVersion"] == .number(1)
                && { if case let .number(n)? = body["rpk"] { return n.isFinite && n >= 0 }; return false }()
                && { if case let .string(version)? = body["versionName"] { return !version.isEmpty && version != "unknown" }; return false }()
            completePerformanceProbeIfReady()
        }
    }

    private func checkNavigationOwner(_ generation: Int) throws {
        guard generation == navigationGeneration, !Task.isCancelled else { throw CancellationError() }
    }

    /// The next turn that the rider sees; the vibration announces the same one.
    private func shownTurn(_ fix: SnapshotRefreshRequest) -> GuidanceSelection? {
        GuidancePresentationPolicy.select(route: fix.route, progress: fix.progress, horizontalAccuracyMeters: fix.location.horizontalAccuracy)
            .map { GuidancePresentationPolicy.turn(route: fix.route, from: $0) }
    }

    private func sendNavigationUpdate(_ fix: SnapshotRefreshRequest, status: NavigationStatus) {
        // A late map publication must not replace the queued terminal update.
        guard !automaticDraining, automaticFinishTask == nil || status == .arrived else { return }
        latestStatus = status
        guard let scene = activeSceneID ?? (showsRide ? rideScene : nil) else { return }
        let route = fix.route, progress = fix.progress, now = uptime()
        let selection = shownTurn(fix)
        let instruction = selection?.instruction ?? route.instructions.first { $0.interval.upperBound >= progress.pointIndex }
        let safeMask = BandDisplaySafeMask.current
        let marker = Self.fixedNavigationMarker
        let destination = destinationPresentation(status: status, marker: marker, mask: safeMask)
        var settings = bandDisplay
        if fix.isFree {
            // Without a picture the map view would only say that it is being loaded.
            if activeSceneID == nil { settings.view = .text }
            if isResting { settings.keepsScreenOn = false }
        }
        updateSequence += 1
        guard let update = try? NavigationUpdate(
            scene: scene,
            seq: updateSequence,
            x: marker.x,
            y: marker.y,
            maneuver: status == .arrived ? .arrive : (instruction?.maneuver ?? .straight),
            headingBucket: 0,
            distanceMeters: max(0, Int((selection?.distanceMeters ?? 0).rounded())),
            street: fix.isFree ? Self.freeStreet : instruction?.streetName ?? "",
            status: status,
            destinationMode: destination.mode,
            destinationX: destination.point.x,
            destinationY: destination.point.y,
            roundaboutExit: instruction?.roundaboutExit,
            roundaboutDirection: instruction?.roundaboutDirection,
            hud: showsRide ? ride.hud(settings: settings, status: status, now: now) : nil
        ) else { return }
        lastGuidanceAt = now
        feed.sent(update)
        logNavigation(
            "nav.update",
            "maneuver=\(update.maneuver.rawValue) distanceM=\(update.distanceMeters) " +
            "status=\(update.status.rawValue) marker=\(update.x),\(update.y) " +
            "destination=\(update.destinationMode.rawValue),\(update.destinationX),\(update.destinationY)"
        )
        guard let first = updateCoalescer.enqueue(update), updateTask == nil else { return }
        let owner = updateOwner
        updateTask = Task { @MainActor [weak self] in await self?.drainUpdates(first, owner: owner) }
    }

    static func headingBucket(_ degrees: Double) -> Int {
        let normalized = degrees.truncatingRemainder(dividingBy: 360)
        let positive = normalized < 0 ? normalized + 360 : normalized
        return Int((positive + 22.5) / 45) % 8
    }

    private func destinationPresentation(
        status: NavigationStatus,
        marker: ScreenPoint,
        mask: BandDisplaySafeMask,
        configuration suppliedConfiguration: VietmapSnapshotConfiguration? = nil
    ) -> (mode: DestinationPresentationMode, point: ScreenPoint) {
        guard status != .arrived, !isFreeDriving,
              let destination = navigationDestination,
              let configuration = suppliedConfiguration ?? activeSnapshotConfiguration else {
            return (.hidden, ScreenPoint(x: 0, y: 0))
        }
        let projected = configuration.point(for: destination)
        guard projected.x.isFinite, projected.y.isFinite else { return (.hidden, ScreenPoint(x: 0, y: 0)) }
        let target = ScreenPoint(
            x: Int(max(-100_000, min(100_000, projected.x)).rounded()),
            y: Int(max(-100_000, min(100_000, projected.y)).rounded())
        )
        if mask.contains(center: target, resourceWidth: 28, resourceHeight: 34) { return (.visible, target) }
        return (.edge, mask.destinationEdge.destinationEdgePoint(from: marker, toward: target))
    }

    static func initialRouteHeading(courseDegrees: Double, speedMetersPerSecond: Double) -> Int? {
        guard speedMetersPerSecond.isFinite, speedMetersPerSecond >= 1 else { return nil }
        return routeHeading(courseDegrees: courseDegrees)
    }

    static func routeHeading(courseDegrees: Double) -> Int? {
        guard courseDegrees.isFinite, (0...360).contains(courseDegrees) else { return nil }
        return Int(courseDegrees.rounded())
    }

    var navigationStartText: String { Self.fullCoordinate(navigationStart) }
    var liveLocationHealth: String { navigationReplay != nil ? "Vị trí mô phỏng trong app · GPS thiết bị tạm dừng" : locationClient.healthText }
    var locationPermissionText: String { locationClient.permissionText }
    var navigationDestinationText: String { Self.fullCoordinate(navigationDestination) }

    var navigationStateCode: String {
        switch navigationState {
        case .idle: "idle"
        case .waitingForGPS: "waitingForGPS"
        case .routing: "routing"
        case .transferring: "transferring"
        case .navigating: "navigating"
        case .gpsLow: "gpsLow"
        case .limitedMap: "limitedMap"
        case .rerouting: "rerouting"
        case .arrived: "arrived"
        case let .failed(code): "failed:\(code)"
        }
    }

    var navigationDebugExport: String {
        NavigationDebugFormatter.export(
            state: navigationStateCode,
            start: navigationStart,
            destination: navigationDestination,
            routeDistanceMeters: navigationRouteDistanceMeters.map(Double.init),
            alternativePathCount: navigationAlternativePathCount,
            instructions: navigationInstructions,
            entries: navigationDebugLog.entries,
            previous: navigationDebugLog.previous,
            build: BlueBandProduct.versionAndBuild,
            runtime: [
                "app": applicationState,
                "bandTransfer": renderCoordinator.diagnostic,
                "mapStream": corridorLink.diagnostic,
                "mapStreamLastReset": corridorLastReset,
                "bandPage": bandPage.map(Self.summary) ?? "unknown",
                "bandDisplay": bandDisplay.summary,
                "freeDriving": String(isFreeDriving),
                "location": locationClient.diagnostic,
                "locationHealth": locationClient.healthText,
                "mapLatency": "fixToDisplayMs=\(lastMapFixAgeMilliseconds.map(String.init) ?? "none") violations=\(latencyViolations)",
                "mapFreshness": "displayedFixAgeMs=\(displayedFixTimestamp.map { Int(max(0, Date().timeIntervalSince($0) * 1000)) }.map(String.init) ?? "none")"
            ],
            bandLog: session.log.snapshot()
        )
    }

    private func resetNavigationDebug() {
        navigationStartedMilliseconds = Self.nowMilliseconds()
        gpsWaitMilliseconds = 0
        routeRequestMilliseconds = 0
        lastMapFixAgeMilliseconds = nil
        displayedFixTimestamp = nil
        latencyViolations = 0
        corridorLastReset = "none"
        navigationDebugLog.begin()
        navigationStart = nil
        navigationDestination = nil
        navigationRouteDistanceMeters = nil
        navigationAlternativePathCount = nil
        navigationInstructions = []
        routePreviewPNG = nil
        routePreviewTiles = nil
        errorMessage = nil
    }

    /// What a map without a route writes again and again would push the last ride out of the log.
    private static let routineStages: Set<String> = [
        "nav.update", "map.refresh.scheduled", "map.render.start", "map.rendered", "map.transfer.start", "band.displayed",
        "map.pipeline", "map.prepared.discard", "map.stream.open", "map.stream.reset", "map.stream.displayed", "map.cell.ready",
    ]

    private func logNavigation(_ stage: String, _ detail: String) {
        var metrics: [String: JSONValue] = ["detail": .string(detail)]
        for token in detail.split(separator: " ") {
            let pair = token.split(separator: "=", maxSplits: 1)
            if pair.count == 2 {
                if let value = Double(pair[1]), value.isFinite { metrics[String(pair[0])] = .number(value) }
                else { metrics[String(pair[0])] = .string(String(pair[1])) }
            }
        }
        performanceTrace.record(stage == "gps.fix" ? "gps.first" : stage, scene: activeSceneID, epoch: corridorLink.epoch, metrics: metrics)
        if isFreeDriving, Self.routineStages.contains(stage) { return }
        navigationDebugLog.add(stage, detail, elapsedMilliseconds: max(0, Self.nowMilliseconds() - navigationStartedMilliseconds), date: Date())
    }

    private func drainUpdates(_ first: NavigationUpdate, owner: Int) async {
        func checkOwner() throws {
            guard owner == updateOwner, !Task.isCancelled else { throw CancellationError() }
        }
        defer { if owner == updateOwner { updateTask = nil } }
        var next: NavigationUpdate? = first, attempts = 3
        while let update = next, !Task.isCancelled, owner == updateOwner {
            do {
                let sentAt = ProcessInfo.processInfo.systemUptime
                _ = try await routeCardSender.sendAwaitingAcknowledgement(topic: NavigationUpdate.topic, body: update.jsonBody())
                try checkOwner()
                feed.confirmed(update)
                if let buzz = update.hud?.buzz { ride.delivered(buzz, now: uptime()) }
                if automaticRunID != nil && update.status == .arrived { automaticArrivalAcknowledged = true }
                performanceTrace.record("nav.delivery.ack", metrics: ["status": .string(update.status.rawValue)])
                // Cap bursts at four updates/second, including the ACK wait in
                // that budget. Slow ACKs must not add another full second.
                let remaining = 0.25 - (ProcessInfo.processInfo.systemUptime - sentAt)
                if remaining > 0 { try await updateClock.sleep(for: .seconds(remaining)) }
                try checkOwner()
            } catch {
                guard owner == updateOwner else { return }
                let latest = updateCoalescer.completed() ?? update
                updateCoalescer.reset()
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                logNavigation("nav.delivery.failed", "scene=\(update.scene)")
                if automaticRunID != nil {
                    failAutomaticLink("TEST_NAV_DELIVERY_FAILED")
                    return
                }
                // The next fix makes up for a lost update, but nothing follows an arrival.
                attempts -= 1
                guard latest.status == .arrived, attempts > 0 else { break }
                next = latest
                continue
            }
            next = updateCoalescer.completed()
        }
    }

    func sendEcho() async {
        guard rpkState == .ready else { return }
        do { _ = try await session.send(topic: "system.echo", body: ["text": .string(echoInput)]) }
        catch { errorMessage = "Không gửi được echo tới band." }
    }

    private static let changedFingerprint = "Fingerprint RPK đã thay đổi"

    func clearEvents() { events = [] }
    func forgetBand() { bandStore.forget(); rememberedBand = nil }
    /// Not during a ride: without the trusted app the stop could no longer reach the Band.
    func resetTrustedRPK() async {
        guard !isNavigationRunning else { return }
        endFreeDriving(tellsBand: true)
        do {
            try await trustedRPKStore.resetTrustedRPKFingerprint()
            rpkState = sessionState == .waitingForRpk ? .waiting : .locked
            if errorMessage?.hasPrefix(Self.changedFingerprint) == true { errorMessage = nil }
        } catch { errorMessage = "Không reset được fingerprint RPK trong Keychain." }
    }

    private func listenForEvents() {
        eventTask?.cancel()
        eventTask = Task { [weak self, session] in
            for await event in await session.interconnectEvents() {
                guard !Task.isCancelled else { return }
                self?.consume(event)
            }
        }
    }

    func consume(_ event: InterconnectEvent) {
        switch event {
        case .connected:
            isLinkLost = false
            renderCoordinator.reconnected()
            rpkState = .ready
            sessionState = .applicationReady
            if [Self.missingListMessage, Self.silentApplicationMessage, Self.failedVisitMessage].contains(errorMessage) {
                errorMessage = nil
            }
            let now = uptime(), previous = lastConnectedAt
            lastConnectedAt = now
            // The only sign that a page without a number started again. It may ask a few times in a row.
            if bandPage?.id == nil, let previous, now - previous > 20 { bandPageRestarted() }
            updateNavigationPrewarming()
            updateFreeDriving()
        case .disconnected:
            performanceTrace.record("band.connection.disconnected")
            rpkState = .locked
            isLinkLost = true
            endFreeDriving(tellsBand: false)
            renderCoordinator.disconnected()
            if automaticRunID != nil { failAutomaticLink("TEST_BAND_DISCONNECTED") }
            else { stopNavigation(reason: "band-disconnected") }
            forgetBandPage()
            updateNavigationPrewarming()
        case let .sent(envelope):
            keeper.asked(now: uptime())
            append(envelope, delivery: .sent)
        case let .received(envelope):
            keeper.answered(now: uptime())
            if envelope.topic == "system.hello", envelope.src == .band { bandPageIntroduced(BandPage(hello: envelope.body ?? [:])) }
            recordPerformanceReply(envelope)
            renderCoordinator.consume(envelope)
            corridorLink.consume(envelope)
            append(envelope, delivery: .received)
        case let .acknowledged(id):
            keeper.answered(now: uptime())
            if let index = events.lastIndex(where: { $0.id == id }) { events[index].delivery = .acknowledged }
        case let .failed(id):
            if let index = events.lastIndex(where: { $0.id == id }) { events[index].delivery = .failed }
        case .trustRejected:
            rpkState = .failed(Self.changedFingerprint)
            errorMessage = Self.changedFingerprint + ". Nếu bạn vừa cài lại app trên vòng, hãy bấm “Đặt lại vân tay app” rồi kết nối lại."
        }
    }

    var destination: GeoPoint? {
        guard let latitude = Double(destinationLatitudeInput), let longitude = Double(destinationLongitudeInput),
              (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
        return GeoPoint(latitude: latitude, longitude: longitude)
    }

    private func loadVietmapKeyHealth() {
        do { mapKey = try vietmapKeyStore.load(.tileMap) }
        catch { errorMessage = "Không đọc được cấu hình Vietmap trong Keychain." }
        do { hasServiceKey = try vietmapKeyStore.load(.service) != nil }
        catch { errorMessage = "Không đọc được cấu hình Vietmap trong Keychain." }
    }

    private func loadVietmapKey(_ kind: VietmapKeyKind) -> String? { try? vietmapKeyStore.load(kind) }

    private func append(_ envelope: ApplicationEnvelope, delivery: EchoDelivery) {
        guard envelope.topic == "system.echo", case let .string(text)? = envelope.body?["text"] else { return }
        events.append(EchoEntry(id: envelope.id, source: envelope.src, text: text, delivery: delivery))
        if events.count > 40 { events.removeFirst(events.count - 40) }
    }

    private func safeMessage(for error: Swift.Error) -> String {
        switch error {
        case BandAuthenticationError.hmacMismatch: "Xác thực thất bại. Hãy kiểm tra AuthKey."
        case BandAuthenticationError.timeout, BandAuthenticationError.unanswered,
             BandSessionError.timeout, BandSessionError.unreachable: "Band không phản hồi trong thời gian chờ."
        case BandBLEError.bluetoothUnavailable: "Bluetooth chưa sẵn sàng hoặc chưa được cấp quyền."
        case BandBLEError.serviceMissing, BandBLEError.characteristicMissing: "Thiết bị không có Xiaomi BLE V2 FE95/5E/5F."
        case InterconnectSession.Error.fingerprintMismatch: Self.changedFingerprint + "."
        default: "Kết nối thất bại. Hãy đóng Mi Fitness và thử lại."
        }
    }

    /// What the owner can do about it. The code in brackets leads to the lines of the log.
    private static func failureText(_ code: String) -> String {
        let text = switch code {
        case "RPK_NOT_READY": "App trên vòng chưa sẵn sàng. Hãy kết nối và chờ tới khi thấy “Đã xác thực”"
        case "CONFIG_MISSING": "Chưa có điểm đến hoặc chưa lưu Service/API key trong Cài đặt"
        case "GPS_PERMISSION_DENIED": "App chưa được dùng vị trí. Hãy cho phép và bật Vị trí chính xác trong Cài đặt của iPhone"
        case "GPS_UNAVAILABLE": "Chưa nhận được GPS. Hãy bật Dịch vụ vị trí, ra chỗ thoáng rồi thử lại"
        case "ROUTE_HTTP_401", "ROUTE_HTTP_403": "Vietmap không nhận Service/API key này. Hãy kiểm tra lại trong Cài đặt"
        case "ROUTE_HTTP_429": "Đã hết lượt gọi Vietmap. Hãy thử lại sau"
        case _ where code.hasPrefix("ROUTE_"): "Vietmap chưa tìm được đường tới đây. Hãy thử lại hoặc chọn điểm khác"
        case "NAVIGATION_ERROR": "Chưa kết nối được với Vietmap. Hãy kiểm tra mạng rồi thử lại"
        default: "Không dẫn đường được"
        }
        return "\(text) (\(code))."
    }

    private static func navigationErrorCode(for error: Swift.Error) -> String {
        switch error {
        case VietmapRouteClient.Error.invalidRequest: "ROUTE_INVALID_REQUEST"
        case let VietmapRouteClient.Error.httpStatus(status): "ROUTE_HTTP_\(status)"
        case VietmapRouteClient.Error.wrongContentType: "ROUTE_CONTENT_TYPE"
        case VietmapRouteClient.Error.invalidResponse: "ROUTE_RESPONSE_INVALID"
        case let VietmapRouteClient.Error.provider(code): "ROUTE_PROVIDER_\(safeErrorCode(code))"
        case ForegroundLocationClient.Error.unavailable: "GPS_UNAVAILABLE"
        case ForegroundLocationClient.Error.permissionDenied: "GPS_PERMISSION_DENIED"
        case VietmapSnapshotRenderer.Error.backgroundUnavailable: "MAP_BACKGROUND_UNAVAILABLE"
        case VietmapSnapshotRenderer.Error.timedOut: "MAP_RENDER_TIMEOUT"
        case VietmapSnapshotRenderer.Error.provider: "MAP_PROVIDER_FAILED"
        case VietmapSnapshotRenderer.Error.invalidRequest: "MAP_INVALID_REQUEST"
        case VietmapSnapshotRenderer.Error.styleLoadFailed: "MAP_STYLE_FAILED"
        case let VietmapStyleError.httpStatus(status): "MAP_STYLE_HTTP_\(status)"
        case let RouteCardAssetFactory.Error.tileHTTPStatus(status): "MAP_TILE_HTTP_\(status)"
        case is VietmapStyleError: "MAP_STYLE_INVALID"
        case is MapboxVectorTile.Error: "MAP_TILE_INVALID"
        case VietmapSnapshotRenderer.Error.snapshotFailed, VietmapSnapshotRenderer.Error.imageUnavailable: "MAP_SNAPSHOT_FAILED"
        case SnapshotImageEncoder.Error.payloadTooLarge: "MAP_PAYLOAD_TOO_LARGE"
        case NavigationRuntimeError.bandDisplayFailed: "BAND_DISPLAY_FAILED"
        default: "NAVIGATION_ERROR"
        }
    }

    private static func navigationErrorDetail(for error: Swift.Error) -> String {
        switch error {
        case let SnapshotImageEncoder.Error.payloadTooLarge(bytes):
            "encodedBytes=\(bytes) budgetBytes=\(RenderProtocol.maximumPayloadBytes)"
        case let NavigationRuntimeError.bandDisplayFailed(code):
            "terminal=\(safeErrorCode(code))"
        case let VietmapSnapshotRenderer.Error.provider(stage, domain, code):
            "stage=\(safeErrorCode(stage)) domain=\(safeErrorCode(domain)) code=\(code)"
        default: ""
        }
    }

    private static func safeErrorCode(_ value: String) -> String {
        let allowed = value.uppercased().map { character in
            character.isLetter || character.isNumber || character == "_" || character == "-" ? character : "_"
        }
        return String(allowed.prefix(32))
    }

    private static func state(_ status: NavigationStatus) -> LiveNavigationState {
        switch status {
        case .navigating: .navigating
        case .gpsLow: .gpsLow
        case .limitedMap: .limitedMap
        case .rerouting: .rerouting
        case .arrived: .arrived
        }
    }

    private static func meters(_ a: GeoPoint, _ b: GeoPoint) -> Double {
        let latitude = (a.latitude + b.latitude) / 2 * .pi / 180
        return hypot((b.longitude - a.longitude) * 111_320 * cos(latitude), (b.latitude - a.latitude) * 111_132)
    }

    private static func fullCoordinate(_ point: GeoPoint?) -> String {
        guard let point else { return "—" }
        return String(
            format: "%.6f,%.6f",
            locale: Locale(identifier: "en_US_POSIX"),
            point.latitude,
            point.longitude
        )
    }

    private static func nowMilliseconds() -> Int {
        Int(Date().timeIntervalSince1970 * 1_000)
    }

}

extension CLLocation {
    var geoPoint: GeoPoint { GeoPoint(latitude: coordinate.latitude, longitude: coordinate.longitude) }
}
