import BlueBandMapCore
import Combine
import CoreLocation
import Foundation

/// What the large map on the iPhone draws besides the streets.
struct MapScene: Equatable {
    var alternatives: [[GeoPoint]] = []
    /// The picked or ridden route as a whole; `travelled` covers its beginning.
    var active: [GeoPoint] = []
    var travelled: [GeoPoint] = []
    var destination: GeoPoint?
}

/// What the screens of the iPhone follow. `AppModel` changes with every step of its work and redraws whole
/// screens; this changes about once per fix and redraws the map, the banner and the picture of the Band.
@MainActor
final class RideFeed: ObservableObject {
    @Published private(set) var scene = MapScene()
    /// During a ride the place on the route with the direction of the Band's map, so that both turn alike.
    @Published private(set) var position: CLLocation?
    @Published private(set) var isRiding = false
    /// Guidance as it goes to the Band.
    @Published private(set) var update: NavigationUpdate?
    /// The last one that the Band has confirmed.
    @Published private(set) var shown: NavigationUpdate?
    /// What is left of the route.
    @Published private(set) var rest: (meters: Double, seconds: Double?)?

    func moved(to location: CLLocation) {
        if !isRiding { position = location }
    }

    func offer(_ offer: RouteOffer?, destination: GeoPoint?) {
        guard !isRiding else { return }
        guard let offer else { scene = MapScene(destination: destination); return }
        scene = MapScene(
            alternatives: offer.routes.indices.filter { $0 != offer.pickedIndex }.map { offer.routes[$0].points },
            active: offer.picked.points, destination: offer.destination
        )
    }

    /// The picked route stays on the map while the ride waits for its first position.
    func begin(destination: GeoPoint) {
        let active = scene.active
        end()
        scene = MapScene(active: active, destination: destination)
    }

    func follow(route: RoutePlan, progress: RouteProgress, location: CLLocation, bearingDegrees: Double) {
        guard route.points.count >= 2 else { return }
        let segment = min(progress.matchedSegmentIndex, route.points.count - 2)
        scene.alternatives = []
        scene.travelled = Array(route.points.prefix(segment + 1)) + [progress.matchedLocation ?? route.points[segment]]
        if scene.active != route.points { scene.active = route.points }
        let raw = GeoPoint(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
        let place = GuidancePresentationPolicy.markerLocation(progress: progress, rawLocation: raw)
        position = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude), altitude: location.altitude,
            horizontalAccuracy: location.horizontalAccuracy, verticalAccuracy: location.verticalAccuracy,
            course: bearingDegrees, speed: location.speed, timestamp: location.timestamp
        )
        rest = GuidancePresentationPolicy.remaining(route: route, progress: progress)
        isRiding = true
    }

    func sent(_ update: NavigationUpdate) { self.update = update }
    func confirmed(_ update: NavigationUpdate) { shown = update }

    /// The last guidance stays to be read; the position is the real one again.
    func arrived() { isRiding = false }

    func end() {
        isRiding = false
        scene = MapScene(destination: scene.destination)
        update = nil
        shown = nil
        rest = nil
    }
}
