import CoreGraphics
import SwiftUI

// What the hero and the critter wear. A place gives them its clothes like any
// other of its pieces (`FGLook.outfit`); a scene only says how they are
// (`FGPosture`), and here both become a drawing.

enum FGWardrobe {
    private static let lock = NSLock()
    /// The last sheet opened; the next one takes its room.
    nonisolated(unsafe) private static var opened: (outfit: FGSprite, sheet: CGImage)?

    /// The one table: a posture in some clothes.
    static func image(_ posture: FGPosture, in outfit: FGSprite) -> CGImage? {
        let cell = posture.cell
        return FGPixelCache.painted("\(outfit.rawValue)/\(posture.rawValue)", width: Int(cell.width), height: Int(cell.height)) { canvas in
            canvas.draw(sheet(outfit)?.cropping(to: cell), x: 0, y: 0)
        }
    }

    private static func sheet(_ outfit: FGSprite) -> CGImage? {
        lock.lock()
        defer { lock.unlock() }
        if let opened, opened.outfit == outfit { return opened.sheet }
        opened = outfit.load().map { (outfit, $0) }
        return opened?.sheet
    }
}

extension EnvironmentValues {
    /// The clothes of the place; the usual ones over a photo or a colour.
    var fgOutfit: FGSprite { fgLook.outfit }
}

/// The hero or the critter in the clothes of the place. It takes the room of
/// the body: hats, wings and raised arms stick out of it. Decorative.
struct FGActorPicture: View {
    let posture: FGPosture
    /// Something goes right over it: the hat takes room too.
    let hasCompany: Bool
    @Environment(\.fgOutfit) private var outfit

    init(_ posture: FGPosture, hasCompany: Bool = false) {
        self.posture = posture
        self.hasCompany = hasCompany
    }

    var body: some View {
        Color.clear
            .frame(width: posture.place.width * fgPixel, height: posture.place.height * fgPixel)
            .overlay(alignment: .bottom) {
                if let image = FGWardrobe.image(posture, in: outfit) {
                    Image(decorative: image, scale: 1 / fgPixel).interpolation(.none)
                }
            }
            .padding(.top, hasCompany ? outfit.headroom * fgPixel : 0)
            .accessibilityHidden(true)
    }
}

extension FGPixelCanvas {
    /// The same on a painted scene; `x` and `y` are the corner of the body.
    func draw(_ posture: FGPosture, in outfit: FGSprite, x: Int, y: Int) {
        let cell = posture.cell.size, place = posture.place
        draw(FGWardrobe.image(posture, in: outfit), x: x - Int(cell.width - place.width) / 2, y: y - Int(cell.height - place.height))
    }
}
