import PlayerCore
import SwiftUI

/// Where FGplay lives and at what time of day.
struct MacSceneryPage: View {
    @ObservedObject var store: AppAppearancePreferencesStore
    var onBack: (() -> Void)?

    var body: some View {
        let preferences = store.preferences
        MacHousePage(title: "Paisaje", maximumWidth: 760, onBack: onBack) {
            FGSection(title: "Tu sitio", footer: preferences.sceneryNote, tab: FG.sky) { gallery(AppScenery.homes) }
            FGSection(title: "Fiestas", footer: AppScenery.celebrationsNote, tab: Color(rgb: 0xC23B45)) { gallery(AppScenery.celebrations) }
            FGSection(title: "Hora", tab: Color(rgb: 0x6A4FA0)) {
                FGChoiceRow(
                    title: "Luz", systemImage: "clock", selection: $store.preferences.landscape,
                    options: AppLandscape.allCases.map { ($0, $0.displayName) }
                )
            }
        }
        .accessibilityIdentifier("mac.scenery")
    }

    private func gallery(_ places: [AppScenery]) -> some View {
        FGSceneryGallery(places: places, selection: store.preferences.showsPlace ? store.preferences.scenery : nil) { scenery in
            store.preferences.move(to: scenery)
        }
    }
}
