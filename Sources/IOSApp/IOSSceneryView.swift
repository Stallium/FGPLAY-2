import PlayerCore
import SwiftUI

/// Where FGplay lives and at what time of day.
struct IOSSceneryView: View {
    @ObservedObject var store: AppAppearancePreferencesStore

    var body: some View {
        let preferences = store.preferences
        FGPage(title: "Paisaje") {
            FGSection(title: "Tu sitio", footer: preferences.sceneryNote, tab: FG.sky) { gallery(AppScenery.homes) }
            FGSection(title: "Fiestas", footer: AppScenery.celebrationsNote, tab: Color(rgb: 0xC23B45)) { gallery(AppScenery.celebrations) }
            FGSection(title: "Hora", tab: Color(rgb: 0x6A4FA0)) {
                FGChoiceRow(
                    title: "Luz", systemImage: "clock", selection: $store.preferences.landscape,
                    options: AppLandscape.allCases.map { ($0, $0.displayName) }
                )
            }
        }
    }

    private func gallery(_ places: [AppScenery]) -> some View {
        FGSceneryGallery(places: places, selection: store.preferences.showsPlace ? store.preferences.scenery : nil) { scenery in
            store.preferences.move(to: scenery)
        }
    }
}

/// The same page on its own, for whoever comes from the library.
struct IOSSceneryScreen: View {
    @ObservedObject var store: AppAppearancePreferencesStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            IOSSceneryView(store: store)
                .toolbar {
                    FGBarItem(placement: .confirmationAction) {
                        FGToolbarButton(title: "Hecho") { dismiss() }
                    }
                }
        }
    }
}

/// The row that opens it, with the choice of now.
struct IOSSceneryRow: View {
    @ObservedObject var store: AppAppearancePreferencesStore

    var body: some View {
        FGNavigationRow(title: "Paisaje", systemImage: "photo.fill", subtitle: store.preferences.scenerySummary) {
            IOSSceneryView(store: store)
        }
        .accessibilityIdentifier("settings.scenery")
    }
}
