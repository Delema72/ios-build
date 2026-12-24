import Foundation
@main struct VehicleTests {
    static func main() throws {
        var car = VehicleModel()
        car.pedal = .throttle
        for _ in 0..<100 { car.step(0.01) }
        precondition(abs(car.speedKmh - 14.4) < 0.001)
        car.tuning.topSpeed = 40
        for _ in 0..<1000 { car.step(0.01) }
        precondition(abs(car.speedKmh - 40) < 0.001)
        car.pedal = .brake
        for _ in 0..<200 { car.step(0.01) }
        precondition(car.speedKmh == 0)
        car.startRecording()
        car.pedal = .throttle
        for _ in 0..<100 { car.step(0.01) }
        car.stopRecording()
        let record = try JSONDecoder().decode(Recording.self, from: car.exportJSON())
        precondition(record.schemaVersion == 1 && record.samples.count == 11)
        precondition(record.samples.last!.speedKmh > 0)
        car.tuning.acceleration = .nan
        car.step(0.01)
        precondition(car.tuning.acceleration == 1)
        car.choosePreset("2107")
        precondition(car.speedKmh == 0 && car.preset == "2107")
        car.startRecording()
        for _ in 0..<6100 { car.step(0.1) }
        precondition(!car.recording && car.samples.count == VehicleModel.maxSamples)
        let before = car.distance
        car.step(-1)
        car.step(.infinity)
        precondition(before == car.distance)
        print("PASS: acceleration, speed cap, braking, JSON, bounds, presets, recording cap, invalid time")
    }
}
