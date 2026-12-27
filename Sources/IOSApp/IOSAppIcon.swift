import PlayerCore
import UIKit

extension AppLogo {
    /// Name of the icon set in the asset catalog; `nil` is the app's own icon.
    var alternateIconName: String? {
        switch self {
        case .hero: nil
        case .grass: "AppIconGrass"
        case .letters: "AppIconLetters"
        }
    }
}

/// The icon on the Home Screen. iOS keeps it, so it also says which one is on.
@MainActor
enum IOSAppIcon {
    static var current: AppLogo {
        let name = UIApplication.shared.alternateIconName
        return AppLogo.allCases.first { $0.alternateIconName == name } ?? .hero
    }

    static func apply(_ logo: AppLogo) async throws {
        guard logo != current else { return }
        try await UIApplication.shared.setAlternateIconName(logo.alternateIconName)
    }
}
