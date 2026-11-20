import Foundation

/// Whole-picture luminance comparison. Input is a 64 × 36 grayscale grid.
/// Subtracting the mean change suppresses exposure shifts; the pixel threshold suppresses noise.
public struct MotionFrameDetector: Sendable {
    private var previous: [UInt8]?
    public private(set) var changedFraction = 0.0
    public private(set) var noiseThreshold = 0.0
    public init() {}
    public mutating func reset() { previous = nil; changedFraction = 0; noiseThreshold = 0 }

    public mutating func observe(_ pixels: [UInt8]) -> Bool {
        changedFraction = 0
        noiseThreshold = 0
        defer { previous = pixels.count == 64 * 36 ? pixels : nil }
        guard pixels.count == 64 * 36, let previous, previous.count == pixels.count else { return false }
        let shift = zip(pixels, previous).reduce(0.0) { $0 + Double(Int($1.0) - Int($1.1)) } / Double(pixels.count)
        let residuals = zip(pixels, previous).map { abs(Double(Int($0.0) - Int($0.1)) - shift) }
        // Typical frame-to-frame changes estimate the camera's noise floor. This allows
        // coherent low-contrast infrared texture to count without amplifying random sensor noise.
        let sorted = residuals.sorted()
        noiseThreshold = max(2, sorted[sorted.count / 2] * 3)
        let significant = residuals.map { $0 >= noiseThreshold }
        var coherent = 0
        for index in significant.indices where significant[index] {
            let x = index % 64, y = index / 64
            var neighbors = 0
            for dy in -1...1 {
                for dx in -1...1 where dx != 0 || dy != 0 {
                    let nx = x + dx, ny = y + dy
                    if nx >= 0, nx < 64, ny >= 0, ny < 36, significant[ny * 64 + nx] { neighbors += 1 }
                }
            }
            if neighbors >= 2 { coherent += 1 }
        }
        changedFraction = Double(coherent) / Double(pixels.count)
        return changedFraction >= 0.004
    }
}

public struct MotionActivity: Sendable {
    public let intensity: Double
    public let shouldChime: Bool
    /// True only for a fresh observation that meets the continuous-motion requirement.
    public let isQualifiedMotion: Bool

    public init(intensity: Double, shouldChime: Bool, isQualifiedMotion: Bool = false) {
        self.intensity = intensity
        self.shouldChime = shouldChime
        self.isQualifiedMotion = isQualifiedMotion
    }
}

/// Monotonic seconds are supplied by the caller, making timing independent of frame rate.
public struct MotionActivityTracker: Sendable {
    public let minimumMotionDuration: Double
    private var lastObservation: Double?
    private var candidateStart: Double?
    private var confirmed = false
    private var lastMotion: Double?
    private var quietStart: Double?
    private var chimeArmed = false
    private var peak = 0.0

    public init(minimumMotionDuration: Double = Double(MotionMonitoringSettings.defaultDurationSeconds)) {
        self.minimumMotionDuration = minimumMotionDuration.isFinite ? max(0, min(30, minimumMotionDuration)) : Double(MotionMonitoringSettings.defaultDurationSeconds)
    }
    public mutating func reset() { self = Self(minimumMotionDuration: minimumMotionDuration) }

    private mutating func fadingIntensity(at time: Double) -> Double {
        guard let lastMotion else { return 0 }
        let fade = max(0, min(1, (time - lastMotion - 1) / 5))
        if fade >= 1 { peak = 0 }
        return peak * (1 - fade)
    }

    public mutating func observe(motion: Bool, at time: Double) -> MotionActivity {
        guard time.isFinite else { reset(); return MotionActivity(intensity: 0, shouldChime: false, isQualifiedMotion: false) }
        // Missing frames cannot establish sustained motion or the quiet interval needed for a chime.
        if let lastObservation, time < lastObservation || time - lastObservation > 2 { reset() }
        let elapsed = lastObservation.map { max(0, time - $0) } ?? 0
        defer { lastObservation = time }
        if motion {
            if let quietStart, time - quietStart >= 60 { chimeArmed = true }
            quietStart = nil
            if candidateStart == nil { candidateStart = time }
            // Every observed quiet sample restarts qualification. Rejected flashes never build
            // border strength or consume an armed chime; an earlier alert may still be fading.
            guard let candidateStart, time - candidateStart >= minimumMotionDuration else {
                return MotionActivity(intensity: fadingIntensity(at: time), shouldChime: false, isQualifiedMotion: false)
            }
            let chime = !confirmed && chimeArmed
            if !confirmed {
                peak = fadingIntensity(at: time)
                if peak == 0 { peak = 0.12 }
                chimeArmed = false
                confirmed = true
            } else {
                peak = min(1, peak + 0.88 * elapsed / 10)
            }
            lastMotion = time
            return MotionActivity(intensity: peak, shouldChime: chime, isQualifiedMotion: true)
        }
        candidateStart = nil
        confirmed = false
        if quietStart == nil { quietStart = time }
        return MotionActivity(intensity: fadingIntensity(at: time), shouldChime: false, isQualifiedMotion: false)
    }
}

public enum MotionMonitoringSettings {
    public static let enabledKey = "motionMonitoring.enabled"
    public static let chimeKey = "motionMonitoring.chime"
    public static let durationKey = "motionMonitoring.minimumDurationSeconds"
    public static let defaultDurationSeconds = 3
    public static let durationRange = 0...30
    public static func minimumDurationSeconds(in defaults: UserDefaults = .standard) -> Int {
        guard defaults.object(forKey: durationKey) != nil else { return defaultDurationSeconds }
        return min(durationRange.upperBound, max(durationRange.lowerBound, defaults.integer(forKey: durationKey)))
    }
    public static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: enabledKey) == nil || defaults.bool(forKey: enabledKey)
    }
    public static func isChimeEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: chimeKey)
    }
}
