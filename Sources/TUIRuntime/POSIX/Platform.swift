#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

package enum POSIXPlatform {
    package static var family: String {
        #if os(macOS)
        return "macOS"
        #elseif os(Linux)
        return "Linux"
        #else
        return "POSIX"
        #endif
    }

    package static func unameString() -> String {
        var info = utsname()
        guard uname(&info) == 0 else { return "uname-failed" }
        return [
            fixedString(&info.sysname),
            fixedString(&info.release),
            fixedString(&info.machine),
        ].joined(separator: " ")
    }

    private static func fixedString<T>(_ value: inout T) -> String {
        withUnsafePointer(to: &value) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: MemoryLayout<T>.size) { characters in
                String(cString: characters)
            }
        }
    }
}
