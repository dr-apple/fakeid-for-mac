import CryptoKit
import Foundation

/// The enrolled face: unit vectors only, never images.
public struct Enrollment: Codable, Equatable {
    public static let currentVersion = 1
    /// Bound to the model: vectors of another network are meaningless.
    public var modelID: String
    public var version: Int
    public var created: Date
    public var vectors: [[Float]]

    public init(modelID: String, vectors: [[Float]], created: Date = Date()) {
        self.modelID = modelID
        self.version = Self.currentVersion
        self.created = created
        self.vectors = vectors
    }

    public func similarity(to v: [Float]) -> Float {
        vectors.map { Embedding.similarity($0, v) }.max() ?? -1
    }

    /// True if all vectors plausibly show the same person.
    public static func isConsistent(_ vectors: [[Float]], threshold: Float) -> Bool {
        guard let first = vectors.first else { return false }
        return vectors.dropFirst().allSatisfy { v in Embedding.similarity(first, v) >= threshold }
    }
}

/// AES-GCM sealed file. The key lives in the Keychain, so the file can be
/// neither read nor swapped without it.
public struct EnrollmentStore {
    public let url: URL

    public init(url: URL) { self.url = url }

    public func save(_ enrollment: Enrollment, key: SymmetricKey) throws {
        let sealed = try AES.GCM.seal(JSONEncoder().encode(enrollment), using: key).combined!
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        // Create the temporary file private from the start, then swap it in.
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString)")
        guard fm.createFile(atPath: tmp.path, contents: sealed, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        guard rename(tmp.path, url.path) == 0 else {
            try? fm.removeItem(at: tmp)
            throw CocoaError(.fileWriteUnknown)
        }
    }

    public func load(key: SymmetricKey, modelID: String) throws -> Enrollment {
        let box = try AES.GCM.SealedBox(combined: Data(contentsOf: url))
        let e = try JSONDecoder().decode(Enrollment.self, from: AES.GCM.open(box, using: key))
        guard e.version == Enrollment.currentVersion, e.modelID == modelID, !e.vectors.isEmpty,
              e.vectors.allSatisfy({ $0.count == 512 }) else { throw CocoaError(.coderInvalidValue) }
        return e
    }

    public var exists: Bool { FileManager.default.fileExists(atPath: url.path) }

    public func delete() throws { if exists { try FileManager.default.removeItem(at: url) } }
}
