import Foundation

/// Reads and writes the rules file (`~/Library/Application Support/Keyski/rules.json` by default).
public struct RuleStore: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    public static var defaultURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Keyski", isDirectory: true).appendingPathComponent("rules.json")
    }

    /// The saved document, or an empty one when nothing has been saved yet.
    public func load() throws -> KeyskiDocument {
        guard FileManager.default.fileExists(atPath: url.path) else { return KeyskiDocument() }
        return try Self.decode(Data(contentsOf: url))
    }

    /// Writes atomically, so a crash mid-save never leaves a half-written file.
    public func save(_ document: KeyskiDocument) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.encode(document).write(to: url, options: .atomic)
    }

    /// Moves an unreadable file aside (`rules.json.unreadable-<date>`) so a fresh start doesn't overwrite it.
    /// Returns where it went.
    @discardableResult
    public func quarantine(now: Date = Date()) throws -> URL {
        let stamp = ISO8601DateFormatter().string(from: now).replacingOccurrences(of: ":", with: "-")
        let dest = url.deletingLastPathComponent().appendingPathComponent("\(url.lastPathComponent).unreadable-\(stamp)")
        try FileManager.default.moveItem(at: url, to: dest)
        return dest
    }

    /// Deletes all but the newest `keep` files in `folder` whose names start with `prefix` (dated backups,
    /// whose names sort by date).
    public static func pruneBackups(in folder: URL, prefix: String, keep: Int) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: folder.path) else { return }
        let backups = names.filter { $0.hasPrefix(prefix) }.sorted(by: >)
        for name in backups.dropFirst(keep) { try? fm.removeItem(at: folder.appendingPathComponent(name)) }
    }

    public static func encode(_ document: KeyskiDocument) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(document)
    }

    public static func decode(_ data: Data) throws -> KeyskiDocument {
        try JSONDecoder().decode(KeyskiDocument.self, from: data)
    }
}
