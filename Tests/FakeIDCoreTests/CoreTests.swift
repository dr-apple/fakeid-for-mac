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

    @discardableResult
    func feed(_ g: inout PoseGuide, _ t: Double, _ yaw: Double, _ pitch: Double, _ v: [Float]?) -> PoseGuide.Hint {
        g.feed(time: t, yaw: yaw, pitch: pitch, sample: v.map { .init(time: t, yaw: yaw, pitch: pitch, vector: $0) })
    }

    func run(_ g: inout PoseGuide, from t: Double, yaw: Double, pitch: Double, frames: Int = 40) -> Double {
        for i in 0..<frames { feed(&g, t + Double(i) * 0.1, yaw, pitch, me) }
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
        XCTAssertEqual(feed(&g, 2, 0.05, 0, me), .further)
        XCTAssertEqual(feed(&g, 2.1, 0.7, 0, nil), .tooFar)
        XCTAssertEqual(feed(&g, 2.2, 0.3, 0, other), .unclear(0))
        XCTAssertEqual(g.vectors.count, 4)
    }
}

final class PipelineTests: XCTestCase {
    /// Regression: on a slow Mac frames piled up and the window froze.
    func testSlowMacDropsFramesAndStopsAtOnce() {
        let lock = NSLock()
        var detecting = 0, embedding = 0, maxDetecting = 0, maxEmbedding = 0, outputs = 0, samples = 0
        let p = FramePipeline<Int, Int, Int>(detect: { b in
            lock.withLock { detecting += 1; maxDetecting = max(maxDetecting, detecting) }
            usleep(30_000)
            lock.withLock { detecting -= 1 }
            return b
        }, embed: { b, _ in
            lock.withLock { embedding += 1; maxEmbedding = max(maxEmbedding, embedding) }
            usleep(300_000)
            lock.withLock { embedding -= 1 }
            return b
        })
        p.start(onOutput: { o in
            lock.withLock { outputs += 1; if let s = o.sample { samples += 1; XCTAssertLessThan(s.time, o.time); XCTAssertEqual(s.face, s.vector) } }
        }, onError: { _ in XCTFail() })
        var accepted = 0
        for i in 0..<150 {
            let t = Date()
            if p.submit(i, time: Double(i) * 0.01) { accepted += 1 }
            XCTAssertLessThan(Date().timeIntervalSince(t), 0.02)
            usleep(10_000)
        }
        let t = Date()
        p.stop()
        XCTAssertLessThan(Date().timeIntervalSince(t), 0.02)
        let after = lock.withLock { outputs }
        usleep(500_000)
        lock.withLock {
            XCTAssertLessThan(accepted, 100)
            XCTAssertGreaterThan(outputs, 10, "detection must not wait for the slow embedding")
            XCTAssertGreaterThan(samples, 1)
            XCTAssertEqual(maxDetecting, 1)
            XCTAssertEqual(maxEmbedding, 1)
            XCTAssertLessThanOrEqual(outputs - after, 1)
        }
        XCTAssertFalse(p.submit(1, time: 99))
    }

    func testRestartDoesNotSeeOldSample() {
        let gate = DispatchSemaphore(value: 0), got = expectation(description: "frame")
        got.assertForOverFulfill = false
        let p = FramePipeline<Int, Int, Int>(detect: { $0 }, embed: { b, _ in gate.wait(); return b })
        p.start(onOutput: { _ in got.fulfill() }, onError: { _ in })
        p.submit(1, time: 0)
        wait(for: [got], timeout: 2)
        p.stop()
        let second = expectation(description: "second")
        p.start(onOutput: { o in XCTAssertNil(o.sample); second.fulfill() }, onError: { _ in })
        gate.signal()
        usleep(100_000)
        p.submit(2, time: 1)
        wait(for: [second], timeout: 2)
        gate.signal()
    }
}

final class LateSampleTests: XCTestCase {
    let box = CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2)

    func testSampleFromBeforeTrackingIsIgnored() {
        var s = UnlockSession(threshold: 0.5, requiresBlink: false)
        for i in 0..<10 {
            XCTAssertEqual(s.feed(FrameInput(time: 1 + Double(i) / 30, box: box, openness: 0.3, proportion: 1.1,
                                             similarity: 0.9, sampleTime: 0.9)), .searching)
        }
    }

    func testSampleFromBeforeBlinkDoesNotConfirm() {
        var s = UnlockSession(threshold: 0.5, requiresBlink: true)
        func f(_ i: Int, _ open: Double, _ sim: Float?, _ t: Int) -> FrameInput {
            FrameInput(time: Double(i) / 30, box: box, openness: open, proportion: 1.1, similarity: sim, sampleTime: Double(t) / 30)
        }
        for i in 0..<10 { _ = s.feed(f(i, 0.3, 0.9, i)) }
        for i in 10..<14 { _ = s.feed(f(i, 0.1, nil, i)) }
        XCTAssertEqual(s.feed(f(14, 0.3, 0.9, 9)), .waitingForBlink)
        XCTAssertEqual(s.feed(f(15, 0.3, 0.9, 15)), .accepted)
    }
}

final class PromptTrackerTests: XCTestCase {
    func testOnlySystemDialogsAreOffered() {
        var t = PromptTracker()
        XCTAssertNil(t.feed(owner: nil) { _ in true })
        XCTAssertNil(t.feed(owner: 5) { _ in false })
        XCTAssertNil(t.take())
        XCTAssertEqual(t.feed(owner: 7) { $0 == 7 }, 7)
        XCTAssertEqual(t.take(), 7)
    }

    func testOneAttemptPerDialog() {
        var t = PromptTracker()
        t.feed(owner: 7) { _ in true }
        XCTAssertEqual(t.take(), 7)
        XCTAssertNil(t.take())
        XCTAssertNil(t.feed(owner: 7) { _ in true })
        XCTAssertNil(t.feed(owner: nil) { _ in true })
        XCTAssertEqual(t.feed(owner: 7) { _ in true }, 7)
    }

    func testOfferEndsWhenAnotherProcessTakesOver() {
        var t = PromptTracker()
        t.feed(owner: 7) { $0 == 7 }
        XCTAssertNil(t.feed(owner: 8) { $0 == 7 })
        XCTAssertNil(t.take())
    }
}

final class FrontRestartTests: XCTestCase {
    let me: [Float] = [1, 0], other: [Float] = [0, 1]

    func feed(_ g: inout PoseGuide, _ t: Double, _ v: [Float]) -> PoseGuide.Hint {
        g.feed(time: t, yaw: 0, pitch: 0, sample: .init(time: t, yaw: 0, pitch: 0, vector: v))
    }

    /// Regression: a bad first picture blocked enrolment at "look straight ahead".
    func testBadFirstPictureIsReplaced() {
        var g = PoseGuide()
        XCTAssertEqual(feed(&g, 0, other), .hold)
        XCTAssertEqual(feed(&g, 0.3, me), .unclear(0))
        for i in 2...10 { _ = feed(&g, Double(i) * 0.3, me) }
        XCTAssertEqual(g.pose, .left)
        XCTAssertEqual(g.vectors, [me, me, me, me])
    }

    func testTwoPeopleTakingTurnsNeverFinishFront() {
        var g = PoseGuide()
        for i in 0..<200 { _ = feed(&g, Double(i) * 0.3, i % 2 == 0 ? me : other) }
        XCTAssertEqual(g.pose, .front)
        XCTAssertLessThanOrEqual(g.vectors.count, 1)
    }
}

final class FlashTests: XCTestCase {
    struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state
        }
    }

    /// Plays a challenge to a simulated camera at 30 fps.
    func run(seed: UInt64, delay: TimeInterval = 0.08, face: Float, surround: Float? = 0.002,
             drift: Float = 0, noise: Float = 0.004, colours: [FlashChallenge.Colour]? = nil) -> FlashChallenge.Result {
        var g = Seeded(state: seed)
        var c = colours.map(FlashChallenge.init) ?? FlashChallenge.random(using: &g)
        let start = 100.0
        for i in c.colours.indices { c.shown(at: start + Double(i) * FlashChallenge.segment) }
        let end = start + Double(c.colours.count) * FlashChallenge.segment
        c.finished(at: end)
        func noisy() -> Float { Float.random(in: -noise...noise, using: &g) }
        var t = start - 0.2
        while t < end + 0.3 {
            let seen = t - delay
            let k = Int(floor((seen - start) / FlashChallenge.segment))
            let sign: Float = (0..<c.colours.count).contains(k) ? (c.colours[k] == .red ? 1 : -1) : 0
            let d = drift * Float(t - start)
            func colour(_ amp: Float) -> SIMD3<Float> {
                SIMD3(0.5 + sign * amp + d + noisy(), 0.4, 0.35 - sign * amp + noisy())
            }
            c.feed(time: t, colour: FrameColour(face: colour(face), surround: surround.map(colour)))
            t += 1.0 / 30
        }
        return c.evaluate()
    }

    func testRandomOrderIsBalanced() {
        var g = Seeded(state: 1)
        for _ in 0..<50 {
            let c = FlashChallenge.random(using: &g)
            XCTAssertEqual(c.colours.filter { $0 == .red }.count, 4)
            XCTAssertGreaterThanOrEqual(zip(c.colours, c.colours.dropFirst()).filter { $0 != $1 }.count, 2)
        }
    }

    func testRealFacePasses() {
        for seed: UInt64 in 1...20 {
            let r = run(seed: seed, delay: 0.03 + Double(seed % 5) * 0.05, face: 0.05)
            XCTAssertTrue(r.passed, "\(seed): \(r)")
        }
    }

    func testScreenWithoutResponseFails() {
        for seed: UInt64 in 1...50 {
            let r = run(seed: seed, face: 0, surround: 0, drift: 0.02)
            XCTAssertFalse(r.passed, "\(seed): \(r)")
        }
    }

    func testWholePictureChangingFails() {
        // A glossy phone reflects the screen everywhere, not just on the face.
        let r = run(seed: 3, face: 0.05, surround: 0.05)
        XCTAssertFalse(r.passed, "\(r)")
    }

    func testWrongOrderFails() {
        // A video made for another order is out of step.
        var g = Seeded(state: 9)
        let real = FlashChallenge.random(using: &g)
        var c = FlashChallenge.random(using: &g)
        while c.colours == real.colours { c = FlashChallenge.random(using: &g) }
        let start = 100.0
        for i in c.colours.indices { c.shown(at: start + Double(i) * FlashChallenge.segment) }
        c.finished(at: start + 2)
        var t = start - 0.2
        while t < start + 2.3 {
            let k = Int(floor((t - 0.08 - start) / FlashChallenge.segment))
            let sign: Float = (0..<8).contains(k) ? (real.colours[k] == .red ? 1 : -1) : 0
            c.feed(time: t, colour: FrameColour(face: SIMD3(0.5 + sign * 0.05, 0.4, 0.35 - sign * 0.05), surround: nil))
            t += 1.0 / 30
        }
        let r = c.evaluate()
        // Two orders can partly agree; it must not be a clear match.
        XCTAssertLessThan(r.correlation, 0.95, "\(r)")
    }

    func testUnfinishedChallengeFails() {
        var c = FlashChallenge(colours: [.red, .blue, .red, .blue])
        c.shown(at: 1)
        c.feed(time: 1.1, colour: FrameColour(face: SIMD3(0.6, 0.4, 0.3), surround: nil))
        XCTAssertFalse(c.evaluate().passed)
    }
}

final class ColourMeterTests: XCTestCase {
    func testFaceAndCornersAreMeasuredApart() {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 640, 480, kCVPixelFormatType_32BGRA, nil, &buffer)
        let b = buffer!
        // Face box in Vision terms: x 0.4...0.6, y 0.3...0.7 (bottom-up).
        let box = CGRect(x: 0.4, y: 0.3, width: 0.2, height: 0.4)
        CVPixelBufferLockBaseAddress(b, [])
        let base = CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(b)
        for y in 0..<480 {
            for x in 0..<640 {
                let inFace = box.contains(CGPoint(x: Double(x) / 640, y: 1 - Double(y) / 480))
                let p = base + y * stride + x * 4
                (p[0], p[1], p[2], p[3]) = inFace ? (40, 100, 200, 255) : (200, 50, 20, 255) // BGRA
            }
        }
        CVPixelBufferUnlockBaseAddress(b, [])
        let c = ColourMeter.measure(b, box: box)!
        XCTAssertEqual(c.face.x, 200 / 255, accuracy: 0.01)
        XCTAssertEqual(c.face.z, 40 / 255, accuracy: 0.01)
        XCTAssertEqual(c.surround!.x, 20 / 255, accuracy: 0.01)
        XCTAssertEqual(c.surround!.z, 200 / 255, accuracy: 0.01)
    }
}
