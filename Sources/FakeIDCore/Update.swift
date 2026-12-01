import CryptoKit
import Foundation

public struct SemanticVersion: Comparable, CustomStringConvertible {
    public let parts: [Int]

    public init?(_ s: String) {
        let fields = s.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = fields.compactMap { $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) ? Int($0) : nil }
        guard fields.count == 3, numbers.count == 3 else { return nil }
        parts = numbers
    }

    public var description: String { parts.map(String.init).joined(separator: ".") }
    public static func == (a: Self, b: Self) -> Bool { a.parts == b.parts }
    public static func < (a: Self, b: Self) -> Bool { a.parts.lexicographicallyPrecedes(b.parts) }
}

/// Content of update.json. The detached signature in update.json.sig covers
/// exactly these bytes; the hash in turn covers the archive.
public struct UpdateManifest: Codable, Equatable {
    public var version: String
    public var file: String
    public var sha256: String
    public var size: Int
    public var minimumSystemVersion: String
    public var notes: String

    public enum Failure: Error, Equatable { case badSignature, malformed }

    public static func verified(_ data: Data, signatureBase64: String, publicKeyBase64: String) throws -> UpdateManifest {
        guard let key = Data(base64Encoded: publicKeyBase64),
              let sig = Data(base64Encoded: signatureBase64.trimmingCharacters(in: .whitespacesAndNewlines)),
              let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: key),
              publicKey.isValidSignature(sig, for: data) else { throw Failure.badSignature }
        guard let m = try? JSONDecoder().decode(UpdateManifest.self, from: data),
              let v = SemanticVersion(m.version),
              SemanticVersion(m.minimumSystemVersion) != nil,
              m.file == "FakeID-\(v).zip",
              m.size > 0, m.size < 500_000_000,
              m.sha256.count == 64 else { throw Failure.malformed }
        return m
    }

    /// Downgrades are never offered, even if correctly signed.
    public func isUpgrade(from current: String, system: OperatingSystemVersion) -> Bool {
        guard let mine = SemanticVersion(current), let theirs = SemanticVersion(version),
              let need = SemanticVersion(minimumSystemVersion) else { return false }
        let have = [system.majorVersion, system.minorVersion, system.patchVersion]
        return theirs > mine && !have.lexicographicallyPrecedes(need.parts)
    }

    public func matches(file url: URL) throws -> Bool {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        var total = 0
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hash.update(data: chunk)
            total += chunk.count
        }
        return total == size && hash.finalize().map { String(format: "%02x", $0) }.joined() == sha256.lowercased()
    }
}
