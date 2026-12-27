import PlayerCore
import SwiftUI

// The menu bar: adding games, searching and the settings, with the shortcuts
// every Mac app has.

/// What the main window can do for the menu bar right now.
struct MacLibraryCommands {
    /// Off while a game or the welcome covers the library.
    var isEnabled: Bool
    var canImport: Bool
    var openedGameID: UUID?
    var add: (GameSourceMode) -> Void
    var search: () -> Void
    var settings: () -> Void
    var gameSettings: (UUID) -> Void

    struct State: Equatable {
        let isEnabled: Bool, canImport: Bool, openedGameID: UUID?
    }

    var state: State { State(isEnabled: isEnabled, canImport: canImport, openedGameID: openedGameID) }
}

/// Where a library window leaves what the menu bar can do with it. The last
/// one that had the keyboard wins.
@MainActor
final class MacLibraryCommandCenter: ObservableObject {
    @Published private(set) var library: MacLibraryCommands?
    private var owner: UUID?

    func publish(_ commands: MacLibraryCommands, from window: UUID) {
        library = commands
        owner = window
    }

    func owns(_ window: UUID) -> Bool { owner == nil || owner == window }

    /// The window closed: its menu entries have nothing to act on.
    func retire(_ window: UUID) {
        guard owner == window else { return }
        library = nil
        owner = nil
    }
}

/// Keeps the menu bar up to date with a library window.
private struct MacLibraryCommandPublisher: ViewModifier {
    @EnvironmentObject private var center: MacLibraryCommandCenter
    @Environment(\.controlActiveState) private var activity
    @State private var id = UUID()
    let commands: MacLibraryCommands

    func body(content: Content) -> some View {
        content
            .onAppear { center.publish(commands, from: id) }
            .onChange(of: commands.state) { _, _ in
                if center.owns(id) { center.publish(commands, from: id) }
            }
            .onChange(of: activity) { _, new in
                if new == .key { center.publish(commands, from: id) }
            }
            .onDisappear { center.retire(id) }
    }
}

extension View {
    func macLibraryCommands(_ commands: MacLibraryCommands) -> some View {
        modifier(MacLibraryCommandPublisher(commands: commands))
    }
}

struct MacLibraryMenuCommands: Commands {
    @ObservedObject var center: MacLibraryCommandCenter

    private var library: MacLibraryCommands? { center.library }
    private var isEnabled: Bool { library?.isEnabled == true }

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Añadir una copia de un juego…") { library?.add(.imported) }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(!isEnabled || library?.canImport != true)
            Button("Vincular la carpeta de un juego…") { library?.add(.external) }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(!isEnabled || library?.canImport != true)
        }
        CommandGroup(replacing: .appSettings) {
            Button("Ajustes…") { library?.settings() }
                .keyboardShortcut(",", modifiers: .command)
                .disabled(!isEnabled)
            Button("Ajustes de este juego…") {
                if let library, let gameID = library.openedGameID { library.gameSettings(gameID) }
            }
            .keyboardShortcut(",", modifiers: [.command, .option])
            .disabled(!isEnabled || library?.openedGameID == nil)
        }
        CommandGroup(after: .textEditing) {
            Button("Buscar un juego") { library?.search() }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(!isEnabled)
        }
    }
}
