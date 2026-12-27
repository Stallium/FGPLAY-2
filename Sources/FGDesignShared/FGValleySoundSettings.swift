import PlayerCore
import SwiftUI

// Where the player chooses what to hear: a section of the settings and the
// speaker of the library.

/// «Música y sonidos», the same on iPhone, iPad and Mac.
struct FGSoundSection: View {
    @ObservedObject private var sound = FGValleySound.shared

    /// The music of each place, and the places that have their own.
    private var pieces: [(value: String?, title: String)] {
        [(nil, "La de cada paisaje")]
            + AppScenery.places.filter { FGSoundFiles.url("music-\($0.rawValue)") != nil }.map { ($0.rawValue, $0.displayName) }
    }

    var body: some View {
        FGSection(
            title: "Música y sonidos",
            footer: "Al abrir un juego se callan: el sonido es del juego. Si ya estás escuchando otra cosa, la música espera.",
            tab: FG.grass
        ) {
            FGToggleRow(
                title: "Sonido", systemImage: "speaker.wave.2.fill", subtitle: "Como el altavoz de la biblioteca.",
                isOn: Binding(get: { !sound.preferences.isMuted }, set: { sound.preferences.isMuted = !$0 })
            )
            .accessibilityIdentifier("settings.sound")
            if !sound.preferences.isMuted {
                FGToggleRow(title: "Música", systemImage: "music.note", isOn: $sound.preferences.playsMusic)
                    .accessibilityIdentifier("settings.music")
                if sound.preferences.playsMusic {
                    FGSliderRow(title: "Volumen de la música", value: $sound.preferences.musicVolume, step: 0.05)
                    FGMenuPickerRow(title: "Qué suena", selection: $sound.preferences.fixedMusic, options: pieces)
                }
                FGToggleRow(
                    title: "Ambiente", systemImage: "leaf.fill", subtitle: "Los pájaros, las olas o el fuego del paisaje.",
                    isOn: $sound.preferences.playsAmbience
                )
                .accessibilityIdentifier("settings.ambience")
                FGToggleRow(
                    title: "Efectos", systemImage: "bell.fill", subtitle: "El cartucho, la tele y los botones.",
                    isOn: $sound.preferences.playsEffects
                )
                .accessibilityIdentifier("settings.effects")
                if sound.preferences.playsEffects {
                    FGSliderRow(title: "Volumen de los efectos", value: $sound.preferences.effectsVolume, step: 0.05)
                        .task(id: sound.preferences.effectsVolume) {
                            // A sample, once the finger rests.
                            let volume = sound.preferences.effectsVolume
                            guard volume != sampled else { return }
                            try? await Task.sleep(nanoseconds: 200_000_000)
                            guard !Task.isCancelled else { return }
                            if sampled != nil { sound.play(.accept) }
                            sampled = volume
                        }
                }
            }
        }
    }

    @State private var sampled: Double?
}

/// The speaker in the header of the library: quiet or not, in one touch.
struct FGSoundButton: View {
    var face: FGButtonFace = .paper
    var width: CGFloat = 48
    @ObservedObject private var sound = FGValleySound.shared

    var body: some View {
        let isMuted = sound.preferences.isMuted
        Button { sound.toggleMute() } label: { FGSpeakerIcon(isMuted: isMuted) }
            .buttonStyle(FGPixelButtonStyle(face: face, minWidth: width, horizontalPadding: 4))
            .accessibilityLabel(isMuted ? "Poner el sonido" : "Quitar el sonido")
            .accessibilityIdentifier("library.sound")
            #if os(macOS)
            .help(isMuted ? "Poner el sonido" : "Quitar el sonido")
            #endif
    }
}

/// A loudspeaker with its waves, or with a cross.
struct FGSpeakerIcon: View {
    let isMuted: Bool
    @ScaledMetric(relativeTo: .body) private var dynamicScale: CGFloat = 1

    var body: some View {
        if let image = Self.drawing(isMuted: isMuted) {
            Image(decorative: image, scale: 1 / (fgPixel * min(2, max(1, dynamicScale.rounded()))))
                .renderingMode(.template)
                .interpolation(.none)
        }
    }

    private static func drawing(isMuted: Bool) -> CGImage? {
        FGPixelCache.painted("speaker/\(isMuted)", width: 12, height: 11) { canvas in
            canvas.rect(0, 4, 2, 3, 0)
            canvas.rect(2, 3, 1, 5, 0)
            canvas.rect(3, 2, 1, 7, 0)
            canvas.rect(4, 1, 1, 9, 0)
            if isMuted {
                for step in 0..<5 {
                    canvas.pixel(7 + step, 3 + step, 0)
                    canvas.pixel(11 - step, 3 + step, 0)
                }
            } else {
                canvas.rect(7, 4, 1, 3, 0)
                canvas.pixel(8, 2, 0)
                canvas.rect(9, 3, 1, 5, 0)
                canvas.pixel(8, 8, 0)
                canvas.pixel(10, 0, 0)
                canvas.rect(11, 1, 1, 9, 0)
                canvas.pixel(10, 10, 0)
            }
        }
    }
}
