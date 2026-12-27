import UIKit
import VietMap

/// Colours of the app on the provider's dark style: for the pictures of the Band, and for the large map when it is light.
@MainActor
enum VietmapStylePainter {
    static func type(of layer: MGLStyleLayer) -> String {
        switch layer {
        case is MGLBackgroundStyleLayer: "background"
        case is MGLFillStyleLayer: "fill"
        case is MGLLineStyleLayer: "line"
        case is MGLSymbolStyleLayer: "symbol"
        default: "other"
        }
    }

    static func paint(_ layer: MGLStyleLayer, isLight: Bool) {
        let color = NSExpression(forConstantValue: VietmapMapPaint.color(id: layer.identifier, type: type(of: layer), isLight: isLight))
        if let layer = layer as? MGLBackgroundStyleLayer { layer.backgroundColor = color }
        if let layer = layer as? MGLFillStyleLayer {
            layer.fillColor = color
            layer.fillOutlineColor = color
        }
        if let layer = layer as? MGLLineStyleLayer { layer.lineColor = color }
        if let layer = layer as? MGLSymbolStyleLayer {
            layer.textColor = color
            layer.textHaloColor = NSExpression(forConstantValue: VietmapMapPaint.halo(isLight: isLight))
        }
    }

    /// The large map keeps every layer: the small pictures leave out the names of places, which a map that can
    /// be zoomed out needs. Only dark things without a light colour, such as raised buildings, are hidden.
    static func lighten(_ style: MGLStyle) {
        for layer in style.layers where !layer.identifier.hasPrefix("bb-") {
            if type(of: layer) == "other" { layer.isVisible = false } else { paint(layer, isLight: true) }
        }
    }
}
