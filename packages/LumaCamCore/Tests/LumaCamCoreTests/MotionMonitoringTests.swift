import XCTest
import Testing
@testable import LumaCamCore

final class MotionMonitoringTests: XCTestCase {
    private func feed(_ tracker: inout MotionActivityTracker, motion: Bool, from: Double, through: Double) -> MotionActivity {
        var result = MotionActivity(intensity: 0, shouldChime: false)
        for tick in Int(from * 4)...Int(through * 4) { result = tracker.observe(motion: motion, at: Double(tick) / 4) }
        return result
    }

    func testBothAlertsWaitForContinuousMotionAtDifferentFrameRates() {
        for interval in [0.25, 0.5, 1.0] {
            var tracker = MotionActivityTracker(minimumMotionDuration: 3)
            _ = feed(&tracker, motion: false, from: 0, through: 60)
            for tick in 0..<Int(3 / interval) {
                let result = tracker.observe(motion: true, at: 60.25 + Double(tick) * interval)
                XCTAssertEqual(result.intensity, 0)
                XCTAssertFalse(result.shouldChime)
            }
            let qualified = tracker.observe(motion: true, at: 63.25)
            XCTAssertEqual(qualified.intensity, 0.12, accuracy: 0.001)
            XCTAssertTrue(qualified.shouldChime)
            XCTAssertFalse(tracker.observe(motion: true, at: 63.5).shouldChime)
            XCTAssertEqual(feed(&tracker, motion: true, from: 63.75, through: 73.25).intensity, 1, accuracy: 0.001)
        }
    }

    func testBriefFlashesAndRepeatedBurstsDoNotAccumulateOrConsumeArmedChime() {
        var tracker = MotionActivityTracker(minimumMotionDuration: 3)
        _ = feed(&tracker, motion: false, from: 0, through: 60)
        for start in stride(from: 60.25, through: 75.25, by: 3) {
            let burst = feed(&tracker, motion: true, from: start, through: start + 2.5)
            XCTAssertEqual(burst.intensity, 0)
            XCTAssertFalse(burst.shouldChime)
            XCTAssertEqual(tracker.observe(motion: false, at: start + 2.75).intensity, 0)
        }
        XCTAssertEqual(feed(&tracker, motion: true, from: 78.25, through: 81).intensity, 0)
        let qualified = tracker.observe(motion: true, at: 81.25)
        XCTAssertGreaterThan(qualified.intensity, 0)
        XCTAssertTrue(qualified.shouldChime, "Rejected dust must not consume the armed chime")
        _ = feed(&tracker, motion: false, from: 81.5, through: 90)
        XCTAssertFalse(feed(&tracker, motion: true, from: 90.25, through: 93.25).shouldChime)
        _ = feed(&tracker, motion: false, from: 93.5, through: 153.5)
        XCTAssertTrue(feed(&tracker, motion: true, from: 153.75, through: 156.75).shouldChime)
    }

    func testGapsClockReversalAndResetDiscardPendingMotionAndQuiet() {
        for restart in [5.0, -1.0] {
            var tracker = MotionActivityTracker(minimumMotionDuration: 3)
            _ = feed(&tracker, motion: true, from: 0, through: 2.75)
            XCTAssertEqual(tracker.observe(motion: true, at: restart).intensity, 0)
            XCTAssertEqual(tracker.minimumMotionDuration, 3)
        }
        var tracker = MotionActivityTracker(minimumMotionDuration: 3)
        _ = feed(&tracker, motion: false, from: 0, through: 60)
        _ = feed(&tracker, motion: true, from: 60.25, through: 63)
        tracker.reset()
        XCTAssertEqual(feed(&tracker, motion: true, from: 63.25, through: 66).intensity, 0)
        XCTAssertFalse(tracker.observe(motion: true, at: 66.25).shouldChime)
        XCTAssertEqual(tracker.observe(motion: true, at: .nan).intensity, 0)
        XCTAssertEqual(tracker.observe(motion: true, at: 70).intensity, 0)
    }

    func testConfirmedAlertFadesWhileNextBurstMustQualifyAgain() {
        var tracker = MotionActivityTracker(minimumMotionDuration: 3)
        let peak = feed(&tracker, motion: true, from: 0, through: 6).intensity
        XCTAssertGreaterThan(peak, 0.12)
        _ = tracker.observe(motion: false, at: 6.25)
        XCTAssertEqual(tracker.observe(motion: true, at: 6.5).intensity, peak, accuracy: 0.001)
        XCTAssertLessThan(feed(&tracker, motion: true, from: 6.75, through: 9.25).intensity, peak)
        XCTAssertFalse(tracker.observe(motion: true, at: 9.5).shouldChime)
        XCTAssertEqual(feed(&tracker, motion: false, from: 9.75, through: 15.5).intensity, 0)
    }

    func testSyntheticFramesRejectStillNoiseAndGlobalBrightnessButDetectObject() {
        var detector = MotionFrameDetector()
        let still = [UInt8](repeating: 80, count: 64 * 36)
        XCTAssertFalse(detector.observe(still))
        XCTAssertFalse(detector.observe(still))
        XCTAssertFalse(detector.observe(still.enumerated().map { UInt8(Int($0.element) + ($0.offset % 5) - 2) }))
        XCTAssertFalse(detector.observe([UInt8](repeating: 120, count: still.count)))
        var object = [UInt8](repeating: 120, count: still.count)
        for y in 10..<18 { for x in 20..<30 { object[y * 64 + x] = 220 } }
        XCTAssertTrue(detector.observe(object))
        detector.reset()
        XCTAssertFalse(detector.observe(object))
        XCTAssertFalse(detector.observe([]))
        XCTAssertFalse(detector.observe(still))
        XCTAssertFalse(detector.observe([0, 255]))
    }

    func testSustainedMotionRampsOverTenSecondsAtDifferentFrameRates() {
        for interval in [0.25, 0.5, 1.0] {
            var activity = MotionActivityTracker(minimumMotionDuration: 0)
            XCTAssertEqual(activity.observe(motion: true, at: 0).intensity, 0.12, accuracy: 0.001)
            var last = 0.12
            for tick in 1...Int(10 / interval) {
                let next = activity.observe(motion: true, at: Double(tick) * interval).intensity
                XCTAssertGreaterThanOrEqual(next, last)
                if Double(tick) * interval < 9 { XCTAssertLessThan(next, 1) }
                last = next
            }
            XCTAssertEqual(last, 1, accuracy: 0.001)
        }
    }

    func testBriefMotionStaysGentleThenFadesGradually() {
        var activity = MotionActivityTracker(minimumMotionDuration: 0)
        let brief = feed(&activity, motion: true, from: 0, through: 0.25).intensity
        XCTAssertLessThan(brief, 0.2)
        XCTAssertEqual(feed(&activity, motion: false, from: 0.5, through: 1.25).intensity, brief, accuracy: 0.001)
        let middle = feed(&activity, motion: false, from: 1.5, through: 3.75).intensity
        XCTAssertGreaterThan(middle, 0)
        XCTAssertLessThan(middle, brief)
        XCTAssertEqual(feed(&activity, motion: false, from: 4, through: 6.25).intensity, 0)
        XCTAssertEqual(activity.observe(motion: true, at: 6.5).intensity, 0.12, accuracy: 0.001)
    }

    func testRepeatedShortPausesPreserveButDoNotBuildActivity() {
        var activity = MotionActivityTracker(minimumMotionDuration: 0)
        let before = feed(&activity, motion: true, from: 0, through: 4).intensity
        _ = feed(&activity, motion: false, from: 4.25, through: 4.75)
        let after = activity.observe(motion: true, at: 5).intensity
        XCTAssertEqual(after, before, accuracy: 0.001)
        _ = feed(&activity, motion: false, from: 5.25, through: 5.75)
        XCTAssertEqual(activity.observe(motion: true, at: 6).intensity, before, accuracy: 0.001)
        activity.reset()
        XCTAssertEqual(activity.observe(motion: false, at: 20).intensity, 0)
    }

    func testQuietChimeRequiresContinuousObservationsAndRearmsAfterSixtySeconds() {
        var activity = MotionActivityTracker(minimumMotionDuration: 0)
        XCTAssertFalse(activity.observe(motion: true, at: 0).shouldChime)
        _ = feed(&activity, motion: false, from: 0.25, through: 59.75)
        XCTAssertFalse(activity.observe(motion: true, at: 60).shouldChime)
        _ = feed(&activity, motion: false, from: 60.25, through: 120)
        XCTAssertTrue(activity.observe(motion: true, at: 120.25).shouldChime)
        XCTAssertFalse(activity.observe(motion: true, at: 120.5).shouldChime)
        _ = activity.observe(motion: false, at: 120.75)
        XCTAssertFalse(activity.observe(motion: true, at: 190).shouldChime, "Missing frames are not observed quiet")
        activity.reset()
        XCTAssertFalse(activity.observe(motion: true, at: 200).shouldChime)
    }

    func testSlowLowContrastNightVisionTextureBeatsSensorNoise() {
        var detector = MotionFrameDetector()
        func frame(offset: Int, noiseSeed: Int = 0, moving: Bool = true) -> [UInt8] {
            (0..<(64 * 36)).map { index in
                let x = index % 64, y = index / 64
                let inside = moving && x >= 16 + offset && x < 40 + offset && y >= 10 && y < 28
                let texture = inside ? ((x - offset + y) % 6 < 3 ? 10 : 2) : 0
                let noise = noiseSeed == 0 ? 0 : ((index * 17 + noiseSeed * 31 + index / 7) % 9) - 4
                return UInt8(80 + texture + noise)
            }
        }
        _ = detector.observe(frame(offset: 0))
        XCTAssertTrue(detector.observe(frame(offset: 1)), "Slow 2–10-luma textured movement must be visible to the detector")
        detector.reset()
        _ = detector.observe(frame(offset: 0, noiseSeed: 1, moving: false))
        for seed in 2...20 {
            XCTAssertFalse(detector.observe(frame(offset: 0, noiseSeed: seed, moving: false)), "Uncorrelated +/-4 night-vision noise must stay quiet")
        }
    }

    func testCoherentThreeLumaChangesAfterCellAveragingRemainVisible() {
        var detector = MotionFrameDetector()
        let still = [UInt8](repeating: 80, count: 64 * 36)
        _ = detector.observe(still)
        var moving = still
        for y in 10..<22 { for x in 16..<32 { moving[y * 64 + x] = 83 } }
        XCTAssertTrue(detector.observe(moving), "Cell averaging attenuates soft night-vision texture; coherent 3-luma changes must survive")
    }

    func testSparseRandomInfraredNoiseDoesNotCountAsCoherentMotion() {
        var detector = MotionFrameDetector()
        var seed: UInt64 = 42
        for _ in 0..<40 {
            var pixels = [UInt8](repeating: 80, count: 64 * 36)
            for index in pixels.indices {
                seed = seed &* 6364136223846793005 &+ 1
                if seed % 100 < 1 { pixels[index] = seed & 256 == 0 ? 45 : 115 }
            }
            XCTAssertFalse(detector.observe(pixels), "Sparse independent infrared speckles must not indicate movement")
        }
        XCTAssertFalse(detector.observe([]))
        XCTAssertEqual(detector.changedFraction, 0)
        XCTAssertEqual(detector.noiseThreshold, 0)
    }

    func testSettingsDefaultsAndDisable() {
        let name = UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(MotionActivityTracker().minimumMotionDuration, 3)
        XCTAssertEqual(MotionMonitoringSettings.minimumDurationSeconds(in: defaults), 3)
        for (stored, expected) in [(0, 0), (7, 7), (-1, 0), (99, 30)] {
            defaults.set(stored, forKey: MotionMonitoringSettings.durationKey)
            XCTAssertEqual(MotionMonitoringSettings.minimumDurationSeconds(in: defaults), expected)
        }
        XCTAssertEqual(MotionActivityTracker(minimumMotionDuration: .infinity).minimumMotionDuration, 3)
        XCTAssertEqual(MotionActivityTracker(minimumMotionDuration: -1).minimumMotionDuration, 0)
        XCTAssertTrue(MotionMonitoringSettings.isEnabled(in: defaults))
        XCTAssertFalse(MotionMonitoringSettings.isChimeEnabled(in: defaults))
        defaults.set(false, forKey: MotionMonitoringSettings.enabledKey)
        XCTAssertFalse(MotionMonitoringSettings.isEnabled(in: defaults))
    }
}

@Suite("Qualified motion observations")
struct QualifiedMotionObservationTests {
    @Test func fadingActivityDoesNotCountAsFreshMotion() {
        var tracker = MotionActivityTracker(minimumMotionDuration: 1)
        #expect(!tracker.observe(motion: true, at: 0).isQualifiedMotion)
        #expect(tracker.observe(motion: true, at: 1).isQualifiedMotion)
        let quiet = tracker.observe(motion: false, at: 1.25)
        #expect(quiet.intensity > 0)
        #expect(!quiet.isQualifiedMotion)
        let candidate = tracker.observe(motion: true, at: 1.5)
        #expect(candidate.intensity > 0)
        #expect(!candidate.isQualifiedMotion)
        #expect(tracker.observe(motion: true, at: 2.5).isQualifiedMotion)
    }
}
