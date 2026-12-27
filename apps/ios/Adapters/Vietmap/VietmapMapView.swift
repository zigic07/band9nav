import BlueBandMapCore
import CoreLocation
import SwiftUI
import UIKit
import VietMap

/// What the large map shows besides its lines.
struct MapBadge: Equatable {
    enum Kind: Equatable {
        case destination
        /// The travel time on a route; a tap picks the route.
        case route(index: Int, time: String, isPicked: Bool)
    }
    let place: GeoPoint
    let kind: Kind
}

/// Where the large map looks. A finger on the map leads to `free`.
enum MapCamera: Equatable {
    case follow, free
    /// All lines at once. Another number looks at them again.
    case overview(Int)
}

/// Hands the places of the one GPS stream to the map. The map must never get the real CLLocationManager:
/// it would stop its updates whenever the iPhone is locked, and the guidance has to go on.
final class FedLocationManager: NSObject, MGLLocationManager {
    weak var delegate: (any MGLLocationManagerDelegate)?
    var headingOrientation = CLDeviceOrientation.portrait
    var authorizationStatus: CLAuthorizationStatus { .authorizedWhenInUse }
    private(set) var last: CLLocation?
    private var isRunning = false

    func accuracyAuthorization() -> CLAccuracyAuthorization { .fullAccuracy }

    func push(_ location: CLLocation) {
        guard location.timestamp != last?.timestamp || location.course != last?.course else { return }
        last = location
        if isRunning { delegate?.locationManager(self, didUpdate: [location]) }
    }

    func startUpdatingLocation() {
        isRunning = true
        if let last { delegate?.locationManager(self, didUpdate: [last]) }
    }

    func stopUpdatingLocation() { isRunning = false }
    func requestAlwaysAuthorization() {}
    func requestWhenInUseAuthorization() {}
    func startUpdatingHeading() {}
    func stopUpdatingHeading() {}
    func dismissHeadingCalibrationDisplay() {}
}

/// The lines as sources and layers of the style, below the names of the streets. A style that was loaded again
/// knows none of them, and adding one twice ends the app, so everything is looked up by its name.
@MainActor
enum RouteLayers {
    static let alternatives = "bb-alternatives", travelled = "bb-travelled", active = "bb-active"

    static func install(in style: MGLStyle) {
        let firstName = style.layers.first { $0 is MGLSymbolStyleLayer }
        func add(_ id: String, of source: MGLSource, width: Double) {
            guard style.layer(withIdentifier: id) == nil else { return }
            let layer = MGLLineStyleLayer(identifier: id, source: source)
            layer.lineCap = NSExpression(forConstantValue: "round")
            layer.lineJoin = NSExpression(forConstantValue: "round")
            layer.lineWidth = NSExpression(forConstantValue: width)
            if let firstName { style.insertLayer(layer, below: firstName) } else { style.addLayer(layer) }
        }
        // From the bottom to the top: what the rider has left behind covers the beginning of the route.
        for id in [alternatives, active, travelled] {
            var source = style.source(withIdentifier: id)
            if source == nil {
                let created = MGLShapeSource(identifier: id, shape: nil, options: nil)
                style.addSource(created)
                source = created
            }
            guard let source else { continue }
            add(id + "-casing", of: source, width: id == alternatives ? 9 : 12)
            add(id + "-line", of: source, width: id == alternatives ? 6 : 8)
        }
    }

    static func colour(in style: MGLStyle, isLight: Bool) {
        func paint(_ id: String, _ hex: String) {
            let layer = style.layer(withIdentifier: id) as? MGLLineStyleLayer
            layer?.lineColor = NSExpression(forConstantValue: VietmapDarkStyle.color(hex: hex))
        }
        for id in [alternatives, travelled] {
            paint(id + "-casing", isLight ? "#6b7686" : "#1c2b32")
            paint(id + "-line", isLight ? "#a3adbb" : "#5a6b82")
        }
        paint(active + "-casing", isLight ? "#0b4fa8" : "#071622")
        paint(active + "-line", isLight ? "#1f74ee" : "#168cff")
    }

    /// Only what is new, because the library works on every shape that it is given.
    static func show(_ scene: MapScene, insteadOf old: MapScene?, in style: MGLStyle) {
        func set(_ id: String, _ shape: MGLShape?) { (style.source(withIdentifier: id) as? MGLShapeSource)?.shape = shape }
        if scene.alternatives != old?.alternatives {
            let lines = scene.alternatives.compactMap(line)
            set(alternatives, lines.isEmpty ? nil : MGLMultiPolyline(polylines: lines))
        }
        if scene.travelled != old?.travelled { set(travelled, line(scene.travelled)) }
        if scene.active != old?.active { set(active, line(scene.active)) }
    }

    private static func line(_ points: [GeoPoint]) -> MGLPolyline? {
        guard points.count >= 2 else { return nil }
        let coordinates = points.map(\.coordinate)
        return MGLPolyline(coordinates: coordinates, count: UInt(coordinates.count))
    }
}

extension GeoPoint {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

private final class BadgeAnnotation: MGLPointAnnotation {
    var badge: MapBadge?
}

/// The large map. It must be created and changed only while its tab is open and the app is active: the library
/// draws with OpenGL, and iOS ends an app that does so in the background.
struct VietmapMapView: UIViewRepresentable {
    /// Contains the provider key: never write it to a log or into a message.
    let styleURL: URL
    let scene: MapScene
    let badges: [MapBadge]
    let position: CLLocation?
    let isActive: Bool
    let isRiding: Bool
    let isLight: Bool
    /// What the panels cover at the top and at the bottom.
    let covered: UIEdgeInsets
    @Binding var camera: MapCamera
    /// Called right before the map is created.
    var onOpen: () -> Void = {}
    var onPick: (Int) -> Void = { _ in }
    /// Nil after a style was loaded, else the number of the error.
    var onLoad: (Int?) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MGLMapView {
        onOpen()
        let map = MGLMapView(frame: CGRect(x: 0, y: 0, width: 390, height: 700), styleURL: styleURL)
        // Before showsUserLocation: otherwise the library starts a GPS manager of its own.
        map.locationManager = context.coordinator.positions
        map.delegate = context.coordinator
        map.preferredFramesPerSecond = .lowPower
        map.automaticallyAdjustsContentInset = false
        map.isPitchEnabled = false
        map.isRotateEnabled = false
        map.compassView.compassVisibility = .hidden
        map.attributionButtonPosition = .bottomLeft
        map.attributionButtonMargins = CGPoint(x: 10, y: 8)
        // The word mark in this library is that of another company; the screen names VietMap itself.
        for case let mark as UIImageView in map.subviews where !(mark is MGLCompassButton) { mark.isHidden = true }
        // Vietnam, until the first position is known.
        map.setCenter(CLLocationCoordinate2D(latitude: 16, longitude: 107.5), zoomLevel: 4.6, animated: false)
        map.showsUserLocation = true
        return map
    }

    func updateUIView(_ map: MGLMapView, context: Context) { context.coordinator.apply(self, to: map) }

    static func dismantleUIView(_ map: MGLMapView, coordinator: Coordinator) { map.delegate = nil }

    @MainActor
    final class Coordinator: NSObject, MGLMapViewDelegate {
        static let ridingZoom = 17.0, standingZoom = 16.0
        let positions = FedLocationManager()
        private var view: VietmapMapView
        private var styleURL: URL
        private var drawn: MapScene?
        private var drawnLight: Bool?
        private var badges: [BadgeAnnotation] = []
        private var lastCamera = MapCamera.free
        private var wasRiding = false
        private var isApplying = false

        init(_ view: VietmapMapView) { self.view = view; styleURL = view.styleURL }

        func apply(_ next: VietmapMapView, to map: MGLMapView) {
            view = next
            guard next.isActive else { return }
            isApplying = true
            defer { isApplying = false }
            // A new key. The map's own address is not asked, because it may be written in another way.
            if styleURL != next.styleURL { styleURL = next.styleURL; map.styleURL = styleURL }
            // There is no style until the first one is loaded, and again while another one is.
            if let style = map.style { draw(in: style, of: map) }
            if map.contentInset != next.covered { map.contentInset = next.covered }
            mark(on: map)
            look(map)
        }

        private func draw(in style: MGLStyle, of map: MGLMapView) {
            guard style.source(withIdentifier: RouteLayers.active) != nil else { return }
            if drawnLight != view.isLight {
                // The dark style is shown as it was delivered, so its own colours have to come back.
                if drawnLight == true { drawnLight = nil; map.reloadStyle(nil); return }
                if view.isLight { VietmapStylePainter.lighten(style) }
                RouteLayers.colour(in: style, isLight: view.isLight)
                drawnLight = view.isLight
            }
            guard drawn != view.scene else { return }
            RouteLayers.show(view.scene, insteadOf: drawn, in: style)
            drawn = view.scene
        }

        private func mark(on map: MGLMapView) {
            guard badges.map(\.badge) != view.badges.map(Optional.some) else { return }
            if !badges.isEmpty { map.removeAnnotations(badges) }
            badges = view.badges.map { badge in
                let annotation = BadgeAnnotation()
                annotation.badge = badge
                annotation.coordinate = badge.place.coordinate
                return annotation
            }
            if !badges.isEmpty { map.addAnnotations(badges) }
        }

        private func look(_ map: MGLMapView) {
            let begins = view.isRiding && !wasRiding, returns = lastCamera != .follow, isNew = lastCamera != view.camera
            switch view.camera {
            case .follow:
                guard let position = view.position else { return }
                follow(position, begins: begins, returns: returns, on: map)
            case .overview:
                // Its size is only right once the map is on the screen.
                guard isNew, map.window != nil else { return show(position: view.position) }
                show(position: view.position)
                overview(map)
            case .free:
                show(position: view.position)
            }
            lastCamera = view.camera
            wasRiding = view.isRiding
        }

        private func show(position: CLLocation?) {
            if let position { positions.push(position) }
        }

        private func follow(_ position: CLLocation, begins: Bool, returns: Bool, on map: MGLMapView) {
            let mode: MGLUserTrackingMode = view.isRiding ? .followWithCourse : .follow
            // The first place, or the iPhone was locked for a while: jump. A slide over kilometres would load
            // every part of the map on its way, and following hangs when it starts with one.
            var jumps = true
            if let last = positions.last { jumps = last.distance(from: position) > 300 }
            let isFar = map.zoomLevel < 14
            if jumps || begins || (returns && isFar) {
                map.setUserTrackingMode(.none, animated: false, completionHandler: nil)
                var zoom = map.zoomLevel, direction = 0.0
                if positions.last == nil || begins || isFar { zoom = view.isRiding ? Self.ridingZoom : Self.standingZoom }
                if view.isRiding, position.course >= 0 { direction = position.course }
                map.setCenter(position.coordinate, zoomLevel: zoom, direction: direction, animated: false)
                positions.push(position)
                map.setUserTrackingMode(mode, animated: false, completionHandler: nil)
                return
            }
            positions.push(position)
            guard map.userTrackingMode != mode else { return }
            if mode == .follow, map.direction != 0 { map.setDirection(0, animated: false) }
            map.setUserTrackingMode(mode, animated: true, completionHandler: nil)
        }

        private func overview(_ map: MGLMapView) {
            map.setUserTrackingMode(.none, animated: false, completionHandler: nil)
            if map.direction != 0 { map.setDirection(0, animated: false) }
            var points = view.scene.active
            for line in view.scene.alternatives { points += line }
            if let destination = view.scene.destination { points.append(destination) }
            guard points.count >= 2 else {
                if let place = points.first ?? view.position?.geoPoint {
                    map.setCenter(place.coordinate, zoomLevel: Self.standingZoom, animated: false)
                }
                return
            }
            let coordinates = points.map(\.coordinate)
            map.setVisibleCoordinates(coordinates, count: UInt(coordinates.count),
                                      edgePadding: UIEdgeInsets(top: 34, left: 40, bottom: 34, right: 40), animated: false)
        }

        // MARK: - What the library reports

        func mapView(_ mapView: MGLMapView, didFinishLoading style: MGLStyle) {
            RouteLayers.install(in: style)
            drawn = nil // the new style knows nothing yet
            drawnLight = nil
            isApplying = true
            defer { isApplying = false }
            draw(in: style, of: mapView)
            look(mapView)
            view.onLoad(nil)
        }

        func mapViewDidFailLoadingMap(_ mapView: MGLMapView, withError error: any Error) {
            view.onLoad((error as NSError).code) // never the text: it may hold the address with the key
        }

        /// The library stops following by itself when a finger moves the map.
        func mapView(_ mapView: MGLMapView, didChange mode: MGLUserTrackingMode, animated: Bool) {
            guard mode == .none, !isApplying, view.camera == .follow else { return }
            lastCamera = .free
            let camera = view.$camera
            Task { @MainActor in camera.wrappedValue = .free }
        }

        /// Counted from the edges of what is not covered. A rider sees more of what lies ahead.
        func mapViewUserLocationAnchorPoint(_ mapView: MGLMapView) -> CGPoint {
            let size = mapView.bounds.size, covered = view.covered
            return CGPoint(x: (size.width - covered.left - covered.right) / 2,
                           y: max(0, size.height - covered.top - covered.bottom) * (view.isRiding ? 0.72 : 0.5))
        }

        func mapView(_ mapView: MGLMapView, viewFor annotation: any MGLAnnotation) -> MGLAnnotationView? {
            guard let badge = (annotation as? BadgeAnnotation)?.badge else { return nil }
            return badgeView(badge)
        }

        func mapView(_ mapView: MGLMapView, didSelect annotation: any MGLAnnotation) {
            guard let badge = (annotation as? BadgeAnnotation)?.badge else { return }
            mapView.deselectAnnotation(annotation, animated: false)
            if case let .route(index, _, isPicked) = badge.kind, !isPicked { view.onPick(index) }
        }
    }
}

/// A pin on the destination, or the travel time on a route.
@MainActor
private func badgeView(_ badge: MapBadge) -> MGLAnnotationView {
    let content: UIView, label: String
    switch badge.kind {
    case .destination:
        let size = UIImage.SymbolConfiguration(pointSize: 32, weight: .bold)
        let pin = UIImageView(image: UIImage(systemName: "mappin.circle.fill", withConfiguration: size))
        pin.tintColor = VietmapDarkStyle.color(hex: "#c81e25")
        pin.backgroundColor = .white
        pin.contentMode = .scaleAspectFill
        pin.frame = CGRect(x: 0, y: 0, width: 36, height: 36)
        content = pin
        label = "Điểm đến"
    case let .route(_, time, isPicked):
        let text = UILabel()
        text.text = time
        text.font = .systemFont(ofSize: 14, weight: .bold)
        text.textColor = .white
        text.textAlignment = .center
        text.backgroundColor = VietmapDarkStyle.color(hex: isPicked ? "#1465d8" : "#4b5768")
        text.frame = CGRect(x: 0, y: 0, width: text.intrinsicContentSize.width + 22, height: 30)
        content = text
        label = isPicked ? "Tuyến đang chọn, \(time)" : "Chọn tuyến \(time)"
    }
    content.layer.cornerRadius = content.frame.height / 2
    content.clipsToBounds = true
    let view = MGLAnnotationView(reuseIdentifier: nil)
    view.frame = content.frame
    view.addSubview(content)
    view.isAccessibilityElement = true
    view.accessibilityLabel = label
    return view
}
