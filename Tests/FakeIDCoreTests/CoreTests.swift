import CryptoKit
import XCTest
@testable import FakeIDCore

final class GeometryTests: XCTestCase {
    func testTransformRecoversTemplate() {
        let t = CGAffineTransform(translationX: 300, y: 120).rotated(by: 0.3).scaledBy(x: 2.5, y: 2.5)
        let s = FaceAlignment.template
        let moved = FacePoints(leftEye: s.leftEye.applying(t), rightEye: s.rightEye.applying(t),
                               nose: s.nose.applying(t), mouthLeft: s.mouthLeft.applying(t),
                               mouthRight: s.mouthRight.applying(t))
        let back = FaceAlignment.transform(from: moved)!
        for (p, q) in zip(moved.all, s.all) {
            XCTAssertEqual(p.applying(back).x, q.x, accuracy: 1e-6)
            XCTAssertEqual(p.applying(back).y, q.y, accuracy: 1e-6)
        }
    }

    func testDegenerateFace() {
        XCTAssertNil(FaceAlignment.transform(from: FacePoints(leftEye: .zero, rightEye: .zero, nose: .zero,
                                                             mouthLeft: .zero, mouthRight: .zero)))
    }

    func testOpennessIgnoresRotation() {
        let eye = [CGPoint(x: 0, y: 0), CGPoint(x: 5, y: 2), CGPoint(x: 10, y: 0), CGPoint(x: 5, y: -2)]
        let r = CGAffineTransform(rotationAngle: 0.5)
        let axis = CGPoint(x: 1, y: 0).applying(r)
        XCTAssertEqual(FaceAlignment.eyeOpenness(eye.map { $0.applying(r) }, axis: CGVector(dx: axis.x, dy: axis.y)),
                       0.4, accuracy: 1e-9)
    }

    func testSimilarityFailsClosed() {
        XCTAssertEqual(Embedding.similarity([], []), -1)
        XCTAssertEqual(Embedding.similarity([1], [1, 0]), -1)
        XCTAssertEqual(Embedding.similarity([.nan], [1]), -1)
        XCTAssertThrowsError(try Embedding.normalised([0, 0]))
    }
}

final class SessionTests: XCTestCase {
    let box = CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2)

    func frame(_ i: Int, open: Double = 0.3, sim: Float? = 0.8, box: CGRect? = nil, prop: Double = 1.1) -> FrameInput {
        FrameInput(time: Double(i) / 30, box: box ?? self.box, openness: open, proportion: prop, similarity: sim)
    }

    func testTrustedAcceptsAfterThreeMatches() {
        var s = UnlockSession(threshold: 0.5, requiresBlink: false)
        XCTAssertEqual(s.feed(frame(0)), .searching)
        XCTAssertEqual(s.feed(frame(1)), .searching)
        XCTAssertEqual(s.feed(frame(2)), .accepted)
    }

    func testPhotoNeverAccepted() {
        var s = UnlockSession(threshold: 0.5, requiresBlink: true)
        for i in 0..<3000 {
            let noise = Double((i * 7919) % 100) / 100 * 0.06 - 0.03
            XCTAssertNotEqual(s.feed(frame(i, open: 0.3 + noise)), .accepted)
        }
    }

    func testBlinkAccepted() {
        var s = UnlockSession(threshold: 0.5, requiresBlink: true)
        for i in 0..<10 { XCTAssertNotEqual(s.feed(frame(i)), .accepted) }
        for i in 10..<14 { XCTAssertEqual(s.feed(frame(i, open: 0.1, sim: nil)), .waitingForBlink) }
        XCTAssertEqual(s.feed(frame(14)), .accepted)
    }

    func testBlinkFollowedByStranger() {
        var s = UnlockSession(threshold: 0.5, requiresBlink: true)
        for i in 0..<10 { _ = s.feed(frame(i)) }
        for i in 10..<14 { _ = s.feed(frame(i, open: 0.1, sim: nil)) }
        XCTAssertNotEqual(s.feed(frame(14, sim: 0.1)), .accepted)
        XCTAssertNotEqual(s.feed(frame(15, sim: 0.1)), .accepted)
        XCTAssertEqual(s.feed(frame(16)), .searching)
    }

    func testTiltedPhotoIsNoBlink() {
        var s = UnlockSession(threshold: 0.5, requiresBlink: true)
        for i in 0..<10 { _ = s.feed(frame(i)) }
        for i in 10..<14 { _ = s.feed(frame(i, open: 0.1, sim: nil, prop: 0.7)) }
        XCTAssertNotEqual(s.feed(frame(14, prop: 0.8)), .accepted)
    }

    func testLongClosedEyesAreNoBlink() {
        var s = UnlockSession(threshold: 0.5, requiresBlink: true)
        for i in 0..<10 { _ = s.feed(frame(i)) }
        for i in 10..<50 { XCTAssertNotEqual(s.feed(frame(i, open: 0.1)), .accepted) }
        XCTAssertNotEqual(s.feed(frame(50)), .accepted)
    }

    func testFaceSwapRestarts() {
        var s = UnlockSession(threshold: 0.5, requiresBlink: false)
        _ = s.feed(frame(0)); _ = s.feed(frame(1))
        XCTAssertEqual(s.feed(frame(2, box: CGRect(x: 0, y: 0, width: 0.2, height: 0.2))), .searching)
    }

    func testGapRestarts() {
        var s = UnlockSession(threshold: 0.5, requiresBlink: false)
        _ = s.feed(frame(0)); _ = s.feed(frame(1))
        XCTAssertEqual(s.feed(frame(60)), .searching)
    }

    func testStrangerRejected() {
        var s = UnlockSession(threshold: 0.5, requiresBlink: false)
        var v = UnlockSession.Verdict.searching
        for i in 0..<25 { v = s.feed(frame(i, sim: 0.1)) }
        XCTAssertEqual(v, .rejected)
    }
}

final class PolicyTests: XCTestCase {
    func testTwoPasswordFailuresSuspend() {
        var p = AttemptPolicy()
        p.passwordFailed(); XCTAssertTrue(p.mayUnlock)
        p.passwordFailed(); XCTAssertFalse(p.mayUnlock)
        p.unlockedManually(); XCTAssertFalse(p.mayUnlock)
        p.passwordSaved(); XCTAssertTrue(p.mayUnlock)
    }

    func testRejectedScansNeedManualUnlock() {
        var p = AttemptPolicy()
        for _ in 0..<5 { p.scanRejected() }
        XCTAssertFalse(p.mayUnlock)
        p.unlockedManually(); XCTAssertTrue(p.mayUnlock)
    }

    func testGateIgnoresInputRightAfterLocking() {
        var g = ScanGate()
        g.locked(at: 100)
        XCTAssertFalse(g.shouldStart(now: 101, lastInput: 101))
        XCTAssertFalse(g.shouldStart(now: 110, lastInput: 104))
        XCTAssertTrue(g.shouldStart(now: 110, lastInput: 109))
        XCTAssertFalse(g.shouldStart(now: 111, lastInput: 109))
        XCTAssertTrue(g.shouldStart(now: 120, lastInput: 119))
    }

    func testGateWakeStartsOnceAndOnlyWhenLocked() {
        var g = ScanGate()
        g.displaySlept(); g.displayWoke()
        XCTAssertFalse(g.shouldStart(now: 1, lastInput: 1))
        g.locked(at: 10); g.displaySlept()
        XCTAssertFalse(g.shouldStart(now: 50, lastInput: 49))
        g.displayWoke()
        XCTAssertTrue(g.shouldStart(now: 51, lastInput: 0))
        XCTAssertFalse(g.shouldStart(now: 52, lastInput: 0))
    }
}

final class StoreTests: XCTestCase {
    func testRoundTripTamperAndPermissions() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = EnrollmentStore(url: dir.appendingPathComponent("face.bin"))
        let key = SymmetricKey(size: .bits256)
        let e = Enrollment(modelID: "m", vectors: [[Float](repeating: 0.5, count: 512)],
                           created: Date(timeIntervalSince1970: 1000))
        try store.save(e, key: key)
        XCTAssertEqual(try store.load(key: key, modelID: "m"), e)
        XCTAssertThrowsError(try store.load(key: key, modelID: "other"))
        XCTAssertThrowsError(try store.load(key: SymmetricKey(size: .bits256), modelID: "m"))
        let mode = try FileManager.default.attributesOfItem(atPath: store.url.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        var raw = try Data(contentsOf: store.url)
        raw[raw.count / 2] ^= 1
        try raw.write(to: store.url)
        XCTAssertThrowsError(try store.load(key: key, modelID: "m"))
    }
}

final class UpdateTests: XCTestCase {
    let key = Curve25519.Signing.PrivateKey()
    var pub: String { key.publicKey.rawRepresentation.base64EncodedString() }

    func signed(_ m: UpdateManifest) throws -> (Data, String) {
        let d = try JSONEncoder().encode(m)
        return (d, try key.signature(for: d).base64EncodedString())
    }

    func manifest(_ v: String, file: String? = nil) -> UpdateManifest {
        UpdateManifest(version: v, file: file ?? "FakeID-\(v).zip", sha256: String(repeating: "a", count: 64),
                       size: 10, minimumSystemVersion: "14.0.0", notes: "")
    }

    func testSignature() throws {
        let (d, s) = try signed(manifest("1.2.0"))
        XCTAssertEqual(try UpdateManifest.verified(d, signatureBase64: s, publicKeyBase64: pub).version, "1.2.0")
        var bad = d; bad[5] ^= 1
        XCTAssertThrowsError(try UpdateManifest.verified(bad, signatureBase64: s, publicKeyBase64: pub))
        let other = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString()
        XCTAssertThrowsError(try UpdateManifest.verified(d, signatureBase64: s, publicKeyBase64: other))
        XCTAssertThrowsError(try UpdateManifest.verified(d, signatureBase64: s, publicKeyBase64: ""))
    }

    func testPathInFileNameRefused() throws {
        let (d, s) = try signed(manifest("1.2.0", file: "../evil.zip"))
        XCTAssertThrowsError(try UpdateManifest.verified(d, signatureBase64: s, publicKeyBase64: pub))
    }

    func testVersions() {
        let os = OperatingSystemVersion(majorVersion: 15, minorVersion: 0, patchVersion: 0)
        XCTAssertTrue(manifest("1.10.0").isUpgrade(from: "1.9.9", system: os))
        XCTAssertFalse(manifest("1.2.0").isUpgrade(from: "1.2.0", system: os))
        XCTAssertFalse(manifest("1.1.9").isUpgrade(from: "1.2.0", system: os))
        XCTAssertFalse(manifest("2.0.0").isUpgrade(from: "1.0.0", system: .init(majorVersion: 13, minorVersion: 9, patchVersion: 0)))
        XCTAssertNil(SemanticVersion("1.2"))
        XCTAssertNil(SemanticVersion("1.2.x"))
    }

    func testArchiveHash() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("hello".utf8).write(to: url)
        var m = manifest("1.0.0"); m.size = 5
        m.sha256 = "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"
        XCTAssertTrue(try m.matches(file: url))
        m.size = 6
        XCTAssertFalse(try m.matches(file: url))
    }
}

final class PoseGuideTests: XCTestCase {
    let me: [Float] = [1, 0], other: [Float] = [0, 1]

    func run(_ g: inout PoseGuide, from t: Double, yaw: Double, pitch: Double, frames: Int = 40) -> Double {
        for i in 0..<frames { _ = g.feed(time: t + Double(i) * 0.1, yaw: yaw, pitch: pitch, vector: me) }
        return t + Double(frames) * 0.1
    }

    func testAllPosesWithCameraAboveEyes() {
        var g = PoseGuide()
        var t = run(&g, from: 0, yaw: 0.05, pitch: 0.2, frames: 12)
        XCTAssertEqual(g.pose, .left)
        t = run(&g, from: t, yaw: 0.3, pitch: 0.2, frames: 12)
        XCTAssertEqual(g.pose, .right)
        t = run(&g, from: t, yaw: 0.3, pitch: 0.2, frames: 12)
        XCTAssertEqual(g.pose, .right, "same side must not count twice")
        t = run(&g, from: t, yaw: -0.25, pitch: 0.2, frames: 12)
        XCTAssertEqual(g.pose, .up)
        t = run(&g, from: t, yaw: 0, pitch: 0.05, frames: 12)
        XCTAssertEqual(g.pose, .down)
        _ = run(&g, from: t, yaw: 0, pitch: 0.35, frames: 12)
        XCTAssertNil(g.pose)
        XCTAssertEqual(g.vectors.count, 20)
        XCTAssertEqual(g.progress, 1)
    }

    /// Regression: unreachable poses left the user stuck at "turn left".
    func testNeverHangsAfterFront() {
        var g = PoseGuide()
        _ = run(&g, from: 0, yaw: 0, pitch: 0, frames: 700)
        XCTAssertNil(g.pose)
        XCTAssertEqual(g.vectors.count, 4)
    }

    func testFrontIsMandatory() {
        var g = PoseGuide()
        _ = run(&g, from: 0, yaw: 0.4, pitch: 0, frames: 700)
        XCTAssertEqual(g.pose, .front)
    }

    func testHintsAndSecondPerson() {
        var g = PoseGuide()
        _ = run(&g, from: 0, yaw: 0, pitch: 0, frames: 12)
        XCTAssertEqual(g.feed(time: 2, yaw: 0.05, pitch: 0, vector: me), .further)
        XCTAssertEqual(g.feed(time: 2.1, yaw: 0.7, pitch: 0, vector: nil), .tooFar)
        XCTAssertEqual(g.feed(time: 2.2, yaw: 0.3, pitch: 0, vector: other), .unclear)
        XCTAssertEqual(g.vectors.count, 4)
    }
}
