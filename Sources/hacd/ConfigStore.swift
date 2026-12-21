import Foundation
import HACCore

struct ConfigStore {
    let directory: URL

    var file: URL { directory.appendingPathComponent("config.json") }

    func load() -> Result<Config, Error> {
        guard FileManager.default.fileExists(atPath: file.path) else { return .success(.default) }
        return Result {
            let config = try JSONDecoder().decode(Config.self, from: Data(contentsOf: file))
            let errors = config.validationErrors()
            guard errors.isEmpty else { throw PFError(description: errors.joined(separator: ", ")) }
            return config
        }
    }

    func save(_ config: Config) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(config).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
    }
}
