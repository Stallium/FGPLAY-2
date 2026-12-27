import PlayerCore
import SwiftUI
import UIKit

/// Something the player has to know before going on: what happened, in plain
/// words, and the technical text apart for a bug report.
struct IOSGameNotice: Equatable {
    var title: String
    var message: String
    var technicalDetail: String?
    /// The game cannot go on: the only ways out are the library or a retry.
    var gameHasStopped = false
    /// The game stopped to report an error of its own, and may go on.
    var gameMayContinue = false

    static func engineError(_ message: String, detail: String) -> IOSGameNotice {
        let explanation = GameProblemExplanation(engineMessage: message)
        return IOSGameNotice(title: explanation.title, message: explanation.message,
                             technicalDetail: detail, gameHasStopped: !explanation.gameMayContinue,
                             gameMayContinue: explanation.gameMayContinue)
    }
}

/// A notice drawn over the game, in FGplay's own dialog box. It is part of the
/// player's view, not a system alert: UIKit drops an alert that arrives while a
/// sheet or another alert is closing, and the game would wait for ever for an
/// answer nobody was asked for.
struct IOSGameNoticePanel<Buttons: View>: View {
    let title: String
    let message: String
    var note: String?
    var technicalDetail: String?
    var identifier = "ios-game-notice"
    @ViewBuilder var buttons: () -> Buttons

    @State private var isShowingDetail = false
    @State private var didCopy = false

    var body: some View {
        ZStack {
            Rectangle()
                .fill(Color(rgb: 0x1D1B45).opacity(0.55))
                .ignoresSafeArea()
                .accessibilityHidden(true)
            // A long message scrolls above the buttons: with them out of
            // sight, the game would look frozen.
            ViewThatFits(in: .vertical) {
                box { text }
                box {
                    ScrollView { text }
                        .frame(minHeight: 80, idealHeight: 80, maxHeight: .infinity)
                }
                ScrollView { box { text } }
                    .fgScrollBouncesOnlyWhenScrollable()
            }
            .frame(maxWidth: 460)
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
            .fgOffTheHinge(.buttons)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier(identifier)
    }

    private func box(@ViewBuilder _ content: @escaping () -> some View) -> some View {
        FGWindow {
            VStack(alignment: .leading, spacing: 12) {
                Text(title)
                    .fgText(.body, bold: true)
                    .foregroundStyle(FG.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                content()
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12, content: buttons)
                    VStack(spacing: 10, content: buttons)
                }
                .padding(.top, 4)
            }
        }
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(message)
                .fgText(.body)
                .foregroundStyle(FG.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            if let note {
                Label(note, systemImage: "checkmark.seal.fill")
                    .fgText(.body, bold: true)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ios-game-notice-save")
            }
            if let technicalDetail, !technicalDetail.isEmpty {
                detailSection(technicalDetail)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func detailSection(_ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                isShowingDetail.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isShowingDetail ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.black))
                        .frame(width: 14)
                    Text("Detalle técnico")
                        .fgText(.small, bold: true)
                }
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("ios-game-notice-detail")
            .accessibilityValue(isShowingDetail ? "Abierto" : "Cerrado")
            if isShowingDetail {
                ScrollView {
                    Text(detail)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 120)
                Button {
                    UIPasteboard.general.string = detail
                    didCopy = true
                } label: {
                    Label(didCopy ? "Copiado" : "Copiar",
                          systemImage: didCopy ? "checkmark" : "doc.on.doc")
                        .fgText(.small, bold: true)
                }
                .buttonStyle(FGButtonStyle(kind: .secondary, fullWidth: false))
                .accessibilityIdentifier("ios-game-notice-copy")
            }
        }
    }
}

/// A line over a game that has stopped drawing, so a still picture always has
/// an explanation. It leaves the controls free: "Salir" keeps working.
struct IOSGameWaitNotice: View {
    let wait: IOSGameWait
    let onStopWaiting: () -> Void

    var body: some View {
        FGWindow {
            HStack(spacing: 12) {
                ProgressView().tint(FG.ink)
                Text(wait == .network ? "El juego espera respuesta de internet…" : "El juego está trabajando. Espera un momento…")
                    .fgText(.body)
                    .fixedSize(horizontal: false, vertical: true)
                if wait == .network {
                    Spacer(minLength: 0)
                    Button("No esperar", action: onStopWaiting)
                        .buttonStyle(FGButtonStyle(kind: .secondary, fullWidth: false))
                        .accessibilityIdentifier("ios-game-wait-cancel")
                }
            }
        }
        .frame(maxWidth: 440)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ios-game-wait")
    }
}

/// Why a running game shows a still picture.
enum IOSGameWait: Equatable {
    case network
    case busy

    /// Long enough for a normal map change or a save not to be announced.
    static let networkDelay = 2.0
    static let busyDelay = 6.0

    static func current(secondsSinceLastFrame: Double, isWaitingForNetwork: Bool) -> IOSGameWait? {
        if isWaitingForNetwork, secondsSinceLastFrame >= networkDelay { return .network }
        return secondsSinceLastFrame >= busyDelay ? .busy : nil
    }
}
