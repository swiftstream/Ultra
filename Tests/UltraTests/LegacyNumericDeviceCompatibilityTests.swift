#if os(macOS) || os(iOS) || os(tvOS)
import Foundation
import XCTest
@testable import Ultra
#if os(iOS) || os(tvOS)
import UIKit
#endif

private func legacyIntegerFromNonisolatedHelper() -> Int {
    100 !! .iPhone5(80) !! .iPad(150)
}

private func legacyFloatingFromNonisolatedHelper() -> Double {
    100.0 !! .iPhone5(80.0) !! .iPad(150.0)
}

private func legacyMappedFromNonisolatedHelper(_ expanded: State<Bool>) -> State<Int> {
    expanded.map {
        $0 ? 200 !! .iPad(300) : 100 !! .iPad(200)
    }
}

final class LegacyNumericDeviceCompatibilityTests: XCTestCase {
    private func allLegacyCases() -> [iPhoneNumeric] {
        [
            .iPhone4(1), .iPhone5(2), .iPhone6(3), .iPhone6Plus(4),
            .iPhone7(5), .iPhone7Plus(6), .iPhone8(7), .iPhone8Plus(8),
            .iPhoneXr(9), .iPhoneX(10), .iPhoneXMax(11), .iPhoneXS(12),
            .iPhoneXSMax(13), .iPhone11(14), .iPhoneMini(15), .iPhonePro(16),
            .iPhoneProMax(17), .iPad(18), .iPad10(19), .iPad12(20)
        ]
    }

    func testL01AllTwentyLegacyConstructorsRemainAddressable() {
        let selectors = allLegacyCases()
        XCTAssertEqual(selectors.count, 20)
        XCTAssertEqual(selectors.map { 100 !! $0 }.count, 20)
    }

    func testL02BothNumericCategoriesCompileAndExecuteFromNonisolatedHelpers() {
        let integerResult: Int = legacyIntegerFromNonisolatedHelper()
        let floatingResult: Double = legacyFloatingFromNonisolatedHelper()
        let profile = LegacyDeviceProfile.current
        let expectedInteger = profile.matches(.iPad(150)) ? 150 : profile.matches(.iPhone5(80)) ? 80 : 100
        let expectedFloating = profile.matches(.iPad(150.0)) ? 150.0 : profile.matches(.iPhone5(80.0)) ? 80.0 : 100.0
        XCTAssertEqual(integerResult, expectedInteger)
        XCTAssertEqual(floatingResult, expectedFloating)
    }

    func testL03ChainedLegacyExpressionRunsFromNonisolatedHelper() {
        XCTAssertTrue([80, 100, 150].contains(legacyIntegerFromNonisolatedHelper()))
    }

    #if os(macOS)
    func testL04AllLegacySelectorsAreNonmatchingOnMacOS() {
        for selector in allLegacyCases() {
            XCTAssertEqual(100 !! selector, 100)
            XCTAssertEqual(100.0 !! selector, 100.0)
        }
    }
    #endif

    func testL06PureProfileTruthTablePreservesFrozenBucketThresholds() {
        let phoneCases: [(Float, (LegacyDeviceProfile) -> Bool)] = [
            (960, { $0.isPhone4 }),
            (1136, { $0.isPhone5 }),
            (1334, { $0.isPhone6 }),
            (1920, { $0.isPhone6Plus }),
            (2208, { $0.isPhone6Plus }),
            (2436, { $0.isPhoneX }),
            (2532, { $0.isPhonePro }),
            (1792, { $0.isPhoneXr })
        ]
        for (pixels, predicate) in phoneCases {
            XCTAssertTrue(predicate(.phone(maxNativePixels: pixels)))
        }
        XCTAssertTrue(LegacyDeviceProfile.phone(maxNativePixels: 1792).isPhoneXMax)
        XCTAssertTrue(LegacyDeviceProfile.phone(maxNativePixels: 2688).isPhoneXMax)
        XCTAssertFalse(LegacyDeviceProfile.phone(maxNativePixels: 2532).isPhoneXMax)

        let padCases: [(Float, (LegacyDeviceProfile) -> Bool)] = [
            (768, { $0.isPad }),
            (1536, { $0.isPad }),
            (1668, { $0.isPad10 }),
            (2048, { $0.isPad12 })
        ]
        for (pixels, predicate) in padCases {
            XCTAssertTrue(predicate(.pad(minNativePixels: pixels)))
        }
        XCTAssertFalse(LegacyDeviceProfile.phone(maxNativePixels: 1536).isPad)
        XCTAssertFalse(LegacyDeviceProfile.pad(minNativePixels: 1640).isPad10)
    }

    func testL06EveryMachineTableEntryHasOneValidImmutableProfile() {
        let profiles = LegacyDeviceProfile.machineProfiles
        XCTAssertGreaterThan(profiles.count, 0)
        for (identifier, sourceProfiles) in profiles {
            XCTAssertFalse(identifier.isEmpty)
            for profile in [sourceProfiles.simulator, sourceProfiles.physical] {
                switch profile.idiom {
                case .phone:
                    XCTAssertNotNil(profile.maxNativePixels, identifier)
                    XCTAssertNil(profile.minNativePixels, identifier)
                    XCTAssertTrue((profile.maxNativePixels ?? 0) > 0, identifier)
                    XCTAssertTrue(
                        profile.isPhone4 || profile.isPhone5 || profile.isPhone6 || profile.isPhone6Plus ||
                        profile.isPhoneXr || profile.isPhoneX || profile.isPhoneXMax || profile.isPhonePro,
                        "Machine table phone profile has no frozen bucket: \(identifier)"
                    )
                case .pad:
                    XCTAssertNotNil(profile.minNativePixels, identifier)
                    XCTAssertNil(profile.maxNativePixels, identifier)
                    XCTAssertTrue((profile.minNativePixels ?? 0) > 0, identifier)
                    XCTAssertTrue(
                        profile.isPad || profile.isPad10 || profile.isPad12,
                        "Machine table pad profile has no frozen bucket: \(identifier)"
                    )
                case .other:
                    XCTFail("Nonmatching profile must fail closed and stay out of the machine table: \(identifier)")
                }
            }

            XCTAssertEqual(sourceProfiles.simulator.matches(.iPhone4(0)), sourceProfiles.physical.matches(.iPhone4(0)))
            XCTAssertEqual(sourceProfiles.simulator.matches(.iPhone5(0)), sourceProfiles.physical.matches(.iPhone5(0)))
            XCTAssertEqual(sourceProfiles.simulator.matches(.iPhone6(0)), sourceProfiles.physical.matches(.iPhone6(0)))
            XCTAssertEqual(sourceProfiles.simulator.matches(.iPhone6Plus(0)), sourceProfiles.physical.matches(.iPhone6Plus(0)))
            XCTAssertEqual(sourceProfiles.simulator.matches(.iPhoneXr(0)), sourceProfiles.physical.matches(.iPhoneXr(0)))
            XCTAssertEqual(sourceProfiles.simulator.matches(.iPhoneX(0)), sourceProfiles.physical.matches(.iPhoneX(0)))
            XCTAssertEqual(sourceProfiles.simulator.matches(.iPhoneXMax(0)), sourceProfiles.physical.matches(.iPhoneXMax(0)))
            XCTAssertEqual(sourceProfiles.simulator.matches(.iPhonePro(0)), sourceProfiles.physical.matches(.iPhonePro(0)))
            XCTAssertEqual(sourceProfiles.simulator.matches(.iPad(0)), sourceProfiles.physical.matches(.iPad(0)))
            XCTAssertEqual(sourceProfiles.simulator.matches(.iPad10(0)), sourceProfiles.physical.matches(.iPad10(0)))
            XCTAssertEqual(sourceProfiles.simulator.matches(.iPad12(0)), sourceProfiles.physical.matches(.iPad12(0)))
        }
    }

    func testMachineProfilesPreserveSourceSpecificPlusNativePixelFacts() {
        let plusIdentifiers = ["iPhone7,1", "iPhone8,2", "iPhone9,2", "iPhone9,4", "iPhone10,2", "iPhone10,5"]
        for identifier in plusIdentifiers {
            guard let profiles = LegacyDeviceProfile.machineProfiles[identifier] else {
                XCTFail("Missing Plus machine profile: \(identifier)")
                continue
            }
            XCTAssertEqual(profiles.simulator, .phone(maxNativePixels: 2208), identifier)
            XCTAssertEqual(profiles.physical, .phone(maxNativePixels: 1920), identifier)
        }
    }

    func testMachineProfileSelectionPrefersSimulatorThenUsesPhysicalFallback() {
        var didReadPhysicalIdentifier = false
        let simulatorProfile = LegacyDeviceProfile.resolve(simulatorModelIdentifier: "iPhone11,8") {
            didReadPhysicalIdentifier = true
            return "iPhone12,1"
        }
        XCTAssertFalse(didReadPhysicalIdentifier)
        XCTAssertEqual(simulatorProfile, .phone(maxNativePixels: 1792))

        let physicalProfile = LegacyDeviceProfile.resolve(simulatorModelIdentifier: nil) {
            "iPhone11,8"
        }
        XCTAssertEqual(physicalProfile, .phone(maxNativePixels: 1792))

        let emptySimulatorProfile = LegacyDeviceProfile.resolve(simulatorModelIdentifier: "") {
            "iPhone12,1"
        }
        XCTAssertEqual(emptySimulatorProfile, .phone(maxNativePixels: 1792))
    }

    func testUnknownAndUnrecognizedIdentifiersFailClosed() {
        let unknown = LegacyDeviceProfile.resolve(simulatorModelIdentifier: "iPhone99,9") { nil }
        let otherPlatform = LegacyDeviceProfile.resolve(simulatorModelIdentifier: "iPad99,9") { nil }
        let missing = LegacyDeviceProfile.resolve(simulatorModelIdentifier: nil) { nil }
        XCTAssertEqual(unknown, .other)
        XCTAssertEqual(otherPlatform, .other)
        XCTAssertEqual(missing, .other)
        XCTAssertFalse(unknown.matches(.iPhone4(1)))
        XCTAssertFalse(unknown.matches(.iPad(1)))
    }

    func testL07UnconvertibleLegacyOverridePreservesLhs() {
        struct NotNumeric: CustomStringConvertible {
            var description: String { "not-a-number" }
        }
        let integer = 42.dev(.iPhone5(NotNumeric()), using: .phone(maxNativePixels: 1136))
        let floating = 42.5.dev(.iPhone5(NotNumeric()), using: .phone(maxNativePixels: 1136))
        XCTAssertEqual(integer, 42)
        XCTAssertEqual(floating, 42.5)
    }

    func testL08AdaptiveAndLegacyFamiliesCanBeChainedTogether() {
        let adaptiveThenLegacy = 100 !! .macOS(200) !! .iPhone5(300)
        let legacyThenAdaptive = 100 !! .iPhone5(200) !! .macOS(300)
        #if os(macOS)
        XCTAssertEqual(adaptiveThenLegacy, 200)
        XCTAssertEqual(legacyThenAdaptive, 300)
        #elseif os(iOS)
        let phone5Matches = LegacyDeviceProfile.current.matches(.iPhone5(1))
        XCTAssertEqual(adaptiveThenLegacy, phone5Matches ? 300 : 100)
        XCTAssertEqual(legacyThenAdaptive, phone5Matches ? 200 : 100)
        #else
        let phone5Matches = LegacyDeviceProfile.current.matches(.iPhone5(1))
        XCTAssertEqual(adaptiveThenLegacy, phone5Matches ? 300 : 100)
        XCTAssertEqual(legacyThenAdaptive, phone5Matches ? 200 : 100)
        #endif
    }

    func testCL05NewAdaptiveSelectorsRemainNonisolatedSynchronousValues() {
        #if os(macOS)
        XCTAssertEqual(adaptiveValueFromNonisolatedHelper(), 72)
        #elseif os(iOS)
        XCTAssertEqual(adaptiveValueFromNonisolatedHelper(), 64)
        #else
        XCTAssertEqual(adaptiveValueFromNonisolatedHelper(), 56)
        #endif
    }

    @MainActor
    func testCL03StateMapReevaluatesLegacyExpressionAfterMutation() {
        let expanded = State(wrappedValue: false)
        let mapped = legacyMappedFromNonisolatedHelper(expanded)
        #if os(macOS)
        let iPadMatches = false
        #else
        let iPadMatches = UIDevice.isPad
        #endif
        XCTAssertEqual(mapped.wrappedValue, iPadMatches ? 200 : 100)

        expanded.wrappedValue = true
        XCTAssertEqual(mapped.wrappedValue, iPadMatches ? 300 : 200)
    }

    #if os(iOS) || os(tvOS)
    @MainActor
    func testL05CurrentProfileMatchesUIDeviceClassifierOracleAndLegacyAliases() {
        let profile = LegacyDeviceProfile.current
        let classifiers: [(Bool, Bool)] = [
            (profile.isPhone4, UIDevice.isPhone4),
            (profile.isPhone5, UIDevice.isPhone5),
            (profile.isPhone6, UIDevice.isPhone6),
            (profile.isPhone6Plus, UIDevice.isPhone6Plus),
            (profile.isPhoneXr, UIDevice.isPhoneXr),
            (profile.isPhoneX, UIDevice.isPhoneX),
            (profile.isPhoneXMax, UIDevice.isPhoneXMax),
            (profile.isPhonePro, UIDevice.isPhonePro),
            (profile.isPad, UIDevice.isPad),
            (profile.isPad10, UIDevice.isPad10),
            (profile.isPad12, UIDevice.isPad12)
        ]
        for (profileValue, UIKitValue) in classifiers {
            XCTAssertEqual(profileValue, UIKitValue)
        }

        let aliases: [(iPhoneNumeric, Bool)] = [
            (.iPhone4(1), UIDevice.isPhone4), (.iPhone5(1), UIDevice.isPhone5),
            (.iPhone6(1), UIDevice.isPhone6), (.iPhone7(1), UIDevice.isPhone6),
            (.iPhone8(1), UIDevice.isPhone6), (.iPhone6Plus(1), UIDevice.isPhone6Plus),
            (.iPhone7Plus(1), UIDevice.isPhone6Plus), (.iPhone8Plus(1), UIDevice.isPhone6Plus),
            (.iPhoneXr(1), UIDevice.isPhoneXr), (.iPhone11(1), UIDevice.isPhoneXr),
            (.iPhoneX(1), UIDevice.isPhoneX), (.iPhoneXS(1), UIDevice.isPhoneX),
            (.iPhoneMini(1), UIDevice.isPhoneX), (.iPhoneXMax(1), UIDevice.isPhoneXMax),
            (.iPhoneXSMax(1), UIDevice.isPhoneXMax), (.iPhoneProMax(1), UIDevice.isPhoneXMax),
            (.iPhonePro(1), UIDevice.isPhonePro), (.iPad(1), UIDevice.isPad),
            (.iPad10(1), UIDevice.isPad10), (.iPad12(1), UIDevice.isPad12)
        ]
        for (selector, UIKitValue) in aliases {
            XCTAssertEqual(profile.matches(selector), UIKitValue)
        }
    }
    #endif
}
#endif
