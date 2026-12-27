import PlayerCore
import SwiftUI

/// The question a compressed game asks when it reaches the app: which game it
/// is, how much it takes and what to do with it.
struct FGIncomingGameBox: View {
    let offer: IncomingGameFiles.Offer
    /// The game of the library this file looks like another version of.
    let installedTitle: String?
    /// Why this device cannot play it, nil when it can.
    let unsupportedReason: String?
    let onAdd: () -> Void
    let onUpdate: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        ZStack {
            Color(rgb: 0x1D1B45).opacity(0.6).ignoresSafeArea()
            // Only scrolls when it does not fit (iPhone on its side).
            ViewThatFits(in: .vertical) {
                content
                ScrollView { content }
            }
            .frame(maxWidth: 460)
            .padding(20)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier("incoming-game")
    }

    private var content: some View {
        VStack(spacing: 14) {
            FGWindow { message.frame(maxWidth: .infinity, alignment: .leading) }
            buttons
        }
    }

    @ViewBuilder
    private var message: some View {
        switch offer.state {
        case .reading:
            HStack(spacing: 12) {
                ProgressView().tint(FG.ink)
                heading("Mirando qué juego es…")
            }
        case .failed(let reason):
            VStack(alignment: .leading, spacing: 8) {
                heading("No se puede añadir")
                detail(offer.url.lastPathComponent)
                explanation(reason)
            }
        case .ready(let summary):
            VStack(alignment: .leading, spacing: 8) {
                heading(summary.title)
                if let problem = summary.problem ?? unsupportedReason {
                    explanation(problem)
                } else {
                    detail("\(Self.kind(of: summary)) · ocupará \(Self.size(summary.expandedBytes))")
                    if let installedTitle {
                        explanation("Parece otra versión de «\(installedTitle)», que ya tienes. Si lo actualizas, sigues con tus partidas.")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var buttons: some View {
        if case .ready(let summary) = offer.state, summary.problem == nil, unsupportedReason == nil {
            if installedTitle != nil {
                button("Actualizar", kind: .primary, identifier: "incoming-game-update", action: onUpdate)
                    .keyboardShortcut(.defaultAction)
                button("Añadir como juego nuevo", identifier: "incoming-game-add", action: onAdd)
            } else {
                button("Añadir a la biblioteca", kind: .primary, identifier: "incoming-game-add", action: onAdd)
                    .keyboardShortcut(.defaultAction)
            }
            button("Ahora no", identifier: "incoming-game-dismiss", action: onDismiss)
                .keyboardShortcut(.cancelAction)
        } else {
            button(
                offer.state == .reading ? "Cancelar" : "Entendido",
                identifier: "incoming-game-dismiss", action: onDismiss
            )
            .keyboardShortcut(.cancelAction)
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .fgText(.body, bold: true)
            .foregroundStyle(FG.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private func detail(_ text: String) -> some View {
        Text(text).fgText(.small).foregroundStyle(FG.inkSoft)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func explanation(_ text: String) -> some View {
        Text(text).fgText(.body).fixedSize(horizontal: false, vertical: true)
    }

    private func button(
        _ title: String, kind: FGButtonStyle.Kind = .secondary, identifier: String, action: @escaping () -> Void
    ) -> some View {
        Button(title, action: action)
        .buttonStyle(FGButtonStyle(kind: kind))
        .accessibilityIdentifier(identifier)
    }

    private static func kind(of summary: GameArchiveSummary) -> String {
        summary.engine?.displayName ?? "Juego de Windows"
    }

    private static func size(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file))
    }
}

/// Tells, without getting in the way of the game being played, that a file is
/// waiting in the library.
struct FGIncomingGameNotice: View {
    let fileName: String
    /// Seconds on screen, nil to stay.
    var duration: Double?
    @State private var isVisible = true

    var body: some View {
        VStack {
            if isVisible {
                Text("«\(fileName)» te espera en la biblioteca. Al salir del juego podrás añadirlo.")
                    .fgText(.small, bold: true)
                    .foregroundStyle(FG.ink)
                    .lineLimit(3)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background { FGWindowFrame() }
                    .frame(maxWidth: 420)
                    .transition(.opacity)
                    .accessibilityIdentifier("incoming-game-notice")
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .allowsHitTesting(false)
        .task {
            guard let duration else { return }
            try? await Task.sleep(for: .seconds(duration))
            withAnimation { isVisible = false }
        }
    }
}
