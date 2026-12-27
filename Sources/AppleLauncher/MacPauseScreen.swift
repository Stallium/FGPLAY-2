import AppKit
import GameController
import PlayerCore
import SwiftUI

/// The rows of the pause menu, in the order they show.
enum MacPauseRow: Hashable {
    case resume, photo, controls, backup, settings, exit, speed
    case yes, no

    static let leaving: [MacPauseRow] = [.yes, .no]

    /// The row above or below, going round at the ends.
    static func next(from row: MacPauseRow, by step: Int, in rows: [MacPauseRow]) -> MacPauseRow {
        guard !rows.isEmpty else { return row }
        guard let index = rows.firstIndex(of: row) else { return rows[0] }
        return rows[((index + step) % rows.count + rows.count) % rows.count]
    }

    var title: String {
        switch self {
        case .resume: "Seguir jugando"
        case .photo: "Hacer una foto"
        case .controls: "Teclado y mando"
        case .backup: "Copiar la partida"
        case .settings: "Ajustes"
        case .exit: "Salir a la biblioteca"
        case .speed: "Velocidad"
        case .yes: "Sí"
        case .no: "No"
        }
    }

    var symbol: String? {
        switch self {
        case .resume: "gamecontroller.fill"
        case .photo: "camera.fill"
        case .controls: "keyboard"
        case .backup: "archivebox.fill"
        case .settings: "gearshape.fill"
        case .exit: "door.left.hand.open"
        case .speed, .yes, .no: nil
        }
    }

    var identifier: String {
        switch self {
        case .resume: "mac.pause.resume"
        case .photo: "mac.pause.photo"
        case .controls: "mac.pause.controls"
        case .backup: "mac.pause.backup"
        case .settings: "mac.pause.settings"
        case .exit: "mac.pause.exit"
        case .speed: "mac.pause.speed"
        case .yes: "mac.pause.exit.confirm"
        case .no: "mac.pause.exit.cancel"
        }
    }
}

/// ×1 and the fast speeds a game can run at, in thousandths.
enum MacPauseSpeed {
    static let normal = 1000

    static func title(_ speed: Int) -> String { "×\(speed / 1000)" }

    /// The speed to the left or to the right; it stops at the ends.
    static func next(from speed: Int, by step: Int, in speeds: [Int]) -> Int {
        guard let index = speeds.firstIndex(of: speed) else { return speeds.first ?? speed }
        return speeds[min(max(index + step, 0), speeds.count - 1)]
    }
}

/// What the hero says while the game waits.
struct MacPauseMessage: Equatable {
    var title: String
    var text: String

    static let leaving = MacPauseMessage(
        title: "¿Quieres salir del juego?", text: "Lo que no hayas guardado dentro del juego se perderá."
    )
    static let closing = MacPauseMessage(
        title: "Cerrando el juego…", text: "Tus partidas guardadas se quedan como están."
    )
    static let savingPhoto = MacPauseMessage(title: "¡Patata!", text: "Guardando la foto…")
    static let savingBackup = MacPauseMessage(title: "Un momento…", text: "Copiando la partida.")
    static let savedBackup = MacPauseMessage(
        title: "¡Copia hecha!", text: "Guarda lo último que grabaste dentro del juego."
    )

    static func savedPhoto(width: Int, height: Int) -> MacPauseMessage {
        // Pixel sizes read "1920×1080", without grouping.
        MacPauseMessage(
            title: "¡Qué buena foto!", text: "Está en Imágenes › FGplay 2, a \(String(width))×\(String(height))."
        )
    }

    static func failure(_ title: String, _ text: String) -> MacPauseMessage {
        MacPauseMessage(title: title, text: text)
    }

    /// A break, and how old the last save is when FGplay knows it.
    static func rest(lastSavedAt: Date?, now: Date = Date()) -> MacPauseMessage {
        guard let lastSavedAt else {
            return MacPauseMessage(title: "¡Hora de un descanso!", text: "Guarda dentro del juego antes de salir.")
        }
        let minutes = Int(now.timeIntervalSince(lastSavedAt) / 60)
        let when: String
        switch minutes {
        case ..<1: when = "de hace un momento"
        case ..<60: when = "de hace \(minutes) min"
        case ..<(24 * 60): when = "de hace \(minutes / 60) h"
        default:
            // Written out: a short "1 m." could be a minute or a month.
            let formatter = RelativeDateTimeFormatter()
            formatter.locale = Locale(identifier: "es")
            formatter.unitsStyle = .full
            when = "de " + formatter.localizedString(for: lastSavedAt, relativeTo: now)
        }
        return MacPauseMessage(
            title: "¡Hora de un descanso!", text: "Tu última partida es \(when). Guarda antes de salir."
        )
    }
}

/// How the menu fits the game's window. The drawing only grows and shrinks in
/// steps that keep its pixels whole.
struct MacPauseLayout: Equatable {
    var scale: CGFloat
    /// Shorter rows, and the speeds next to their name.
    var isCompact: Bool
    /// Room for the hero's portrait next to the text.
    var showsPortrait: Bool

    init(size: CGSize) {
        let fit = min(size.width / 720, size.height / 470)
        if fit >= 1.5 {
            scale = min((fit * 2).rounded(.down) / 2, 3)
        } else if size.width < 480 || size.height < 330 {
            scale = max(0.5, min(size.width / 480, size.height / 330))
        } else {
            scale = 1
        }
        isCompact = size.height / scale < 456
        showsPortrait = size.width / scale >= 700
    }
}

/// Controller and keyboard input for a menu over a game.
enum MacMenuInput: Equatable {
    case up, down, left, right, select, back
}

/// The pause over the game: a wooden sign with its name, the hero with
/// something to say and a handheld's menu with a ▶ cursor. RPG Maker and
/// GameMaker games share it.
struct MacPauseScreen: View {
    let title: String
    let rows: [MacPauseRow]
    /// ×1 and the fast speeds; empty when the game cannot run fast.
    let speeds: [Int]
    let speed: Int
    var disabledRows: Set<MacPauseRow> = []
    let message: MacPauseMessage
    @Binding var isLeaving: Bool
    var isClosing = false
    /// Gives the menu's handler to whoever reads the controller, and nil
    /// when the menu goes away.
    let connectController: (((MacMenuInput) -> Void)?) -> Void
    let choose: (MacPauseRow) -> Void
    let setSpeed: (Int) -> Void

    @State private var cursor = MacPauseRow.resume
    @State private var controllerInput: ControllerInput?
    @FocusState private var hasFocus: Bool
    @Environment(\.displayScale) private var displayScale

    /// It opens the menu and closes it.
    private static let f1 = KeyEquivalent(Character(UnicodeScalar(UInt16(NSF1FunctionKey))!))

    private struct ControllerInput: Equatable {
        let id = UUID()
        let input: MacMenuInput
    }

    private var allRows: [MacPauseRow] {
        isLeaving ? MacPauseRow.leaving : rows + (speeds.count > 1 ? [.speed] : [])
    }

    var body: some View {
        GeometryReader { proxy in
            let layout = MacPauseLayout(size: proxy.size)
            content(layout)
                .environment(\.displayScale, displayScale * layout.scale)
                .padding(.horizontal, layout.showsPortrait ? 16 : 10)
                .padding(.vertical, layout.isCompact ? 8 : 16)
                .frame(maxWidth: 940, maxHeight: 520)
                .frame(width: proxy.size.width / layout.scale, height: proxy.size.height / layout.scale)
                .scaleEffect(layout.scale)
                .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .focusable()
        .focusEffectDisabled()
        .focused($hasFocus)
        .onAppear {
            cursor = isLeaving ? .no : .resume
            hasFocus = true
            connectController { controllerInput = ControllerInput(input: $0) }
        }
        .onDisappear { connectController(nil) }
        .onChange(of: controllerInput) { _, new in
            if let new { handle(new.input) }
        }
        .onChange(of: isLeaving) { _, leaving in cursor = leaving ? .no : .resume }
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
            if press.key == .rightArrow, press.modifiers.contains(.command), speeds.count > 1, !isClosing {
                choose(.speed)
                return .handled
            }
            guard press.modifiers.isDisjoint(with: [.command, .option, .control]) else { return .ignored }
            switch press.key {
            case .upArrow: handle(.up)
            case .downArrow: handle(.down)
            case .leftArrow: handle(.left)
            default: handle(.right)
            }
            return .handled
        }
        .onKeyPress(.return) { handle(.select); return .handled }
        .onKeyPress(.space) { handle(.select); return .handled }
        .onKeyPress(.escape) { handle(.back); return .handled }
        .onKeyPress(keys: [Self.f1], phases: .down) { _ in handle(.back); return .handled }
        .onKeyPress(keys: ["p", "s"], phases: .down) { press in
            guard press.modifiers.contains(.command), !isClosing else { return .ignored }
            if press.key == "p" {
                choose(.resume)
            } else if !disabledRows.contains(.photo) {
                choose(.photo)
            }
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityLabel("Pausa")
        .accessibilityIdentifier("mac.pause")
    }

    @ViewBuilder
    private func content(_ layout: MacPauseLayout) -> some View {
        if isClosing {
            MacHeroDialog(message: .closing, showsPortrait: layout.showsPortrait).frame(maxWidth: 460)
        } else if isLeaving {
            HStack(alignment: .bottom, spacing: 14) {
                MacHeroDialog(message: .leaving, showsPortrait: layout.showsPortrait).frame(maxWidth: 460)
                FGWindow(padding: EdgeInsets(top: 10, leading: 8, bottom: 12, trailing: 8)) {
                    row(.yes, layout)
                    row(.no, layout)
                }
                .frame(width: 150)
            }
        } else {
            HStack(alignment: .bottom, spacing: layout.showsPortrait ? 14 : 8) {
                VStack(alignment: .leading, spacing: 0) {
                    MacSignpost(title: title)
                    Spacer(minLength: 8)
                    MacHeroDialog(message: message, showsPortrait: layout.showsPortrait)
                        .accessibilityIdentifier("mac.pause.message")
                }
                .frame(maxWidth: 460)
                if layout.showsPortrait { Spacer(minLength: 0) }
                menu(layout).frame(width: layout.showsPortrait ? 316 : 292)
            }
        }
    }

    private func menu(_ layout: MacPauseLayout) -> some View {
        FGWindow(title: "Pausa", padding: EdgeInsets(top: 8, leading: 8, bottom: layout.isCompact ? 12 : 16, trailing: 8)) {
            ForEach(rows, id: \.self) { row($0, layout) }
            if speeds.count > 1 {
                Rectangle().fill(Color(rgb: 0xD8C7A6)).frame(height: fgPixel)
                    .padding(.horizontal, 10)
                    .padding(.vertical, layout.isCompact ? 5 : 9)
                    .accessibilityHidden(true)
                speedRow(layout)
            }
        }
    }

    private func row(_ row: MacPauseRow, _ layout: MacPauseLayout) -> some View {
        Button { choose(row) } label: {
            HStack(spacing: 12) {
                if let symbol = row.symbol {
                    FGPixelSymbol(systemName: symbol)
                        .foregroundStyle(cursor == row ? FG.berryDeep : FG.sky)
                        .frame(width: 28)
                }
                Text(row.title).fgText(.body, bold: cursor == row).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(MacPauseRowStyle(isCursor: cursor == row, minHeight: layout.isCompact ? 34 : 42))
        .focusable(false)
        .disabled(disabledRows.contains(row))
        .onHover { if $0 { cursor = row } }
        .accessibilityLabel(row.title)
        .accessibilityIdentifier(row.identifier)
    }

    /// ×1 is the game's own pace; the others apply as it resumes.
    private func speedRow(_ layout: MacPauseLayout) -> some View {
        let stack = layout.isCompact
            ? AnyLayout(HStackLayout(spacing: 8))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
        return stack {
            HStack(spacing: 8) {
                if cursor == .speed { FGCursor() }
                Text(MacPauseRow.speed.title)
                    .fgText(.body, bold: cursor == .speed)
                    .foregroundStyle(cursor == .speed ? FG.ink : FG.inkSoft)
                    .fixedSize()
            }
            HStack(spacing: 6) {
                ForEach(speeds, id: \.self) { value in
                    Button { setSpeed(value) } label: {
                        Text(MacPauseSpeed.title(value)).fgText(.body, bold: true).lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .buttonStyle(FGPixelButtonStyle(
                        face: value == speed ? .sky : .paper, minHeight: layout.isCompact ? 34 : 40,
                        fullWidth: true, horizontalPadding: 2
                    ))
                    .focusable(false)
                    .accessibilityLabel(value == MacPauseSpeed.normal ? "Velocidad normal" : "Velocidad \(MacPauseSpeed.title(value))")
                    .accessibilityHint("Se aplica al seguir jugando. El juego rápido va sin sonido.")
                    .accessibilityAddTraits(value == speed ? .isSelected : [])
                }
            }
        }
        .padding(.horizontal, 10)
        .contentShape(Rectangle())
        .onHover { if $0 { cursor = .speed } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(MacPauseRow.speed.identifier)
    }

    private func handle(_ input: MacMenuInput) {
        guard !isClosing else { return }
        switch input {
        case .up: cursor = MacPauseRow.next(from: cursor, by: -1, in: allRows)
        case .down: cursor = MacPauseRow.next(from: cursor, by: 1, in: allRows)
        case .left where cursor == .speed: setSpeed(MacPauseSpeed.next(from: speed, by: -1, in: speeds))
        case .right where cursor == .speed: setSpeed(MacPauseSpeed.next(from: speed, by: 1, in: speeds))
        case .left, .right: break
        case .select: if !disabledRows.contains(cursor) { choose(cursor) }
        case .back: choose(isLeaving ? .no : .resume)
        }
    }
}

/// A row of a handheld's menu: the ▶ cursor and a sunny strip mark the one
/// under the keyboard, the controller or the pointer.
struct MacPauseRowStyle: ButtonStyle {
    var isCursor = false
    var minHeight: CGFloat = 42
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let isActive = configuration.isPressed || isCursor
        HStack(spacing: 10) {
            FGCursor().opacity(isActive ? 1 : 0)
            configuration.label
        }
        .foregroundStyle(FG.ink)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
        .background(isActive ? FG.highlight : .clear, in: PixelRoundedRect(step: 2, steps: 1))
        .opacity(isEnabled ? 1 : 0.45)
        .contentShape(Rectangle())
    }
}

/// A name on a plank, on its post.
struct MacSignpost: View {
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .fgText(.body, bold: true)
                .foregroundStyle(Color(rgb: 0xFFF6DF))
                .shadow(color: Color(rgb: 0x5E3430), radius: 0, x: fgPixel, y: fgPixel)
                .lineLimit(2)
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(FGWoodBoard())
                .zIndex(1)
            Rectangle()
                .fill(FG.bark)
                .overlay(Rectangle().strokeBorder(FG.ink, lineWidth: fgPixel))
                .frame(width: 5 * fgPixel, height: 15 * fgPixel)
                .padding(.leading, 32)
                .offset(y: -fgPixel)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// The hero, in their corner of a text box.
struct MacHeroDialog: View {
    let message: MacPauseMessage
    var showsPortrait = true

    var body: some View {
        FGWindow(padding: EdgeInsets(top: 10, leading: 10, bottom: 12, trailing: 14)) {
            HStack(alignment: .top, spacing: 14) {
                if showsPortrait { MacHeroPortrait() }
                VStack(alignment: .leading, spacing: 2) {
                    Text(message.title).fgText(.body, bold: true).foregroundStyle(FG.ink)
                    Text(message.text).fgText(showsPortrait ? .body : .small).foregroundStyle(FG.inkSoft)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The hero on a striped wall, framed like a portrait in a text box.
struct MacHeroPortrait: View {
    @Environment(\.fgPalette) private var palette
    @Environment(\.fgOutfit) private var outfit

    var body: some View {
        if let image = FGPixelCache.painted("mac-portrait/\(outfit.rawValue)/\(palette.sky)/\(palette.ink)", width: 40, height: 40, { canvas in
            canvas.rect(0, 0, 40, 40, palette.ink)
            canvas.rect(1, 1, 38, 38, palette.sky)
            for x in stride(from: 5, to: 39, by: 8) {
                canvas.rect(x, 1, min(4, 39 - x), 38, palette.sky.fgMixed(with: 0xFFFFFF, 0.06))
            }
            canvas.draw(.heroPortrait, in: outfit, x: 1, y: 1)
        }) {
            Image(decorative: image, scale: 1 / fgPixel).interpolation(.none)
        }
    }
}

/// Reads the controller while a menu is in front: the pad or the stick moves
/// the cursor, A chooses, B or Menu goes back.
@MainActor
final class MacMenuGamepad: ObservableObject {
    private var onInput: ((MacMenuInput) -> Void)?
    private var task: Task<Void, Never>?
    private var previous: Set<String> = []

    /// Starts reading for a menu; nil stops.
    func connect(_ handler: ((MacMenuInput) -> Void)?) {
        onInput = handler
        guard handler != nil else {
            task?.cancel()
            task = nil
            previous = []
            return
        }
        guard task == nil else { return }
        // A button still held from the pause chord must not choose anything.
        previous = Self.pressedInputs()
        task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.poll()
                try? await Task.sleep(nanoseconds: 33_000_000)
            }
        }
    }

    private func poll() {
        let pressed = Self.pressedInputs()
        let newlyPressed = pressed.subtracting(previous)
        previous = pressed
        if let input = Self.input(for: newlyPressed) { onInput?(input) }
    }

    /// One thing at a time, so a diagonal never chooses by accident.
    static func input(for newlyPressed: Set<String>) -> MacMenuInput? {
        if newlyPressed.contains("up") { return .up }
        if newlyPressed.contains("down") { return .down }
        if newlyPressed.contains("left") { return .left }
        if newlyPressed.contains("right") { return .right }
        if newlyPressed.contains("a") { return .select }
        if newlyPressed.contains("b") || newlyPressed.contains("menu") { return .back }
        return nil
    }

    private static func pressedInputs() -> Set<String> {
        var pressed: Set<String> = []
        for controller in GCController.controllers() {
            guard let pad = controller.extendedGamepad else { continue }
            if pad.dpad.up.isPressed || pad.leftThumbstick.yAxis.value > 0.6 { pressed.insert("up") }
            if pad.dpad.down.isPressed || pad.leftThumbstick.yAxis.value < -0.6 { pressed.insert("down") }
            if pad.dpad.left.isPressed || pad.leftThumbstick.xAxis.value < -0.6 { pressed.insert("left") }
            if pad.dpad.right.isPressed || pad.leftThumbstick.xAxis.value > 0.6 { pressed.insert("right") }
            if pad.buttonA.isPressed { pressed.insert("a") }
            if pad.buttonB.isPressed { pressed.insert("b") }
            if pad.buttonMenu.isPressed { pressed.insert("menu") }
        }
        return pressed
    }
}
