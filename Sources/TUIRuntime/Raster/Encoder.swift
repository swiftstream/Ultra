import Foundation

// Renderer control plane and user payload plane are distinct. All positioning,
// erase and SGR bytes are produced by `control`; all text is produced by
// `payload`, which sanitizes and then refuses any ESC/control byte. Payload
// refusal is a hard error, never a silently dropped run.

package enum EncoderError: Error, CustomStringConvertible {
    case unsafePayload

    package var description: String {
        switch self {
        case .unsafePayload: return "payload contained a terminal control byte"
        }
    }
}

package struct EncodedRunRecord: Sendable, Equatable {
    package let row: Int
    package let start: Int
    package let count: Int
    package let epoch: Int
    package let byteCount: Int
    package let payloadByteCount: Int
    package let controlByteCount: Int

    package init(row: Int, start: Int, count: Int, epoch: Int, byteCount: Int, payloadByteCount: Int, controlByteCount: Int) {
        self.row = row
        self.start = start
        self.count = count
        self.epoch = epoch
        self.byteCount = byteCount
        self.payloadByteCount = payloadByteCount
        self.controlByteCount = controlByteCount
    }
}

package struct EncodedFrame: Sendable {
    package let bytes: [UInt8]
    package let runs: [EncodedRunRecord]
    package let controlByteCount: Int
    package let payloadByteCount: Int
    package let controlESCCount: Int
    package let payloadESCCount: Int

    package init(bytes: [UInt8], runs: [EncodedRunRecord], controlByteCount: Int, payloadByteCount: Int, controlESCCount: Int, payloadESCCount: Int) {
        self.bytes = bytes
        self.runs = runs
        self.controlByteCount = controlByteCount
        self.payloadByteCount = payloadByteCount
        self.controlESCCount = controlESCCount
        self.payloadESCCount = payloadESCCount
    }

    package var byteCount: Int { bytes.count }
}

struct ByteSink {
    var bytes: [UInt8] = []
    var controlByteCount = 0
    var payloadByteCount = 0
    var controlESCCount = 0
    var payloadESCCount = 0
    var currentStyle: Style?

    mutating func control(_ text: String) {
        let encoded = Array(text.utf8)
        controlByteCount += encoded.count
        controlESCCount += encoded.filter { $0 == 0x1B }.count
        bytes.append(contentsOf: encoded)
    }

    mutating func payload(_ scalars: [Int]) throws {
        let safe = SafeText.sanitize(scalars)
        let text = SafeText.string(safe)
        let encoded = Array(text.utf8)
        let escapes = encoded.filter { $0 == 0x1B }.count
        guard escapes == 0 else { throw EncoderError.unsafePayload }
        payloadByteCount += encoded.count
        bytes.append(contentsOf: encoded)
    }

    mutating func applyStyle(_ style: Style) {
        guard currentStyle != style else { return }
        control("\u{1B}[0m")
        if style.fg >= 0 { control("\u{1B}[38;5;\(style.fg)m") }
        if style.bg >= 0 { control("\u{1B}[48;5;\(style.bg)m") }
        if style.attrs & 1 != 0 { control("\u{1B}[4m") }
        currentStyle = style
    }

    mutating func resetStyle() {
        guard currentStyle != nil else { return }
        control("\u{1B}[0m")
        currentStyle = nil
    }

    mutating func emitCell(_ cell: Cell) throws {
        switch cell.kind {
        case .empty:
            // A cleared cell must not inherit the previous cell's SGR state.
            resetStyle()
            try payload([0x20])
        case .head:
            if let style = cell.style { applyStyle(style) }
            try payload(cell.payload)
        case .continuation:
            // A wide glyph already advanced the terminal by two cells; the
            // continuation owns no independent payload.
            break
        }
    }

    mutating func merge(_ other: ByteSink) {
        bytes.append(contentsOf: other.bytes)
        controlByteCount += other.controlByteCount
        payloadByteCount += other.payloadByteCount
        controlESCCount += other.controlESCCount
        payloadESCCount += other.payloadESCCount
        currentStyle = other.currentStyle
    }
}

package enum Encoder {
    package static func encodeDiff(_ frame: FrameResult) throws -> EncodedFrame {
        var sink = ByteSink()
        var records: [EncodedRunRecord] = []
        for run in frame.runs {
            var runSink = ByteSink()
            runSink.currentStyle = sink.currentStyle
            runSink.control("\u{1B}[\(run.row + 1);\(run.start + 1)H")
            for cell in run.cells {
                try runSink.emitCell(cell)
            }
            records.append(EncodedRunRecord(row: run.row, start: run.start, count: run.count, epoch: run.epoch,
                                            byteCount: runSink.bytes.count, payloadByteCount: runSink.payloadByteCount,
                                            controlByteCount: runSink.controlByteCount))
            sink.merge(runSink)
        }
        return EncodedFrame(bytes: sink.bytes, runs: records, controlByteCount: sink.controlByteCount,
                            payloadByteCount: sink.payloadByteCount, controlESCCount: sink.controlESCCount,
                            payloadESCCount: sink.payloadESCCount)
    }

    package static func encodeFullRedraw(_ frame: FrameResult) throws -> EncodedFrame {
        var sink = ByteSink()
        var records: [EncodedRunRecord] = []
        sink.control("\u{1B}[2J")
        sink.control("\u{1B}[H")
        for row in frame.cells.indices {
            var rowSink = ByteSink()
            rowSink.currentStyle = sink.currentStyle
            rowSink.control("\u{1B}[\(row + 1);1H")
            for cell in frame.cells[row] {
                try rowSink.emitCell(cell)
            }
            records.append(EncodedRunRecord(row: row, start: 0, count: frame.cells[row].count, epoch: frame.epoch,
                                            byteCount: rowSink.bytes.count, payloadByteCount: rowSink.payloadByteCount,
                                            controlByteCount: rowSink.controlByteCount))
            sink.merge(rowSink)
        }
        return EncodedFrame(bytes: sink.bytes, runs: records, controlByteCount: sink.controlByteCount,
                            payloadByteCount: sink.payloadByteCount, controlESCCount: sink.controlESCCount,
                            payloadESCCount: sink.payloadESCCount)
    }
}
