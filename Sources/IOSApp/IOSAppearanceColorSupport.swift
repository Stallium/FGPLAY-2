import PlayerCore
import SwiftUI
import UIKit

extension AppAppearancePreferences {
    var colorScheme: ColorScheme? {
        switch mode {
        case .system: nil
        case .dark: .dark
        case .light: .light
        }
    }

    /// The background the player chose (see FGSceneBackground and
    /// `backdropSource`, applied at the root by `fgAppearance`).
    var appBackground: some View {
        FGSceneBackground()
    }
}

extension AppRGBAColor {
    var color: Color { Color(red: red, green: green, blue: blue, opacity: alpha) }

    init(_ color: Color) {
        let converted = UIColor(color)
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 1
        converted.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        self.init(red: Double(red), green: Double(green), blue: Double(blue), alpha: Double(alpha))
    }
}
