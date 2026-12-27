import SwiftUI

/// The "appropriate legal notices" the GPL v3 asks an interactive program to
/// show: who holds the copyright, that there is no warranty, that the program
/// may be shared under the license, and how to read it. Shared by the iPhone,
/// iPad and Mac apps.
enum FGLegalNotice {
    static let copyright = "Copyright © 2026 Álvaro D. y los autores de FGplay."
    static let freeSoftware = "FGplay es software libre: puedes redistribuirlo y modificarlo bajo los términos de la Licencia Pública General de GNU publicada por la Free Software Foundation, versión 3 o, a tu elección, cualquier versión posterior."
    static let noWarranty = "FGplay se distribuye con la esperanza de que sea útil, pero SIN NINGUNA GARANTÍA, ni siquiera la garantía implícita de COMERCIABILIDAD o IDONEIDAD PARA UN PROPÓSITO PARTICULAR. Consulta la licencia para más detalles."
    static let thirdParty = "Incluye software de terceros, como mkxp-z, Ruby, SDL, FluidSynth y libarchive, cada uno con su propia licencia. La música y los sonidos se han creado con ElevenLabs."
    static let notAffiliated = "FGplay no está afiliado, patrocinado ni aprobado por los titulares de RPG Maker, GameMaker ni Pokémon. Esas marcas pertenecen a sus dueños y aquí solo describen compatibilidad."
    /// Repository with the complete source code (the GPL requires offering it
    /// to everyone who receives the app).
    static let sourceCodeURL: URL? = URL(string: "https://github.com/Stallium/FGPLAY-2")
    /// Where the complete corresponding source is, as the GPL asks.
    static let sourceCodeNote = "El código fuente completo de FGplay y de sus dos motores está en GitHub, bajo la licencia GPL v3."
    static let communityURL: URL? = URL(string: "https://x.com/FGplay_2")

    static let licenseFileName = "FGplay-GPL-3.0.txt"
    static let noticesFileName = "THIRD_PARTY_NOTICES.md"
    static let engineLibrariesFileName = "Engine-Libraries.txt"

    /// iOS keeps license texts in Assets.bundle/Licenses; the Mac app keeps
    /// them in Contents/Resources/Licenses.
    static func bundledText(named name: String, in bundle: Bundle = .main) -> String? {
        guard let resources = bundle.resourceURL else { return nil }
        for folder in ["Assets.bundle/Licenses", "Licenses"] {
            let url = resources.appendingPathComponent(folder).appendingPathComponent(name)
            if let text = try? String(contentsOf: url, encoding: .utf8) { return text }
        }
        return nil
    }
}

/// Shows one of the license texts shipped inside the app.
struct FGBundledTextView: View {
    let title: String
    let fileName: String

    var body: some View {
        ScrollView {
            Text(FGLegalNotice.bundledText(named: fileName)
                 ?? "Este texto no está incluido en esta compilación. Lo encontrarás en el repositorio de FGplay (\(fileName)).")
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(FG.ink)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
        }
        // A long text reads best on plain paper.
        .background { FG.paper.ignoresSafeArea() }
        .environment(\.colorScheme, .light)
        .navigationTitle(title)
    }
}
