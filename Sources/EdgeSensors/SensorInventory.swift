import Foundation

public enum SensorKind: Sendable { case cpu, gpu }

/// Which SMC keys are temperature sensors. The key names are private and change between chip
/// generations (ADR 0003), so the rules live here, where a test can pin them.
public enum SensorKeys {
    /// Performance and efficiency cores report as Tp*/Te*, GPU clusters as Tg* (Apple silicon).
    public static let cpuPrefixes: Set<String> = ["Tp", "Te"]
    public static let gpuPrefixes: Set<String> = ["Tg"]

    public static func kind(ofKeyNamed name: String) -> SensorKind? {
        let prefix = String(name.prefix(2))
        if cpuPrefixes.contains(prefix) { return .cpu }
        if gpuPrefixes.contains(prefix) { return .gpu }
        return nil
    }

    /// Temperature keys we don't read: `Tm`, `Ts`... A new chip that moved its CPU sensors to one of
    /// these shows up in the inventory, which is the clue for the fix.
    public static func isOtherTemperature(_ name: String) -> Bool {
        name.hasPrefix("T") && name.count == 4 && kind(ofKeyNamed: name) == nil
    }
}

/// What the SMC reported at start-up: written to the log once, and the reason a Widget gives when it
/// has nothing to show.
public struct SensorInventory: Equatable, Sendable {
    public var chip: String
    public var model: String
    public var opened: Bool
    public var totalKeys: Int = 0
    public var cpuKeys: Int = 0
    public var gpuKeys: Int = 0
    public var fans: Int = 0
    /// CPU/GPU-named keys that aren't a 4-byte float, so can't be read as a temperature.
    public var unusableKeys: Int = 0
    /// Two-letter prefix of every other temperature key → how many.
    public var otherTemperatures: [String: Int] = [:]

    public init(chip: String, model: String, opened: Bool) {
        self.chip = chip
        self.model = model
        self.opened = opened
    }

    public var hasTemperatureKeys: Bool { cpuKeys + gpuKeys > 0 }

    /// One line for the log.
    public var summary: String {
        guard opened else { return "sensors: \(chip) (\(model)): the SMC could not be opened" }
        let others = otherTemperatures.sorted { $0.key < $1.key }.map { "\($0.key)×\($0.value)" }.joined(separator: " ")
        return "sensors: \(chip) (\(model)): \(totalKeys) SMC keys, CPU \(cpuKeys), GPU \(gpuKeys), fans \(fans)"
            + (unusableKeys > 0 ? ", \(unusableKeys) not floats" : "")
            + (others.isEmpty ? "" : "; other temperature keys: \(others)")
    }
}

/// Why a Widget has no number, as a few words for the Edge.
public enum SensorProblem: Equatable, Sendable {
    case cannotRead
    case notReported
    case noBelievableReading

    public var message: String {
        switch self {
        case .cannotRead: "Can't read this Mac's sensors"
        case .notReported: "This Mac doesn't report it"
        case .noBelievableReading: "No believable reading"
        }
    }

    /// Why the Temperature Widget has neither a CPU nor a GPU reading; nil while it is still waiting
    /// for the first one.
    public static func temperature(_ inventory: SensorInventory?, cpu: Double?, gpu: Double?, sampled: Bool) -> SensorProblem? {
        guard cpu == nil, gpu == nil, sampled, let inventory else { return nil }
        if !inventory.opened { return .cannotRead }
        return inventory.hasTemperatureKeys ? .noBelievableReading : .notReported
    }

    /// Why the Fans Widget has no list: the SMC can't be opened, or it has no readable fan.
    public static func fans(_ inventory: SensorInventory?) -> SensorProblem? {
        guard let inventory, !inventory.opened else { return nil }
        return .cannotRead
    }
}
