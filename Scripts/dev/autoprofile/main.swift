// Prints the GameAutoProfile FGplay derives for each game folder given on the
// command line. Built by Scripts/dev/autoprofile.sh from the PlayerCore sources.
// `--dump DIR` also writes every decoded script section to DIR/<game>/.
import Foundation

var arguments = Array(CommandLine.arguments.dropFirst())
var dumpRoot: URL?
if let index = arguments.firstIndex(of: "--dump"), index + 1 < arguments.count {
    dumpRoot = URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
    arguments.removeSubrange(index...(index + 1))
}

let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
for path in arguments {
    let url = URL(fileURLWithPath: path, isDirectory: true)
    do {
        let detected = try EngineDetector.detectGame(in: url)
        let start = Date()
        let profile = GameAutoProfiler.profile(detected)
        let elapsed = Date().timeIntervalSince(start) * 1000
        print("== \(detected.title) [\(detected.engine.rawValue)] \(String(format: "%.0f", elapsed)) ms")
        print(String(decoding: try encoder.encode(profile), as: UTF8.self))
        if let dumpRoot {
            let folder = dumpRoot.appendingPathComponent(detected.title, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var sections: [RGSSScriptSection] = []
            switch GameAutoProfiler.scriptsLocation(for: detected) {
            case .file(let file):
                sections = (try? RGSSScriptArchiveReader.read(contentsOf: file).sections) ?? []
            case .archive(let archive, let entry):
                if let data = try? RGSSArchiveReader(url: archive).data(named: entry) {
                    sections = (try? RGSSScriptArchiveReader.read(data: data).sections) ?? []
                }
            case .none:
                break
            }
            sections += GameAutoProfiler.readLooseScripts(root: detected.rootURL, limits: .init())
            for (index, section) in sections.enumerated() {
                let safe = section.name.replacingOccurrences(of: "/", with: "_").prefix(80)
                try section.source.write(to: folder.appendingPathComponent(String(format: "%04d %@.rb", index, String(safe))),
                                         atomically: false, encoding: .utf8)
            }
        }
    } catch {
        print("== \(url.lastPathComponent): \(error.localizedDescription)")
    }
}
