import Foundation

/// What EdgeDeck needs from CoreGraphics's private CGS calls (ADR 0002), which macOS may change
/// or remove: which symbols, which macOS versions they were verified on, how to read the mode
/// record they fill in, and what to tell the user when they fail. Pure, so it is unit-tested; the
/// calls themselves live in PrivateDisplayModes.swift.
public enum PrivateDisplayAPI {
    /// Needed to read and switch to the Edge's hidden 2560×720 mode.
    public static let modeSymbols = ["CGSGetNumberOfDisplayModes", "CGSGetDisplayModeDescriptionOfLength", "CGSConfigureDisplayMode"]
    /// Needed to turn the Edge off and on.
    public static let enableSymbols = ["CGSConfigureDisplayEnabled"]
    /// The macOS major versions these calls were last checked on a real Edge.
    public static let verifiedMajorVersions = 26...27

    public struct Availability: Equatable {
        public let missing: [String]
        public var canSwitchModes: Bool { modeSymbols.allSatisfy { !missing.contains($0) } }
        public var canToggleDisplay: Bool { enableSymbols.allSatisfy { !missing.contains($0) } }
        public var allPresent: Bool { missing.isEmpty }
    }

    /// Which of the calls this macOS still has; `resolves` looks a symbol up by name.
    public static func availability(resolves: (String) -> Bool) -> Availability {
        Availability(missing: (modeSymbols + enableSymbols).filter { !resolves($0) })
    }

    public static func isUnverified(majorVersion: Int) -> Bool {
        !verifiedMajorVersions.contains(majorVersion)
    }

    public static let manualFix = "Choose it in System Settings → Displays → Show all resolutions."

    /// What the Settings window says when the Edge can't be put back in its Native mode.
    public static func modeFailure(_ availability: Availability, majorVersion: Int) -> String {
        if !availability.canSwitchModes {
            return "This macOS no longer has the calls EdgeDeck uses to set the Edge to 2560×720. " + manualFix
        }
        if isUnverified(majorVersion: majorVersion) {
            return "Couldn't set the Edge to 2560×720. EdgeDeck hasn't been tested on macOS \(majorVersion). " + manualFix
        }
        return "Couldn't set the Edge to 2560×720. " + manualFix
    }

    /// What the menu says when turning the Edge off fails.
    public static func offFailure(_ availability: Availability) -> String {
        availability.canToggleDisplay ? "Couldn't turn the Edge off" : "This macOS no longer lets EdgeDeck turn the Edge off"
    }

    /// One line for the log at launch.
    public static func summary(_ availability: Availability, majorVersion: Int) -> String {
        var line = availability.allPresent ? "private display calls: all present" : "private display calls MISSING: \(availability.missing.joined(separator: ", "))"
        if isUnverified(majorVersion: majorVersion) {
            line += "; macOS \(majorVersion) is newer than verified (\(verifiedMajorVersions.lowerBound)–\(verifiedMajorVersions.upperBound))"
        }
        return line
    }
}

/// The record `CGSGetDisplayModeDescriptionOfLength` fills in. The layout is undocumented, so a
/// record that doesn't look like a display mode is dropped (as "no such mode") instead of being
/// read as nonsense, and `PrivateDisplayAPI` says so when none is left.
public enum CGSModeRecord {
    // modeNumber, flags, width, height, depth (UInt32 each), 170 unknown bytes,
    // refresh (UInt16), 16 unknown bytes, density (Float).
    public static let size = 212
    public static let widthOffset = 8
    public static let heightOffset = 12
    public static let refreshOffset = 190
    public static let densityOffset = 208

    public static func decode(_ raw: UnsafeRawBufferPointer) -> (number: Int32, info: DisplayModeInfo)? {
        guard raw.count >= size else { return nil }
        let width = Int(raw.loadUnaligned(fromByteOffset: widthOffset, as: UInt32.self))
        let height = Int(raw.loadUnaligned(fromByteOffset: heightOffset, as: UInt32.self))
        let density = Double(raw.loadUnaligned(fromByteOffset: densityOffset, as: Float.self))
        let refresh = Double(raw.loadUnaligned(fromByteOffset: refreshOffset, as: UInt16.self))
        guard (1...16384).contains(width), (1...16384).contains(height),
              density.isFinite, (0.5...4).contains(density), refresh <= 1000 else { return nil }
        let info = DisplayModeInfo(
            width: width, height: height,
            pixelWidth: Int((Double(width) * density).rounded()), pixelHeight: Int((Double(height) * density).rounded()),
            refresh: refresh, usable: true)
        return (Int32(bitPattern: raw.loadUnaligned(fromByteOffset: 0, as: UInt32.self)), info)
    }
}
