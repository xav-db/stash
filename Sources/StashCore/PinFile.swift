import Foundation

/// Reads and writes pins as JSON at a fixed location, readable only by the current user.
///
/// Contract:
/// - The parent directory is created with mode `0700` and the file is written atomically
///   with mode `0600`, so a crash mid-write never leaves a truncated file.
/// - A missing file loads as an empty list. A corrupt file throws instead of silently
///   returning `[]`, so a later save never overwrites the user's pins with nothing.
public struct PinFile: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// `~/Library/Application Support/Stash/pins.json`
    public static func standard(fileManager: FileManager = .default) throws -> PinFile {
        let support = try fileManager.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return PinFile(url: support.appending(path: "Stash/pins.json"))
    }

    public func load() throws -> [Pin] {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
        return try Self.decoder.decode([Pin].self, from: data)
    }

    public func save(_ pins: [Pin]) throws {
        let fileManager = FileManager.default
        let directory = url.deletingLastPathComponent()
        try fileManager.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)

        let data = try Self.encoder.encode(pins)
        // Write to a private temp file first, then swap it in, so the file is never
        // world-readable even for an instant and never partially written.
        let temp = directory.appending(path: ".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        guard fileManager.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600])
        else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: temp.path])
        }
        // rename(2) atomically replaces any existing file on the same volume.
        guard rename(temp.path, url.path) == 0 else {
            let code = errno
            try? fileManager.removeItem(at: temp)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
