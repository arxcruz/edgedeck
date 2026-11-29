import XCTest
@testable import EdgeSensors

final class SensorsTests: XCTestCase {
    func testFahrenheitConversion() {
        XCTAssertEqual(TemperatureUnit.celsius.value(fromCelsius: 40), 40)
        XCTAssertEqual(TemperatureUnit.fahrenheit.value(fromCelsius: 0), 32, accuracy: 0.001)
        XCTAssertEqual(TemperatureUnit.fahrenheit.value(fromCelsius: 100), 212, accuracy: 0.001)
        XCTAssertEqual(TemperatureUnit.celsius.toggled, .fahrenheit)
        XCTAssertEqual(TemperatureUnit.fahrenheit.toggled, .celsius)
    }

    func testHeatLevelUsesCelsiusThresholds() {
        XCTAssertEqual(HeatLevel(celsius: 69.9), .normal)
        XCTAssertEqual(HeatLevel(celsius: 70), .warm)
        XCTAssertEqual(HeatLevel(celsius: 89.9), .warm)
        XCTAssertEqual(HeatLevel(celsius: 90), .hot)
    }

    func testStoppedFanIsIdle() {
        XCTAssertTrue(FanReading(rpm: 0, minRPM: 2317, maxRPM: 7826).isIdle)
        XCTAssertFalse(FanReading(rpm: 2400, minRPM: 2317, maxRPM: 7826).isIdle)
    }

    func testFanFractionIsClamped() {
        XCTAssertEqual(FanReading(rpm: 3913, minRPM: 2317, maxRPM: 7826).fraction, 0.5, accuracy: 0.001)
        XCTAssertEqual(FanReading(rpm: 9000, minRPM: 2317, maxRPM: 7826).fraction, 1)
        XCTAssertEqual(FanReading(rpm: 100, minRPM: 0, maxRPM: 0).fraction, 0)
    }

    func testHottestIgnoresBrokenSensors() {
        XCTAssertEqual(SensorFilter.hottest([38, 41.5, -9202.9, 0, 300]), 41.5)
        XCTAssertNil(SensorFilter.hottest([0, -9000]))
        XCTAssertNil(SensorFilter.hottest([]))
    }

    func testKeyNamesDecideCPUGPUOrNeither() {
        XCTAssertEqual(SensorKeys.kind(ofKeyNamed: "Tp01"), .cpu)
        XCTAssertEqual(SensorKeys.kind(ofKeyNamed: "Te05"), .cpu)
        XCTAssertEqual(SensorKeys.kind(ofKeyNamed: "Tg0D"), .gpu)
        XCTAssertNil(SensorKeys.kind(ofKeyNamed: "Tm0P"))
        XCTAssertNil(SensorKeys.kind(ofKeyNamed: "F0Ac"))
        XCTAssertNil(SensorKeys.kind(ofKeyNamed: "T"))
    }

    func testOtherTemperatureKeysAreTheOnesWeDoNotRead() {
        XCTAssertTrue(SensorKeys.isOtherTemperature("Tm0P"))
        XCTAssertTrue(SensorKeys.isOtherTemperature("Ts1S"))
        XCTAssertFalse(SensorKeys.isOtherTemperature("Tp01"))
        XCTAssertFalse(SensorKeys.isOtherTemperature("F0Ac"))
        XCTAssertFalse(SensorKeys.isOtherTemperature("TC0"))
    }

    func testInventorySummaryNamesWhatWasFoundAndWhatWasSkipped() {
        var inventory = SensorInventory(chip: "Apple M5 Pro", model: "Mac17,1", opened: true)
        inventory.totalKeys = 2100
        inventory.cpuKeys = 24
        inventory.gpuKeys = 10
        inventory.fans = 2
        XCTAssertEqual(inventory.summary, "sensors: Apple M5 Pro (Mac17,1): 2100 SMC keys, CPU 24, GPU 10, fans 2")
        inventory.unusableKeys = 3
        inventory.otherTemperatures = ["Ts": 4, "Tm": 3]
        XCTAssertEqual(inventory.summary, "sensors: Apple M5 Pro (Mac17,1): 2100 SMC keys, CPU 24, GPU 10, fans 2, 3 not floats; other temperature keys: Tm×3 Ts×4")
        XCTAssertEqual(SensorInventory(chip: "Apple M9", model: "Mac99,1", opened: false).summary,
                       "sensors: Apple M9 (Mac99,1): the SMC could not be opened")
    }

    func testTemperatureProblemSaysWhyThereIsNoNumber() {
        var inventory = SensorInventory(chip: "c", model: "m", opened: true)
        // Still waiting for the first reading: no verdict yet.
        XCTAssertNil(SensorProblem.temperature(nil, cpu: nil, gpu: nil, sampled: false))
        XCTAssertNil(SensorProblem.temperature(inventory, cpu: nil, gpu: nil, sampled: false))
        // Opened, no CPU/GPU temperature keys at all: a new chip's names.
        XCTAssertEqual(SensorProblem.temperature(inventory, cpu: nil, gpu: nil, sampled: true), .notReported)
        // Keys found, but every value was outside 10...125 °C.
        inventory.cpuKeys = 12
        XCTAssertEqual(SensorProblem.temperature(inventory, cpu: nil, gpu: nil, sampled: true), .noBelievableReading)
        // Either one reading is enough: no problem to report.
        XCTAssertNil(SensorProblem.temperature(inventory, cpu: 45, gpu: nil, sampled: true))
        XCTAssertEqual(SensorProblem.temperature(SensorInventory(chip: "c", model: "m", opened: false), cpu: nil, gpu: nil, sampled: true), .cannotRead)
    }

    func testFansProblemOnlyWhenTheSMCCannotBeOpened() {
        XCTAssertNil(SensorProblem.fans(nil))
        XCTAssertNil(SensorProblem.fans(SensorInventory(chip: "c", model: "m", opened: true)))
        XCTAssertEqual(SensorProblem.fans(SensorInventory(chip: "c", model: "m", opened: false)), .cannotRead)
    }
}
