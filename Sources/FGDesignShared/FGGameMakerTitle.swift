import CoreGraphics
import Foundation
import GM8Runtime
import PlayerCore

extension GameExecutableTitle {
    /// A GameMaker game keeps its title screen in its executable, and the
    /// runtime that plays it knows how to read it. Called when the app starts.
    static func install() {
        reader = { url in
            let images = (GM8Session.titleLayers(forExecutableURL: url) ?? []).compactMap { layer -> CGImage? in
                let layer = layer as CFTypeRef
                return CFGetTypeID(layer) == CGImage.typeID ? unsafeDowncast(layer, to: CGImage.self) : nil
            }
            return images.first.map { Layers(picture: $0, logo: images.dropFirst().first) }
        }
    }
}
