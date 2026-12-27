import PlayerCore
import SwiftUI
import UniformTypeIdentifiers

/// Lets the player import the standard RPG Maker RTPs once; every game that
/// declares one then finds its windowskins, characters and music.
struct IOSRTPSettingsView: View {
    @State private var installed: Set<RTPKind> = []
    @State private var isImporterPresented = false
    @State private var isImporting = false
    @State private var message: String?
    private let library = RTPLibrary.standard

    var body: some View {
        FGPage(title: "Recursos RTP") {
            FGSection(
                footer: "Muchos juegos de RPG Maker usan gráficos y música estándar que no incluyen en su descarga: el RTP. Impórtalo una sola vez y FGplay lo usará en todos los juegos que lo necesiten."
            ) {
                ForEach(RTPKind.allCases) { kind in
                    let isInstalled = installed.contains(kind)
                    HStack(spacing: 10) {
                        FGRowLabel(
                            title: kind.displayName,
                            systemImage: isInstalled ? "checkmark.seal.fill" : "shippingbox.fill",
                            tint: isInstalled ? FG.grass : FG.slate,
                            subtitle: isInstalled ? "Instalado" : "Sin instalar"
                        )
                        Spacer(minLength: 8)
                        if isInstalled {
                            Button("Quitar") { remove(kind) }
                                .fgText()
                                .foregroundStyle(FG.berry)
                                .buttonStyle(FGChipStyle(isSelected: false))
                                .accessibilityLabel("Quitar \(kind.displayName)")
                        }
                    }
                    .padding(.vertical, 10)
                }
            }

            FGSection(
                footer: "Descarga el RTP gratuito desde la web oficial de RPG Maker en un ordenador, descomprímelo y copia la carpeta a Archivos. FGplay reconoce automáticamente si es de XP, VX o VX Ace."
            ) {
                Button {
                    isImporterPresented = true
                } label: {
                    HStack(spacing: 10) {
                        FGRowLabel(
                            title: isImporting ? "Importando…" : "Importar carpeta RTP…",
                            systemImage: "square.and.arrow.down.fill",
                            tint: FG.sky
                        )
                        Spacer(minLength: 8)
                        if isImporting { ProgressView().tint(FG.ink) }
                    }
                    .padding(.vertical, 11)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isImporting)
            }
        }
        .onAppear(perform: refresh)
        .fileImporter(isPresented: $isImporterPresented, allowedContentTypes: [.folder]) { result in
            guard case .success(let url) = result else { return }
            importFolder(url)
        }
        .alert("RTP", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("Aceptar") { message = nil }
        } message: {
            Text(message ?? "")
        }
    }

    private func refresh() {
        installed = Set(library.installed)
    }

    private func remove(_ kind: RTPKind) {
        do {
            try library.remove(kind)
        } catch {
            message = error.localizedDescription
        }
        refresh()
    }

    private func importFolder(_ url: URL) {
        isImporting = true
        let library = self.library
        Task {
            let result: Result<RTPKind, Error> = await Task.detached(priority: .userInitiated) {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                return Result { try library.importRTP(from: url) }
            }.value
            isImporting = false
            switch result {
            case .success(let kind):
                message = "\(kind.displayName) importado. Los juegos que lo usan ya lo encontrarán."
            case .failure(let error):
                message = error.localizedDescription
            }
            refresh()
        }
    }
}
