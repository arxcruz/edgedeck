import Testing
@testable import EdgeDisplay

struct NativeModeTests {
    private func mode(_ w: Int, _ h: Int, hz: Double = 60, scale: Int = 1, usable: Bool = true) -> DisplayModeInfo {
        DisplayModeInfo(width: w, height: h, pixelWidth: w * scale, pixelHeight: h * scale, refresh: hz, usable: usable)
    }

    @Test func picksTheNativeModeOverOtherSizes() {
        let modes = [mode(1920, 1080), mode(2560, 720), mode(1280, 360)]
        #expect(NativeMode.pick(from: modes) == 1)
    }

    @Test func prefersTheHighestRefreshRate() {
        let modes = [mode(2560, 720, hz: 60), mode(2560, 720, hz: 120), mode(2560, 720, hz: 30)]
        #expect(NativeMode.pick(from: modes) == 1)
    }

    @Test func skipsHiDPIAndUnusableModes() {
        let modes = [mode(2560, 720, hz: 120, scale: 2), mode(2560, 720, hz: 90, usable: false), mode(2560, 720, hz: 60)]
        #expect(NativeMode.pick(from: modes) == 2)
    }

    @Test func nothingWhenTheEdgeOffersNoNativeMode() {
        #expect(NativeMode.pick(from: [mode(1920, 1080), mode(1280, 720)]) == nil)
    }

    @Test func nativeIsRecognisedByItsSizeAlone() {
        #expect(NativeMode.isNative(mode(2560, 720, hz: 30)))
        #expect(!NativeMode.isNative(mode(1920, 1080)))
        #expect(!NativeMode.isNative(mode(2560, 720, scale: 2)))
    }
}

struct FixAttemptsTests {
    private func tries(_ attempts: inout FixAttempts, _ n: Int) -> [Bool] {
        (0..<n).map { _ in attempts.shouldTry(isNative: false) }
    }

    @Test func triesThreeTimesThenStops() {
        var attempts = FixAttempts()
        #expect(tries(&attempts, 4) == [true, true, true, false])
    }

    @Test func nothingToTryWhenAlreadyNativeAndTheBudgetRefills() {
        var attempts = FixAttempts()
        _ = tries(&attempts, 2)
        let whenNative = attempts.shouldTry(isNative: true)
        #expect(!whenNative)
        #expect(tries(&attempts, 3) == [true, true, true])
    }

    @Test func aManualRetryStartsAgain() {
        var attempts = FixAttempts()
        _ = tries(&attempts, 4)
        attempts.reset()
        #expect(tries(&attempts, 1) == [true])
    }
}

struct PrivateDisplayAPITests {
    /// A mode record laid out as CGSGetDisplayModeDescriptionOfLength fills it in.
    private func record(number: UInt32 = 7, width: UInt32 = 2560, height: UInt32 = 720, refresh: UInt16 = 60,
                        density: Float = 1, size: Int = CGSModeRecord.size) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: size)
        func put<T>(_ value: T, at offset: Int) {
            withUnsafeBytes(of: value) { for (i, b) in $0.enumerated() where offset + i < size { bytes[offset + i] = b } }
        }
        put(number, at: 0)
        put(width, at: CGSModeRecord.widthOffset)
        put(height, at: CGSModeRecord.heightOffset)
        put(refresh, at: CGSModeRecord.refreshOffset)
        put(density, at: CGSModeRecord.densityOffset)
        return bytes
    }

    private func decode(_ bytes: [UInt8]) -> (number: Int32, info: DisplayModeInfo)? {
        bytes.withUnsafeBytes { CGSModeRecord.decode($0) }
    }

    @Test func readsTheEdgesNativeRecord() throws {
        let mode = try #require(decode(record()))
        #expect(mode.number == 7)
        #expect(NativeMode.isNative(mode.info))
        #expect(mode.info.refresh == 60)
    }

    @Test func aHiDPIRecordIsNotNative() throws {
        let mode = try #require(decode(record(width: 1280, height: 360, density: 2)))
        #expect(mode.info.pixelWidth == 2560)
        #expect(!NativeMode.isNative(mode.info))
    }

    @Test func aRecordThatDoesNotLookLikeAModeIsDropped() {
        #expect(decode(record(width: 0)) == nil)
        #expect(decode(record(height: 1_000_000)) == nil)
        #expect(decode(record(density: 0)) == nil)
        #expect(decode(record(density: .nan)) == nil)
        #expect(decode(record(density: 100)) == nil)
        #expect(decode(record(refresh: 60000)) == nil)
        #expect(decode(record(size: CGSModeRecord.size - 1)) == nil)
        #expect(decode([UInt8](repeating: 0xFF, count: CGSModeRecord.size)) == nil)
    }

    @Test func reportsWhichCallsAreMissing() {
        let all = PrivateDisplayAPI.availability { _ in true }
        #expect(all.allPresent && all.canSwitchModes && all.canToggleDisplay)

        let noSwitch = PrivateDisplayAPI.availability { $0 != "CGSConfigureDisplayMode" }
        #expect(noSwitch.missing == ["CGSConfigureDisplayMode"])
        #expect(!noSwitch.canSwitchModes && noSwitch.canToggleDisplay)

        let noToggle = PrivateDisplayAPI.availability { $0 != "CGSConfigureDisplayEnabled" }
        #expect(noToggle.canSwitchModes && !noToggle.canToggleDisplay)

        #expect(PrivateDisplayAPI.availability { _ in false }.missing.count == 4)
    }

    @Test func flagsMacOSVersionsNewerThanVerified() {
        #expect(!PrivateDisplayAPI.isUnverified(majorVersion: 26))
        #expect(!PrivateDisplayAPI.isUnverified(majorVersion: 27))
        #expect(PrivateDisplayAPI.isUnverified(majorVersion: 28))
    }

    @Test func failureMessagesNameTheManualFix() {
        let all = PrivateDisplayAPI.availability { _ in true }
        let gone = PrivateDisplayAPI.availability { _ in false }
        #expect(PrivateDisplayAPI.modeFailure(gone, majorVersion: 27).contains("no longer has the calls"))
        #expect(PrivateDisplayAPI.modeFailure(all, majorVersion: 28).contains("hasn't been tested on macOS 28"))
        #expect(PrivateDisplayAPI.modeFailure(all, majorVersion: 27) == "Couldn't set the Edge to 2560×720. " + PrivateDisplayAPI.manualFix)
        #expect(PrivateDisplayAPI.offFailure(all) == "Couldn't turn the Edge off")
        #expect(PrivateDisplayAPI.offFailure(gone).contains("no longer lets"))
    }

    @Test func theLaunchLogSaysWhatIsMissingAndWhatIsUnverified() {
        let all = PrivateDisplayAPI.availability { _ in true }
        #expect(PrivateDisplayAPI.summary(all, majorVersion: 27) == "private display calls: all present")
        let line = PrivateDisplayAPI.summary(PrivateDisplayAPI.availability { $0 != "CGSConfigureDisplayEnabled" }, majorVersion: 28)
        #expect(line.contains("MISSING: CGSConfigureDisplayEnabled") && line.contains("macOS 28 is newer"))
    }
}
