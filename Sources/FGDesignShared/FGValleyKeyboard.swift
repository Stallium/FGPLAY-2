import SwiftUI

// The library with a keyboard: the arrows move a cursor along the shelves,
// Return opens the game under it and Escape puts the cursor away.

enum FGShelfMove {
    case left, right, up, down
}

enum FGShelfCursor {
    /// The game an arrow key reaches. `rows` are the shelves as they are
    /// drawn, so up and down keep the column.
    static func next<ID: Hashable>(from current: ID?, _ move: FGShelfMove, in rows: [[ID]]) -> ID? {
        let rows = rows.filter { !$0.isEmpty }
        guard let current,
              let row = rows.firstIndex(where: { $0.contains(current) }),
              let column = rows[row].firstIndex(of: current) else { return rows.first?.first }
        let games = rows.flatMap { $0 }
        switch move {
        case .left, .right:
            // The end of a shelf goes on to the next one, like reading.
            guard let index = games.firstIndex(of: current) else { return current }
            let next = index + (move == .left ? -1 : 1)
            return games.indices.contains(next) ? games[next] : current
        case .up, .down:
            let next = row + (move == .up ? -1 : 1)
            guard rows.indices.contains(next) else { return current }
            return rows[next][min(column, rows[next].count - 1)]
        }
    }
}

#if os(macOS)
/// The keys of the shelves. The scroll view takes the keyboard when the
/// library appears, so the search field does not get it by itself.
struct FGShelfKeys: ViewModifier {
    let focus: FocusState<Bool>.Binding
    let onMove: (FGShelfMove) -> Void
    let onOpen: () -> Bool
    let onCancel: () -> Bool

    func body(content: Content) -> some View {
        content
            .focusable()
            .focusEffectDisabled()
            .focused(focus)
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                guard press.modifiers.isDisjoint(with: [.command, .option, .control]) else { return .ignored }
                switch press.key {
                case .leftArrow: onMove(.left)
                case .rightArrow: onMove(.right)
                case .upArrow: onMove(.up)
                default: onMove(.down)
                }
                return .handled
            }
            .onKeyPress(.return) { onOpen() ? .handled : .ignored }
            .onKeyPress(.escape) { onCancel() ? .handled : .ignored }
            .onAppear { focus.wrappedValue = true }
    }
}
#endif

/// Lifts what is under the pointer, as a finger would.
struct FGHoverLift: ViewModifier {
    var isPressed = false
#if os(macOS)
    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .offset(y: isPressed ? -3 * fgPixel : isHovered && isEnabled ? -2 * fgPixel : 0)
            .brightness(isPressed || isHovered && isEnabled ? 0.06 : 0)
            .onHover { isHovered = $0 }
    }
#else
    func body(content: Content) -> some View {
        content
            .offset(y: isPressed ? -3 * fgPixel : 0)
            .brightness(isPressed ? 0.06 : 0)
    }
#endif
}
