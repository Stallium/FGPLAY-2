import CompatibilityKit
import PlayerCore
import SwiftUI

/// Lets the player import the standard RPG Maker RTPs once; every game that
/// declares one then finds its windowskins, characters and music. The same
/// page as "Recursos RTP" on iPhone and iPad.
struct MacRTPSettingsView: View {
    @State private var installed: Set<RTPKind> = []
    @State private var isImporterPresented = false
    @State private var isImporting = false
    @State private var message: String?
    private let library: RTPLibrary?
    private let onBack: (() -> Void)?

    init(library: RTPLibrary? = (try? AppPaths())?.rtpLibrary, onBack: (() -> Void)? = nil) {
        self.library = library
        self.onBack = onBack
    }

    var body: some View {
        MacHousePage(title: "Recursos RTP", onBack: onBack) {
            FGSection(
                title: "Lo que tienes",
                footer: "Muchos juegos de RPG Maker usan gráficos y música estándar que no incluyen en su descarga: el RTP. Impórtalo una sola vez y FGplay lo usará en todos los juegos que lo necesiten."
            ) {
                ForEach(RTPKind.allCases) { kind in
                    row(for: kind)
                }
            }
            FGSection(
                title: "Traer uno",
                footer: "Descarga el RTP gratuito desde la web oficial de RPG Maker, descomprímelo y elige su carpeta. FGplay reconoce si es de XP, VX o VX Ace.",
                tab: FG.sky
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    Button(isImporting ? "Importando…" : "Importar carpeta RTP…") { isImporterPresented = true }
                        .fgText(.body, bold: true)
                        .buttonStyle(FGPixelButtonStyle(face: .sun))
                        .disabled(isImporting || library == nil)
                    if isImporting { MacFGIndeterminateBar() }
                }
                .padding(.vertical, 8)
            }
        }
        .onAppear(perform: refresh)
        .fileImporter(isPresented: $isImporterPresented, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url): importFolder(url)
            case .failure(let error): message = error.localizedDescription
            }
        }
        .alert("RTP", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("Aceptar") { message = nil }
        } message: {
            Text(message ?? "")
        }
    }

    private func row(for kind: RTPKind) -> some View {
        let isInstalled = installed.contains(kind)
        return HStack(spacing: 10) {
            FGRowLabel(
                title: kind.displayName, systemImage: isInstalled ? "checkmark.seal.fill" : "shippingbox.fill",
                subtitle: isInstalled ? "Instalado" : "Sin instalar"
            )
            Spacer(minLength: 8)
            if isInstalled {
                Button("Quitar", role: .destructive) { remove(kind) }
                    .fgText()
                    .buttonStyle(FGChipStyle(isSelected: false))
                    .accessibilityLabel("Quitar \(kind.displayName)")
            }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
    }

    private func refresh() {
        installed = Set(library?.installed ?? [])
    }

    private func remove(_ kind: RTPKind) {
        do {
            try library?.remove(kind)
        } catch {
            message = error.localizedDescription
        }
        refresh()
    }

    private func importFolder(_ url: URL) {
        guard let library else { return }
        isImporting = true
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
