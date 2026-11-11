#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
import Foundation
#if os(iOS) || os(tvOS)
import Darwin
#endif

public func !! <T>(lhs: T, rhs: iPhoneNumeric) -> T where T: BinaryInteger {
    lhs.dev(rhs)
}

public func !! <T>(lhs: T, rhs: iPhoneNumeric) -> T where T: BinaryFloatingPoint {
    lhs.dev(rhs)
}

public enum iPhoneNumeric {
    /// Same as 4S
    case iPhone4(Any)

    /// Same as 5S and old SE
    case iPhone5(Any)

    /// Same as 7, 8, new SE
    case iPhone6(Any)

    /// Same as 7+, 8+
    case iPhone6Plus(Any)

    /// Same as 6, 8, new SE
    case iPhone7(Any)

    /// Same as 6+, 8+
    case iPhone7Plus(Any)

    /// Same as 6, 7, new SE
    case iPhone8(Any)

    /// Same as 6+, 7+
    case iPhone8Plus(Any)

    /// Same as 11
    case iPhoneXr(Any)

    /// Same as XS, Mini
    case iPhoneX(Any)

    /// Same as XSMax, ProMax
    case iPhoneXMax(Any)

    /// Same as X, Mini
    case iPhoneXS(Any)

    /// Same as XMax, ProMax
    case iPhoneXSMax(Any)

    /// Same as Xr
    case iPhone11(Any)

    /// Same as X, XS
    case iPhoneMini(Any)

    /// Unique screen size at the moment
    case iPhonePro(Any)

    /// Same as XMax, XSMax
    case iPhoneProMax(Any)

    /// Classic 9" iPad or iPad mini
    case iPad(Any)

    /// 10" iPad
    case iPad10(Any)

    /// 12" iPad
    case iPad12(Any)

    var isActual: Bool {
        LegacyDeviceProfile.current.matches(self)
    }
}

enum LegacyDeviceIdiom: Sendable, Equatable {
    case phone
    case pad
    case other
}

struct LegacyDeviceProfile: Sendable, Equatable {
    let idiom: LegacyDeviceIdiom
    let minNativePixels: Float?
    let maxNativePixels: Float?

    struct SourceProfiles: Sendable, Equatable {
        let simulator: LegacyDeviceProfile
        let physical: LegacyDeviceProfile
    }

    static let other = Self(idiom: .other, minNativePixels: nil, maxNativePixels: nil)

    static func phone(maxNativePixels: Float) -> Self {
        Self(idiom: .phone, minNativePixels: nil, maxNativePixels: maxNativePixels)
    }

    static func pad(minNativePixels: Float) -> Self {
        Self(idiom: .pad, minNativePixels: minNativePixels, maxNativePixels: nil)
    }

    func matches(_ selector: iPhoneNumeric) -> Bool {
        switch selector {
        case .iPhone4: return isPhone4
        case .iPhone5: return isPhone5
        case .iPhone6, .iPhone7, .iPhone8: return isPhone6
        case .iPhone6Plus, .iPhone7Plus, .iPhone8Plus: return isPhone6Plus
        case .iPhoneX, .iPhoneXS, .iPhoneMini: return isPhoneX
        case .iPhoneXr, .iPhone11: return isPhoneXr
        case .iPhoneXMax, .iPhoneXSMax, .iPhoneProMax: return isPhoneXMax
        case .iPhonePro: return isPhonePro
        case .iPad: return isPad
        case .iPad10: return isPad10
        case .iPad12: return isPad12
        }
    }

    var isPhone4: Bool { idiom == .phone && maxNativePixels == 960 }
    var isPhone5: Bool { idiom == .phone && maxNativePixels == 1136 }
    var isPhone6: Bool { idiom == .phone && maxNativePixels == 1334 }
    var isPhone6Plus: Bool { idiom == .phone && (maxNativePixels == 1920 || maxNativePixels == 2208) }
    var isPhoneX: Bool { idiom == .phone && maxNativePixels == 2436 }
    var isPhonePro: Bool { idiom == .phone && maxNativePixels == 2532 }
    var isPhoneXr: Bool { idiom == .phone && maxNativePixels == 1792 }
    var isPhoneXMax: Bool { idiom == .phone && (maxNativePixels == 1792 || maxNativePixels == 2688) }
    var isPad: Bool { idiom == .pad && (minNativePixels == 768 || minNativePixels == 1536) }
    var isPad10: Bool { idiom == .pad && minNativePixels == 1668 }
    var isPad12: Bool { idiom == .pad && minNativePixels == 2048 }

    static let machineProfiles: [String: SourceProfiles] = {
        var profiles: [String: SourceProfiles] = [:]

        func add(_ identifiers: [String], profile: Self) {
            add(identifiers, simulatorProfile: profile, physicalProfile: profile)
        }

        func add(
            _ identifiers: [String],
            simulatorProfile: Self,
            physicalProfile: Self
        ) {
            for identifier in identifiers {
                precondition(profiles[identifier] == nil, "Duplicate legacy profile for \(identifier)")
                profiles[identifier] = SourceProfiles(
                    simulator: simulatorProfile,
                    physical: physicalProfile
                )
            }
        }

        // iPhone identifiers with native-pixel heights matching the legacy buckets.
        add(["iPhone6,1", "iPhone6,2", "iPhone8,4"], profile: .phone(maxNativePixels: 1136))
        add(["iPhone7,2", "iPhone8,1", "iPhone9,1", "iPhone9,3", "iPhone10,1", "iPhone10,4", "iPhone12,8", "iPhone14,6"], profile: .phone(maxNativePixels: 1334))
        add(
            ["iPhone7,1", "iPhone8,2", "iPhone9,2", "iPhone9,4", "iPhone10,2", "iPhone10,5"],
            simulatorProfile: .phone(maxNativePixels: 2208),
            physicalProfile: .phone(maxNativePixels: 1920)
        )
        add(["iPhone5,1", "iPhone5,2", "iPhone5,3", "iPhone5,4"], profile: .phone(maxNativePixels: 1136))
        add(["iPhone10,3", "iPhone10,6", "iPhone11,2", "iPhone12,3"], profile: .phone(maxNativePixels: 2436))
        add(["iPhone11,8", "iPhone12,1"], profile: .phone(maxNativePixels: 1792))
        add(["iPhone11,4", "iPhone11,6", "iPhone12,5"], profile: .phone(maxNativePixels: 2688))
        add(["iPhone13,2", "iPhone13,3", "iPhone14,2", "iPhone14,5", "iPhone14,7", "iPhone17,5", "iPhone18,5"], profile: .phone(maxNativePixels: 2532))

        // iPad identifiers with native-pixel minimums matching the legacy buckets.
        add(["iPad4,1", "iPad4,2", "iPad4,3", "iPad4,4", "iPad4,5", "iPad4,6", "iPad4,7", "iPad4,8", "iPad4,9", "iPad5,1", "iPad5,2", "iPad5,3", "iPad5,4", "iPad6,3", "iPad6,4", "iPad6,11", "iPad6,12", "iPad7,5", "iPad7,6", "iPad11,1", "iPad11,2"], profile: .pad(minNativePixels: 1536))
        add(["iPad6,7", "iPad6,8", "iPad7,1", "iPad7,2", "iPad8,5", "iPad8,6", "iPad8,7", "iPad8,8", "iPad8,11", "iPad8,12", "iPad13,8", "iPad13,9", "iPad13,10", "iPad13,11", "iPad14,5", "iPad14,6", "iPad14,10", "iPad14,11", "iPad15,5", "iPad15,6", "iPad16,10", "iPad16,11"], profile: .pad(minNativePixels: 2048))
        add(["iPad7,3", "iPad7,4", "iPad8,1", "iPad8,2", "iPad8,3", "iPad8,4", "iPad8,9", "iPad8,10", "iPad11,3", "iPad11,4", "iPad13,4", "iPad13,5", "iPad13,6", "iPad13,7", "iPad14,3", "iPad14,4", "iPad16,3", "iPad16,4", "iPad17,1", "iPad17,2"], profile: .pad(minNativePixels: 1668))
        return profiles
    }()

    static func resolve(
        simulatorModelIdentifier: String?,
        physicalMachineIdentifier: () -> String?
    ) -> Self {
        if let simulatorModelIdentifier, !simulatorModelIdentifier.isEmpty {
            return machineProfiles[simulatorModelIdentifier]?.simulator ?? .other
        } else if let physicalIdentifier = physicalMachineIdentifier(), !physicalIdentifier.isEmpty {
            return machineProfiles[physicalIdentifier]?.physical ?? .other
        } else {
            return .other
        }
    }

    static let current: Self = {
        #if os(macOS)
        return .other
        #else
        let simulatorIdentifier = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"]
        return resolve(simulatorModelIdentifier: simulatorIdentifier) {
            machineIdentifier()
        }
        #endif
    }()

    #if os(iOS) || os(tvOS)
    private static func machineIdentifier() -> String? {
        var systemInfo = utsname()
        guard uname(&systemInfo) == 0 else { return nil }
        let machineCapacity = MemoryLayout.size(ofValue: systemInfo.machine)
        return withUnsafePointer(to: &systemInfo.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: machineCapacity) {
                String(cString: $0)
            }
        }
    }
    #endif
}

extension BinaryInteger {
    func dev(_ model: iPhoneNumeric) -> Self {
        dev(model, using: .current)
    }

    func dev(_ model: iPhoneNumeric, using profile: LegacyDeviceProfile) -> Self {
        guard profile.matches(model) else { return self }
        let value = numericValue(for: model)
        return Self(Double(String(describing: value)) ?? Double(self))
    }
}

extension BinaryFloatingPoint {
    func dev(_ model: iPhoneNumeric) -> Self {
        dev(model, using: .current)
    }

    func dev(_ model: iPhoneNumeric, using profile: LegacyDeviceProfile) -> Self {
        guard profile.matches(model) else { return self }
        let value = numericValue(for: model)
        return Self(Double(String(describing: value)) ?? Double(self))
    }
}

private func numericValue(for model: iPhoneNumeric) -> Any {
    switch model {
    case .iPhone4(let value), .iPhone5(let value), .iPhone6(let value), .iPhone6Plus(let value),
         .iPhone7(let value), .iPhone7Plus(let value), .iPhone8(let value), .iPhone8Plus(let value),
         .iPhoneXr(let value), .iPhoneX(let value), .iPhoneXMax(let value), .iPhoneXS(let value),
         .iPhoneXSMax(let value), .iPhone11(let value), .iPhoneMini(let value), .iPhonePro(let value),
         .iPhoneProMax(let value), .iPad(let value), .iPad10(let value), .iPad12(let value):
        value
    }
}
#endif
#endif
