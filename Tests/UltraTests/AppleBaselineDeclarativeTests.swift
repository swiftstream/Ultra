#if os(macOS) || os(iOS) || os(tvOS)
import Foundation
import XCTest
@testable import Ultra

#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
final class AppleBaselineDeclarativeTests: XCTestCase {
    private let baselineAttributes: [NSLayoutConstraint.Attribute] = [.firstBaseline, .lastBaseline]

    private func emitStateBaseline(
        _ attribute: NSLayoutConstraint.Attribute,
        from source: UText,
        to target: PreConstraintViewable,
        state: State<CGFloat>,
        relation: NSLayoutConstraint.Relation = .equal,
        multiplier: CGFloat = 1,
        priority: UILayoutPriority = .defaultHigh
    ) {
        switch attribute {
        case .firstBaseline:
            source.firstBaseline(to: target, state, relation: relation, multiplier: multiplier, priority: priority)
        case .lastBaseline:
            source.lastBaseline(to: target, state, relation: relation, multiplier: multiplier, priority: priority)
        default:
            XCTFail("Only firstBaseline and lastBaseline are valid here")
        }
    }

    private func emitValueBaseline(
        _ attribute: NSLayoutConstraint.Attribute,
        from source: UText,
        to target: PreConstraintViewable,
        value: ConstraintValue
    ) {
        switch attribute {
        case .firstBaseline:
            source.firstBaseline(to: target, value)
        case .lastBaseline:
            source.lastBaseline(to: target, value)
        default:
            XCTFail("Only firstBaseline and lastBaseline are valid here")
        }
    }

    private func sourceAndTarget() -> (parent: UView, source: UText, target: UText) {
        let parent = UView()
        let source = UText("source")
        let target = UText("target")
        parent.addSubview(target)
        parent.addSubview(source)
        return (parent, source, target)
    }

    private func appliedPreConstraint(
        for attribute: NSLayoutConstraint.Attribute,
        on source: UText,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> PreConstraint? {
        guard let preConstraint = source._properties.appliedPreConstraintsRelative.first(where: {
            $0.attribute1 == attribute && $0.attribute2 == attribute
        }) else {
            XCTFail("Expected applied \(attribute) baseline pre-constraint", file: file, line: line)
            return nil
        }
        return preConstraint
    }

    private func activeConstraints(
        on parent: UView,
        from source: UText,
        attribute: NSLayoutConstraint.Attribute
    ) -> [NSLayoutConstraint] {
        parent.constraints.filter {
            $0.isActive
                && $0.firstAttribute == attribute
                && ($0.firstItem as? BaseView) === source
        }
    }

    private func postTag(_ tag: Int) {
        NotificationCenter.default.post(raw: AddedViewWithTag(tag))
    }

    private func newTag() -> Int {
        Int.random(in: 1_000_000_000..<1_999_999_999)
    }

    #if os(macOS)
    private func baselineProbeY(_ guide: NSLayoutGuide) -> CGFloat {
        guide.frame.origin.y
    }
    #else
    private func baselineProbeY(_ guide: UILayoutGuide) -> CGFloat {
        guide.layoutFrame.origin.y
    }
    #endif

    func testFirstAndLastBaselineMaterializeAsRealNativeAttributes() throws {
        for attribute in baselineAttributes {
            let (parent, source, target) = sourceAndTarget()
            let state = State<CGFloat>(wrappedValue: 7)
            emitStateBaseline(
                attribute,
                from: source,
                to: target,
                state: state,
                relation: .greaterThanOrEqual,
                multiplier: 1.25,
                priority: UILayoutPriority(725)
            )

            let preConstraint = try XCTUnwrap(appliedPreConstraint(for: attribute, on: source))
            let native = try XCTUnwrap(preConstraint.constraint)
            XCTAssertTrue(native.isActive)
            XCTAssertTrue((native.firstItem as? BaseView) === source)
            XCTAssertTrue((native.secondItem as? BaseView) === target)
            XCTAssertEqual(native.firstAttribute, attribute)
            XCTAssertEqual(native.secondAttribute, attribute)
            XCTAssertEqual(native.relation, .greaterThanOrEqual)
            XCTAssertEqual(native.multiplier, 1.25)
            XCTAssertEqual(native.constant, 7)
            XCTAssertEqual(preConstraint.intent.kind, .relative)
            XCTAssertEqual(preConstraint.intent.sourceAttribute, _LayoutAttribute(appleAttribute: attribute))
            XCTAssertEqual(preConstraint.intent.destinationAttribute, _LayoutAttribute(appleAttribute: attribute))
            XCTAssertEqual(preConstraint.intent.destinationRegion, .bounds)
            XCTAssertTrue(preConstraint.intent.constant === state)
            XCTAssertEqual(parent.constraints.filter(\.isActive).count, 1)
        }
    }

    func testStatePriority725ReachesNativeConstraintForBothBaselines() throws {
        for attribute in baselineAttributes {
            let (parent, source, target) = sourceAndTarget()
            emitStateBaseline(
                attribute,
                from: source,
                to: target,
                state: State<CGFloat>(wrappedValue: 11),
                priority: UILayoutPriority(725)
            )

            let preConstraint = try XCTUnwrap(appliedPreConstraint(for: attribute, on: source))
            let native = try XCTUnwrap(preConstraint.constraint)
            XCTAssertEqual(preConstraint.priority.rawValue, 725)
            XCTAssertEqual(preConstraint.intent.strength.rawValue, 725)
            XCTAssertEqual(native.priority.rawValue, 725)
            XCTAssertEqual(native.firstAttribute, attribute)
            XCTAssertEqual(native.secondAttribute, attribute)
            XCTAssertEqual(parent.constraints.filter(\.isActive).count, 1)
        }
    }

    func testConstraintValueStrength725ReachesNativeConstraintForBothBaselines() throws {
        let value: ConstraintValue = (>=CGFloat(9) ~ CGFloat(1.5)) ! Float(725)
        for attribute in baselineAttributes {
            let (parent, source, target) = sourceAndTarget()
            emitValueBaseline(attribute, from: source, to: target, value: value)

            let preConstraint = try XCTUnwrap(appliedPreConstraint(for: attribute, on: source))
            let native = try XCTUnwrap(preConstraint.constraint)
            XCTAssertEqual(preConstraint.intent.strength.rawValue, 725)
            XCTAssertEqual(native.priority.rawValue, 725)
            XCTAssertEqual(native.firstAttribute, attribute)
            XCTAssertEqual(native.secondAttribute, attribute)
            XCTAssertEqual(native.relation, .greaterThanOrEqual)
            XCTAssertEqual(native.multiplier, 1.5)
            XCTAssertEqual(native.constant, 9)
            XCTAssertEqual(parent.constraints.filter(\.isActive).count, 1)
        }
    }

    func testLegacyNonBaselineRelativePriorityBehaviorRemainsUnchanged() throws {
        let (parent, source, target) = sourceAndTarget()
        source.top(
            to: target,
            State<CGFloat>(wrappedValue: 5),
            priority: UILayoutPriority(725)
        )

        let preConstraint = try XCTUnwrap(source._properties.appliedPreConstraintsRelative.first {
            $0.attribute1 == .top
        })
        let native = try XCTUnwrap(preConstraint.constraint)
        XCTAssertEqual(preConstraint.intent.strength.rawValue, 725)
        XCTAssertEqual(native.priority, .required)
        XCTAssertEqual(native.firstAttribute, .top)
        XCTAssertEqual(native.secondAttribute, .bottom)
        XCTAssertEqual(parent.constraints.filter(\.isActive).count, 1)
    }

    func testPendingContextAttachmentAndExistingDeapplyRemovalLifecycle() throws {
        let parent = UView()
        let target = UText("target")
        let source = UText("source")
        parent.addSubview(target)

        source.firstBaseline(to: target)
        source.lastBaseline(to: target)
        let pending = source._properties.notAppliedPreConstraintsRelative
        XCTAssertEqual(pending.count, 2)
        XCTAssertTrue(pending.allSatisfy { $0.intent.lifecycle == .pendingContext })
        XCTAssertNotEqual(pending[0].intent.replacementKey, pending[1].intent.replacementKey)

        parent.addSubview(source)
        XCTAssertTrue(source._properties.notAppliedPreConstraintsRelative.isEmpty)
        XCTAssertEqual(source._properties.appliedPreConstraintsRelative.count, 2)
        XCTAssertEqual(parent.constraints.filter(\.isActive).count, 2)
        XCTAssertEqual(Set(source._properties.appliedPreConstraintsRelative.map(\.attribute1)), Set(baselineAttributes))

        source.deapplyAllConstraints()
        XCTAssertTrue(source._properties.appliedPreConstraintsRelative.isEmpty)
        XCTAssertEqual(source._properties.notAppliedPreConstraintsRelative.count, 2)
        XCTAssertTrue(source._properties.notAppliedPreConstraintsRelative.allSatisfy { $0.intent.lifecycle == .deapplied })
        XCTAssertEqual(parent.constraints.filter(\.isActive).count, 0)

        source.removeAllConstraints()
        XCTAssertTrue(source._properties.notAppliedPreConstraintsRelative.isEmpty)
        XCTAssertTrue(source._properties.appliedPreConstraintsRelative.isEmpty)
    }

    func testLiveOwnerTagPendingMaterializesOnceAndRepeatedPostsDoNotDuplicate() throws {
        for attribute in baselineAttributes {
            let tag = newTag()
            let parent = UView()
            let source = UText("source")
            parent.addSubview(source)
            let state = State<CGFloat>(wrappedValue: 3)
            emitStateBaseline(
                attribute,
                from: source,
                to: tag,
                state: state,
                priority: UILayoutPriority(725)
            )

            let pending = try XCTUnwrap(source._properties.notAppliedPreConstraintsRelative.first)
            XCTAssertEqual(pending.intent.lifecycle, .pendingTarget)
            XCTAssertEqual(source._properties.notAppliedPreConstraintsRelative.filter { $0 === pending }.count, 1)
            XCTAssertTrue(pending.intent.constant === state)

            let target = UText("tagged target")
            target.tag = tag
            parent.addSubview(target)

            XCTAssertTrue(source._properties.notAppliedPreConstraintsRelative.isEmpty)
            XCTAssertEqual(source._properties.appliedPreConstraintsRelative.filter { $0 === pending }.count, 1)
            XCTAssertEqual(pending.intent.lifecycle, .materialized)
            let materialized = try XCTUnwrap(pending.constraint)
            XCTAssertTrue(materialized.isActive)
            XCTAssertEqual(materialized.firstAttribute, attribute)
            XCTAssertEqual(materialized.secondAttribute, attribute)
            XCTAssertEqual(materialized.priority.rawValue, 725)
            XCTAssertEqual(pending.intent.strength.rawValue, 725)
            XCTAssertEqual(activeConstraints(on: parent, from: source, attribute: attribute).count, 1)

            postTag(tag)
            postTag(tag)

            XCTAssertTrue(pending.constraint === materialized)
            XCTAssertEqual(source._properties.appliedPreConstraintsRelative.filter { $0 === pending }.count, 1)
            XCTAssertEqual(activeConstraints(on: parent, from: source, attribute: attribute).count, 1)
            XCTAssertEqual(parent.constraints.filter(\.isActive).count, 1)
        }
    }

    func testReleasedOwnerPreConstraintAndStateListenerAreNotRetainedByTagCallback() throws {
        for attribute in baselineAttributes {
            let tag = newTag()
            let state = State<CGFloat>(wrappedValue: 21)
            weak var weakSource: UText?
            weak var weakPending: PreConstraint?
            weak var weakListener: StateListener?

            try autoreleasepool {
                let parent = UView()
                let source = UText("unresolved source")
                parent.addSubview(source)
                emitStateBaseline(attribute, from: source, to: tag, state: state)
                let pending = try XCTUnwrap(source._properties.notAppliedPreConstraintsRelative.first)
                XCTAssertEqual(pending.intent.lifecycle, .pendingTarget)
                XCTAssertEqual(source._properties.notAppliedPreConstraintsRelative.filter { $0 === pending }.count, 1)
                weakSource = source
                weakPending = pending
                weakListener = pending.valueListener
                XCTAssertNotNil(weakListener)
            }

            XCTAssertNil(weakSource)
            XCTAssertNil(weakPending)
            XCTAssertNil(weakListener)

            postTag(tag)
            XCTAssertNil(weakSource)
            XCTAssertNil(weakPending)
            XCTAssertNil(weakListener)
        }
    }

    func testLegacyRelativeTagStillMaterializesForLiveOwner() throws {
        let tag = newTag()
        let parent = UView()
        let source = UText("legacy source")
        parent.addSubview(source)
        let state = State<CGFloat>(wrappedValue: 4)
        source.top(to: tag, state, relation: .greaterThanOrEqual, multiplier: 1.25)

        let pending = try XCTUnwrap(source._properties.notAppliedPreConstraintsRelative.first)
        XCTAssertEqual(pending.intent.lifecycle, .pendingTarget)
        XCTAssertEqual(source._properties.notAppliedPreConstraintsRelative.filter { $0 === pending }.count, 1)

        let target = UText("legacy target")
        target.tag = tag
        parent.addSubview(target)

        XCTAssertEqual(source._properties.notAppliedPreConstraintsRelative.count, 0)
        XCTAssertEqual(source._properties.appliedPreConstraintsRelative.filter { $0 === pending }.count, 1)
        XCTAssertEqual(pending.intent.lifecycle, .materialized)
        XCTAssertEqual(pending.constraint?.firstAttribute, .top)
        XCTAssertEqual(pending.constraint?.secondAttribute, .bottom)
        XCTAssertEqual(pending.constraint?.relation, .greaterThanOrEqual)
        XCTAssertEqual(pending.constraint?.multiplier, 1.25)
        XCTAssertEqual(pending.constraint?.constant, 4)
    }

    func testBaselineInversionAndExplicitReparentPreserveAttributesAndLifecycle() throws {
        let firstParent = UView()
        let firstSource = UText("first source")
        let firstTarget = UText("first target")
        firstParent.addSubview(firstSource)
        firstSource.firstBaseline(to: firstTarget)

        let invertedFirst = try XCTUnwrap(firstTarget._properties.notAppliedPreConstraintsRelative.first)
        XCTAssertEqual(invertedFirst.attribute1, .firstBaseline)
        XCTAssertEqual(invertedFirst.attribute2, .firstBaseline)
        firstParent.addSubview(firstTarget)
        XCTAssertEqual(invertedFirst.intent.lifecycle, .materialized)
        XCTAssertEqual(invertedFirst.constraint?.firstAttribute, .firstBaseline)
        XCTAssertEqual(invertedFirst.constraint?.secondAttribute, .firstBaseline)

        let secondParent = UView()
        let secondSource = UText("last source")
        let secondTarget = UText("last target")
        secondParent.addSubview(secondSource)
        secondSource.lastBaseline(to: secondTarget)
        let invertedLast = try XCTUnwrap(secondTarget._properties.notAppliedPreConstraintsRelative.first)
        XCTAssertEqual(invertedLast.attribute1, .lastBaseline)
        XCTAssertEqual(invertedLast.attribute2, .lastBaseline)
        secondParent.addSubview(secondTarget)
        XCTAssertEqual(invertedLast.intent.lifecycle, .materialized)
        XCTAssertEqual(invertedLast.constraint?.firstAttribute, .lastBaseline)
        XCTAssertEqual(invertedLast.constraint?.secondAttribute, .lastBaseline)

        let oldParent = UView()
        let newParent = UView()
        let source = UText("reparent source")
        let target = UText("reparent target")
        oldParent.addSubview(target)
        oldParent.addSubview(source)
        source.firstBaseline(to: target)
        source.lastBaseline(to: target)
        let original = source._properties.appliedPreConstraintsRelative
        XCTAssertEqual(original.count, 2)
        let generations = original.map(\.intent.materializationGeneration)
        XCTAssertEqual(generations, [1, 1])

        source.deapplyAllConstraints()
        XCTAssertEqual(source._properties.notAppliedPreConstraintsRelative.map(\.intent.materializationGeneration), [2, 2])
        target.removeFromSuperview()
        source.removeFromSuperview()
        newParent.addSubview(target)
        newParent.addSubview(source)

        let rebound = source._properties.appliedPreConstraintsRelative
        XCTAssertEqual(rebound.count, 2)
        XCTAssertEqual(Set(rebound.map(\.attribute1)), Set(baselineAttributes))
        XCTAssertEqual(rebound.map(\.intent.materializationGeneration), [3, 3])
        XCTAssertTrue(rebound.allSatisfy { $0.constraint?.isActive == true })
    }

    func testMixedFontAndMultilineTextKeepNativeBaselinesAfterFontChange() throws {
        for attribute in baselineAttributes {
            let parent = UView()
            let source = UText("Vo\nsource second line").font(v: UFont.systemFont(ofSize: 16))
            let target = UText("rtegy\ntarget second line").font(v: UFont.systemFont(ofSize: 34))
            #if os(macOS)
            source.maximumNumberOfLines = 0
            target.maximumNumberOfLines = 0
            source.lineBreakMode = .byWordWrapping
            target.lineBreakMode = .byWordWrapping
            let sourceBaselineProbe = NSLayoutGuide()
            let targetBaselineProbe = NSLayoutGuide()
            #else
            source.numberOfLines = 0
            target.numberOfLines = 0
            let sourceBaselineProbe = UILayoutGuide()
            let targetBaselineProbe = UILayoutGuide()
            #endif
            parent.addSubview(target)
            parent.addSubview(source)
            parent.addLayoutGuide(sourceBaselineProbe)
            parent.addLayoutGuide(targetBaselineProbe)

            let sourceBaselineAnchor = attribute == .firstBaseline ? source.firstBaselineAnchor : source.lastBaselineAnchor
            let targetBaselineAnchor = attribute == .firstBaseline ? target.firstBaselineAnchor : target.lastBaselineAnchor
            sourceBaselineProbe.topAnchor.constraint(equalTo: sourceBaselineAnchor).isActive = true
            targetBaselineProbe.topAnchor.constraint(equalTo: targetBaselineAnchor).isActive = true
            if attribute == .firstBaseline {
                source.firstBaseline(to: target)
            } else {
                source.lastBaseline(to: target)
            }

            let baseline = try XCTUnwrap(appliedPreConstraint(for: attribute, on: source)?.constraint)
            XCTAssertTrue(baseline.isActive)
            XCTAssertEqual(baseline.firstAttribute, attribute)
            XCTAssertEqual(baseline.secondAttribute, attribute)
            #if os(macOS)
            parent.layoutSubtreeIfNeeded()
            #else
            parent.layoutIfNeeded()
            #endif
            XCTAssertEqual(baselineProbeY(sourceBaselineProbe), baselineProbeY(targetBaselineProbe), accuracy: 0.5)

            target.font(v: UFont.systemFont(ofSize: 44))
            #if os(macOS)
            parent.layoutSubtreeIfNeeded()
            #else
            parent.layoutIfNeeded()
            #endif

            XCTAssertTrue(baseline === appliedPreConstraint(for: attribute, on: source)?.constraint)
            XCTAssertTrue(baseline.isActive)
            XCTAssertEqual(baseline.firstAttribute, attribute)
            XCTAssertEqual(baseline.secondAttribute, attribute)
            XCTAssertEqual(baselineProbeY(sourceBaselineProbe), baselineProbeY(targetBaselineProbe), accuracy: 0.5)
        }
    }

    #if os(macOS)
    private func repositoryRoot(file: StaticString = #filePath) -> URL {
        if let candidateRoot = ProcessInfo.processInfo.environment["ULTRA_CANDIDATE_ROOT"] {
            return URL(fileURLWithPath: candidateRoot, isDirectory: true).standardizedFileURL
        }

        return URL(fileURLWithPath: String(describing: file))
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func sourceText(_ relativePath: String) throws -> String {
        try String(contentsOf: repositoryRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    private func sha256(_ url: URL) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/shasum")
        process.arguments = ["-a", "256", url.path]
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        process.currentDirectoryURL = repositoryRoot()
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let errorData = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let digest = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isWhitespace).first else {
            throw NSError(
                domain: "AppleBaselineDeclarativeTests.SHA256",
                code: Int(process.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: String(decoding: errorData, as: UTF8.self)]
            )
        }
        return String(digest)
    }

    private func workingTreePaths() throws -> Set<String> {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["status", "--porcelain=v1", "--untracked-files=all"]
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        process.currentDirectoryURL = repositoryRoot()
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let errorData = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw NSError(
                domain: "AppleBaselineDeclarativeTests.GitStatus",
                code: Int(process.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: String(decoding: errorData, as: UTF8.self)]
            )
        }
        return Set(String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).compactMap {
            $0.count >= 3 ? String($0.dropFirst(3)) : nil
        })
    }

    func testStaticGuardrailsAndProtectedFilesRemainExact() throws {
        let allowedPaths: Set<String> = [
            "Sources/Kit/Layout/LayoutConstraintSemantics.swift",
            "Sources/Kit/Layout/AppleLayoutConstraintMapping.swift",
            "Sources/Kit/Layout/PortableDeclarativeConstraints.swift",
            "Sources/Kit/Extensions/DeclarativeProtocol+ConstraintsRelative.swift",
            "Sources/Kit/Layout/GTKLayoutConstraintMaterializer.swift",
            "Tests/UltraTests/LayoutConstraintSemanticTests.swift",
            "Tests/UltraTests/PortableLayoutSourceCompatibilityTests.swift",
            "Tests/UltraTests/UnifiedLayoutAppleCompatibilityTests.swift",
            "Tests/UltraTests/AppleBaselineDeclarativeTests.swift",
            "Tests/UltraTests/GTKLayoutConstraintMaterializerTests.swift"
        ]
        let changedPaths = try workingTreePaths()
        let unexpectedPaths = changedPaths.subtracting(allowedPaths).sorted()
        XCTAssertTrue(unexpectedPaths.isEmpty, "Changed paths escaped the frozen G1-A allowlist: \(unexpectedPaths)")
        XCTAssertFalse(changedPaths.contains("Sources/Kit/Views/Universal/StackView.swift"))
        XCTAssertFalse(changedPaths.contains(where: {
            let path = $0.lowercased()
            return path.contains("typography") || path.contains("dynamictype") || path.contains("adaptive")
        }))
        XCTAssertFalse(changedPaths.contains(where: {
            let path = $0.lowercased()
            return path.contains("ultrakt") || path.hasPrefix("sources/qt") || path.hasPrefix("sources/win")
                || path.hasPrefix("sources/android") || path.hasPrefix("sources/tui")
        }))

        let relative = try sourceText("Sources/Kit/Extensions/DeclarativeProtocol+ConstraintsRelative.swift")
        let apiStart = try XCTUnwrap(relative.range(of: "// MARK: - Baselines"))
        let apiEnd = try XCTUnwrap(relative.range(of: "// MARK: - top"))
        let baselineAPI = String(relative[apiStart.lowerBound..<apiEnd.lowerBound])
        XCTAssertFalse(baselineAPI.contains("centerY"))
        XCTAssertFalse(baselineAPI.contains("centerYAnchor"))
        XCTAssertFalse(baselineAPI.lowercased().contains("ascender"))
        XCTAssertFalse(baselineAPI.lowercased().contains("descender"))

        let priorityAssignment = "constraint?.priority = .init(rawValue: pc.priority.rawValue)"
        XCTAssertEqual(relative.components(separatedBy: priorityAssignment).count - 1, 1)
        let priorityPosition = try XCTUnwrap(relative.range(of: priorityAssignment)).lowerBound
        let activationPosition = try XCTUnwrap(relative.range(of: "constraint?.isActive = true")).lowerBound
        XCTAssertLessThan(priorityPosition, activationPosition)
        XCTAssertTrue(relative.contains("case .firstBaseline, .lastBaseline:"))
        XCTAssertTrue(relative.contains("[weak self, weak pc]"))
        XCTAssertTrue(relative.contains("guard let self, let pc else { return }"))
        XCTAssertTrue(relative.contains("notAppliedPreConstraintsRelative.contains(where: { $0 === pc })"))
        XCTAssertTrue(relative.contains("$0 === pc && $0.constraint?.isActive == true"))

        let gtk = try sourceText("Sources/Kit/Layout/GTKLayoutConstraintMaterializer.swift")
        XCTAssertTrue(gtk.contains("case .firstBaseline, .lastBaseline: return nil"))
        XCTAssertFalse(gtk.contains("GTKConstraintAttribute.firstBaseline"))
        XCTAssertFalse(gtk.contains("GTKConstraintAttribute.lastBaseline"))

        let protected: [(String, String)] = [
            ("Package.swift", "de8023f1da2242cc9c451a1f26569f58a640c4248f043404e9ea9c4d48ccee9e"),
            ("Sources/Kit/Extensions/NotificationCenter+Name.swift", "f2443b2be759b0c97cf665fa412af112f619854f177434c8656428895e046b36"),
            ("Sources/Kit/Objects/PreConstraint.swift", "4a9379c7e85e9331a098cc37120412de77f5b2d269025da054e425b0de303299"),
            ("Sources/Kit/Objects/PropertiesInternal.swift", "0529254fdc5403981fe94d7c7a9a2a56b94635e7e5d8c62a4fc4b58dc38481d9")
        ]
        for (path, expectedHash) in protected {
            XCTAssertEqual(try sha256(repositoryRoot().appendingPathComponent(path)), expectedHash, "Protected file changed: \(path)")
        }
    }
    #endif
}
#endif
