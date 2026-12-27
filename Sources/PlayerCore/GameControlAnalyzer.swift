import Foundation

/// The touch buttons a game needs, read from its own code: the actions its
/// controls script defines (and what it calls them), which keyboard key
/// reaches each one and what it does while playing (run, menu, registered
/// item…). FGplay lays the buttons out from this plan: confirm in the middle,
/// the ones used while playing around it, the rest above.
public struct GameControlPlan: Codable, Hashable, Sendable {
    public static let rulesRevision = 4

    public enum Role: String, Codable, Hashable, Sendable {
        case confirm, cancel, run, menu, item, speed
    }

    public enum Slot: String, Codable, Hashable, Sendable {
        /// The large confirm button.
        case center
        /// Around the confirm button: what the game uses while playing.
        case ring
        /// Above the cluster: real controls used in menus or rarely.
        case extra
    }

    public struct Button: Codable, Hashable, Sendable, Identifiable {
        /// Stable identity of the game input: `rgss:C`, `key:m`, `gm8:90`…
        public var id: String
        public var key: GameKeyboardKey
        public var label: String
        public var role: Role?
        public var slot: Slot
        /// Weighted references found in the game (0 for buttons kept from a
        /// hand-written profile without evidence in the code).
        public var uses: Int
        /// The action's name in the game's own controls screen ("Correr/Acción").
        public var gameName: String?

        public init(id: String, key: GameKeyboardKey, label: String, role: Role?, slot: Slot, uses: Int,
                    gameName: String? = nil) {
            self.id = id
            self.key = key
            self.label = label
            self.role = role
            self.slot = slot
            self.uses = uses
            self.gameName = gameName
        }
    }

    public enum Source: String, Codable, Hashable, Sendable {
        /// RPG Maker scripts and events were read.
        case scripts
        /// A GameMaker executable's events and code were read.
        case gameMaker
        /// Nothing readable: engine defaults.
        case defaults
    }

    public var rulesRevision: Int
    public var source: Source
    public var buttons: [Button]
    /// The game reads a mouse or pointer; touching the image already works.
    public var usesMouse: Bool
    public var scriptSectionCount: Int
    public var eventFileCount: Int
    /// The script that defines the game's controls (its controls screen, or
    /// its key table when it has no screen).
    public var controlsScript: String?
    /// Size and date of the files the plan was read from; a different value
    /// means the game changed and must be read again.
    public var sourceSignature: String?

    public init(rulesRevision: Int = GameControlPlan.rulesRevision, source: Source, buttons: [Button],
                usesMouse: Bool = false, scriptSectionCount: Int = 0, eventFileCount: Int = 0,
                controlsScript: String? = nil) {
        self.rulesRevision = rulesRevision
        self.source = source
        self.buttons = buttons
        self.usesMouse = usesMouse
        self.scriptSectionCount = scriptSectionCount
        self.eventFileCount = eventFileCount
        self.controlsScript = controlsScript
    }

    public var center: Button? { buttons.first { $0.slot == .center } }
    public var ring: [Button] { buttons.filter { $0.slot == .ring } }
    public var extras: [Button] { buttons.filter { $0.slot == .extra } }

    /// Adds keys a hand-written profile requires and the code did not show.
    public func including(_ required: [(key: GameKeyboardKey, label: String)]) -> GameControlPlan {
        var value = self
        for item in required where !value.buttons.contains(where: { $0.key == item.key }) {
            value.buttons.append(Button(id: "key:\(item.key.rawValue)", key: item.key, label: item.label,
                                        role: nil, slot: .extra, uses: 0))
        }
        return value
    }
}

public enum GameControlAnalyzer {
    public struct Limits: Sendable {
        /// Some games merge every script into one section (5 MB in Cuerpo de
        /// Cristal): it is read whole.
        public var scripts: RGSSScriptArchiveReader.Limits = {
            var limits = RGSSScriptArchiveReader.Limits()
            limits.maximumSectionSourceBytes = 16 * 1_048_576
            return limits
        }()
        public var maximumLooseScriptFiles = 4_000
        public var maximumEventFiles = 2_000
        public var maximumEventBytes = 96 * 1_048_576
        public var maximumRingButtons = 5
        public var maximumExtraButtons = 9
        public init() {}
    }

    // MARK: - RPG Maker

    /// Files whose change means the game's controls must be read again.
    public static func sourceFiles(for detected: DetectedGame) -> [URL] {
        var files: [URL] = []
        switch GameAutoProfiler.scriptsLocation(for: detected) {
        case .file(let url): files.append(url)
        case .archive(let url, _): files.append(url)
        case .none: break
        }
        let root = detected.rootURL
        for relative in ["Data/PluginScripts.rxdata", "Data/Scripts", "Data"] {
            if let url = EngineDetector.resolveCaseInsensitively(relative, in: root) { files.append(url) }
        }
        return files
    }

    /// Reads an RPG Maker game's scripts (archive, plugins and loose `.rb`
    /// files) and its map and common events. Bounded; never throws.
    public static func analyze(_ detected: DetectedGame, limits: Limits = .init()) -> GameControlPlan {
        let root = detected.rootURL
        let location = GameAutoProfiler.scriptsLocation(for: detected)
        var autoLimits = GameAutoProfiler.Limits()
        autoLimits.scripts = limits.scripts
        let archive = GameAutoProfiler.readScripts(location, limits: autoLimits)
        let plugins = (try? RGSSScriptArchiveReader.readPluginScripts(
            contentsOf: root.appendingPathComponent("Data/PluginScripts.rxdata"),
            limits: limits.scripts)) ?? []
        let loose = readLooseRubyFiles(root: root, limits: limits)
        var scanner = RGSSInputUsageScanner(isRGSS1: detected.engine == .rgssXP)
        scanner.scan(sections: (archive?.sections ?? []) + plugins + loose)
        let events = RGSSEventInputScanner.scan(detected: detected, limits: limits)
        for (button, count) in events.buttonChecks { scanner.recordEventCheck(button, count: count) }
        for script in events.scripts { scanner.scanEventScript(script) }
        for message in events.messages { scanner.scanEventMessage(message) }
        return makePlan(from: scanner.usage, scriptSectionCount: scanner.sectionCount,
                        eventFileCount: events.fileCount, limits: limits)
    }

    /// Scans source text directly (tests and loose scripts).
    public static func analyze(sections: [RGSSScriptSection], isRGSS1: Bool = true,
                               limits: Limits = .init()) -> GameControlPlan {
        var scanner = RGSSInputUsageScanner(isRGSS1: isRGSS1)
        scanner.scan(sections: sections)
        return makePlan(from: scanner.usage, scriptSectionCount: scanner.sectionCount, eventFileCount: 0,
                        limits: limits)
    }

    /// Engine defaults when nothing can be read: confirm, cancel and run.
    public static func defaultRGSSPlan() -> GameControlPlan {
        GameControlPlan(source: .defaults, buttons: [
            .init(id: "rgss:C", key: .enter, label: "OK", role: .confirm, slot: .center, uses: 0),
            .init(id: "rgss:B", key: .escape, label: "Atrás", role: .cancel, slot: .ring, uses: 0),
            .init(id: "rgss:A", key: .leftShift, label: "Correr", role: .run, slot: .ring, uses: 0)
        ])
    }

    /// Essentials and RPG Maker `.rb` files kept outside the script archive
    /// (`Data/Scripts/**`, plugin folders). Bundled Ruby libraries and the
    /// editor's own scripts are skipped.
    static func readLooseRubyFiles(root: URL, limits: Limits) -> [RGSSScriptSection] {
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var files: [URL] = []
        for case let url as URL in enumerator {
            let name = url.lastPathComponent.lowercased()
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                if name.contains("ruby") || name == "lib" || name.hasPrefix("lib") || name == "gems"
                    || name.contains("editor")
                    || ["audio", "graphics", "fonts", "movies", "save", "saves", "pbs"].contains(name)
                    || enumerator.level > 6 {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard url.pathExtension.lowercased() == "rb" else { continue }
            files.append(url)
            if files.count >= limits.maximumLooseScriptFiles { break }
        }
        files.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        var sections: [RGSSScriptSection] = []
        var total = 0
        let rootPath = root.standardizedFileURL.path + "/"
        for url in files {
            guard let data = try? Data(contentsOf: url), data.count <= limits.scripts.maximumSectionSourceBytes,
                  total + data.count <= limits.scripts.maximumTotalSourceBytes else { continue }
            total += data.count
            sections.append(RGSSScriptSection(
                name: url.standardizedFileURL.path.replacingOccurrences(of: rootPath, with: ""),
                source: RGSSScriptArchiveReader.decodeText([UInt8](data)),
                byteCount: data.count))
        }
        return sections
    }

    // MARK: - Plan

    /// FGplay's usual key for each RGSS button (mkxp-z bindings and the
    /// classic Essentials Win32 table agree on these).
    static let defaultKeys: [String: GameKeyboardKey] = [
        "C": .enter, "B": .escape, "A": .leftShift, "X": .a, "Y": .s, "Z": .d, "L": .q, "R": .w,
        "SHIFT": .leftShift, "CTRL": .leftControl, "ALT": .leftAlt,
        "F5": .f5, "F6": .f6, "F7": .f7, "F8": .f8, "F9": .f9
    ]

    /// Keys that never earn a button of their own: the on-screen keyboard and
    /// the stick already reach them.
    static let keyboardOnlyKeys: Set<GameKeyboardKey> = [
        .backspace, .delete, .insert, .home, .end, .tab, .capsLock, .up, .down, .left, .right,
        .rightShift, .rightControl, .rightAlt, .escape, .enter, .numpadEnter
    ]

    /// The plan is the game's controls script read as the player sees it:
    ///
    /// - The buttons are the actions of the game's controls screen that its
    ///   code really reads, plus whatever the map scene, the player, field
    ///   code and map events read while playing. A key only mentioned in a
    ///   menu, a debug branch or the controls code itself earns no button.
    /// - Each one reaches the key the game's active key table gives it.
    /// - Each one carries the game's name for it, or the job its code gives
    ///   it, or its key.
    static func makePlan(from usage: RGSSInputUsage, scriptSectionCount: Int, eventFileCount: Int,
                         limits: Limits) -> GameControlPlan {
        let readable = !usage.controls.isEmpty || usage.inputs.values.reduce(0, { $0 + $1.count }) >= 10

        var names: [String: String] = [:]
        var screenOrder: [String] = []
        for entry in usage.controls where names[entry.input] == nil {
            names[entry.input] = entry.name
            screenOrder.append(entry.input)
        }

        // The game's controls first, in its order (the ones its code reads),
        // then the keys it teaches the player ("[S] Volar", "Pulsa M para…"),
        // its item shortcuts, and what it reads while playing. A button too
        // many beats a missing one.
        var chosen: [String] = []
        for input in screenOrder where input != "C" && input != "B" {
            if (usage.inputs[input]?.count ?? 0) > 0, isWorthAButton(input, use: usage.inputs[input]!, named: true) {
                chosen.append(input)
            }
        }
        let taught = usage.taught.filter { $0.key != "C" && $0.key != "B" && (usage.inputs[$0.key]?.count ?? 0) > 0 }
        let taughtByUse = taught.keys.sorted {
            let lhs = usage.inputs[$0]?.score ?? 0, rhs = usage.inputs[$1]?.score ?? 0
            return lhs == rhs ? $0 < $1 : lhs > rhs
        }
        for input in taughtByUse where !chosen.contains(input)
            && isWorthAButton(input, use: usage.inputs[input]!, named: true) {
            chosen.append(input)
        }
        let shortcuts = usage.inputs
            .filter { $0.key != "C" && $0.key != "B" && !chosen.contains($0.key) && ($0.value.roles[.item] ?? 0) > 0 }
            .filter { isWorthAButton($0.key, use: $0.value, named: true) }
            .sorted { $0.value.score == $1.value.score ? $0.key < $1.key : $0.value.score > $1.value.score }
        chosen += shortcuts.map(\.key)
        // Letter keys a game script reads itself (a teleport in the pause
        // menu, a puzzle's keys) and whatever the menus opened while playing
        // read: game code, not engine menus.
        let ownKeys = usage.inputs
            .filter { input, use in
                guard input != "C", input != "B", !chosen.contains(input), use.count > 0 else { return false }
                let isLetter = input.hasPrefix("key:")
                    && GameKeyboardKey(rawValue: String(input.dropFirst(4)))?.category == .letters
                return (isLetter || use.played > 0) && isWorthAButton(input, use: use, named: false)
            }
            .sorted { $0.value.score == $1.value.score ? $0.key < $1.key : $0.value.score > $1.value.score }
        chosen += ownKeys.map(\.key)
        // List paging (L/R, JUMPUP/JUMPDOWN): the arrows reach every entry,
        // but long lists, the PC and the Pokédex want whole pages.
        chosen += usage.paging.keys.sorted { (usage.paging[$0]! ? 0 : 1, $0) < (usage.paging[$1]! ? 0 : 1, $1) }
            .filter { !chosen.contains($0) && (usage.inputs[$0]?.count ?? 0) > 0 }
        let gameplay = usage.inputs
            .filter { $0.key != "C" && $0.key != "B" && !chosen.contains($0.key) && $0.value.gameplay > 0 }
            .filter { isWorthAButton($0.key, use: $0.value, named: false) }
            .sorted { $0.value.gameplay == $1.value.gameplay
                ? ($0.value.score == $1.value.score ? $0.key < $1.key : $0.value.score > $1.value.score)
                : $0.value.gameplay > $1.value.gameplay }
        // Every digit read at once is a keypad puzzle: the keyboard has them.
        let digits = gameplay.filter { isDigitKey($0.key) }.count
        chosen += gameplay.map(\.key).filter { digits < 4 || !isDigitKey($0) }
        // Inputs the game adds to its own key table are its controls too (a
        // Morse minigame's keys, a text skip) when more than one script reads
        // them; one screen's shortcuts (a trainer card's badge keys) are not.
        // A worded one (`RAYA`) is named after itself.
        chosen += usage.inputs
            .filter { $0.key.hasPrefix("input:") && !chosen.contains($0.key) && $0.value.sections.count >= 2 }
            .sorted { $0.value.score == $1.value.score ? $0.key < $1.key : $0.value.score > $1.value.score }
            .map(\.key)
        for input in chosen where input.hasPrefix("input:") && names[input] == nil {
            let word = input.dropFirst(6)
            if word.count >= 3, word.allSatisfy(\.isLetter) { names[input] = word.prefix(1) + word.dropFirst().lowercased() }
        }

        // Jobs: the code decides who does each one (holding OK or Atrás may be
        // what runs); a game's name only gives a job nobody in the code does.
        let owners = uniqueRoles(usage)
        var roles: [String: GameControlPlan.Role] = [:]
        for (input, role) in owners where input != "C" && input != "B" && chosen.contains(input) {
            roles[input] = role
        }
        let taken = Set(owners.values)
        for (input, role) in nameRoles(names, among: Set(chosen).subtracting(roles.keys)) where !taken.contains(role) {
            roles[input] = role
        }
        // Modifier and function keys are the engine's and the debugger's
        // unless the game names them, teaches them or gives them a job. A
        // game's own speed-up gets no button: FGplay's fast-forward does it,
        // and the keyboard still reaches its key.
        chosen = chosen.filter {
            (!isSystemInput($0) || names[$0] != nil || taught[$0] != nil || roles[$0] != nil
                || (usage.inputs[$0]?.gameplay ?? 0) > 0 || (usage.inputs[$0]?.played ?? 0) > 0)
                && roles[$0] != .speed && names[$0].flatMap(role(ofGameName:)) != .speed
        }

        func key(for input: String) -> GameKeyboardKey? {
            if input.hasPrefix("key:") {
                let key = GameKeyboardKey(rawValue: String(input.dropFirst(4)))
                return key.map { $0 == .rightShift ? .leftShift : $0 == .rightControl ? .leftControl
                    : $0 == .rightAlt ? .leftAlt : $0 }
            }
            let list = usage.keyLists[input] ?? []
            if input == "C" { return list.isEmpty || list.contains(.enter) ? .enter : list.first }
            if input == "B" { return list.isEmpty || list.contains(.escape) ? .escape : list.first }
            if let usual = defaultKeys[input], list.isEmpty || list.contains(usual) { return usual }
            return list.first { !keyboardOnlyKeys.contains($0) } ?? list.first
        }

        // What the game's hints say each key does ("Radar / Cajas del PC"),
        // whichever input reads it.
        var taughtByKey: [GameKeyboardKey: String] = [:]
        for (input, what) in taught.sorted(by: { $0.key < $1.key }) {
            guard let key = key(for: input) else { continue }
            let names = ((taughtByKey[key]?.components(separatedBy: " / ") ?? []) + what.components(separatedBy: " / "))
                .filter { !$0.isEmpty }
            taughtByKey[key] = names.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
                .prefix(4).joined(separator: " / ")
        }
        var buttons: [GameControlPlan.Button] = []
        var usedKeys = Set<GameKeyboardKey>()
        func append(_ input: String, slot: GameControlPlan.Slot, role: GameControlPlan.Role?) {
            guard let key = key(for: input), !usedKeys.contains(key) else { return }
            usedKeys.insert(key)
            let id = input.hasPrefix("key:") ? input
                : "rgss:" + (input.hasPrefix("input:") ? String(input.dropFirst(6)) : input)
            // A key the game shows by its letter ("[A] Vial") keeps the
            // letter: what it does can change (the item the player gives it).
            let showsLetter = names[input] == nil && taughtByKey[key] != nil
                && (key.category == .letters || key.category == .numbers)
            let hint = showsLetter ? taughtByKey[key].flatMap { $0.isEmpty ? nil : $0 } : nil
            // A key that only pages lists says so; one the game also plays
            // with keeps its own label.
            let pageLabel = names[input] == nil && !showsLetter && role == nil
                && (usage.inputs[input]?.gameplay ?? 0) == 0 && (usage.inputs[input]?.roles[.item] ?? 0) == 0
                ? usage.paging[input].map { $0 ? "Pág. ↑" : "Pág. ↓" } : nil
            var text = pageLabel ?? (showsLetter ? keyLabel(key)
                : label(for: input, key: key, role: role, gameName: names[input]))
            // A controls screen that swaps its page names («Scroll down» on
            // the key the lists page up with): the code's direction wins.
            if let up = usage.paging[input], text.hasPrefix("Pág."), text.hasSuffix(up ? "↓" : "↑") {
                text = up ? "Pág. ↑" : "Pág. ↓"
            }
            buttons.append(.init(id: id, key: key, label: text,
                                 role: role, slot: slot, uses: usage.inputs[input]?.score ?? 0,
                                 gameName: names[input] ?? hint))
        }

        // Confirm and cancel exist in every RGSS game, even when only the
        // engine's own windows read them.
        append("C", slot: .center, role: .confirm)
        append("B", slot: .ring, role: .cancel)
        guard readable else {
            // Too little to go on (a script loader, a tiny test game): run,
            // plus anything the little code there is reads while playing.
            append("A", slot: .ring, role: .run)
            for input in chosen where input != "A" { append(input, slot: .extra, role: roles[input]) }
            return GameControlPlan(source: .defaults, buttons: buttons, usesMouse: usage.usesMouse,
                                   scriptSectionCount: scriptSectionCount, eventFileCount: eventFileCount)
        }

        // Around OK: the jobs used while playing (run, menu, item), then the
        // rest of what the map, the player and the events read. Above: the
        // game's other controls (menus, pages, its own speed-up).
        func priority(_ input: String) -> Int {
            switch roles[input] {
            case .run: 0
            case .menu: 1
            case .item: 2
            default: 3
            }
        }
        let playingJobs: Set<GameControlPlan.Role> = [.run, .menu, .item]
        // Modifier and function keys without a name or a job go above.
        let ringCandidates = chosen
            .filter { (usage.inputs[$0]?.gameplay ?? 0) > 0 || roles[$0].map(playingJobs.contains) == true
                || (usage.inputs[$0]?.roles[.item] ?? 0) > 0 }
            .filter { !isSystemInput($0) || names[$0] != nil || roles[$0] != nil }
            .enumerated()
            .sorted {
                let lhs = (priority($0.element), -(usage.inputs[$0.element]?.gameplay ?? 0), $0.offset)
                let rhs = (priority($1.element), -(usage.inputs[$1.element]?.gameplay ?? 0), $1.offset)
                return lhs < rhs
            }
            .map(\.element)
        var ring: [String] = []
        for input in ringCandidates where ring.count < limits.maximumRingButtons - 1 {
            let before = buttons.count
            append(input, slot: .ring, role: roles[input])
            if buttons.count > before { ring.append(input) }
        }
        // Above: inputs with a job (the game's speed-up) first, then the
        // game's order.
        var extras = 0
        let above = chosen.filter { !ring.contains($0) }.enumerated()
            .sorted { (roles[$0.element] == nil ? 1 : 0, $0.offset) < (roles[$1.element] == nil ? 1 : 0, $1.offset) }
            .map(\.element)
        for input in above where extras < limits.maximumExtraButtons {
            let before = buttons.count
            append(input, slot: .extra, role: roles[input])
            if buttons.count > before { extras += 1 }
        }
        return GameControlPlan(source: .scripts, buttons: buttons, usesMouse: usage.usesMouse,
                               scriptSectionCount: scriptSectionCount, eventFileCount: eventFileCount,
                               controlsScript: usage.controlsSection)
    }

    /// Jobs the game's own names give its controls ("Correr", "Obj.
    /// registrado", "Turbo"…), one input per job.
    static func nameRoles(_ names: [String: String], among inputs: Set<String>) -> [String: GameControlPlan.Role] {
        var result: [String: GameControlPlan.Role] = [:]
        var taken = Set<GameControlPlan.Role>()
        for (input, name) in names.sorted(by: { $0.key < $1.key }) where inputs.contains(input) {
            guard let role = role(ofGameName: name), !taken.contains(role) else { continue }
            result[input] = role
            taken.insert(role)
        }
        return result
    }

    /// The input each job's engine convention puts first when the evidence
    /// ties.
    static let usualInputs: [GameControlPlan.Role: [String]] = [
        .run: ["A"], .item: ["F5", "Z", "X"], .speed: ["ALT", "key:leftAlt"]
    ]

    /// Each job (run, menu, item, speed) goes to one input: the strongest
    /// evidence first, so a stray mention elsewhere does not rename another
    /// button. OK and Atrás may own running (held to run) and Atrás the menu;
    /// they keep their names.
    static func uniqueRoles(_ usage: RGSSInputUsage) -> [String: GameControlPlan.Role] {
        var pairs: [(input: String, role: GameControlPlan.Role, count: Int, usual: Int, share: Double, score: Int)] = []
        for (input, use) in usage.inputs {
            for (role, count) in use.roles where count > 0 && role != .confirm && role != .cancel {
                if input == "C" && role != .run { continue }
                if input == "B" && role != .menu && role != .run { continue }
                let usual = usualInputs[role]?.firstIndex(of: input) ?? 99
                pairs.append((input, role, count, usual, Double(count) / Double(max(use.count, 1)), use.score))
            }
        }
        // Ties go to the engine's usual input, then to the input most given
        // to the job (Alt, read only by the speed-up, over Q, which the
        // speed-up shares with menus).
        pairs.sort {
            if $0.count != $1.count { return $0.count > $1.count }
            if $0.usual != $1.usual { return $0.usual < $1.usual }
            if $0.share != $1.share { return $0.share > $1.share }
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.input == $1.input ? $0.role.rawValue < $1.role.rawValue : $0.input < $1.input
        }
        var result: [String: GameControlPlan.Role] = [:]
        var taken = Set<GameControlPlan.Role>()
        for pair in pairs where result[pair.input] == nil && !taken.contains(pair.role) {
            result[pair.input] = pair.role
            taken.insert(pair.role)
        }
        return result
    }

    /// Text-editing and navigation keys belong to the on-screen keyboard;
    /// debug-only and system keys need the game to name them or use them
    /// while playing.
    static func isWorthAButton(_ input: String, use: RGSSInputUse, named: Bool) -> Bool {
        guard use.count > 0 else { return false }
        if input.hasPrefix("input:") || !input.hasPrefix("key:") { return true }
        guard let key = GameKeyboardKey(rawValue: String(input.dropFirst(4))) else { return false }
        if keyboardOnlyKeys.contains(key) || key.category == .numericKeypad && !named { return false }
        return true
    }

    static func isSystemInput(_ input: String) -> Bool {
        if ["SHIFT", "CTRL", "ALT", "F5", "F6", "F7", "F8", "F9"].contains(input) { return true }
        guard input.hasPrefix("key:"), let key = GameKeyboardKey(rawValue: String(input.dropFirst(4))) else {
            return false
        }
        return key.category == .function || [.leftShift, .leftControl, .leftAlt].contains(key)
    }

    static func isDigitKey(_ input: String) -> Bool {
        guard input.hasPrefix("key:"), let key = GameKeyboardKey(rawValue: String(input.dropFirst(4))) else {
            return false
        }
        return key.category == .numbers || key.category == .numericKeypad
    }

    static func label(for input: String, key: GameKeyboardKey, role: GameControlPlan.Role?,
                      gameName: String? = nil) -> String {
        switch role {
        case .confirm: return "OK"
        case .cancel: return "Atrás"
        default: break
        }
        if let gameName, let label = buttonLabel(fromGameName: gameName, role: role) {
            return compact(label, role: role)
        }
        switch role {
        case .run: return "Correr"
        case .menu: return "Menú"
        case .item: return "Objeto"
        case .speed: return "Turbo"
        case .confirm, .cancel, nil: break
        }
        if let gameName, let generic = genericControlLabels[gameName.lowercased()] { return generic }
        if input == "L", key == .q { return "L/Q" }
        if input == "R", key == .w { return "R/W" }
        return keyLabel(key)
    }

    // MARK: Game names

    /// Spanish wording for the names standard controls scripts use in
    /// English. Lowercased keys.
    static let englishControlNames: [String: String] = [
        "run": "Correr", "dash": "Correr", "sprint": "Correr", "walk/run": "Correr",
        "menu": "Menú", "pause menu": "Menú", "pause": "Menú", "open menu": "Menú",
        "registered": "Obj. registrado", "registered item": "Obj. registrado", "key item": "Obj. registrado",
        "registered items": "Obj. registrado", "item": "Objeto", "ready menu": "Menú rápido",
        "sort": "Ordenar",
        "scroll up": "Pág. arriba", "scroll down": "Pág. abajo", "page up": "Pág. arriba",
        "page down": "Pág. abajo", "previous page": "Pág. anterior", "next page": "Pág. siguiente",
        "speed up": "Turbo", "toggle speed up": "Turbo", "fast forward": "Turbo", "turbo": "Turbo",
        "quick save": "Guardar", "save": "Guardar", "text log": "Historial", "battle log": "Historial",
        "coordinates": "Coordenadas", "mute / unmute": "Silencio", "mute": "Silencio",
        "smart travel": "Viaje rápido", "move details": "Detalles", "switch": "Cambiar",
        "mega / z-move": "Mega", "mega": "Mega", "use item": "Objeto", "use an item": "Objeto",
        "toggle run": "Correr", "z-move": "Movimiento Z", "field notes": "Notas", "self inspect": "Inspeccionar",
        "foe inspect": "Rival", "learn moves": "Movimientos", "auto-heal": "Curar", "heal": "Curar",
        "fly": "Volar", "bike": "Bici", "map": "Mapa", "phone": "Teléfono", "jump": "Saltar"
    ]

    /// Names that say nothing about what the input does ("Action", "Especial").
    static let genericControlNames: Set<String> = [
        "action", "acción", "accion", "use", "usar", "special", "especial", "aux1", "aux2", "aux 1", "aux 2",
        "quick up", "quick down", "jump up", "jump down", "jumpup", "jumpdown", "button", "botón", "extra",
        "confirm", "confirmar", "aceptar", "accept", "select", "seleccionar", "interact", "interactuar",
        "cancel", "cancelar", "back", "atrás", "volver"
    ]

    /// The longest label a round button shows whole.
    static let buttonLabelLength = 9

    /// A label that fits the button: direction words become arrows ("Desp.
    /// arriba" → "Desp. ↑", which "Desp. abajo" no longer shares), then the
    /// job's own word stands in. The full name stays in "Botones del juego".
    static func compact(_ label: String, role: GameControlPlan.Role?) -> String {
        guard label.count > buttonLabelLength else { return label }
        var short = label
        for (word, symbol) in [("arriba", "↑"), ("abajo", "↓"), ("anterior", "←"), ("siguiente", "→"),
                               ("izquierda", "←"), ("derecha", "→"), ("registrado", "reg.")] {
            short = short.replacingOccurrences(of: word, with: symbol, options: .caseInsensitive)
        }
        short = short.prefix(1).uppercased() + short.dropFirst()
        if short.count <= buttonLabelLength { return short }
        switch role {
        case .run: return "Correr"
        case .menu: return "Menú"
        case .item: return "Objeto"
        case .speed: return "Turbo"
        case .confirm, .cancel, nil: return short
        }
    }

    /// Wording for a generic name when the code gives the input no job.
    static let genericControlLabels: [String: String] = [
        "quick up": "Rápido ↑", "quick down": "Rápido ↓", "jump up": "Rápido ↑",
        "jump down": "Rápido ↓", "jumpup": "Rápido ↑", "jumpdown": "Rápido ↓",
        "special": "Especial", "especial": "Especial", "action": "Acción", "acción": "Acción", "use": "Usar"
    ]

    /// What a name tells the code's job is ("Correr/Acción" → run).
    static func role(ofGameName name: String) -> GameControlPlan.Role? {
        let lower = name.lowercased()
        func has(_ words: [String]) -> Bool { words.contains { lower.contains($0) } }
        if has(["correr", "run", "dash", "sprint", "carrera"]) { return .run }
        if has(["registrad", "registered", "key item", "obj. reg", "ready menu", "menú rápido"]) { return .item }
        if has(["turbo", "velocidad", "speed", "acelerar", "fast forward"]) { return .speed }
        if has(["menú", "menu", "pausa", "pause"]) && !has(["cancel"]) { return .menu }
        return nil
    }

    /// A button-sized label from the game's name: the part that says the
    /// button's job when the name joins several ("Menú/Correr" for running →
    /// "Correr"), in Spanish when a standard script wrote it in English. Nil
    /// when the name is a generic word ("Action").
    public static func buttonLabel(fromGameName name: String, role: GameControlPlan.Role?) -> String? {
        // "Mega / Z-Move", "Use Item, Battle Field Notes": one job per part.
        let parts = name.components(separatedBy: CharacterSet(charactersIn: "/,"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !parts.isEmpty else { return nil }
        let whole = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let translated = englishControlNames[whole.lowercased()] { return translated }
        let candidates = parts.compactMap { part -> String? in
            if genericControlNames.contains(part.lowercased()) { return nil }
            return englishControlNames[part.lowercased()] ?? part
        }
        guard !candidates.isEmpty else { return nil }
        if let role, let matching = candidates.first(where: { Self.role(ofGameName: $0) == role }) { return matching }
        if parts.count == 1 { return candidates[0] }
        return candidates.first { Self.role(ofGameName: $0) != nil } ?? candidates[0]
    }

    public static func keyLabel(_ key: GameKeyboardKey) -> String {
        switch key {
        case .leftShift, .rightShift: "Shift"
        case .leftControl, .rightControl: "Ctrl"
        case .leftAlt, .rightAlt: "Alt"
        case .backspace: "Borrar"
        case .pageUp: "Re Pág"
        case .pageDown: "Av Pág"
        case .numpadPlus: "+"
        case .numpadMinus: "−"
        case .numpadMultiply: "×"
        case .numpadDivide: "÷"
        case .numpadEnter: "Enter"
        case .numpadPeriod, .period: "."
        case .comma: ","
        case .minus: "-"
        case .equal: "="
        case .slash: "/"
        default:
            key.category == .letters || key.category == .function ? key.rawValue.uppercased() : key.displayName
        }
    }

    // MARK: - GameMaker 8

    /// Builds a plan from GameMaker key scores (virtual-key code → two per
    /// check in a keyboard event or `keyboard_check`, one per bare mention).
    /// A game with its own key table (`namedKeys`: `key_ex_correr` → virtual
    /// key) gets its buttons from that table instead.
    public static func gameMakerPlan(keyScores: [Int: Int], escapeClosesGame: Bool, f4TogglesFullscreen: Bool,
                                     usesMouse: Bool = false, namedKeys: [String: Int] = [:],
                                     limits: Limits = .init()) -> GameControlPlan {
        if let plan = gameMakerTablePlan(namedKeys, escapeClosesGame: escapeClosesGame,
                                         f4TogglesFullscreen: f4TogglesFullscreen, usesMouse: usesMouse,
                                         limits: limits) {
            return plan
        }
        var scores: [GameKeyboardKey: Int] = [:]
        for (code, score) in keyScores where score > 0 {
            guard let key = virtualKey(code), !key.isArrow else { continue }
            if key == .escape, escapeClosesGame { continue }
            if key == .f4, f4TogglesFullscreen { continue }
            switch key {
            case .backspace, .delete, .insert, .home, .end, .tab, .capsLock, .pageUp, .pageDown:
                continue
            default:
                break
            }
            let merged: GameKeyboardKey = key == .rightShift ? .leftShift : key == .rightControl ? .leftControl
                : key == .rightAlt ? .leftAlt : key
            scores[merged, default: 0] += score
        }
        // Every digit named at once is a name-entry or key-setup screen.
        if scores.keys.filter({ $0.category == .numbers }).count >= 8 {
            scores = scores.filter { $0.key.category != .numbers }
        }
        if scores.keys.filter({ $0.category == .numericKeypad }).count >= 8 {
            scores = scores.filter { $0.key.category != .numericKeypad }
        }
        guard !scores.isEmpty else { return defaultGameMakerPlan(usesMouse: usesMouse) }

        // Most used of the usual keys; ties go to the earlier one.
        func pick(_ preferred: [GameKeyboardKey]) -> GameKeyboardKey? {
            var best: GameKeyboardKey?
            var bestScore = 0
            for key in preferred where (scores[key] ?? 0) > bestScore {
                best = key
                bestScore = scores[key] ?? 0
            }
            return best
        }
        var buttons: [GameControlPlan.Button] = []
        var remaining = scores
        let confirm = pick([.z, .enter, .space, .c, .a])
            ?? scores.max { $0.value == $1.value ? $0.key.rawValue > $1.key.rawValue : $0.value < $1.value }!.key
        buttons.append(.init(id: "gm8:\(confirm.rawValue)", key: confirm, label: "OK", role: .confirm,
                             slot: .center, uses: scores[confirm] ?? 0))
        remaining[confirm] = nil
        if let cancel = pick([.x, .backspace, .escape, .leftShift].filter { $0 != confirm }) {
            buttons.append(.init(id: "gm8:\(cancel.rawValue)", key: cancel, label: "Atrás", role: .cancel,
                                 slot: .ring, uses: scores[cancel] ?? 0))
            remaining[cancel] = nil
        }
        let reference = buttons.map(\.uses).max() ?? 0
        // Around OK: letters and the usual action keys the game checks. Above:
        // other keys it checks at least twice; a key named once (a key-setup
        // list, a stray constant) earns nothing.
        let ringThreshold = max(2, Int((Double(reference) * 0.08).rounded(.up)))
        let extraThreshold = max(4, Int((Double(reference) * 0.25).rounded(.up)))
        let ordered = remaining.sorted {
            $0.value == $1.value ? $0.key.rawValue < $1.key.rawValue : $0.value > $1.value
        }
        var ringCount = buttons.count - 1
        var extraCount = 0
        for (key, score) in ordered {
            let isRingWorthy = score >= ringThreshold
                && (key.category == .letters || [.space, .enter, .leftShift, .leftControl].contains(key))
            if isRingWorthy, ringCount < limits.maximumRingButtons {
                buttons.append(.init(id: "gm8:\(key.rawValue)", key: key, label: keyLabel(key), role: nil,
                                     slot: .ring, uses: score))
                ringCount += 1
            } else if score >= extraThreshold, extraCount < limits.maximumExtraButtons {
                buttons.append(.init(id: "gm8:\(key.rawValue)", key: key, label: keyLabel(key), role: nil,
                                     slot: .extra, uses: score))
                extraCount += 1
            }
        }
        return GameControlPlan(source: .gameMaker, buttons: buttons, usesMouse: usesMouse)
    }

    /// One job of a GameMaker key table: `key_bt_escapar` is `escapar` in
    /// group `bt`.
    struct GameMakerJob {
        var group: String
        var name: String
        var weight: Int
    }

    /// The groups a key table names after where it is played: the map weighs
    /// most, then battle, then the menus and the save keys. Any other group is
    /// a screen of its own (the bag, the Pokédex).
    static func gameMakerGroupWeight(_ group: String) -> Int {
        if ["ex", "explorer", "explorador", "exploracion", "map", "mapa", "field", "campo", "world",
            "overworld", "player", "prota", "jugador"].contains(group) { return 4 }
        if ["bt", "battle", "batalla", "combate", "fight", "lucha"].contains(group) { return 3 }
        if ["menu", "pause", "pausa", "global", "general", "sistema", "system"].contains(group) { return 2 }
        return 1
    }

    /// The title screen and the second player of a two-player mode.
    static let gameMakerSkippedGroups: Set<String> = [
        "ini", "inicio", "title", "titulo", "intro", "p2", "j2", "player2", "jugador2"
    ]

    /// Jobs of the window rather than the game: screenshots, full screen,
    /// window scale, sound, restarting or quitting, typing a code.
    static let gameMakerSystemWords: Set<String> = [
        "captura", "screenshot", "fullscreen", "scale", "escala", "sound", "sonido", "salir", "exit", "quit",
        "reiniciar", "reinicio", "restart", "code", "codigo", "debug", "candidata"
    ]

    static let gameMakerAccents: [String: String] = [
        "pokemon": "pokémon", "menu": "menú", "accion": "acción", "decoracion": "decoración",
        "evolucion": "evolución", "exclamacion": "exclamación", "pagina": "página", "dialogo": "diálogo",
        "configuracion": "configuración", "musica": "música", "telefono": "teléfono", "movil": "móvil"
    ]

    /// A key table with at least eight jobs, read as the game's controls
    /// script: OK and Atrás are its action and cancel keys, Menú the key that
    /// opens its main menu, and the other buttons the keys with the most jobs
    /// played on the map and in battle. Number rows (one key per Pokémon or
    /// per move) and the window keys stay on the keyboard.
    static func gameMakerTablePlan(_ namedKeys: [String: Int], escapeClosesGame: Bool,
                                   f4TogglesFullscreen: Bool, usesMouse: Bool,
                                   limits: Limits) -> GameControlPlan? {
        var jobs: [GameKeyboardKey: [GameMakerJob]] = [:]
        for (name, code) in namedKeys {
            guard let raw = virtualKey(code), !raw.isArrow else { continue }
            let key: GameKeyboardKey = raw == .rightShift ? .leftShift : raw == .rightControl ? .leftControl
                : raw == .rightAlt ? .leftAlt : raw
            switch key {
            case .home, .end, .insert, .delete, .tab, .capsLock, .backspace: continue
            case .escape where escapeClosesGame, .f4 where f4TogglesFullscreen: continue
            default: break
            }
            var words = name.lowercased().split(separator: "_").map(String.init)
            guard words.count > 1 else { continue }
            words.removeFirst()
            let group = words.count > 1 ? words.removeFirst() : ""
            guard !gameMakerSkippedGroups.contains(group),
                  !([group] + words).contains(where: { gameMakerSystemWords.contains($0) }) else { continue }
            jobs[key, default: []].append(GameMakerJob(group: group, name: words.joined(separator: " "),
                                                       weight: gameMakerGroupWeight(group)))
        }
        if jobs.keys.filter({ $0.category == .numbers }).count >= 8 {
            jobs = jobs.filter { $0.key.category != .numbers }
        }
        guard jobs.values.reduce(0, { $0 + $1.count }) >= 8 else { return nil }

        func score(_ key: GameKeyboardKey) -> Int { jobs[key]?.reduce(0) { $0 + $1.weight } ?? 0 }
        /// The key most of whose jobs carry one of these names.
        func keyDoing(_ names: Set<String>, among keys: [GameKeyboardKey]) -> GameKeyboardKey? {
            var best: (key: GameKeyboardKey, weight: Int)?
            for key in keys {
                let weight = jobs[key]?.filter { names.contains($0.name) }.reduce(0) { $0 + $1.weight } ?? 0
                if weight > 0, weight > (best?.weight ?? 0) { best = (key, weight) }
            }
            return best?.key
        }
        let keys = jobs.keys.sorted { $0.rawValue < $1.rawValue }
        guard let confirm = keyDoing(["accion", "aceptar", "action", "confirmar", "confirm", "ok"], among: keys)
        else { return nil }
        let cancel = keyDoing(["cancel", "cancelar", "atras", "back", "volver"], among: keys.filter { $0 != confirm })
        let menu = keyDoing(["principal", "menu", "pausa", "pause"],
                            among: keys.filter { $0 != confirm && $0 != cancel })

        func button(_ key: GameKeyboardKey, label: String?, role: GameControlPlan.Role?,
                    slot: GameControlPlan.Slot) -> GameControlPlan.Button {
            .init(id: "gm8:\(key.rawValue)", key: key, label: label ?? gameMakerLabel(jobs[key] ?? [], key: key),
                  role: role, slot: slot, uses: score(key), gameName: gameMakerName(jobs[key] ?? []))
        }
        var buttons = [button(confirm, label: "OK", role: .confirm, slot: .center)]
        if let cancel { buttons.append(button(cancel, label: "Atrás", role: .cancel, slot: .ring)) }
        if let menu { buttons.append(button(menu, label: "Menú", role: .menu, slot: .ring)) }
        let taken = Set(buttons.map(\.key))
        let ordered = keys.filter { !taken.contains($0) }.sorted {
            score($0) == score($1) ? $0.rawValue < $1.rawValue : score($0) > score($1)
        }
        // Around OK: the keys with the most jobs played on the map or in battle.
        var ringCount = buttons.count - 1
        var placed: Set<GameKeyboardKey> = []
        for key in ordered where ringCount < limits.maximumRingButtons {
            guard jobs[key]?.contains(where: { $0.weight >= 3 }) == true else { continue }
            buttons.append(button(key, label: nil, role: nil, slot: .ring))
            placed.insert(key)
            ringCount += 1
        }
        // Above: page keys first (every list that has them), then the rest.
        var extraCount = 0
        let pages = [GameKeyboardKey.pageUp, .pageDown].filter { ordered.contains($0) }
        for key in pages + ordered.filter({ !pages.contains($0) })
        where !placed.contains(key) && extraCount < limits.maximumExtraButtons {
            let label: String? = key == .pageUp ? "Pág. ↑" : key == .pageDown ? "Pág. ↓" : nil
            buttons.append(button(key, label: label, role: nil, slot: .extra))
            extraCount += 1
        }
        return GameControlPlan(source: .gameMaker, buttons: buttons, usesMouse: usesMouse)
    }

    static func gameMakerWords(_ job: String) -> [String] {
        job.split(separator: " ").map { gameMakerAccents[String($0)] ?? String($0) }
    }

    /// What the key does on the map (else in battle, else where it does
    /// most), short enough for a button: `bicicleta` → «Bicicleta»,
    /// `sacar pokemon` → «Sacar».
    static func gameMakerLabel(_ jobs: [GameMakerJob], key: GameKeyboardKey) -> String {
        var groups: [String: Int] = [:]
        for job in jobs { groups[job.group, default: 0] += job.weight }
        guard let group = groups.max(by: {
            let left = gameMakerGroupWeight($0.key), right = gameMakerGroupWeight($1.key)
            return left == right ? $0.value < $1.value : left < right
        })?.key, let job = jobs.filter({ $0.group == group }).min(by: {
            ($0.name.count, $0.name) < ($1.name.count, $1.name)
        }) else { return keyLabel(key) }
        let words = gameMakerWords(job.name)
        var text = words.joined(separator: " ")
        if text.count > buttonLabelLength { text = words[0] }
        if text.count > buttonLabelLength { text = String(text.prefix(5)) + "." }
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// Up to four of the key's jobs, map and battle first.
    static func gameMakerName(_ jobs: [GameMakerJob]) -> String? {
        var names: [String] = []
        for job in jobs.sorted(by: { ($1.weight, $0.name) < ($0.weight, $1.name) }) {
            let name = gameMakerWords(job.name).joined(separator: " ")
            if !names.contains(name) { names.append(name) }
        }
        guard !names.isEmpty else { return nil }
        let text = names.prefix(4).joined(separator: " / ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// Nothing readable: GameMaker's usual confirm and cancel keys, Enter and
    /// Space. The keyboard reaches any other.
    public static func defaultGameMakerPlan(usesMouse: Bool = false) -> GameControlPlan {
        GameControlPlan(source: .defaults, buttons: [
            .init(id: "gm8:z", key: .z, label: "OK", role: .confirm, slot: .center, uses: 0),
            .init(id: "gm8:x", key: .x, label: "Atrás", role: .cancel, slot: .ring, uses: 0),
            .init(id: "gm8:enter", key: .enter, label: "Enter", role: nil, slot: .ring, uses: 0),
            .init(id: "gm8:space", key: .space, label: "Espacio", role: nil, slot: .ring, uses: 0)
        ], usesMouse: usesMouse)
    }

    // MARK: - Key codes

    /// Windows virtual-key codes (Win32API calls in RGSS scripts, GameMaker).
    public static func virtualKey(_ code: Int) -> GameKeyboardKey? {
        switch code {
        case 0x41...0x5A: return GameKeyboardKey(rawValue: String(UnicodeScalar(UInt8(code + 32))))
        case 0x30...0x39: return GameKeyboardKey(rawValue: "digit\(code - 0x30)")
        case 0x60...0x69: return GameKeyboardKey(rawValue: "numpad\(code - 0x60)")
        case 0x70...0x7B: return GameKeyboardKey(rawValue: "f\(code - 0x6F)")
        case 0x08: return .backspace
        case 0x09: return .tab
        case 0x0D: return .enter
        case 0x10, 0xA0: return .leftShift
        case 0xA1: return .rightShift
        case 0x11, 0xA2: return .leftControl
        case 0xA3: return .rightControl
        case 0x12, 0xA4: return .leftAlt
        case 0xA5: return .rightAlt
        case 0x14: return .capsLock
        case 0x1B: return .escape
        case 0x20: return .space
        case 0x21: return .pageUp
        case 0x22: return .pageDown
        case 0x23: return .end
        case 0x24: return .home
        case 0x25: return .left
        case 0x26: return .up
        case 0x27: return .right
        case 0x28: return .down
        case 0x2D: return .insert
        case 0x2E: return .delete
        case 0x6A: return .numpadMultiply
        case 0x6B: return .numpadPlus
        case 0x6D: return .numpadMinus
        case 0x6E: return .numpadPeriod
        case 0x6F: return .numpadDivide
        case 0xBA: return .semicolon
        case 0xBB: return .equal
        case 0xBC: return .comma
        case 0xBD: return .minus
        case 0xBE: return .period
        case 0xBF: return .slash
        case 0xC0: return .grave
        case 0xDB: return .leftBracket
        case 0xDC: return .backslash
        case 0xDD: return .rightBracket
        case 0xDE: return .apostrophe
        default: return nil
        }
    }

    /// SDL scancode names as mkxp-z and Essentials v21 write them (`:RETURN`).
    public static func scancodeKey(_ name: String) -> GameKeyboardKey? {
        let upper = name.uppercased()
        if upper.count == 1, let scalar = upper.unicodeScalars.first {
            if CharacterSet.uppercaseLetters.contains(scalar) { return GameKeyboardKey(rawValue: upper.lowercased()) }
            if CharacterSet.decimalDigits.contains(scalar) { return GameKeyboardKey(rawValue: "digit\(upper)") }
        }
        if upper.hasPrefix("F"), let number = Int(upper.dropFirst()), (1...12).contains(number) {
            return GameKeyboardKey(rawValue: "f\(number)")
        }
        if upper.hasPrefix("KP_"), let digit = Int(upper.dropFirst(3)), (0...9).contains(digit) {
            return GameKeyboardKey(rawValue: "numpad\(digit)")
        }
        switch upper {
        case "RETURN", "ENTER": return .enter
        case "KP_ENTER": return .numpadEnter
        case "ESCAPE", "ESC": return .escape
        case "SPACE": return .space
        case "BACKSPACE": return .backspace
        case "TAB": return .tab
        case "LSHIFT", "SHIFT": return .leftShift
        case "RSHIFT": return .rightShift
        case "LCTRL", "CTRL", "CONTROL": return .leftControl
        case "RCTRL": return .rightControl
        case "LALT", "ALT": return .leftAlt
        case "RALT": return .rightAlt
        case "PAGEUP": return .pageUp
        case "PAGEDOWN": return .pageDown
        case "HOME": return .home
        case "END": return .end
        case "INSERT": return .insert
        case "DELETE": return .delete
        case "CAPSLOCK": return .capsLock
        case "UP": return .up
        case "DOWN": return .down
        case "LEFT": return .left
        case "RIGHT": return .right
        case "MINUS": return .minus
        case "EQUALS": return .equal
        case "COMMA": return .comma
        case "PERIOD": return .period
        case "SLASH": return .slash
        case "SEMICOLON": return .semicolon
        case "APOSTROPHE": return .apostrophe
        case "GRAVE": return .grave
        case "LEFTBRACKET": return .leftBracket
        case "RIGHTBRACKET": return .rightBracket
        case "BACKSLASH": return .backslash
        case "KP_PLUS": return .numpadPlus
        case "KP_MINUS": return .numpadMinus
        case "KP_MULTIPLY": return .numpadMultiply
        case "KP_DIVIDE": return .numpadDivide
        case "KP_PERIOD": return .numpadPeriod
        default: return nil
        }
    }
}

extension GameKeyboardKey {
    var isArrow: Bool { self == .up || self == .down || self == .left || self == .right }
}

// MARK: - Usage

struct RGSSInputUse: Hashable, Sendable {
    var score = 0
    var count = 0
    /// Reads while playing: the map scene, the player and field code, and
    /// map and common events (not menus).
    var gameplay = 0
    /// Reads in the menus the player opens while playing (pause menu,
    /// modular menu).
    var played = 0
    /// Scripts that read it (map events are -1).
    var sections: Set<Int> = []
    var roles: [GameControlPlan.Role: Int] = [:]

    var dominantRole: GameControlPlan.Role? {
        roles.filter { $0.value > 0 }.max { $0.value == $1.value ? $0.key.rawValue > $1.key.rawValue : $0.value < $1.value }?.key
    }
}

/// One action of the game's own controls screen.
struct RGSSControlEntry: Hashable, Sendable {
    /// Canonical input (`A`, `F5`, `key:s`, `input:M`).
    var input: String
    var name: String
}

struct RGSSInputUsage: Sendable {
    /// Canonical input → use. Base RGSS buttons by name (`C`, `X`, `F5`…);
    /// raw keyboard keys as `key:<GameKeyboardKey>`.
    var inputs: [String: RGSSInputUse] = [:]
    /// Keys that reach each input, as the game's active key tables (or, when
    /// it keeps the engine's input, mkxp-z) give them.
    var keyLists: [String: [GameKeyboardKey]] = [:]
    /// The game's controls screen, in its order.
    var controls: [RGSSControlEntry] = []
    /// The section with that screen, else the one with the key table.
    var controlsSection: String?
    /// Inputs whose key the game shows the player ("[S] Volar", "Pulsa M
    /// para…"), with what the hint says it does.
    var taught: [String: String] = [:]
    /// Inputs a list window pages with: true pages up (L, JUMPUP), false down.
    var paging: [String: Bool] = [:]
    var usesMouse = false

    mutating func record(_ input: String, weight: Int, gameplay: Bool, played: Bool = false,
                         role: GameControlPlan.Role?, section: Int) {
        inputs[input, default: .init()].score += weight
        inputs[input, default: .init()].count += 1
        inputs[input, default: .init()].sections.insert(section)
        if gameplay { inputs[input, default: .init()].gameplay += 1 }
        if played { inputs[input, default: .init()].played += 1 }
        if let role { inputs[input, default: .init()].roles[role, default: 0] += 1 }
    }
}

/// Text scan of RGSS scripts. Reads, in order:
///
/// 1. the names the game gives its inputs (`module Input`, `USE = C`);
/// 2. its active key tables: the Win32 `buttonToKey` table, binding hashes,
///    "Set the Controls" defaults and Essentials' input mappings, later
///    scripts overriding earlier ones as Ruby does;
/// 3. its controls screen: the actions it lists and their names;
/// 4. the real queries (`Input.trigger?(…)`, `Input.pressex?(:M)`, Win32
///    key-state calls), outside comments, `=begin` blocks, debug-only code
///    and the controls code itself.
struct RGSSInputUsageScanner {
    private(set) var usage = RGSSInputUsage()
    private(set) var sectionCount = 0
    /// Index of the script being read; -1 for map and common events.
    private var currentSection = -1
    /// Whether the script being read is a menu opened while playing.
    private var currentSectionIsMenu = false
    /// Essentials names → base RGSS buttons (`USE = C`). Seeded with the
    /// Essentials v19+ defaults; a game's own `module Input` overrides them.
    private var aliases: [String: String] = [
        "USE": "C", "BACK": "B", "ACTION": "A", "JUMPUP": "X", "JUMPDOWN": "Y",
        "SPECIAL": "Z", "AUX1": "L", "AUX2": "R"
    ]
    /// Constant lists of inputs (`ITEMKEYS = [Input::F5, Input::F4]`).
    private var inputLists: [String: [String]] = [:]
    /// Sections whose queries are the controls code reading itself.
    private var controlSections = Set<Int>()

    static let baseButtons: Set<String> = [
        "A", "B", "C", "X", "Y", "Z", "L", "R", "SHIFT", "CTRL", "ALT", "F5", "F6", "F7", "F8", "F9"
    ]
    /// Base buttons in the order an action's key is looked up in.
    private static let lookupOrder = ["C", "B", "A", "X", "Y", "Z", "L", "R", "SHIFT", "CTRL", "ALT",
                                      "F5", "F6", "F7", "F8", "F9"]
    private static let directions: Set<String> = ["UP", "DOWN", "LEFT", "RIGHT"]

    /// mkxp-z's keyboard bindings: what a game that keeps the engine's input
    /// receives. RGSS1 adds Z and C; later versions make Z confirm.
    static func engineKeys(isRGSS1: Bool) -> [String: [GameKeyboardKey]] {
        [
            "C": isRGSS1 ? [.enter, .space, .c] : [.enter, .space, .z],
            "B": [.escape, .x, .numpad0],
            "A": isRGSS1 ? [.leftShift, .z] : [.leftShift],
            "X": [.a], "Y": [.s], "Z": [.d], "L": [.q], "R": [.w],
            "SHIFT": [.leftShift], "CTRL": [.leftControl], "ALT": [.leftAlt],
            "F5": [.f5], "F6": [.f6], "F7": [.f7], "F8": [.f8], "F9": [.f9]
        ]
    }

    /// The classic Essentials table: where a controls screen's default key
    /// belongs when the game's own table does not say.
    private static let classicKeys: [GameKeyboardKey: String] = [
        .pageUp: "L", .pageDown: "R", .q: "L", .w: "R", .z: "A", .leftShift: "A", .c: "C", .space: "C",
        .enter: "C", .x: "B", .escape: "B", .a: "X", .s: "Y", .d: "Z"
    ]

    init(isRGSS1: Bool = true) {
        usage.keyLists = Self.engineKeys(isRGSS1: isRGSS1)
    }

    private static let query = try! NSRegularExpression(
        pattern: #"(?:Input\s*\.\s*(trigger|press|repeat|release|count|time)\?\s*\(\s*(?:Input::|:)?|\b(trigger|press|repeat|release)\?\s*\(\s*Input::)([A-Z][A-Z0-9_]*)\b(\s*\[)?"#)
    private static let extendedQuery = try! NSRegularExpression(
        pattern: #"\b(trigger|press|repeat|release|count|time)ex\?\s*\(\s*(?::([A-Za-z0-9_]+)|(0[xX][0-9A-Fa-f]+|\d+))\s*\)"#)
    private static let keyStateCall = try! NSRegularExpression(
        pattern: #"[Kk]ey[A-Za-z_]*\s*\.\s*call\(\s*(0[xX][0-9A-Fa-f]{1,2}|\d{1,3})\s*\)"#)
    private static let keyboardQuery = try! NSRegularExpression(
        pattern: #"\bKeyboard\s*\.\s*(trigger|press|repeat|release)\?\s*\(\s*(?:Keyboard::|Keys::|:)?([A-Za-z0-9_]+)"#)
    private static let aliasDefinition = try! NSRegularExpression(
        pattern: #"^[ \t]*((?:[A-Z][A-Z0-9_]*[ \t]*=[ \t]*)+)(A|B|C|X|Y|Z|L|R|SHIFT|CTRL|ALT|F5|F6|F7|F8|F9)\b"#,
        options: [.anchorsMatchLines])
    private static let inputListDefinition = try! NSRegularExpression(
        pattern: #"^[ \t]*([A-Z][A-Z0-9_]*)[ \t]*=[ \t]*\[\s*((?:Input::)?[A-Z][A-Z0-9_]*(?:\s*,\s*(?:Input::)?[A-Z][A-Z0-9_]*)*)\s*\]"#,
        options: [.anchorsMatchLines])
    private static let fixedMapping = try! NSRegularExpression(
        pattern: #"self::([A-Z][A-Z0-9_]*)\s*=>\s*\[\s*\[([^\]]*)\]"#)
    private static let remappableMapping = try! NSRegularExpression(
        pattern: #"self::([A-Z][A-Z0-9_]*)\s*=>\s*\[\s*:([A-Z0-9_]+)\s*,"#)
    private static let buttonToKey = try! NSRegularExpression(
        pattern: #"when\s+(?:Input::)?([A-Z][A-Za-z0-9_]*)\s*(?:then|;)?\s*(?:return\s*)?\[([0-9A-Fa-fxX,\s]+)\]"#)
    private static let bindingHash = try! NSRegularExpression(
        pattern: #"Input::([A-Z][A-Z0-9_]*)\s*=>\s*\[([0-9A-Fa-fxX,\s]+)\]"#)
    private static let symbolInList = try! NSRegularExpression(pattern: #":([A-Z][A-Z0-9_]*)"#)
    private static let mouse = try! NSRegularExpression(
        pattern: #"MOUSELEFT|MOUSERIGHT|\bMouse\s*\.|mouse_x|GetCursorPos|ScreenToClient"#)

    // "Set the Controls Screen": key names, default controls and the
    // `buttonToKey` that reads them.
    private static let controlKeyName = try! NSRegularExpression(
        pattern: #"_INTL\(\s*"([^"]+)"\s*\)\s*=>\s*(0[xX][0-9A-Fa-f]+|\d+)"#)
    private static let controlConfig = try! NSRegularExpression(
        pattern: #"ControlConfig\.new\(\s*_INTL\(\s*"([^"]+)"\s*\)\s*,\s*_INTL\(\s*"([^"]+)"\s*\)\s*\)"#)
    private static let controlCodes = try! NSRegularExpression(
        pattern: #"when\s+Input::([A-Z][A-Z0-9_]*)[^\n]*\n\s*return\s+\$PokemonSystem\.getGameControlCodes\(\s*_INTL\(\s*"([^"]+)"\s*\)"#)
    // Screens that list `[Input::C, _INTL("Aceptar"), [0x43, 0x0D], …]`.
    private static let controlRow = try! NSRegularExpression(
        pattern: #"\[\s*Input::([A-Z][A-Z0-9_]*)\s*,\s*_INTL\(\s*"([^"]+)"\s*\)\s*(?:,\s*\[([0-9A-Fa-fxX,\s]*)\])?"#)
    // Essentials options pages: `"name" => _INTL("Back"), … "parameters" => Input::BACK`.
    private static let controlOption = try! NSRegularExpression(
        pattern: #"MenuHandlers\.add\(\s*:options_menu\s*,\s*:\w+\s*,\s*\{([\s\S]{0,700}?)\}\s*\)"#)
    private static let optionName = try! NSRegularExpression(pattern: #""name"\s*=>\s*_INTL\(\s*"([^"]+)"\s*\)"#)
    private static let optionInput = try! NSRegularExpression(pattern: #""parameters"\s*=>\s*Input::([A-Z][A-Z0-9_]*)"#)
    // Help screens: `_INTL("Shift (hold) / Z:   Run")`.
    private static let helpLine = try! NSRegularExpression(
        pattern: #"(?:_INTL\(\s*)?"([A-Za-z0-9 ()/+.]{1,40}?):\s{2,}([^"]+)""#)

    // `pbCanRun?`, `Walk_Run`, `runningShoes`, `dash?` (not "truncate").
    // Keys a game names to the player: `'[S] Volar'`, "Pulsa M para resetear".
    private static let keyToken =
        #"(F1[0-2]|F[1-9]|[A-Z]|(?i:shift|ctrl|control|alt|tab|enter|intro|esc|escape|espacio|space))"#
    private static let bracketHint = try! NSRegularExpression(
        pattern: #"["']\["# + keyToken + #"\]:?[ \t]+(\p{L}[^"'\n#{}\[\]]{0,30})"#)
    private static let messageBracketHint = try! NSRegularExpression(
        pattern: #"\["# + keyToken + #"\]:?[ \t]+(\p{L}[^"'\n#{}\[\]]{0,30})"#)
    private static let phraseHint = try! NSRegularExpression(
        pattern: #"(?i:\b(?:pulsa|presiona|pulsando|presionando|press|pressing))[ \t]+(?:(?i:la tecla|el botón|el boton|the key|the)[ \t]+)?"#
            + keyToken + #"\b(?![+])(?:[ \t]+(?i:key|tecla))?(?:[ \t]+(?i:para|to|for)[ \t]+([^"'\n.,;:!?(){}]{1,60}))?"#)
    /// Hints for screenshots and the debugger name no control.
    private static let systemHint = try! NSRegularExpression(
        pattern: #"captur|screenshot|pantallazo|debug|depura|compil"#, options: [.caseInsensitive])

    private static let roleContextItemLine = try! NSRegularExpression(
        pattern: #"\$bag\.(?:has\?|quantity)|\$PokemonBag\.(?:pbQuantity|pbHasItem\?|has\?)|\bpbHasItem\?"#)
    private static let roleContextRun = try! NSRegularExpression(
        pattern: #"(?i:\brun|dash|correr|sprint)|[a-z_]Run"#)
    private static let roleContextRunToggle = try! NSRegularExpression(
        pattern: #"runtoggle|run_toggle|runstyle|toggle_run"#, options: [.caseInsensitive])
    private static let roleContextItem = try! NSRegularExpression(
        pattern: #"pbUseKeyItem|ReadyMenu|ready_menu|registered_?item|pbShowReadyMenu|keyItemCalling|key_item_calling"#,
        options: [.caseInsensitive])
    private static let roleContextMenu = try! NSRegularExpression(
        pattern: #"call_menu|menu_calling|pbCallMenu|PauseMenu|pause_menu|open_menu|Scene_Menu\.new"#,
        options: [.caseInsensitive])
    private static let roleContextSpeed = try! NSRegularExpression(
        pattern: #"turbo|speed_?up|velocidad|frame_rate|game_?speed"#, options: [.caseInsensitive])

    /// Events are written for this one game, so each check weighs more than
    /// a line of shared engine code.
    static let eventWeight = 3

    mutating func scan(sections original: [RGSSScriptSection]) {
        let sections = original.flatMap(Self.splitMerged)
        let sources = sections.map { Self.activeCode($0.source) as NSString }
        // Names first: a game may define them after the code that uses them.
        for source in sources where source.range(of: "module Input").location != NSNotFound
            || source.range(of: "Input::").location != NSNotFound {
            readInputNames(source)
        }
        for (section, source) in zip(sections, sources) { readKeyTables(source, section: section.name) }
        for (index, (section, source)) in zip(sections, sources).enumerated()
        where readControlsScreen(source, section: section.name) {
            controlSections.insert(index)
        }
        for (index, (section, source)) in zip(sections, sources).enumerated() {
            sectionCount += 1
            currentSection = index
            currentSectionIsMenu = Self.isPlayMenu(sectionName: section.name)
            guard !Self.isExcluded(sectionName: section.name), !controlSections.contains(index) else { continue }
            let full = NSRange(location: 0, length: source.length)
            if Self.mouse.firstMatch(in: source as String, range: full) != nil { usage.usesMouse = true }
            readHints(source, full: full, inMessages: false)
            let overworld = Self.isOverworld(sectionName: section.name)
            scanQueries(source, full: full, weight: overworld ? 3 : 1,
                        gameplay: overworld || Self.isBattleScene(sectionName: section.name),
                        listWindow: Self.isListWindow(sectionName: section.name),
                        gameplayRanges: overworld ? [] : Self.gameplayClassRanges(in: source))
        }
    }

    private static let topLevelDefinition = try! NSRegularExpression(
        pattern: #"^(?:class|module)[ \t]+([A-Z][A-Za-z0-9_:]*)"#, options: [.anchorsMatchLines])

    /// A game that merges every script into one nameless section is read as
    /// one script per top-level class or module, named after it
    /// (`Scene_Map`, `SpriteWindow_Selectable`), so the map, list and debug
    /// rules still apply.
    static func splitMerged(_ section: RGSSScriptSection) -> [RGSSScriptSection] {
        let isMerged = section.name.trimmingCharacters(in: .whitespaces).isEmpty || section.byteCount > 1_048_576
        guard isMerged else { return [section] }
        let source = section.source as NSString
        let matches = topLevelDefinition.matches(in: section.source, range: NSRange(location: 0, length: source.length))
        guard matches.count > 1 else { return [section] }
        var parts: [RGSSScriptSection] = []
        var start = 0
        var name = section.name.isEmpty ? "Main" : section.name
        for match in matches {
            if match.range.location > start {
                let text = source.substring(with: NSRange(location: start, length: match.range.location - start))
                parts.append(RGSSScriptSection(name: name, source: text, byteCount: text.utf8.count))
            }
            start = match.range.location
            name = source.substring(with: match.range(at: 1))
        }
        let text = source.substring(from: start)
        parts.append(RGSSScriptSection(name: name, source: text, byteCount: text.utf8.count))
        return parts
    }

    /// Script lines found inside events (script commands and conditions).
    mutating func scanEventScript(_ text: String) {
        currentSection = -1
        currentSectionIsMenu = false
        let source = Self.activeCode(text) as NSString
        scanQueries(source, full: NSRange(location: 0, length: source.length), weight: Self.eventWeight,
                    gameplay: true)
    }

    /// A map message that names a key ("Pulsa N para resetear tu último
    /// movimiento").
    mutating func scanEventMessage(_ text: String) {
        let source = text as NSString
        readHints(source, full: NSRange(location: 0, length: source.length), inMessages: true)
    }

    /// Keys the game teaches: `'[S] Volar'` drawn in a menu, "Pulsa M
    /// para…" in a help line or a message. Checkbox marks (`"[X]"` beside
    /// `"[ ]"`) are not keys.
    private mutating func readHints(_ source: NSString, full: NSRange, inMessages: Bool) {
        let text = source as String
        var hints: [(token: String, what: String?)] = []
        let isCheckboxList = source.range(of: "[ ]\"").location != NSNotFound
            || source.range(of: "[  ]\"").location != NSNotFound || source.range(of: "[ ]'").location != NSNotFound
        if source.range(of: "[").location != NSNotFound, !isCheckboxList {
            for match in (inMessages ? Self.messageBracketHint : Self.bracketHint).matches(in: text, range: full) {
                hints.append((source.substring(with: match.range(at: 1)), source.substring(with: match.range(at: 2))))
            }
        }
        if inMessages || RGSSEventInputScanner.mentionsAKey(text) {
            for match in Self.phraseHint.matches(in: text, range: full) {
                if !inMessages, Self.context(of: match.range, in: source) == nil { continue }
                let what = match.range(at: 2).location != NSNotFound ? source.substring(with: match.range(at: 2)) : nil
                hints.append((source.substring(with: match.range(at: 1)), what))
            }
        }
        for hint in hints {
            guard let key = Self.helpKey(hint.token), !key.isArrow else { continue }
            if let what = hint.what,
               Self.systemHint.firstMatch(in: what, range: NSRange(location: 0, length: (what as NSString).length)) != nil {
                continue
            }
            let input = input(for: key) ?? "key:\(key.rawValue)"
            // A key with several jobs keeps the first four ("Cajas del PC / Radar").
            let name = hint.what.map(Self.hintName) ?? ""
            let known = usage.taught[input]?.components(separatedBy: " / ").filter { !$0.isEmpty } ?? []
            if !name.isEmpty, known.count < 4, !known.contains(name) {
                usage.taught[input] = (known + [name]).joined(separator: " / ")
            } else if usage.taught[input] == nil {
                usage.taught[input] = ""
            }
        }
    }

    /// "Vial (#{n}/#{m})" → "Vial"; "hacer scroll en la descripción de los
    /// logros" → "Hacer scroll en la descripción": whole words, up to 30
    /// characters, without a dangling "en", "la", "de"…
    static func hintName(_ raw: String) -> String {
        var text = raw
        for stop in [" (", "(", "#{", "{", "\\"] {
            if let range = text.range(of: stop) { text = String(text[..<range.lowerBound]) }
        }
        var words: [Substring] = []
        for word in text.split(whereSeparator: \.isWhitespace) {
            guard (words + [word]).joined(separator: " ").count <= 30 else { break }
            words.append(word)
        }
        let dangling: Set<String> = ["en", "la", "el", "los", "las", "de", "del", "a", "al", "tu", "su", "y", "o",
                                     "the", "a", "an", "of", "to", "in", "on", "and", "or", "your"]
        while let last = words.last, dangling.contains(last.lowercased()) { words.removeLast() }
        var joined = words.joined(separator: " ")
        // "VOLVER A LA ENTRADA" in a message reads as "Volver a la entrada".
        if joined == joined.uppercased() { joined = joined.lowercased() }
        return joined.prefix(1).uppercased() + joined.dropFirst()
    }

    /// A "Conditional Branch: Button … is pressed" in a map or common event.
    mutating func recordEventCheck(_ button: String, count: Int) {
        guard Self.baseButtons.contains(button), count > 0 else { return }
        usage.inputs[button, default: .init()].score += count * Self.eventWeight
        usage.inputs[button, default: .init()].count += count
        usage.inputs[button, default: .init()].gameplay += count
        usage.inputs[button, default: .init()].sections.insert(-1)
    }

    func canonicalInput(_ name: String) -> String {
        if Self.baseButtons.contains(name) || name.hasPrefix("key:") { return name }
        var current = name
        var seen = Set<String>()
        while let next = aliases[current], !seen.contains(current) {
            seen.insert(current)
            current = next
            if Self.baseButtons.contains(current) { return current }
        }
        return "input:\(name)"
    }

    /// The source with comments and `=begin`/`=end` blocks blanked out (lines
    /// kept, so contexts and positions still read as written).
    static func activeCode(_ source: String) -> String {
        guard source.contains("#") || source.contains("=begin") || source.contains("$joiplay") else { return source }
        // Foundation splits "\r\n" scripts too (a Swift Character holds both).
        var lines = source.components(separatedBy: "\n")
        if source.contains("$joiplay") { blankOtherPlayerBranches(&lines) }
        var inBlock = false
        for index in lines.indices {
            let line = lines[index]
            if inBlock {
                if line.hasPrefix("=end") { inBlock = false }
                lines[index] = ""
                continue
            }
            if line.hasPrefix("=begin") { inBlock = true; lines[index] = ""; continue }
            guard let hash = line.firstIndex(of: "#") else { continue }
            let before = line[..<hash]
            if before.allSatisfy({ $0 == " " || $0 == "\t" }) { lines[index] = ""; continue }
            if before.contains("\"") || before.contains("'") || before.contains("/") { continue }
            lines[index] = String(before)
        }
        return lines.joined(separator: "\n")
    }

    /// The branches of `if $joiplay` / `unless $joiplay`: code the game keeps
    /// for another player app, blanked.
    private static func blankOtherPlayerBranches(_ lines: inout [String]) {
        func indent(_ line: String) -> Int { line.prefix { $0 == " " || $0 == "\t" }.count }
        var index = 0
        while index < lines.count {
            let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
            let opensIf = trimmed.hasPrefix("if $joiplay") && !trimmed.contains(" then ")
            let opensUnless = trimmed.hasPrefix("unless $joiplay")
            guard opensIf || opensUnless, !trimmed.hasSuffix(" end") else { index += 1; continue }
            let depth = indent(lines[index])
            var skipping = opensIf
            if opensIf { lines[index] = "" }
            var cursor = index + 1
            while cursor < lines.count {
                let inner = lines[cursor].trimmingCharacters(in: .whitespaces)
                if indent(lines[cursor]) == depth, inner == "end" { break }
                if indent(lines[cursor]) == depth, inner == "else" || inner.hasPrefix("elsif") {
                    skipping.toggle()
                    lines[cursor] = ""
                } else if skipping {
                    lines[cursor] = ""
                }
                cursor += 1
            }
            index = cursor + 1
        }
    }

    // MARK: Names and tables

    private mutating func readInputNames(_ source: NSString) {
        let text = source as String
        let full = NSRange(location: 0, length: source.length)
        if source.range(of: "module Input").location != NSNotFound {
            for match in Self.aliasDefinition.matches(in: text, range: full) {
                let names = source.substring(with: match.range(at: 1))
                let base = source.substring(with: match.range(at: 2))
                for name in names.split(separator: "=").map({ $0.trimmingCharacters(in: .whitespaces) })
                where !name.isEmpty && !Self.baseButtons.contains(name) {
                    aliases[name] = base
                }
            }
        }
        for match in Self.inputListDefinition.matches(in: text, range: full) {
            let items = source.substring(with: match.range(at: 2)).split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "Input::", with: "") }
                .filter { !$0.isEmpty }
            if !items.isEmpty { inputLists[source.substring(with: match.range(at: 1))] = items }
        }
    }

    /// The key tables a section defines. Each one replaces what earlier
    /// sections said for the inputs it lists (Ruby redefinition order).
    private mutating func readKeyTables(_ source: NSString, section: String) {
        let text = source as String
        let full = NSRange(location: 0, length: source.length)
        var table: [String: [GameKeyboardKey]] = [:]
        func set(_ name: String, _ keys: [GameKeyboardKey]) {
            let canonical = canonicalInput(name)
            guard !keys.isEmpty, !Self.directions.contains(name), !Self.directions.contains(canonical),
                  table[canonical] == nil else { return }
            table[canonical] = keys
        }
        // "Set the Controls": `when Input::A … getGameControlCodes(_INTL("Run"))`.
        if source.range(of: "getGameControlCodes").location != NSNotFound {
            let defaults = controlConfigDefaults(text, full: full)
            for match in Self.controlCodes.matches(in: text, range: full) {
                let action = source.substring(with: match.range(at: 2))
                set(source.substring(with: match.range(at: 1)), defaults.filter { $0.action == action }.compactMap(\.key))
            }
        }
        // Classic Essentials Win32 Input: `when Input::A; return [0x5A,0x10]`.
        if source.range(of: "buttonToKey").location != NSNotFound {
            for match in Self.buttonToKey.matches(in: text, range: full) {
                set(source.substring(with: match.range(at: 1)), Self.virtualKeys(source.substring(with: match.range(at: 2))))
            }
        }
        // Binding hashes: `Input::A => [0x5A, 0x10]` (keyboard ones only).
        if source.range(of: "=>").location != NSNotFound {
            for match in Self.bindingHash.matches(in: text, range: full)
            where !Self.isGamepadTable(before: match.range.location, in: source) {
                set(source.substring(with: match.range(at: 1)), Self.virtualKeys(source.substring(with: match.range(at: 2))))
            }
        }
        // Controls screen rows with their default keys: `[Input::A, _INTL("Run"), [0x5A]]`.
        if source.range(of: "_INTL").location != NSNotFound {
            for match in Self.controlRow.matches(in: text, range: full) where match.range(at: 3).location != NSNotFound {
                set(source.substring(with: match.range(at: 1)), Self.virtualKeys(source.substring(with: match.range(at: 3))))
            }
        }
        // Essentials v21: the remappable default first, then the fixed keys.
        if source.range(of: "DEFAULT_INPUT_MAPPINGS").location != NSNotFound {
            var remappable: [String: GameKeyboardKey] = [:]
            for match in Self.remappableMapping.matches(in: text, range: full) {
                if let key = GameControlAnalyzer.scancodeKey(source.substring(with: match.range(at: 2))) {
                    remappable[source.substring(with: match.range(at: 1))] = key
                }
            }
            var fixed: [String: [GameKeyboardKey]] = [:]
            for match in Self.fixedMapping.matches(in: text, range: full) {
                let list = source.substring(with: match.range(at: 2)) as NSString
                fixed[source.substring(with: match.range(at: 1))] = Self.symbolInList
                    .matches(in: list as String, range: NSRange(location: 0, length: list.length))
                    .compactMap { GameControlAnalyzer.scancodeKey(list.substring(with: $0.range(at: 1))) }
            }
            for name in Set(remappable.keys).union(fixed.keys) {
                var keys = remappable[name].map { [$0] } ?? []
                keys += (fixed[name] ?? []).filter { !keys.contains($0) }
                set(name, keys)
            }
        }
        guard !table.isEmpty else { return }
        for (input, keys) in table { usage.keyLists[input] = keys }
        if table.keys.contains(where: { $0 == "A" || $0 == "C" || $0 == "B" }) { usage.controlsSection = section }
    }

    /// "Set the Controls" default controls: action name and the key its
    /// default key name stands for, in the screen's order.
    private func controlConfigDefaults(_ text: String, full: NSRange) -> [(action: String, key: GameKeyboardKey?)] {
        let source = text as NSString
        var codes: [String: Int] = [:]
        for match in Self.controlKeyName.matches(in: text, range: full) {
            let name = source.substring(with: match.range(at: 1))
            // A repeated name keeps its last code, as a Ruby hash literal does.
            if let code = Self.integer(source.substring(with: match.range(at: 2))) { codes[name] = code }
        }
        return Self.controlConfig.matches(in: text, range: full).map { match in
            let keyName = source.substring(with: match.range(at: 2))
            let key = codes[keyName].flatMap(GameControlAnalyzer.virtualKey) ?? Self.helpKey(keyName)
            return (source.substring(with: match.range(at: 1)), key)
        }
    }

    /// Reads the game's controls screen, if this section has one: the actions
    /// it lists, in order, with their names. Returns whether it found one.
    private mutating func readControlsScreen(_ source: NSString, section: String) -> Bool {
        let text = source as String
        let full = NSRange(location: 0, length: source.length)
        var entries: [RGSSControlEntry] = []
        func add(_ input: String, _ name: String) {
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !Self.directions.contains(input.replacingOccurrences(of: "input:", with: "")) else {
                return
            }
            entries.append(.init(input: input, name: name))
        }
        if source.range(of: "ControlConfig.new").location != NSNotFound {
            // Names come from the game's `buttonToKey`; without an active one,
            // from the key each default control uses.
            var inputOfAction: [String: String] = [:]
            for match in Self.controlCodes.matches(in: text, range: full) {
                let action = source.substring(with: match.range(at: 2))
                if inputOfAction[action] == nil { inputOfAction[action] = canonicalInput(source.substring(with: match.range(at: 1))) }
            }
            for control in controlConfigDefaults(text, full: full) {
                if let input = inputOfAction[control.action] ?? control.key.flatMap({ input(for: $0) }) {
                    add(input, control.action)
                }
            }
        }
        if entries.isEmpty, source.range(of: "_INTL").location != NSNotFound {
            for match in Self.controlRow.matches(in: text, range: full) {
                add(canonicalInput(source.substring(with: match.range(at: 1))), source.substring(with: match.range(at: 2)))
            }
        }
        if entries.isEmpty, source.range(of: ":control").location != NSNotFound {
            for match in Self.controlOption.matches(in: text, range: full) {
                let body = source.substring(with: match.range(at: 1)) as NSString
                let bodyRange = NSRange(location: 0, length: body.length)
                guard body.range(of: ":control").location != NSNotFound,
                      let name = Self.optionName.firstMatch(in: body as String, range: bodyRange),
                      let input = Self.optionInput.firstMatch(in: body as String, range: bodyRange) else { continue }
                add(canonicalInput(body.substring(with: input.range(at: 1))), body.substring(with: name.range(at: 1)))
            }
        }
        if entries.isEmpty, section.lowercased().contains("control") {
            entries = helpScreenEntries(source, full: full)
        }
        // A real screen lists at least confirm, cancel and one more action.
        guard entries.count >= 3 else { return false }
        usage.controls = entries
        usage.controlsSection = section
        return true
    }

    /// `"Shift (hold) / Z:   Run"` lines of a help screen. A key held for a
    /// second job keeps its first one; function keys are the system's.
    private func helpScreenEntries(_ source: NSString, full: NSRange) -> [RGSSControlEntry] {
        var entries: [RGSSControlEntry] = []
        var held: [RGSSControlEntry] = []
        var seen = Set<String>()
        let text = source as String
        var lastLine = -1
        for match in Self.helpLine.matches(in: text, range: full) {
            // `$joiplay ? _INTL(…) : _INTL(…)`: the second is the usual case.
            let lineRange = source.lineRange(for: NSRange(location: match.range.location, length: 0))
            let line = source.substring(with: lineRange)
            if line.contains("?"), lineRange.location != lastLine,
               Self.helpLine.numberOfMatches(in: line, range: NSRange(location: 0, length: (line as NSString).length)) > 1 {
                lastLine = lineRange.location
                continue
            }
            lastLine = lineRange.location
            let tokens = source.substring(with: match.range(at: 1)).components(separatedBy: "/")
            // "Q / W:   Previous Page / Next Page" names each key in turn.
            let actions = source.substring(with: match.range(at: 2)).components(separatedBy: " / ")
            for (index, token) in tokens.enumerated() {
                let action = actions.count == tokens.count ? actions[index] : actions.joined(separator: " / ")
                guard !token.contains("+") else { continue }
                let isHeld = token.lowercased().contains("hold")
                let bare = token.replacingOccurrences(of: #"\([^)]*\)"#, with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespaces)
                guard let key = Self.helpKey(bare), key.category != .function, !key.isArrow else { continue }
                let entry = RGSSControlEntry(input: input(for: key) ?? "key:\(key.rawValue)", name: action)
                if isHeld { held.append(entry) } else if !seen.contains(entry.input) {
                    seen.insert(entry.input)
                    entries.append(entry)
                }
            }
        }
        return entries + held.filter { !seen.contains($0.input) }
    }

    /// The input a key reaches: the game's tables first, then the classic
    /// Essentials table.
    func input(for key: GameKeyboardKey) -> String? {
        for input in Self.lookupOrder where usage.keyLists[input]?.contains(key) == true { return input }
        for (input, keys) in usage.keyLists.sorted(by: { $0.key < $1.key })
        where input.hasPrefix("input:") && keys.contains(key) {
            return input
        }
        return Self.classicKeys[key]
    }

    /// Hash keys inside a gamepad table (`getDefaultController`,
    /// `DEFAULT_PAD_BINDINGS`) are buttons, not keys: the nearest `def` or
    /// `NAME = {` line above says which table it is.
    private static func isGamepadTable(before location: Int, in source: NSString) -> Bool {
        var position = location
        for _ in 0..<80 where position > 0 {
            let line = source.lineRange(for: NSRange(location: position - 1, length: 0))
            let text = source.substring(with: line)
            if text.contains("def ") || text.contains("= {") || text.contains("={") {
                let lower = text.lowercased()
                return ["pad", "controller", "joy", "xinput", "mando"].contains { lower.contains($0) }
            }
            position = line.location
        }
        return false
    }

    private static func virtualKeys(_ list: String) -> [GameKeyboardKey] {
        list.split(separator: ",")
            .compactMap { integer($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            .compactMap(GameControlAnalyzer.virtualKey)
    }

    /// Key names as help screens and "Set the Controls" write them
    /// ("Shift", "Esc", "Pag Arriba", "Page Down", "Space").
    static func helpKey(_ raw: String) -> GameKeyboardKey? {
        let name = raw.trimmingCharacters(in: .whitespaces)
        switch name.lowercased() {
        case "enter", "intro", "return": return .enter
        case "space", "espacio", "spacebar", "barra espaciadora": return .space
        case "esc", "escape": return .escape
        case "shift", "mayús", "mayus": return .leftShift
        case "ctrl", "control": return .leftControl
        case "alt": return .leftAlt
        case "tab", "tabulador": return .tab
        case "page up", "pgup", "pag arriba", "re pág", "re pag": return .pageUp
        case "page down", "pgdn", "pag abajo", "av pág", "av pag": return .pageDown
        case "backspace", "retroceso": return .backspace
        case "home", "inicio": return .home
        case "end", "fin": return .end
        default: return keyName(name)
        }
    }

    // MARK: Queries

    private mutating func scanQueries(_ source: NSString, full: NSRange, weight: Int, gameplay sectionGameplay: Bool,
                                      listWindow: Bool = false, gameplayRanges: [NSRange] = []) {
        let text = source as String
        // A read guarded by `$scene.is_a?(Scene_Map)` only happens on the map.
        func isGameplay(_ range: NSRange) -> Bool {
            if sectionGameplay || gameplayRanges.contains(where: { NSLocationInRange(range.location, $0) }) { return true }
            let line = source.lineRange(for: NSRange(location: range.location, length: 0))
            return source.range(of: "Scene_Map", options: [], range: line).location != NSNotFound
        }
        let hasQuery = source.range(of: "?(").location != NSNotFound || source.range(of: "? (").location != NSNotFound
        if hasQuery {
            for match in Self.query.matches(in: text, range: full) {
                let name = source.substring(with: match.range(at: 3))
                if Self.directions.contains(name) { continue }
                if name.hasPrefix("MOUSE") { usage.usesMouse = true; continue }
                guard let context = Self.context(of: match.range, in: source) else { continue }
                let isPress = (match.range(at: 1).location != NSNotFound
                               && source.substring(with: match.range(at: 1)) == "press")
                    || (match.range(at: 2).location != NSNotFound
                        && source.substring(with: match.range(at: 2)) == "press")
                // `!Input.press?(Input::ALT)` beside `pbCanRun?` holds still; it
                // does not run.
                let role = Self.isNegated(match.range, in: source) ? nil : role(in: context, isPress: isPress)
                // `Input.trigger?(Input::ITEMKEYS[i])` reads every input in the list.
                if match.range(at: 4).location != NSNotFound, let list = inputLists[name] {
                    for item in list where !Self.directions.contains(item) {
                        record(canonicalInput(item), weight: weight, gameplay: isGameplay(match.range), role: role)
                    }
                    continue
                }
                if Self.isModifierCombo(match.range, input: canonicalInput(name), in: source) { continue }
                record(canonicalInput(name), weight: weight, gameplay: isGameplay(match.range), role: role)
                if listWindow, let up = Self.pageDirection(after: match.range, in: source) {
                    let input = canonicalInput(name)
                    if input != "C", input != "B", usage.inputs[input] != nil { usage.paging[input] = up }
                }
            }
            for match in Self.extendedQuery.matches(in: text, range: full) {
                guard let context = Self.context(of: match.range, in: source) else { continue }
                let key: GameKeyboardKey?
                if match.range(at: 2).location != NSNotFound {
                    key = GameControlAnalyzer.scancodeKey(source.substring(with: match.range(at: 2)))
                } else {
                    key = Self.integer(source.substring(with: match.range(at: 3))).flatMap(Self.keyboardVirtualKey)
                }
                guard let key, !key.isArrow,
                      !Self.isModifierCombo(match.range, input: "key:\(key.rawValue)", in: source),
                      !Self.isAlternativeToOKOrBack(match.range, in: source) else { continue }
                let isPress = source.substring(with: match.range(at: 1)) == "press"
                record("key:\(key.rawValue)", weight: weight, gameplay: isGameplay(match.range),
                       role: role(in: context, isPress: isPress))
            }
            for match in Self.keyboardQuery.matches(in: text, range: full) {
                guard let context = Self.context(of: match.range, in: source),
                      let key = Self.keyName(source.substring(with: match.range(at: 2))), !key.isArrow,
                      !Self.isModifierCombo(match.range, input: "key:\(key.rawValue)", in: source) else { continue }
                let isPress = source.substring(with: match.range(at: 1)) == "press"
                record("key:\(key.rawValue)", weight: weight, gameplay: isGameplay(match.range),
                       role: role(in: context, isPress: isPress))
            }
        }
        if source.range(of: ".call(").location != NSNotFound {
            for match in Self.keyStateCall.matches(in: text, range: full) {
                guard Self.context(of: match.range, in: source) != nil,
                      let code = Self.integer(source.substring(with: match.range(at: 1))) else { continue }
                if [1, 2, 4, 5, 6].contains(code) { usage.usesMouse = true; continue }
                guard let key = GameControlAnalyzer.virtualKey(code), !key.isArrow,
                      !Self.isModifierCombo(match.range, input: "key:\(key.rawValue)", in: source) else { continue }
                record("key:\(key.rawValue)", weight: weight, gameplay: isGameplay(match.range), role: nil)
            }
        }
    }

    private mutating func record(_ input: String, weight: Int, gameplay: Bool, role: GameControlPlan.Role?) {
        // A game-defined input (`Input::M`) is a button only when the game's
        // own key table says which key reaches it.
        if input.hasPrefix("input:"), usage.keyLists[input] == nil { return }
        usage.record(input, weight: weight, gameplay: gameplay, played: currentSectionIsMenu, role: role,
                     section: currentSection)
    }

    private func role(in context: MatchContext, isPress: Bool) -> GameControlPlan.Role? {
        func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
            regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
        }
        if isPress, matches(Self.roleContextRun, context.line) || matches(Self.roleContextRun, context.enclosingDef) {
            return .run
        }
        if matches(Self.roleContextRunToggle, context.nearby) { return .run }
        if matches(Self.roleContextItemLine, context.line) { return .item }
        if matches(Self.roleContextItem, context.nearby) { return .item }
        if matches(Self.roleContextMenu, context.nearby) { return .menu }
        if matches(Self.roleContextSpeed, context.nearby) { return .speed }
        return nil
    }

    static func isNegated(_ range: NSRange, in source: NSString) -> Bool {
        var position = range.location - 1
        while position >= 0, let scalar = UnicodeScalar(source.character(at: position)), scalar == " " {
            position -= 1
        }
        return position >= 0 && source.character(at: position) == UInt16(UInt8(ascii: "!"))
    }

    struct MatchContext {
        let line: String
        let nearby: String
        let enclosingDef: String
    }

    /// Context of a match, or nil when the line is a comment or the code only
    /// runs in debug mode.
    static func context(of range: NSRange, in source: NSString) -> MatchContext? {
        let lineRange = source.lineRange(for: NSRange(location: range.location, length: 0))
        let line = source.substring(with: lineRange)
        let trimmed = line.drop { $0 == " " || $0 == "\t" }
        // Comments, and debug prints (`p data if Input.trigger?(Input::CTRL)`).
        if trimmed.hasPrefix("#") || trimmed.hasPrefix("p ") || trimmed.hasPrefix("puts ")
            || trimmed.hasPrefix("print ") || trimmed.hasPrefix("echoln") { return nil }
        let lineText = line as NSString
        let hash = lineText.range(of: "#").location
        if hash != NSNotFound, hash < range.location - lineRange.location {
            let beforeHash = lineText.substring(to: hash)
            if !beforeHash.contains("\""), !beforeHash.contains("'") { return nil }
        }
        var start = lineRange.location
        for _ in 0..<3 where start > 0 {
            start = source.lineRange(for: NSRange(location: start - 1, length: 0)).location
        }
        var end = NSMaxRange(lineRange)
        if end < source.length { end = NSMaxRange(source.lineRange(for: NSRange(location: end, length: 0))) }
        let window = source.substring(with: NSRange(location: start, length: end - start))
        // VX and VX Ace call it $TEST: walking through walls with Ctrl, F9.
        if window.contains("$DEBUG") || window.contains("$TEST") { return nil }
        // Debug helpers (`debugControl`, `pbDebugF7`) and dev compiles
        // (Ctrl+Shift+F7 "Compile Text") are not play, nor a read that only
        // prints, nor one the game keeps for another player app (`$joiplay && …`).
        if line.lowercased().contains("debug") || window.lowercased().contains("compil") { return nil }
        let prefix = lineText.substring(to: max(0, min(range.location - lineRange.location, lineText.length)))
        if prefix.range(of: #"\$(?:joiplay|kirin)\s*&&\s*\(?\s*(?:Input\.)?$"#, options: .regularExpression) != nil
            || line.range(of: #"\bif\s+\$(?:joiplay|kirin)\b"#, options: .regularExpression) != nil {
            return nil
        }
        if NSMaxRange(lineRange) < source.length {
            let next = source.substring(with: source.lineRange(for: NSRange(location: NSMaxRange(lineRange), length: 0)))
                .trimmingCharacters(in: .whitespaces)
            if ["echoln", "p ", "puts ", "print "].contains(where: next.hasPrefix) { return nil }
        }
        let nearStart = lineRange.location > 0
            ? source.lineRange(for: NSRange(location: lineRange.location - 1, length: 0)).location : 0
        var nearEnd = NSMaxRange(lineRange)
        for _ in 0..<2 where nearEnd < source.length {
            nearEnd = NSMaxRange(source.lineRange(for: NSRange(location: nearEnd, length: 0)))
        }
        let nearby = source.substring(with: NSRange(location: nearStart, length: nearEnd - nearStart))
        var enclosingDef = ""
        let before = NSRange(location: 0, length: lineRange.location)
        let defRange = source.range(of: "def ", options: .backwards, range: before)
        if defRange.location != NSNotFound {
            enclosingDef = source.substring(with: source.lineRange(for: NSRange(location: defRange.location, length: 0)))
        }
        return MatchContext(line: line, nearby: nearby, enclosingDef: enclosingDef)
    }

    static func isExcluded(sectionName: String) -> Bool {
        var name = (sectionName as NSString).lastPathComponent.lowercased()
        if name.hasSuffix(".rb") { name.removeLast(3) }
        name = String(name.drop { $0.isNumber || $0 == "_" || $0 == " " || $0 == "-" })
        let compact = name.filter { $0.isLetter || $0.isNumber }
        // Title screens and intros only start the game (their key combos
        // delete saves or skip logos).
        for marker in ["debug", "editor", "compiler", "textentry", "keyboard", "teclado", "acentos", "win32",
                       "pluginmanager", "sceneintro", "introscene", "titlescreen", "pantalladetitulo", "titulo",
                       "título", "splashes", "exporter", "canvas", "tilesetscene", "rearranger", "mapscreenscene",
                       "textfield", "loadscreen", "screenload"] where compact.contains(marker) {
            return true
        }
        if compact == "load" || compact.hasSuffix("pscreenload") {
            return true
        }
        return ["input", "keys", "errors", "error", "controls", "controles", "mkxpinput"].contains(compact)
    }

    private static let gameplayClass = try! NSRegularExpression(
        pattern: #"^class[ \t]+(?:Scene_Map|Game_Player|PokeBattle_Scene|Scene_Battle|CommandMenuButtons|FightMenuButtons)\b"#,
        options: [.anchorsMatchLines])
    private static let topLevelEnd = try! NSRegularExpression(pattern: #"^end\b"#, options: [.anchorsMatchLines])

    /// `class Scene_Map` / `class Game_Player` reopened by another script (a
    /// following Pokémon, a field shortcut): its code runs on the map too.
    /// The same goes for the battle scene and its command menus reopened by a
    /// battle add-on (a stats view, a quick Poké Ball menu).
    static func gameplayClassRanges(in source: NSString) -> [NSRange] {
        guard ["Scene_Map", "Game_Player", "Battle", "MenuButtons"].contains(where: {
            source.range(of: $0).location != NSNotFound
        }) else { return [] }
        let full = NSRange(location: 0, length: source.length)
        return gameplayClass.matches(in: source as String, range: full).map { match in
            let rest = NSRange(location: NSMaxRange(match.range), length: source.length - NSMaxRange(match.range))
            let end = topLevelEnd.firstMatch(in: source as String, range: rest)?.range.location ?? source.length
            return NSRange(location: match.range.location, length: end - match.range.location)
        }
    }

    /// The menus a player opens while playing: the pause menu and the
    /// shortcut menus games add to it.
    static func isPlayMenu(sectionName: String) -> Bool {
        let compact = (sectionName as NSString).lastPathComponent.lowercased().filter { $0.isLetter }
        return ["pause", "pausa", "menu", "menú"].contains { compact.contains($0) }
    }

    private static let modifierRead = try! NSRegularExpression(
        pattern: #"Input::(?:CTRL|ALT|SHIFT)\b|(?:press|trigger|repeat)ex\?\(\s*(?:0x1[012]|1[678]|0xA[0-5]|:[LR]?(?:CTRL|ALT|SHIFT|CONTROL))\s*\)"#,
        options: [.caseInsensitive])
    private static let ternaryOnRead = try! NSRegularExpression(pattern: #"\)\s*\?\s*-?\d+\s*:"#)
    static let modifierInputs: Set<String> = [
        "CTRL", "ALT", "SHIFT", "key:leftControl", "key:rightControl", "key:leftAlt", "key:rightAlt",
        "key:leftShift", "key:rightShift"
    ]

    /// A read that is half of a key combination (Ctrl + P in a map exporter,
    /// Ctrl + Home) or a modifier changing another key (Ctrl to scroll two
    /// at a time): neither is a control of its own.
    static func isModifierCombo(_ range: NSRange, input: String, in source: NSString) -> Bool {
        func indent(_ text: String) -> Int { text.prefix { $0 == " " || $0 == "\t" }.count }
        func reads(_ text: String) -> Int { text.components(separatedBy: "?(").count - 1 }
        let line = source.lineRange(for: NSRange(location: range.location, length: 0))
        let lineText = source.substring(with: line)
        let lineRange = NSRange(location: 0, length: (lineText as NSString).length)
        // The conditions that enclose this line: the lines above it with
        // less indentation, up to two.
        var enclosing: [String] = []
        var start = line.location
        var depth = indent(lineText)
        for _ in 0..<4 where start > 0 && enclosing.count < 2 {
            let above = source.lineRange(for: NSRange(location: start - 1, length: 0))
            let aboveText = source.substring(with: above)
            if !aboveText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, indent(aboveText) < depth {
                enclosing.append(aboveText)
                depth = indent(aboveText)
            }
            start = above.location
        }
        if modifierInputs.contains(input) {
            return reads(lineText) >= 2 || ternaryOnRead.firstMatch(in: lineText, range: lineRange) != nil
                || enclosing.contains { reads($0) > 0 }
        }
        return ([lineText] + enclosing).contains { text in
            modifierRead.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
        }
    }

    private static let okOrBackRead = try! NSRegularExpression(pattern: #"Input::(?:B|C|BACK|USE)\b"#)

    /// A raw key read beside OK or Atrás (`Input::B || triggerex?(:X)`) is
    /// a second key for what those buttons already do.
    static func isAlternativeToOKOrBack(_ range: NSRange, in source: NSString) -> Bool {
        let line = source.substring(with: source.lineRange(for: NSRange(location: range.location, length: 0)))
        return okOrBackRead.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) != nil
    }

    /// The list windows every menu is built from (`SpriteWindow`,
    /// `Window_Selectable`).
    static func isListWindow(sectionName: String) -> Bool {
        let compact = (sectionName as NSString).lastPathComponent.lowercased().filter { $0.isLetter }
        return compact.contains("spritewindow") || compact.hasPrefix("window")
    }

    /// A read followed by a page move (`index - self.page_item_max`,
    /// `top_row += self.page_row_max`): true for a page up, false for down.
    static func pageDirection(after range: NSRange, in source: NSString) -> Bool? {
        var end = NSMaxRange(range)
        for _ in 0..<9 where end < source.length {
            end = NSMaxRange(source.lineRange(for: NSRange(location: end, length: 0)))
        }
        var following = source.substring(with: NSRange(location: NSMaxRange(range), length: end - NSMaxRange(range)))
        // Up to the next key read: the block of this one only.
        if let next = following.range(of: #"(?:repeat|trigger|press)\?\(\s*Input::(?!CTRL|ALT|SHIFT)"#,
                                       options: .regularExpression) {
            following = String(following[..<next.lowerBound])
        }
        guard following.contains("page_item_max") || following.contains("page_row_max") else { return nil }
        let up = following.range(of: #"-=?\s*(?:self\.)?page_(?:item|row)_max"#,
                                 options: .regularExpression) != nil
        let down = following.range(of: #"\+=?\s*(?:self\.)?page_(?:item|row)_max"#,
                                   options: .regularExpression) != nil
        return up == down ? nil : up
    }

    /// The battle screens: their command menus are played, not browsed
    /// (a Mega Evolution key, a quick Poké Ball menu).
    static func isBattleScene(sectionName: String) -> Bool {
        let compact = (sectionName as NSString).lastPathComponent.lowercased().filter { $0.isLetter }
        return compact.contains("battle")
            && ["scene", "ui", "menu", "command", "fight"].contains { compact.contains($0) }
    }

    static func isOverworld(sectionName: String) -> Bool {
        let compact = (sectionName as NSString).lastPathComponent.lowercased().filter { $0.isLetter }
        return ["scenemap", "gameplayer", "overworld", "walkrun", "field", "player"].contains { compact.contains($0) }
    }

    static func integer(_ text: String) -> Int? {
        let lower = text.lowercased()
        return lower.hasPrefix("0x") ? Int(lower.dropFirst(2), radix: 16) : Int(lower)
    }

    /// `triggerex?(65)` style codes are Windows virtual keys.
    static func keyboardVirtualKey(_ code: Int) -> GameKeyboardKey? {
        GameControlAnalyzer.virtualKey(code)
    }

    /// Key names used by keyboard modules: `M`, `KEY_M`, `LETTER_M`, `F5`…
    static func keyName(_ raw: String) -> GameKeyboardKey? {
        var name = raw.uppercased()
        for prefix in ["KEY_", "LETTER_", "VK_"] where name.hasPrefix(prefix) { name.removeFirst(prefix.count) }
        if let code = integer(name) { return GameControlAnalyzer.virtualKey(code) }
        return GameControlAnalyzer.scancodeKey(name)
    }
}
