import Foundation

struct Tuning: Codable, Equatable {
    var topSpeed: Double = 180
    var acceleration: Double = 4
    var braking: Double = 12

    mutating func normalize() {
        topSpeed = Self.bound(topSpeed, 40, 260)
        acceleration = Self.bound(acceleration, 1, 15)
        braking = Self.bound(braking, 2, 20)
    }
    static func bound(_ value: Double, _ lo: Double, _ hi: Double) -> Double {
        guard value.isFinite else { return lo }
        return max(lo, min(hi, value))
    }
}
enum Pedal: String, Codable { case coast, throttle, brake }

struct Sample: Codable {
    let elapsed: Double
    let speedKmh: Double
    let pedal: Pedal
    let tuning: Tuning
}
struct Recording: Codable {
    let schemaVersion: Int
    let preset: String
    let samples: [Sample]
}
struct VehicleModel {
    static let maxSamples = 6000
    var tuning = Tuning()
    var preset = "2104"
    var pedal: Pedal = .coast
    private(set) var speed: Double = 0 // m/s
    private(set) var distance: Double = 0 // meters
    private(set) var elapsed: Double = 0
    private(set) var samples: [Sample] = []
    private(set) var recording = false
    private var recordElapsed: Double = 0
    private var sampleClock: Double = 0
    private var recordingPreset = "2104"

    var speedKmh: Double { speed * 3.6 }
    mutating func choosePreset(_ value: String) {
        guard ["2101","2104","2106","2107"].contains(value), !recording else { return }
        preset = value
        tuning = Tuning()
        resetMotion()
    }
    mutating func resetMotion() {
        stopRecording()
        speed = 0
        distance = 0
        elapsed = 0
        pedal = .coast
    }
    mutating func startRecording() {
        guard !recording else { return }
        samples = []
        recordElapsed = 0
        sampleClock = 0
        recordingPreset = preset
        tuning.normalize()
        recording = true
        samples.append(Sample(elapsed: 0, speedKmh: speedKmh, pedal: pedal, tuning: tuning))
    }
    mutating func stopRecording() { recording = false }
    mutating func step(_ delta: Double) {
        guard delta.isFinite && delta > 0 else { return }
        let dt = min(delta, 0.1)
        tuning.normalize()
        let oldSpeed = speed
        let limit = tuning.topSpeed / 3.6
        switch pedal {
        case .throttle:
            // If the selected limit is lowered, decelerate smoothly rather than jump.
            if speed > limit { speed = max(limit, speed - tuning.braking * dt) }
            else { speed = min(limit, speed + tuning.acceleration * dt) }
        case .brake:
            speed = max(0, speed - tuning.braking * dt)
        case .coast:
            speed = max(0, speed - 0.35 * dt)
        }
        distance += (oldSpeed + speed) * 0.5 * dt
        elapsed += dt
        if recording {
            recordElapsed += dt
            sampleClock += dt
            if sampleClock + 1e-9 >= 0.1 {
                sampleClock -= 0.1
                samples.append(Sample(elapsed: recordElapsed, speedKmh: speedKmh, pedal: pedal, tuning: tuning))
                if samples.count >= Self.maxSamples { stopRecording() }
            }
        }
    }
    func exportJSON() throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(Recording(schemaVersion: 1, preset: recordingPreset, samples: samples))
    }
}
