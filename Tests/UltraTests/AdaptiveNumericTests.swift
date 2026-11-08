import Foundation
import XCTest
@testable import Ultra

func adaptiveValueFromNonisolatedHelper() -> Int {
    56 !! .macOS(72) !! .iOS(64)
}

final class AdaptiveNumericTests: XCTestCase {
    func testA01IntDefaultSurvivesWhenMacOSDoesNotMatch() {
        #if !os(macOS)
        XCTAssertEqual(56 !! .macOS(72), 56)
        #endif
    }

    func testA02IntMacOSOverrideMatchesOnMacOS() {
        #if os(macOS)
        XCTAssertEqual(56 !! .macOS(72), 72)
        #else
        XCTAssertEqual(56 !! .macOS(72), 56)
        #endif
    }

    func testA03IntIOSOverrideMatchesOnIOS() {
        #if os(iOS)
        XCTAssertEqual(56 !! .iOS(64), 64)
        #else
        XCTAssertEqual(56 !! .iOS(64), 56)
        #endif
    }

    func testA04SelectorsMatchOnlyTheirExactOperatingSystem() {
        #if os(macOS)
        XCTAssertEqual(10 !! .macOS(20), 20)
        XCTAssertEqual(10 !! .iOS(30), 10)
        #elseif os(iOS)
        XCTAssertEqual(10 !! .macOS(20), 10)
        XCTAssertEqual(10 !! .iOS(30), 30)
        #else
        XCTAssertEqual(10 !! .macOS(20), 10)
        XCTAssertEqual(10 !! .iOS(30), 10)
        #endif
    }

    func testA05ChainingEvaluatesLeftToRight() {
        let first = 10 !! .macOS(20)
        let chained = first !! .iOS(30)
        #if os(iOS)
        XCTAssertEqual(chained, 30)
        #elseif os(macOS)
        XCTAssertEqual(chained, 20)
        #else
        XCTAssertEqual(chained, 10)
        #endif
    }

    func testA06RightmostMatchingOverrideWins() {
        #if os(macOS)
        XCTAssertEqual(10 !! .macOS(20) !! .macOS(30), 30)
        #elseif os(iOS)
        XCTAssertEqual(10 !! .iOS(20) !! .iOS(30), 30)
        #else
        XCTAssertEqual(10 !! .macOS(20) !! .iOS(30), 10)
        #endif
    }

    func testA07NonmatchingSelectorAfterMatchPreservesAccumulatedValue() {
        #if os(macOS)
        XCTAssertEqual(10 !! .macOS(20) !! .iOS(30), 20)
        #elseif os(iOS)
        XCTAssertEqual(10 !! .iOS(20) !! .macOS(30), 20)
        #else
        XCTAssertEqual(10 !! .macOS(20) !! .iOS(30), 10)
        #endif
    }

    func testA08MultipleNonmatchingSelectorsPreserveDefault() {
        #if os(macOS)
        XCTAssertEqual(10 !! .iOS(20) !! .iOS(30), 10)
        #elseif os(iOS)
        XCTAssertEqual(10 !! .macOS(20) !! .macOS(30), 10)
        #else
        XCTAssertEqual(10 !! .macOS(20) !! .iOS(30), 10)
        #endif
    }

    func testA09FloatingPointResolution() {
        #if os(macOS)
        XCTAssertEqual(1.25 !! .macOS(2.5), 2.5)
        #else
        XCTAssertEqual(1.25 !! .macOS(2.5), 1.25)
        #endif
    }

    func testA10CGFloatContextualInference() {
        let size: CGFloat = 56 !! .macOS(72)
        #if os(macOS)
        XCTAssertEqual(size, 72)
        #else
        XCTAssertEqual(size, 56)
        #endif
    }

    func testA11SelectorWorksFromNonisolatedSynchronousHelper() {
        #if os(macOS)
        XCTAssertEqual(adaptiveValueFromNonisolatedHelper(), 72)
        #elseif os(iOS)
        XCTAssertEqual(adaptiveValueFromNonisolatedHelper(), 64)
        #else
        XCTAssertEqual(adaptiveValueFromNonisolatedHelper(), 56)
        #endif
    }

    func testA12PrecedenceRemainsLeftAssociativeAndAboveMultiplication() {
        #if os(macOS)
        XCTAssertEqual(2 !! .macOS(3) * 4, 12)
        XCTAssertEqual(2 !! .macOS(3) !! .macOS(5), 5)
        #else
        XCTAssertEqual(2 !! .macOS(3) * 4, 8)
        XCTAssertEqual(2 !! .macOS(3) !! .macOS(5), 2)
        #endif
    }
}
