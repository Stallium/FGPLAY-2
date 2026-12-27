import AppKit
import CompatibilityKit
import PlayerCore
import SwiftUI

/// The library of the FGplay downloaded from the web. The App Store build keeps
/// its own, in the folder macOS gives it, and can only see the other one after
/// the player points at it.
enum MacEarlierLibrary {
    static let title = "Traer mi biblioteca"
    static var isOffered: Bool { AppSandbox.isActive }

    /// `Application Support/FGplay2` in the player's own Library, not in the
    /// folder the sandbox calls home.
    static let folder: URL = {
        let home = getpwuid(getuid()).flatMap { $0.pointee.pw_dir }.map { String(cString: $0) } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home, isDirectory: true)
            .appendingPathComponent("Library/Application Support/\(AppPaths.appFolderName)", isDirectory: true)
    }()

    static var exists: Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent("library.json").path)
    }
}

struct MacEarlierLibraryPage: View {
    @EnvironmentObject private var model: LibraryViewModel
    @State private var copying: String?
    @State private var result: CopiedLibrary?
    @State private var errorMessage: String?
    let onBack: () -> Void

    var body: some View {
        MacHousePage(title: MacEarlierLibrary.title, onBack: onBack) {
            FGSection(
                title: "De un FGplay a otro",
                footer: "Se copian: la otra biblioteca se queda como está. Los juegos que ya tienes aquí no cambian. El tiempo jugado y los nombres que hayas puesto no vienen."
            ) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("El FGplay descargado de la web y el de la App Store guardan sus juegos en sitios distintos. Cierra el otro, pulsa el botón y confirma la carpeta «\(AppPaths.appFolderName)» que te enseño.")
                        .fgText()
                        .fixedSize(horizontal: false, vertical: true)
                    Button(copying == nil ? "Elegir la carpeta…" : "Copiando…", action: choose)
                        .fgText(.body, bold: true)
                        .buttonStyle(FGPixelButtonStyle(face: .sun))
                        .disabled(copying != nil || model.isBusy)
                        .accessibilityIdentifier("earlierLibrary.choose")
                    if let copying {
                        MacFGIndeterminateBar()
                        Text(copying).fgText(.small).lineLimit(1)
                    }
                }
                .padding(.vertical, 8)
            }
            if let errorMessage {
                FGSection(title: "No he podido copiarla", tab: FG.berry) { note(errorMessage) }
            }
            if let result {
                FGSection(title: "Hecho", tab: FG.sky) {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Self.summary(of: result), id: \.self) { note($0) }
                    }
                }
                .accessibilityIdentifier("earlierLibrary.result")
            }
        }
        .accessibilityIdentifier("settings.earlierLibrary.page")
    }

    private func note(_ text: String) -> some View {
        Text(text).fgText().fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
    }

    static func summary(of result: CopiedLibrary) -> [String] {
        var lines: [String] = []
        switch result.added.count {
        case 0 where !result.alreadyHere.isEmpty: lines.append("No había juegos nuevos que copiar: los de esa biblioteca ya están aquí.")
        case 0 where result.linked.isEmpty && result.failed.isEmpty: lines.append("Esa biblioteca no tiene juegos.")
        case 0: lines.append("No había juegos nuevos que copiar.")
        case 1: lines.append("He traído «\(result.added[0])», con sus partidas.")
        default: lines.append("He traído \(result.added.count) juegos, con sus partidas.")
        }
        if !result.linked.isEmpty {
            lines.append("Estos juegos estaban vinculados a su carpeta. Añádelos otra vez y encontrarán sus partidas: \(result.linked.formatted(.list(type: .and).locale(Locale(identifier: "es")))).")
        }
        if !result.failed.isEmpty {
            lines.append("No he podido copiar:\n" + result.failed.joined(separator: "\n"))
        }
        return lines
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.showsHiddenFiles = true
        panel.directoryURL = MacEarlierLibrary.folder
        panel.message = "Confirma la carpeta «\(AppPaths.appFolderName)» para copiar sus juegos y sus partidas."
        panel.prompt = "Copiar"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        copying = "Buscando los juegos…"
        errorMessage = nil
        result = nil
        Task {
            do {
                result = try await model.copyLibrary(from: url) { if copying != nil { copying = $0 } }
            } catch {
                errorMessage = error.localizedDescription
            }
            copying = nil
        }
    }
}
