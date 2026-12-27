import SwiftUI

/// The news about the places, over the library. On a phone that is half open
/// it goes on the half in the hands, off the hinge.
struct IOSNewPlacesLayer: View {
    let onSee: () -> Void
    let onKeep: () -> Void

    var body: some View {
        ZStack {
            FGLibraryVeil()
            FGNewPlacesBox(onSee: onSee, onKeep: onKeep).fgOffTheHinge(.buttons)
        }
    }
}
