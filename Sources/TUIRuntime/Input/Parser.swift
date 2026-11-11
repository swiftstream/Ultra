import Foundation

package enum Key: Equatable, Sendable {
    case escape, enter, tab, backspace
    case up, down, left, right, home, end, pageUp, pageDown, insert, delete
    case function(Int), character(UInt32, alt: Bool)
}

package struct Modifiers: OptionSet, Equatable, Sendable {
    package let rawValue: UInt8
    package init(rawValue: UInt8) { self.rawValue = rawValue }
    package static let shift = Modifiers(rawValue: 1)
    package static let alt = Modifiers(rawValue: 2)
    package static let control = Modifiers(rawValue: 4)
}

package enum Event: Equatable, Sendable {
    case text(String)
    case key(Key, modifiers: Modifiers, phase: KeyPhase)
    case paste(String)
    case focusIn, focusOut
    case pointer(Pointer)
    case wheel(Wheel)
    case queryReply(String)
    case unknown([UInt8], reason: String)
}

package enum KeyPhase: Equatable, Sendable { case press, repeatKey, release }
package enum PointerAction: Equatable, Sendable { case press, release, motion, drag }
package enum PointerButton: Equatable, Sendable { case left, middle, right, none }
package enum WheelDirection: Equatable, Sendable { case up, down, left, right }

package struct ParserCell: Equatable, Sendable { package let x: Int; package let y: Int }
package struct Pointer: Equatable, Sendable {
    package let rawCode: Int
    package let action: PointerAction
    package let button: PointerButton
    package let modifiers: Modifiers
    package let motion: Bool
    package let rawX: Int
    package let rawY: Int
    package let cell: ParserCell?
}
package struct Wheel: Equatable, Sendable {
    package let rawCode: Int
    package let direction: WheelDirection
    package let modifiers: Modifiers
    package let motion: Bool
    package let rawX: Int
    package let rawY: Int
    package let cell: ParserCell?
}

package enum ParserState: Equatable, Sendable { case ground, utf8Pending, escPending, csi, ss3, oscOrQueryReply, bracketedPaste, recovery }

package struct FeedResult: Equatable, Sendable {
    package let consumed: Int
    package let events: [Event]
}

package final class Parser {
    package static let maxSequenceBytes = 256
    package static let maxNumericDigits = 10
    package static let maxPasteBytes = 1_048_576
    package static let maxPendingUTF8Bytes = 4
    package static let maxQueryReplyBytes = 1_024
    package static let maxEventsPerDrain = 256
    private static let pasteOpen: [UInt8] = [27, 91, 50, 48, 48, 126]
    private static let pasteClose: [UInt8] = [27, 91, 50, 48, 49, 126]

    package private(set) var state: ParserState = .ground
    private var esc = false
    private var sequence: [UInt8] = []
    private var utf8: [UInt8] = []
    private var utf8Expected = 0
    private var paste: [UInt8] = []
    private var pasteProbe: [UInt8] = []
    private var pasteOverflow = false
    private var discardingOSCReply = false
    private var discardingOSCEscape = false
    private var discardingSequenceTail = false
    private var output: [Event] = []

    package init() {}

    /// Processes at most one event batch. If `consumed` is smaller than the input,
    /// the caller must feed the remaining suffix after draining.
    package func feed(_ bytes: [UInt8]) -> FeedResult {
        var used = 0
        for byte in bytes {
            if output.count >= Self.maxEventsPerDrain { break }
            process(byte)
            used += 1
        }
        return FeedResult(consumed: used, events: drain())
    }

    package func drain() -> [Event] {
        let result = Array(output.prefix(Self.maxEventsPerDrain))
        output.removeFirst(result.count)
        return result
    }

    package func expireEscapeAmbiguity() {
        guard esc, state == .escPending else { return }
        esc = false
        state = .ground
        emit(.key(.escape, modifiers: [], phase: .press))
    }

    package func reset() {
        state = .ground; esc = false; sequence.removeAll(keepingCapacity: true)
        utf8.removeAll(keepingCapacity: true); utf8Expected = 0
        paste.removeAll(keepingCapacity: true); pasteProbe.removeAll(keepingCapacity: true)
        pasteOverflow = false; discardingOSCReply = false; discardingOSCEscape = false; discardingSequenceTail = false
        output.removeAll(keepingCapacity: true)
    }

    private func emit(_ event: Event) { output.append(event) }

    private func process(_ byte: UInt8) {
        if discardingSequenceTail {
            if (0x40...0x7E).contains(byte) { discardingSequenceTail = false; state = .ground }
            return
        }
        if discardingOSCReply { discardOSCByte(byte); return }
        if state == .bracketedPaste { processPaste(byte); return }
        if utf8Expected > 0 { processUTF8(byte); return }
        switch state {
        case .ground:
            if byte == 27 { state = .escPending; esc = true }
            else if byte == 13 || byte == 10 { emit(.key(.enter, modifiers: [], phase: .press)) }
            else if byte == 9 { emit(.key(.tab, modifiers: [], phase: .press)) }
            else if byte == 8 || byte == 127 { emit(.key(.backspace, modifiers: [], phase: .press)) }
            else if byte < 32 { emit(.unknown([byte], reason: "control")) }
            else if byte < 128 { emit(.text(String(UnicodeScalar(byte)))) }
            else { beginUTF8(byte) }
        case .escPending:
            esc = false
            if byte == 91 { state = .csi; sequence = [27, 91] }
            else if byte == 79 { state = .ss3; sequence = [27, 79] }
            else if byte == 93 { state = .oscOrQueryReply; sequence = [27, 93] }
            else if byte >= 32 && byte < 127 { state = .ground; emit(.key(.character(UInt32(byte), alt: true), modifiers: .alt, phase: .press)) }
            else { state = .ground; emit(.unknown([27, byte], reason: "escape-followup")) }
        case .csi, .ss3, .oscOrQueryReply:
            appendSequence(byte)
        case .utf8Pending, .bracketedPaste, .recovery:
            state = .ground; process(byte)
        }
    }

    private func discardOSCByte(_ byte: UInt8) {
        if discardingOSCEscape {
            discardingOSCEscape = false
            if byte == 92 { discardingOSCReply = false; state = .ground; return }
            if byte == 27 { discardingOSCEscape = true; return }
        }
        if byte == 7 { discardingOSCReply = false; state = .ground; return }
        if byte == 27 { discardingOSCEscape = true }
    }

    private func beginUTF8(_ byte: UInt8) {
        if byte >= 0xC2 && byte <= 0xDF { utf8Expected = 2 }
        else if byte >= 0xE0 && byte <= 0xEF { utf8Expected = 3 }
        else if byte >= 0xF0 && byte <= 0xF4 { utf8Expected = 4 }
        else { emit(.text("\u{FFFD}")); return }
        utf8 = [byte]; state = .utf8Pending
    }

    private func processUTF8(_ byte: UInt8) {
        guard (byte & 0xC0) == 0x80 else {
            utf8.removeAll(keepingCapacity: true); utf8Expected = 0; state = .ground
            emit(.text("\u{FFFD}")); process(byte); return
        }
        utf8.append(byte)
        guard utf8.count == utf8Expected else { return }
        let decoded = String(bytes: utf8, encoding: .utf8) ?? "\u{FFFD}"
        emit(.text(decoded)); utf8.removeAll(keepingCapacity: true); utf8Expected = 0; state = .ground
    }

    private func appendSequence(_ byte: UInt8) {
        sequence.append(byte)
        if state == .oscOrQueryReply {
            if sequence.count > Self.maxQueryReplyBytes {
                let terminated = byte == 7 || (sequence.count >= 2 && sequence.suffix(2).elementsEqual([27, 92]))
                emit(.unknown(Array(sequence.prefix(Self.maxQueryReplyBytes)), reason: "query-overflow"))
                sequence.removeAll(keepingCapacity: true)
                if terminated { state = .ground; discardingOSCReply = false; discardingOSCEscape = false }
                else { state = .recovery; discardingOSCReply = true; discardingOSCEscape = (byte == 27) }
                return
            }
            if byte == 7 || (sequence.count >= 2 && sequence.suffix(2).elementsEqual([27, 92])) {
                let completed = sequence; sequence.removeAll(keepingCapacity: true); state = .ground
                emit(.queryReply(String(decoding: completed, as: UTF8.self)))
            }
            return
        }
        if sequence.count > Self.maxSequenceBytes {
            emit(.unknown(sequence.prefix(Self.maxSequenceBytes).map{$0}, reason: "sequence-overflow"))
            sequence.removeAll(keepingCapacity: true)
            discardingSequenceTail = !(0x40...0x7E).contains(byte)
            state = discardingSequenceTail ? .recovery : .ground
            return
        }
        guard !(0x40...0x7E).contains(byte) else {
            let completed = sequence; sequence.removeAll(keepingCapacity: true)
            let old = state; state = .ground
            if old == .csi { parseCSI(completed) }
            else if old == .ss3 { parseSS3(completed) }
            else { emit(.queryReply(String(decoding: completed, as: UTF8.self))) }
            return
        }
    }

    private func parseSS3(_ bytes: [UInt8]) {
        guard let final = bytes.last else { emit(.unknown(bytes, reason: "empty-ss3")); return }
        let key: Key? = switch final { case 65: .up; case 66: .down; case 67: .right; case 68: .left; case 80: .function(1); case 81: .function(2); case 82: .function(3); case 83: .function(4); case 70: .end; case 72: .home; default: nil }
        if let key { emit(.key(key, modifiers: [], phase: .press)) } else { emit(.unknown(bytes, reason: "unknown-ss3")) }
    }

    private func parseCSI(_ bytes: [UInt8]) {
        guard bytes.count >= 3 else { emit(.unknown(bytes, reason: "short-csi")); return }
        let body = Array(bytes.dropFirst(2)), final = body.last!, fields = String(decoding: body.dropLast(), as: UTF8.self)
        if final == 73 && fields.isEmpty { emit(.focusIn); return }
        if final == 79 && fields.isEmpty { emit(.focusOut); return }
        if final == 117 { parseKitty(fields, raw: bytes); return }
        if final == 77 || final == 109, fields.first == "<" { parsePointer(String(fields.dropFirst()), release: final == 109, raw: bytes); return }
        if final == 126, fields == "200" { state = .bracketedPaste; paste.removeAll(keepingCapacity: true); pasteProbe.removeAll(keepingCapacity: true); pasteOverflow = false; return }
        if final == 126, fields == "201" { emit(.unknown(bytes, reason: "unmatched-paste-close")); return }
        let simple: Key? = switch final { case 65: .up; case 66: .down; case 67: .right; case 68: .left; case 72: .home; case 70: .end; default: nil }
        if let simple {
            guard let mods = parseModifier(fields) else { emit(.unknown(bytes, reason: "malformed-modifier")); return }
            emit(.key(simple, modifiers: mods, phase: .press)); return
        }
        if final == 126,
           !fields.isEmpty,
           fields.utf8.count <= Self.maxNumericDigits,
           fields.utf8.allSatisfy({ (48...57).contains($0) }),
           let n = Int(fields), let key = tildeKey(n) {
            emit(.key(key, modifiers: [], phase: .press)); return
        }
        emit(.unknown(bytes, reason: "unknown-csi"))
    }

    private func tildeKey(_ n: Int) -> Key? {
        switch n { case 1,7: .home; case 2: .insert; case 3: .delete; case 4,8: .end; case 5: .pageUp; case 6: .pageDown; case 11: .function(1); case 12: .function(2); case 13: .function(3); case 14: .function(4); case 15: .function(5); case 17: .function(6); case 18: .function(7); case 19: .function(8); case 20: .function(9); case 21: .function(10); case 23: .function(11); case 24: .function(12); default: nil }
    }

    private func parseModifier(_ fields: String) -> Modifiers? {
        guard !fields.isEmpty else { return [] }
        let chunks = fields.split(separator: ";", omittingEmptySubsequences: false)
        guard chunks.count <= 2,
              chunks.allSatisfy({ !$0.isEmpty && $0.count <= Self.maxNumericDigits && $0.utf8.allSatisfy { (48...57).contains($0) } }),
              let raw = chunks.last, let value = Int(raw), value >= 1 else { return nil }
        let bits = value - 1
        var m: Modifiers = []; if bits & 1 != 0 { m.insert(.shift) }; if bits & 2 != 0 { m.insert(.alt) }; if bits & 4 != 0 { m.insert(.control) }
        return m
    }

    private func parseKitty(_ fields: String, raw: [UInt8]) {
        let parts = fields.split(separator: ";", omittingEmptySubsequences: false)
        guard fields.utf8.count <= Self.maxSequenceBytes,
              parts.count <= 2,
              parts.flatMap({ $0.split(separator: ":", omittingEmptySubsequences: false) }).allSatisfy({ $0.count <= Self.maxNumericDigits }) else {
            emit(.unknown(raw, reason: "kitty-field-overflow")); return
        }
        guard parts.allSatisfy({ !$0.isEmpty }),
              parts.flatMap({ $0.split(separator: ":", omittingEmptySubsequences: false) }).allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) else {
            emit(.unknown(raw, reason: "kitty-malformed")); return
        }
        guard let code = UInt32(parts[0]), code <= 0x10FFFF else { emit(.unknown(raw, reason: "kitty-malformed")); return }
        var mods: Modifiers = []
        var phase: KeyPhase = .press
        if parts.count == 2 {
            let fields = parts[1].split(separator: ":", omittingEmptySubsequences: false)
            guard (1...2).contains(fields.count),
                  let modifierValue = Int(fields[0]), modifierValue >= 1,
                  let parsedModifiers = parseModifier(String(fields[0])) else { emit(.unknown(raw, reason: "kitty-malformed")); return }
            mods = parsedModifiers
            if fields.count == 2 {
                guard let eventType = Int(fields[1]), (1...3).contains(eventType) else { emit(.unknown(raw, reason: "kitty-malformed")); return }
                phase = eventType == 3 ? .release : eventType == 2 ? .repeatKey : .press
            }
        }
        emit(.key(.character(code, alt: false), modifiers: mods, phase: phase))
    }

    private func parsePointer(_ fields: String, release: Bool, raw: [UInt8]) {
        let nums = fields.split(separator: ";", omittingEmptySubsequences: false)
        guard nums.count == 3, nums.allSatisfy({ !$0.isEmpty && $0.count <= Self.maxNumericDigits && $0.allSatisfy(\.isNumber) }),
              let cb = Int(nums[0]), let x = Int(nums[1]), let y = Int(nums[2]), cb >= 0, x >= 1, y >= 1 else {
            emit(.unknown(raw, reason: "malformed-pointer")); return
        }
        var mods: Modifiers = []; if cb & 4 != 0 { mods.insert(.shift) }; if cb & 8 != 0 { mods.insert(.alt) }; if cb & 16 != 0 { mods.insert(.control) }
        let motion = cb & 32 != 0, wheel = cb & 64 != 0, base = cb & 3
        let button: PointerButton = base == 0 ? .left : base == 1 ? .middle : base == 2 ? .right : .none
        let cell = ParserCell(x: x - 1, y: y - 1)
        if wheel {
            let direction: WheelDirection = base == 0 ? .up : base == 1 ? .down : base == 2 ? .left : .right
            emit(.wheel(Wheel(rawCode: cb, direction: direction, modifiers: mods, motion: motion, rawX: x, rawY: y, cell: cell))); return
        }
        let action: PointerAction = release ? .release : motion ? (button == .none ? .motion : .drag) : .press
        emit(.pointer(Pointer(rawCode: cb, action: action, button: button, modifiers: mods, motion: motion, rawX: x, rawY: y, cell: cell)))
    }

    private func processPaste(_ byte: UInt8) {
        pasteProbe.append(byte)
        while !Self.pasteClose.starts(with: pasteProbe) && !pasteProbe.isEmpty {
            appendPasteByte(pasteProbe.removeFirst())
        }
        if pasteProbe == Self.pasteClose {
            pasteProbe.removeAll(keepingCapacity: true); state = .ground
            if pasteOverflow { emit(.unknown([], reason: "paste-overflow")) }
            else { emit(.paste(String(decoding: paste, as: UTF8.self))) }
            paste.removeAll(keepingCapacity: true); pasteOverflow = false
        }
    }
    private func appendPasteByte(_ b: UInt8) {
        guard !pasteOverflow else { return }
        if paste.count >= Self.maxPasteBytes { pasteOverflow = true; paste.removeAll(keepingCapacity: true) }
        else { paste.append(b) }
    }
}

package struct QueryCorrelator: Sendable {
    package let capacity: Int
    private var pending: [Int: String] = [:]
    package init(capacity: Int = 16) { self.capacity = max(1, capacity) }
    package mutating func register(id: Int, profile: String) -> Bool { guard pending.count < capacity, pending[id] == nil else { return false }; pending[id] = profile; return true }
    package mutating func resolve(id: Int, reply: String) -> (String, String)? { guard let profile = pending.removeValue(forKey: id) else { return nil }; return (profile, reply) }
    package mutating func cancel(id: Int) { pending.removeValue(forKey: id) }
    package mutating func timeout(id: Int) { pending.removeValue(forKey: id) }
    package var count: Int { pending.count }
}

package struct CapabilityPolicy: Equatable, Sendable {
    package var bracketedPaste: Bool
    package var focus: Bool
    package var sgrPointer: Bool
    package var hoverRequested: Bool
    package var pointerCaptureFallsThrough: Bool
    package var preserveNativeRightClickSelection: Bool
    package var modifierBypass: Modifiers
    package init(bracketedPaste: Bool = false, focus: Bool = false, sgrPointer: Bool = false, hoverRequested: Bool = false, pointerCaptureFallsThrough: Bool = true, preserveNativeRightClickSelection: Bool = true, modifierBypass: Modifiers = []) {
        self.bracketedPaste = bracketedPaste; self.focus = focus; self.sgrPointer = sgrPointer; self.hoverRequested = hoverRequested
        self.pointerCaptureFallsThrough = pointerCaptureFallsThrough; self.preserveNativeRightClickSelection = preserveNativeRightClickSelection; self.modifierBypass = modifierBypass
    }
    package var keyboardOnly: Bool { !bracketedPaste && !focus && !sgrPointer }
    package var hoverEnabled: Bool { sgrPointer && hoverRequested }
}

package struct FairEventQueue: Sendable {
    package static let maxPendingEvents = 4_096
    private var events: [Event] = []
    package private(set) var rawWheelCount = 0
    package private(set) var emittedWheelCount = 0
    package init() {}
    /// Returns false when bounded storage is full; callers retain and retry the
    /// event after draining, so keyboard/text events are never silently dropped.
    @discardableResult package mutating func append(_ event: Event) -> Bool {
        if case .wheel(let wheel) = event {
            if let last = events.last, case .wheel(let previous) = last, previous.direction == wheel.direction, previous.modifiers == wheel.modifiers {
                rawWheelCount += 1
                events[events.count - 1] = .wheel(wheel)
            } else {
                guard events.count < Self.maxPendingEvents else { return false }
                rawWheelCount += 1
                events.append(event); emittedWheelCount += 1
            }
        } else {
            guard events.count < Self.maxPendingEvents else { return false }
            events.append(event)
        }
        return true
    }
    package mutating func drain() -> [Event] { let batch = Array(events.prefix(Parser.maxEventsPerDrain)); events.removeFirst(batch.count); return batch }
    package var count: Int { events.count }
}
