#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// The only work permitted in signal context: one bounded write() of the
/// signal number to the non-blocking self-pipe. No allocation, no termios,
/// no terminal output, no sigaction, no descriptor close, no reporting.
nonisolated(unsafe) package var p04SignalBridgeWriteFD: Int32 = -1

package func p04SignalBridgeTrampoline(_ signal: Int32) {
    let descriptor = p04SignalBridgeWriteFD
    if descriptor < 0 { return }
    var byte = UInt8(truncatingIfNeeded: signal)
    _ = write(descriptor, &byte, 1)
}
