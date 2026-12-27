import PlayerCore
import SwiftUI

// MARK: - Illustrated cartridges

/// A cartridge drawn as a picture: the artwork shows through its window.
struct FGCartridgeFrame: Equatable {
    let asset: String
    /// Width over height of the picture.
    let aspect: CGFloat
    /// The clear window, in fractions of the picture.
    let window: CGRect
    let isPixelArt: Bool
}

extension AppCartridgeStyle {
    /// The picture for illustrated styles; nil for the drawn ones.
    var frame: FGCartridgeFrame? {
        switch self {
        case .classic, .pocket, .super16, .console64, .advance, .disc, .cassette: nil
        case .pixelPocket: FGCartridgeFrame(asset: "FGCartPixelPocket", aspect: 0.9191, window: CGRect(x: 0.1769, y: 0.2939, width: 0.6452, height: 0.5522), isPixelArt: true)
        case .pixelEightBit: FGCartridgeFrame(asset: "FGCartPixelEightBit", aspect: 1.3947, window: CGRect(x: 0.1534, y: 0.2002, width: 0.6932, height: 0.5686), isPixelArt: true)
        case .pixelSuper: FGCartridgeFrame(asset: "FGCartPixelSuper", aspect: 1.2133, window: CGRect(x: 0.1658, y: 0.1507, width: 0.6683, height: 0.5046), isPixelArt: true)
        case .pixelCard: FGCartridgeFrame(asset: "FGCartPixelCard", aspect: 0.9737, window: CGRect(x: 0.11, y: 0.1216, width: 0.781, height: 0.6996), isPixelArt: true)
        case .pixelAdvance: FGCartridgeFrame(asset: "FGCartPixelAdvance", aspect: 1.4642, window: CGRect(x: 0.1585, y: 0.2576, width: 0.6855, height: 0.6148), isPixelArt: true)
        case .pixelRedCard: FGCartridgeFrame(asset: "FGCartPixelRedCard", aspect: 0.8214, window: CGRect(x: 0.0966, y: 0.2494, width: 0.8057, height: 0.5919), isPixelArt: true)
        case .pixelSixtyFour: FGCartridgeFrame(asset: "FGCartPixelSixtyFour", aspect: 1.3333, window: CGRect(x: 0.2492, y: 0.2072, width: 0.5025, height: 0.6568), isPixelArt: true)
        case .realSuper: FGCartridgeFrame(asset: "FGCartRealSuper", aspect: 1.7157, window: CGRect(x: 0.1932, y: 0.0871, width: 0.6128, height: 0.4457), isPixelArt: false)
        case .realFamily: FGCartridgeFrame(asset: "FGCartRealFamily", aspect: 1.4572, window: CGRect(x: 0.156, y: 0.2335, width: 0.6879, height: 0.4707), isPixelArt: false)
        case .realBlack: FGCartridgeFrame(asset: "FGCartRealBlack", aspect: 1.5558, window: CGRect(x: 0.1707, y: 0.2345, width: 0.6595, height: 0.505), isPixelArt: false)
        case .realPocket: FGCartridgeFrame(asset: "FGCartRealPocket", aspect: 0.9826, window: CGRect(x: 0.1326, y: 0.311, width: 0.7347, height: 0.5213), isPixelArt: false)
        case .realGrape: FGCartridgeFrame(asset: "FGCartRealGrape", aspect: 1.1446, window: CGRect(x: 0.1583, y: 0.3327, width: 0.6834, height: 0.4812), isPixelArt: false)
        case .realCrystal: FGCartridgeFrame(asset: "FGCartRealCrystal", aspect: 1.1455, window: CGRect(x: 0.1504, y: 0.2517, width: 0.6992, height: 0.5206), isPixelArt: false)
        case .realTeal: FGCartridgeFrame(asset: "FGCartRealTeal", aspect: 1.4846, window: CGRect(x: 0.2298, y: 0.2014, width: 0.5403, height: 0.5557), isPixelArt: false)
        case .realGold: FGCartridgeFrame(asset: "FGCartRealGold", aspect: 1.1507, window: CGRect(x: 0.1511, y: 0.2164, width: 0.6977, height: 0.5343), isPixelArt: false)
        }
    }

    /// Illustrated styles have no plastic: the drawn shell falls back to classic.
    var shellStyle: AppCartridgeStyle { frame == nil ? self : .classic }

    var illustratedName: String? {
        switch self {
        case .classic, .pocket, .super16, .console64, .advance, .disc, .cassette: nil
        case .pixelPocket: "Portátil pixel"
        case .pixelEightBit: "8 bits pixel"
        case .pixelSuper: "16 bits pixel"
        case .pixelCard: "Tarjeta pixel"
        case .pixelAdvance: "Avanzada pixel"
        case .pixelRedCard: "Tarjeta roja"
        case .pixelSixtyFour: "64 pixel"
        case .realSuper: "16 bits lila"
        case .realFamily: "Familiar"
        case .realBlack: "Negro 16 bits"
        case .realPocket: "Portátil gris"
        case .realGrape: "Lila translúcido"
        case .realCrystal: "Cristal neón"
        case .realTeal: "Turquesa"
        case .realGold: "Oro"
        }
    }
}

/// A game drawn in an illustrated cartridge. The artwork fills the window
/// (a little beyond it, under the frame) and the frame goes on top.
struct FGFramedCartridge<Artwork: View>: View {
    let frame: FGCartridgeFrame
    var isSelected = false
    @ViewBuilder var artwork: () -> Artwork

    var body: some View {
        Color.clear
            .aspectRatio(frame.aspect, contentMode: .fit)
            .overlay {
                GeometryReader { proxy in
                    let size = proxy.size
                    let window = CGRect(
                        x: frame.window.minX * size.width, y: frame.window.minY * size.height,
                        width: frame.window.width * size.width, height: frame.window.height * size.height
                    ).insetBy(dx: -2, dy: -2)
                    ZStack(alignment: .topLeading) {
                        Color.black
                            .overlay { artwork() }
                            .frame(width: window.width, height: window.height)
                            .clipped()
                            .offset(x: window.minX, y: window.minY)
                        Image(frame.asset)
                            .resizable()
                            .interpolation(frame.isPixelArt ? .medium : .high)
                            .frame(width: size.width, height: size.height)
                    }
                }
            }
            .shadow(color: isSelected ? FG.sun : .black.opacity(0.35),
                    radius: isSelected ? 6 : 3, x: 0, y: isSelected ? 0 : 3)
            .shadow(color: isSelected ? FG.sun.opacity(0.8) : .clear, radius: isSelected ? 2 : 0)
    }
}
