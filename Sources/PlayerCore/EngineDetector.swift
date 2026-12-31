import Foundation

public struct RGSSProjectDescriptor: Codable, Hashable, Sendable {
    public let iniURL: URL
    public let logicalExecutableName: String
    public let libraryName: String
    public let scriptsRelativePath: String
    public let encryptedArchiveURL: URL?
    public let encryptedArchiveVersion: Int?

    public init(
        iniURL: URL,
        logicalExecutableName: String,
        libraryName: String,
        scriptsRelativePath: String,
        encryptedArchiveURL: URL?,
        encryptedArchiveVersion: Int?
    ) {
        self.iniURL = iniURL
        self.logicalExecutableName = logicalExecutableName
        self.libraryName = libraryName
        self.scriptsRelativePath = scriptsRelativePath
        self.encryptedArchiveURL = encryptedArchiveURL
        self.encryptedArchiveVersion = encryptedArchiveVersion
    }
}

public struct DetectedGame: Sendable {
    public let title: String
    public let engine: EngineKind
    public let runtimeKind: RuntimeKind
    public let rootURL: URL
    public let entrypointURL: URL?
    public let version: String?
    public let iconURL: URL?
    public let pokemonEssentialsLikely: Bool
    public let bundledRubyVersion: String?
    public let bundledRubyLibraryURL: URL?
    public let recommendedRubyVersion: RGSSRubyVersion?
    public let runtimeRecommendationReason: String?
    public let projectDescriptor: RGSSProjectDescriptor?

    public init(
        title: String,
        engine: EngineKind,
        runtimeKind: RuntimeKind,
        rootURL: URL,
        entrypointURL: URL?,
        version: String?,
        iconURL: URL?,
        pokemonEssentialsLikely: Bool,
        bundledRubyVersion: String?,
        bundledRubyLibraryURL: URL?,
        recommendedRubyVersion: RGSSRubyVersion?,
        runtimeRecommendationReason: String?,
        projectDescriptor: RGSSProjectDescriptor? = nil
    ) {
        self.title = title
        self.engine = engine
        self.runtimeKind = runtimeKind
        self.rootURL = rootURL
        self.entrypointURL = entrypointURL
        self.version = version
        self.iconURL = iconURL
        self.pokemonEssentialsLikely = pokemonEssentialsLikely
        self.bundledRubyVersion = bundledRubyVersion
        self.bundledRubyLibraryURL = bundledRubyLibraryURL
        self.recommendedRubyVersion = recommendedRubyVersion
        self.runtimeRecommendationReason = runtimeRecommendationReason
        self.projectDescriptor = projectDescriptor
    }
}

public enum EngineDetector {
    /// Finds one project inside distribution wrapper folders. The strict
    /// detector remains unchanged for callers that already own a game root.
    /// Never move payloads, follow links, or pick one of several games silently.
    public static func detectGame(in folderURL: URL) throws -> DetectedGame {
        let root = folderURL.standardizedFileURL
        var queue: [(URL, Int)] = [(root, 0)]
        var candidates: [DetectedGame] = []
        var firstFailure: Error?
        var consoleGame: ConsoleGameFile?
        var inspected = 0
        let resourceDirectories: Set<String> = [
            "audio", "graphics", "data", "fonts", "pbs", "saves", "savedata",
            "gamedata", "node_modules", "ruby", "__macosx"
        ]
        while !queue.isEmpty {
            try Task.checkCancellation()
            let (directory, depth) = queue.removeFirst()
            let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else {
                if depth == 0 { throw detectionError("Selecciona una carpeta real del juego, no un enlace.") }
                continue
            }
            inspected += 1
            guard inspected <= 64 else {
                throw detectionError("Hay demasiadas carpetas para localizar un único juego. Selecciona su carpeta concreta.")
            }
            do {
                let game = try detectGame(at: directory)
                if depth == 0 { return game }
                candidates.append(game)
                continue
            } catch {
                let failure = error as NSError
                guard failure.domain == "EngineDetector", failure.code == 1 else { throw error }
                if depth == 0 { firstFailure = error }
            }
            guard depth < 4 else { continue }
            let children = try FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            ).sorted { $0.lastPathComponent < $1.lastPathComponent }
            for child in children {
                guard !resourceDirectories.contains(child.lastPathComponent.lowercased()),
                      !child.lastPathComponent.lowercased().hasPrefix("ruby library ") else { continue }
                let attributes = try child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                if attributes.isDirectory == true, attributes.isSymbolicLink != true {
                    queue.append((child, depth + 1))
                } else if consoleGame == nil, attributes.isDirectory != true {
                    consoleGame = ConsoleGameFile(name: child.lastPathComponent)
                }
            }
        }
        guard candidates.count <= 1 else {
            throw detectionError("La carpeta contiene varios juegos compatibles. Selecciona la carpeta del juego que quieres importar.")
        }
        if let game = candidates.first { return game }
        if let consoleGame { throw detectionError(consoleGame.explanation(inside: true)) }
        throw firstFailure ?? detectionError("No se ha encontrado un juego compatible dentro de esta carpeta.")
    }

    /// iOS app containers are case-sensitive while RPG Maker games come from
    /// Windows, where `data/scripts.rxdata` and `Data/Scripts.rxdata` are the
    /// same file. Resolves a relative path one component at a time.
    public static func resolveCaseInsensitively(_ relativePath: String, in rootURL: URL) -> URL? {
        var current = rootURL
        for component in relativePath.split(separator: "/") where !component.isEmpty {
            let wanted = String(component)
            let exact = current.appendingPathComponent(wanted)
            if FileManager.default.fileExists(atPath: exact.path(percentEncoded: false)) {
                current = exact
                continue
            }
            guard let entries = try? FileManager.default.contentsOfDirectory(atPath: current.path(percentEncoded: false)),
                  let match = entries.first(where: { $0.caseInsensitiveCompare(wanted) == .orderedSame }) else {
                return nil
            }
            current = current.appendingPathComponent(match)
        }
        return current
    }

    private static func detectionError(_ message: String) -> NSError {
        NSError(domain: "EngineDetector", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    public static func detectGame(at rootURL: URL) throws -> DetectedGame {
        let fileManager = FileManager.default
        let fileExists = { (path: String) in
            fileManager.fileExists(atPath: rootURL.appendingPathComponent(path).path(percentEncoded: false))
                || resolveCaseInsensitively(path, in: rootURL) != nil
        }

        let title = rootURL.deletingPathExtension().lastPathComponent
        let lowercasedTitle = title.lowercased()
        let hasPokemonInTitle = lowercasedTitle.contains("pokemon")

        if let descriptor = detectRGSSProjectDescriptor(at: rootURL),
           let engine = engineKind(forLibrary: descriptor.libraryName) {
            return makeRGSSGame(
                title: descriptorTitle(descriptor, fallback: title),
                engine: engine,
                rootURL: rootURL,
                runtimeHints: try detectRuntimeHints(at: rootURL),
                hasPokemonInTitle: hasPokemonInTitle,
                fileExists: fileExists,
                projectDescriptor: descriptor
            )
        }

        if fileExists("js/rmmz_core.js") {
            return DetectedGame(
                title: title,
                engine: .rmmz,
                runtimeKind: .html,
                rootURL: rootURL,
                entrypointURL: rootURL.appendingPathComponent("index.html"),
                version: try readVersionFromPackageJSON(at: rootURL),
                iconURL: firstExistingURL(in: rootURL, candidates: ["icon/icon.png", "icon.png"]),
                pokemonEssentialsLikely: hasPokemonInTitle,
                bundledRubyVersion: nil,
                bundledRubyLibraryURL: nil,
                recommendedRubyVersion: nil,
                runtimeRecommendationReason: nil
            )
        }

        if fileExists("js/rpg_core.js") {
            return DetectedGame(
                title: title,
                engine: .rmmv,
                runtimeKind: .html,
                rootURL: rootURL,
                entrypointURL: rootURL.appendingPathComponent("index.html"),
                version: try readVersionFromPackageJSON(at: rootURL),
                iconURL: firstExistingURL(in: rootURL, candidates: ["icon/icon.png", "icon.png"]),
                pokemonEssentialsLikely: hasPokemonInTitle,
                bundledRubyVersion: nil,
                bundledRubyLibraryURL: nil,
                recommendedRubyVersion: nil,
                runtimeRecommendationReason: nil
            )
        }

        if fileExists("Data/Scripts.rvdata2") || fileExists("Game.rvproj2") {
            return makeRGSSGame(
                title: title,
                engine: .rgssVXAce,
                rootURL: rootURL,
                runtimeHints: try detectRuntimeHints(at: rootURL),
                hasPokemonInTitle: hasPokemonInTitle,
                fileExists: fileExists
            )
        }

        if fileExists("Data/Scripts.rvdata") || fileExists("Game.rvproj") {
            return makeRGSSGame(
                title: title,
                engine: .rgssVX,
                rootURL: rootURL,
                runtimeHints: try detectRuntimeHints(at: rootURL),
                hasPokemonInTitle: hasPokemonInTitle,
                fileExists: fileExists
            )
        }

        if fileExists("Data/Scripts.rxdata") || fileExists("Game.rxproj") {
            return makeRGSSGame(
                title: title,
                engine: .rgssXP,
                rootURL: rootURL,
                runtimeHints: try detectRuntimeHints(at: rootURL),
                hasPokemonInTitle: hasPokemonInTitle,
                fileExists: fileExists
            )
        }

        if let executable = GameMakerExecutable.playableExecutable(in: rootURL) {
            return DetectedGame(
                title: title,
                engine: .gameMaker8,
                runtimeKind: .gm8,
                rootURL: rootURL,
                entrypointURL: executable,
                version: nil,
                iconURL: nil,
                pokemonEssentialsLikely: false,
                bundledRubyVersion: nil,
                bundledRubyLibraryURL: nil,
                recommendedRubyVersion: nil,
                runtimeRecommendationReason: nil
            )
        }

        throw detectionError(unsupportedProjectDescription(at: rootURL))
    }

    private static func unsupportedProjectDescription(at root: URL) -> String {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        var windowsExecutable = false
        for executable in entries.filter({ $0.pathExtension.lowercased() == "exe" })
            .sorted(by: { $0.lastPathComponent < $1.lastPathComponent }).prefix(8) {
            guard let kind = windowsExecutableKind(executable) else { continue }
            windowsExecutable = true
            if kind == "GameMaker" {
                return "Este juego usa una versión de GameMaker que este reproductor todavía no admite. FGplay juega juegos de GameMaker 8.0; este ejecutable es de otra versión y la preparación automática no puede convertirlo."
            }
        }
        if windowsExecutable {
            return "Hay un ejecutable de Windows, pero no se encuentran los datos de un RPG Maker compatible en \(root.lastPathComponent). Comprueba que la carpeta esté completamente extraída. Esta app no ejecuta archivos .exe de otros motores."
        }
        return "No se ha detectado un juego compatible de RPG Maker en \(root.lastPathComponent)."
    }

    /// Read a bounded PE header/resource section, without loading or executing
    /// Windows code. A filename or MZ prefix alone never identifies an engine.
    private static func windowsExecutableKind(_ url: URL) -> String? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size >= 64,
              let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        func read(_ offset: Int, _ length: Int) -> Data? {
            guard offset >= 0, length >= 0, length <= 2_097_152, offset <= size, length <= size - offset,
                  (try? file.seek(toOffset: UInt64(offset))) != nil,
                  let data = try? file.read(upToCount: length), data.count == length else { return nil }
            return data
        }
        func number(_ data: Data, _ offset: Int, _ bytes: Int) -> Int {
            data[offset..<(offset + bytes)].enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
        }
        guard let dos = read(0, 64), dos.starts(with: [0x4d, 0x5a]) else { return nil }
        let peOffset = number(dos, 60, 4)
        guard peOffset <= 1_048_576, let pe = read(peOffset, 24),
              pe.starts(with: [0x50, 0x45, 0, 0]) else { return nil }
        let sectionCount = number(pe, 6, 2)
        let optionalSize = number(pe, 20, 2)
        guard sectionCount > 0, sectionCount <= 96, optionalSize >= 2, optionalSize <= 4096,
              let magic = read(peOffset + 24, 2), [0x10b, 0x20b].contains(number(magic, 0, 2)),
              let sections = read(peOffset + 24 + optionalSize, sectionCount * 40) else { return nil }
        for index in 0..<sectionCount {
            let start = index * 40
            guard sections[start..<(start + 8)].starts(with: Array(".rsrc\0".utf8)) else { continue }
            let length = number(sections, start + 16, 4)
            let offset = number(sections, start + 20, 4)
            if let resources = read(offset, length),
               resources.range(of: Data("Game Maker".utf8)) != nil,
               resources.range(of: Data("TRunnerForm".utf8)) != nil {
                return "GameMaker"
            }
            break
        }
        return "Windows"
    }

    private static func makeRGSSGame(
        title: String,
        engine: EngineKind,
        rootURL: URL,
        runtimeHints: RuntimeHints,
        hasPokemonInTitle: Bool,
        fileExists: (String) -> Bool,
        projectDescriptor: RGSSProjectDescriptor? = nil
    ) -> DetectedGame {
        DetectedGame(
            title: title,
            engine: engine,
            runtimeKind: .rgss,
            rootURL: rootURL,
            entrypointURL: nil,
            version: nil,
            iconURL: nil,
            pokemonEssentialsLikely: isPokemonEssentialsLikely(
                engine: engine,
                hasPokemonInTitle: hasPokemonInTitle,
                fileExists: fileExists
            ),
            bundledRubyVersion: runtimeHints.bundledRubyVersion,
            bundledRubyLibraryURL: runtimeHints.bundledRubyLibraryURL,
            recommendedRubyVersion: runtimeHints.recommendedRubyVersion,
            runtimeRecommendationReason: runtimeHints.runtimeRecommendationReason,
            projectDescriptor: projectDescriptor
        )
    }

    private static func detectRGSSProjectDescriptor(at rootURL: URL) -> RGSSProjectDescriptor? {
        let fileManager = FileManager.default
        guard let directoryEntries = try? fileManager.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        let iniURLs = directoryEntries.filter { $0.pathExtension.caseInsensitiveCompare("ini") == .orderedSame }
            .sorted { lhs, rhs in
                let lhsGame = lhs.lastPathComponent.caseInsensitiveCompare("Game.ini") == .orderedSame
                let rhsGame = rhs.lastPathComponent.caseInsensitiveCompare("Game.ini") == .orderedSame
                return lhsGame == rhsGame ? lhs.lastPathComponent < rhs.lastPathComponent : lhsGame
            }
        for iniURL in iniURLs {
            guard let data = try? Data(contentsOf: iniURL), data.count <= 1_048_576,
                  let iniContents = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) else {
                continue
            }
            let values = parseGameINI(iniContents)
            guard let library = values["library"], engineKind(forLibrary: library) != nil else { continue }
            let scriptsPath = normalizeRelativePath(values["scripts"] ?? "Data/Scripts.rxdata")
            guard !scriptsPath.isEmpty, !scriptsPath.hasPrefix("/"), !scriptsPath.contains("../") else { continue }
            let scriptsURL = rootURL.appendingPathComponent(scriptsPath, isDirectory: false)
            let logicalName = iniURL.deletingPathExtension().lastPathComponent

            var archiveURL: URL?
            var archiveVersion: Int?
            if !fileManager.fileExists(atPath: scriptsURL.path(percentEncoded: false)),
               resolveCaseInsensitively(scriptsPath, in: rootURL) == nil {
                let isArchive = { (url: URL) in
                    RGSSArchiveReader.fileExtensions.contains(url.pathExtension.lowercased())
                }
                let preferred = directoryEntries.first {
                    isArchive($0) &&
                        $0.deletingPathExtension().lastPathComponent.caseInsensitiveCompare(logicalName) == .orderedSame
                }
                let archives = [preferred].compactMap { $0 } + directoryEntries.filter {
                    isArchive($0) && $0 != preferred
                }
                for candidate in archives {
                    if let version = validateRGSSArchive(candidate, requiredEntry: scriptsPath) {
                        archiveURL = candidate
                        archiveVersion = version
                        break
                    }
                }
                guard archiveURL != nil else { continue }
            }
            return RGSSProjectDescriptor(
                iniURL: iniURL,
                logicalExecutableName: logicalName,
                libraryName: library,
                scriptsRelativePath: scriptsPath,
                encryptedArchiveURL: archiveURL,
                encryptedArchiveVersion: archiveVersion
            )
        }
        return nil
    }

    static func parseGameINI(_ contents: String) -> [String: String] {
        var inGameSection = false
        var result: [String: String] = [:]
        for rawLine in contents.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix(";") && !line.hasPrefix("#") else { continue }
            if line.hasPrefix("[") && line.hasSuffix("]") {
                inGameSection = line.dropFirst().dropLast().caseInsensitiveCompare("Game") == .orderedSame
                continue
            }
            guard inGameSection, let separator = line.firstIndex(of: "=") else { continue }
            let key = line[..<separator].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespacesAndNewlines)
            result[key] = value
        }
        return result
    }

    private static func descriptorTitle(_ descriptor: RGSSProjectDescriptor, fallback: String) -> String {
        guard let data = try? Data(contentsOf: descriptor.iniURL),
              let contents = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) else {
            return fallback
        }
        return parseGameINI(contents)["title"] ?? fallback
    }

    private static func normalizeRelativePath(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "/")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private static func engineKind(forLibrary library: String) -> EngineKind? {
        let normalized = library.lowercased()
        if normalized.contains("rgss1") { return .rgssXP }
        if normalized.contains("rgss2") { return .rgssVX }
        if normalized.contains("rgss3") { return .rgssVXAce }
        return nil
    }

    /// Validates the archive structure before accepting encrypted projects:
    /// `.rgssad`/`.rgss2a` (version 1) and `.rgss3a` (version 3) must index
    /// completely and contain the scripts entry. A filename alone is never
    /// treated as proof of compatibility.
    private static func validateRGSSArchive(_ url: URL, requiredEntry: String) -> Int? {
        guard let reader = try? RGSSArchiveReader(url: url),
              reader.entry(named: requiredEntry) != nil else { return nil }
        return reader.version
    }

    private static func isPokemonEssentialsLikely(
        engine: EngineKind,
        hasPokemonInTitle: Bool,
        fileExists: (String) -> Bool
    ) -> Bool {
        guard engine == .rgssXP || engine == .rgssVX || engine == .rgssVXAce else {
            return hasPokemonInTitle
        }
        if fileExists("PBS") {
            return true
        }
        if engine == .rgssVXAce, fileExists("Data/PokemonForms.rxdata") {
            return true
        }
        return hasPokemonInTitle
    }

    private static func firstExistingURL(in rootURL: URL, candidates: [String]) -> URL? {
        let fileManager = FileManager.default
        return candidates
            .map { rootURL.appendingPathComponent($0) }
            .first(where: { fileManager.fileExists(atPath: $0.path(percentEncoded: false)) })
    }

    private static func readVersionFromPackageJSON(at rootURL: URL) throws -> String? {
        let url = rootURL.appendingPathComponent("package.json")
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            return nil
        }
        let data = try Data(contentsOf: url)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return json?["version"] as? String
    }

    private struct RuntimeHints {
        let bundledRubyVersion: String?
        let bundledRubyLibraryURL: URL?
        let recommendedRubyVersion: RGSSRubyVersion?
        let runtimeRecommendationReason: String?
    }

    private static func detectRuntimeHints(at rootURL: URL) throws -> RuntimeHints {
        let fileManager = FileManager.default
        guard let contents = try? fileManager.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return RuntimeHints(
                bundledRubyVersion: nil,
                bundledRubyLibraryURL: nil,
                recommendedRubyVersion: nil,
                runtimeRecommendationReason: nil
            )
        }

        let rubyDirectories = contents.filter { candidate in
            candidate.hasDirectoryPath && candidate.lastPathComponent.lowercased().hasPrefix("ruby library ")
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        let directoryHints = rubyDirectories.compactMap { url -> (url: URL, version: String, dialect: RGSSRubyVersion)? in
            guard let version = parseBundledRubyVersion(from: url),
                  let dialect = recommendedRubyVersion(forBundledVersion: version) else { return nil }
            return (url, version, dialect)
        }

        let dllHints = contents.sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { candidate -> (url: URL, version: String, dialect: RGSSRubyVersion)? in
            guard !candidate.hasDirectoryPath,
                  candidate.pathExtension.lowercased() == "dll",
                  let version = parseRubyABIVersion(fromDLLName: candidate.lastPathComponent),
                  let dialect = recommendedRubyVersion(forBundledVersion: version)
            else { return nil }
            return (candidate, version, dialect)
        }

        // Compare execution dialects, not patch versions: Ruby 3.0/3.1/3.3
        // all use the existing modern recipe. A conflict must throw rather than
        // return nil, which callers interpret as the classic XP Ruby 1.8 default.
        let supportedHints = directoryHints + dllHints
        guard Set(supportedHints.map { $0.dialect.rawValue }).count <= 1 else {
            let names = supportedHints.map { $0.url.lastPathComponent }
            throw NSError(
                domain: "EngineDetector",
                code: 2,
                userInfo: [
                    NSLocalizedDescriptionKey: "Esta carpeta mezcla archivos de versiones del juego incompatibles entre sí. Importa una copia limpia del juego.",
                    "conflictingRubyHints": names
                ]
            )
        }

        // Preserve directory precedence only after all supported hints agree.
        if let hint = directoryHints.first {
            return RuntimeHints(
                bundledRubyVersion: hint.version,
                bundledRubyLibraryURL: hint.url,
                recommendedRubyVersion: hint.dialect,
                runtimeRecommendationReason: "Se ha detectado \(hint.url.lastPathComponent) en la raíz del juego."
            )
        }

        if let hint = dllHints.first {
            return RuntimeHints(
                bundledRubyVersion: hint.version,
                bundledRubyLibraryURL: rootURL,
                recommendedRubyVersion: hint.dialect,
                runtimeRecommendationReason: "Se ha detectado \(hint.url.lastPathComponent) (Ruby \(hint.version))."
            )
        }

        let bundledRubyDirectory = rubyDirectories.first
        return RuntimeHints(
            bundledRubyVersion: bundledRubyDirectory.flatMap(parseBundledRubyVersion(from:)),
            bundledRubyLibraryURL: bundledRubyDirectory,
            recommendedRubyVersion: nil,
            runtimeRecommendationReason: nil
        )
    }

    private static func parseBundledRubyVersion(from url: URL) -> String? {
        let prefix = "ruby library "
        let folderName = url.lastPathComponent
        let lowercased = folderName.lowercased()
        guard lowercased.hasPrefix(prefix) else {
            return nil
        }
        let start = folderName.index(folderName.startIndex, offsetBy: prefix.count)
        let version = folderName[start...].trimmingCharacters(in: .whitespacesAndNewlines)
        return version.isEmpty ? nil : version
    }

    /// Windows Ruby distributions encode the ABI as rubyXYZ.dll, where XYZ
    /// represents major/minor/patch (ruby300 = 3.0.0, ruby310 = 3.1.0). Only a
    /// well-formed DLL token is accepted; a filename merely containing the
    /// word "ruby" is not a runtime proof.
    private static func parseRubyABIVersion(fromDLLName filename: String) -> String? {
        let stem = URL(fileURLWithPath: filename).deletingPathExtension().lastPathComponent.lowercased()
        guard let range = stem.range(of: #"(?:^|[-_])ruby([1-9])([0-9])([0-9])$"#, options: .regularExpression) else {
            return nil
        }
        let token = stem[range]
        guard let digitsRange = token.range(of: #"[1-9][0-9]{2}$"#, options: .regularExpression) else {
            return nil
        }
        let digits = token[digitsRange]
        guard digits.count == 3 else { return nil }
        let values = digits.compactMap { Int(String($0)) }
        guard values.count == 3, values[0] >= 2 || (values[0] == 1 && values[1] >= 8) else { return nil }
        return values[2] == 0
            ? "\(values[0]).\(values[1])"
            : "\(values[0]).\(values[1]).\(values[2])"
    }

    private static func recommendedRubyVersion(forBundledVersion version: String) -> RGSSRubyVersion? {
        let components = version.split(separator: ".")
        guard let major = components.first.flatMap({ Int($0) }) else { return nil }
        if major >= 2 { return .ruby30 }
        guard major == 1, components.count >= 2,
              let minor = Int(components[1]) else { return nil }
        switch minor {
        case 8: return .ruby18
        case 9: return .ruby19
        default: return nil
        }
    }
}
