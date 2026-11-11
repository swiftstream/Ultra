import Foundation

package struct ScalarRange: Sendable {
    package let lower: Int
    package let upper: Int
    package let value: String
    package init(_ lower: Int, _ upper: Int, _ value: String) { self.lower = lower; self.upper = upper; self.value = value }
}

package struct RangeTable: Sendable {
    package let ranges: [ScalarRange]
    package init(_ ranges: [ScalarRange]) { self.ranges = ranges.sorted { $0.lower < $1.lower } }
    package func value(_ cp: Int, default fallback: String) -> String {
        var lo = 0, hi = ranges.count
        while lo < hi { let mid = (lo + hi) / 2; if ranges[mid].upper < cp { lo = mid + 1 } else { hi = mid } }
        return lo < ranges.count && ranges[lo].lower <= cp ? ranges[lo].value : fallback
    }
    package func contains(_ cp: Int) -> Bool { value(cp, default: "") != "" }
}

package enum DataError: Error, CustomStringConvertible {
    case missing(String), malformed(String, Int, String), version(String)
    package var description: String { switch self { case .missing(let p): return "missing required data: \(p)"; case .malformed(let p, let n, let s): return "malformed \(p):\(n): \(s)"; case .version(let s): return "version check failed: \(s)" } }
}

private struct ParsedRecord {
    let lower: Int
    let upper: Int
    let fields: [String]
    let line: Int
}

private func malformed(_ file: String, _ line: Int, _ detail: String) -> DataError {
    .malformed(file, line, detail)
}

private func parseHex(_ token: String, file: String, line: Int) throws -> Int {
    guard !token.isEmpty, token.utf8.allSatisfy({
        (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
    }), let value = Int(token, radix: 16), value <= 0x10FFFF else {
        throw malformed(file, line, "invalid Unicode code point '\(token)'")
    }
    return value
}

private func parseRange(_ token: String, file: String, line: Int, scalars: Bool = false) throws -> (Int, Int) {
    let parts = token.components(separatedBy: "..")
    guard (parts.count == 1 || parts.count == 2), parts.allSatisfy({ !$0.isEmpty }) else {
        throw malformed(file, line, "invalid range '\(token)'")
    }
    let lower = try parseHex(parts[0], file: file, line: line)
    let upper = parts.count == 2 ? try parseHex(parts[1], file: file, line: line) : lower
    guard upper >= lower else { throw malformed(file, line, "reversed range '\(token)'") }
    if scalars && lower <= 0xDFFF && upper >= 0xD800 {
        throw malformed(file, line, "range contains surrogate scalar '\(token)'")
    }
    return (lower, upper)
}

private func parseScalarTokens(_ text: String, file: String, line: Int, allowRanges: Bool = true) throws -> [[Int]] {
    let tokens = text.split(whereSeparator: \.isWhitespace).map(String.init)
    guard !tokens.isEmpty else { throw malformed(file, line, "empty scalar sequence") }
    return try tokens.map { token in
        guard allowRanges || !token.contains("..") else {
            throw malformed(file, line, "range syntax is not allowed in scalar-only records: '\(token)'")
        }
        let (lower, upper) = try parseRange(token, file: file, line: line, scalars: true)
        guard upper - lower <= 1000 else { throw malformed(file, line, "range too large '\(token)'") }
        return Array(lower...upper)
    }
}

private func records(_ url: URL, fieldCounts: Set<Int>, allowEmptyFields: Set<Int> = [], firstFieldIsRange: Bool = true) throws -> [ParsedRecord] {
    guard let text = try? String(contentsOf: url, encoding: .utf8) else { throw DataError.missing(url.path) }
    let file = url.lastPathComponent
    var output: [ParsedRecord] = []
    for (index, raw) in text.components(separatedBy: .newlines).enumerated() {
        let data = raw.components(separatedBy: "#")[0].trimmingCharacters(in: .whitespaces)
        if data.isEmpty { continue }
        if data.hasPrefix("@") {
            guard let colon = data.firstIndex(of: ":"), data.index(after: colon) < data.endIndex,
                  !data[data.index(after: colon)...].trimmingCharacters(in: .whitespaces).isEmpty else {
                throw malformed(file, index + 1, "malformed directive '\(data)'")
            }
            continue
        }
        let columns = data.components(separatedBy: ";").map { $0.trimmingCharacters(in: .whitespaces) }
        guard fieldCounts.contains(columns.count), columns.enumerated().allSatisfy({ allowEmptyFields.contains($0.offset) || !$0.element.isEmpty }) else {
            throw malformed(file, index + 1, "expected fields \(fieldCounts.sorted()), got \(columns.count): \(raw)")
        }
        let (lower, upper) = firstFieldIsRange ? try parseRange(columns[0], file: file, line: index + 1) : (0, 0)
        output.append(ParsedRecord(lower: lower, upper: upper, fields: firstFieldIsRange ? Array(columns.dropFirst()) : columns, line: index + 1))
    }
    return output
}

private func validatedTable(_ rows: [ParsedRecord], file: String, selected: (ParsedRecord) -> String?, allowedValues: Set<String>? = nil) throws -> RangeTable {
    var ranges: [ScalarRange] = []
    var seen: [(Int, Int, Int)] = []
    for row in rows {
        guard let value = selected(row) else { continue }
        if let allowedValues, !allowedValues.contains(value) {
            throw malformed(file, row.line, "unknown property value '\(value)'")
        }
        if let previous = seen.first(where: { row.lower <= $0.1 && $0.0 <= row.upper }) {
            throw malformed(file, row.line, "overlapping range \(String(row.lower, radix: 16))..\(String(row.upper, radix: 16)); overlaps line \(previous.2)")
        }
        seen.append((row.lower, row.upper, row.line))
        ranges.append(ScalarRange(row.lower, row.upper, value))
    }
    return RangeTable(ranges)
}

private func loadPropertyTable(_ url: URL, allowedValues: Set<String>?) throws -> RangeTable {
    let rows = try records(url, fieldCounts: [2])
    return try validatedTable(rows, file: url.lastPathComponent, selected: { $0.fields[0] }, allowedValues: allowedValues)
}

package struct Unicode17Data: Sendable {
    package let gcb, incb, eaw, generalCategory: RangeTable
    package let extendedPictographic, emojiPresentation, emojiModifier, emoji: RangeTable
    package let defaultIgnorable, age: RangeTable
    package let rgiSequences: Set<String>
    package let variationText, variationEmoji: Set<String>
    package let emoji17FullyQualified, emoji17Multi, emoji17ZWJ: [(String, Int, String)]

    package static func bundled() throws -> Unicode17Data {
        guard let root = Bundle.module.resourceURL?.appendingPathComponent("Data", isDirectory: true) else {
            throw DataError.missing("Bundle.module/Data")
        }
        return try Unicode17Data(root: root)
    }

    package init(root: URL) throws {
        let u = root.appendingPathComponent("Unicode-17.0.0", isDirectory: true)
        let e = root.appendingPathComponent("Emoji-17.0", isDirectory: true)
        func file(_ dir: URL, _ name: String) throws -> URL {
            let value = dir.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: value.path) else { throw DataError.missing(value.path) }
            return value
        }
        let readme = try String(contentsOf: file(u, "ReadMe.txt"), encoding: .utf8)
        guard readme.contains("17.0.0") else { throw DataError.version("Unicode ReadMe") }
        let emojiTestURL = try file(e, "emoji-test.txt")
        let emojiTest = try String(contentsOf: emojiTestURL, encoding: .utf8)
        guard emojiTest.contains("Version: 17.0") else { throw DataError.version("Emoji test") }

        let gcbValues: Set<String> = ["CR", "Control", "Extend", "L", "LF", "LV", "LVT", "Prepend", "Regional_Indicator", "SpacingMark", "T", "V", "ZWJ"]
        let incbValues: Set<String> = ["Consonant", "Extend", "Linker"]
        let eawValues: Set<String> = ["A", "F", "H", "N", "Na", "W"]
        let categoryValues: Set<String> = ["Cc", "Cf", "Cn", "Co", "Cs", "Ll", "Lm", "Lo", "Lt", "Lu", "Mc", "Me", "Mn", "Nd", "Nl", "No", "Pc", "Pd", "Pe", "Pf", "Pi", "Po", "Ps", "Sc", "Sk", "Sm", "So", "Zl", "Zp", "Zs"]
        let emojiProperties: Set<String> = ["Emoji", "Emoji_Component", "Emoji_Modifier", "Emoji_Modifier_Base", "Emoji_Presentation", "Extended_Pictographic"]

        gcb = try loadPropertyTable(file(u, "GraphemeBreakProperty.txt"), allowedValues: gcbValues)
        eaw = try loadPropertyTable(file(u, "EastAsianWidth.txt"), allowedValues: eawValues)
        generalCategory = try loadPropertyTable(file(u, "DerivedGeneralCategory.txt"), allowedValues: categoryValues)
        age = try loadPropertyTable(file(u, "DerivedAge.txt"), allowedValues: nil)

        let dcpURL = try file(u, "DerivedCoreProperties.txt")
        let dcpRows = try records(dcpURL, fieldCounts: [2, 3])
        var incbRows: [ParsedRecord] = [], ignRows: [ParsedRecord] = []
        for row in dcpRows {
            let property = row.fields[0]
            if property == "InCB" {
                guard row.fields.count == 2 else { throw malformed(dcpURL.lastPathComponent, row.line, "InCB record requires three fields") }
                let value = row.fields[1]
                guard incbValues.contains(value) else { throw malformed(dcpURL.lastPathComponent, row.line, "unknown InCB value '\(value)'") }
                incbRows.append(ParsedRecord(lower: row.lower, upper: row.upper, fields: [value], line: row.line))
            } else {
                guard row.fields.count == 1 else { throw malformed(dcpURL.lastPathComponent, row.line, "unrelated property record requires two fields") }
                if property == "Default_Ignorable_Code_Point" { ignRows.append(row) }
            }
        }
        incb = try validatedTable(incbRows, file: dcpURL.lastPathComponent, selected: { $0.fields[0] }, allowedValues: incbValues)
        defaultIgnorable = try validatedTable(ignRows, file: dcpURL.lastPathComponent, selected: { _ in "Y" })

        let emojiDataURL = try file(u, "emoji-data.txt")
        let emojiRows = try records(emojiDataURL, fieldCounts: [2])
        for row in emojiRows where !emojiProperties.contains(row.fields[0]) {
            throw malformed(emojiDataURL.lastPathComponent, row.line, "unknown binary property '\(row.fields[0])'")
        }
        func binary(_ name: String) throws -> RangeTable {
            try validatedTable(emojiRows, file: emojiDataURL.lastPathComponent, selected: { $0.fields[0] == name ? "Y" : nil })
        }
        emoji = try binary("Emoji")
        emojiPresentation = try binary("Emoji_Presentation")
        emojiModifier = try binary("Emoji_Modifier")
        extendedPictographic = try binary("Extended_Pictographic")

        var sequences = Set<String>()
        for name in ["emoji-sequences.txt", "emoji-zwj-sequences.txt"] {
            let url = try file(e, name)
            let rows = try records(url, fieldCounts: [3], firstFieldIsRange: false)
            let allowed: Set<String> = name == "emoji-sequences.txt"
                ? ["Basic_Emoji", "Emoji_Keycap_Sequence", "RGI_Emoji_Flag_Sequence", "RGI_Emoji_Modifier_Sequence", "RGI_Emoji_Tag_Sequence"]
                : ["RGI_Emoji_ZWJ_Sequence"]
            for row in rows {
                let tokenField = row.fields[0], type = row.fields[1]
                guard allowed.contains(type) else { throw malformed(name, row.line, "unknown sequence type '\(type)'") }
                let dimensions = try parseScalarTokens(tokenField, file: name, line: row.line)
                func expand(_ position: Int, _ prefix: [Int]) {
                    if position == dimensions.count {
                        sequences.insert(prefix.map { String($0, radix: 16) }.joined(separator: " "))
                    } else {
                        for scalar in dimensions[position] { expand(position + 1, prefix + [scalar]) }
                    }
                }
                expand(0, [])
            }
        }
        rgiSequences = sequences

        let variationURL = try file(u, "emoji-variation-sequences.txt")
        let variationRows = try records(variationURL, fieldCounts: [3], allowEmptyFields: [2], firstFieldIsRange: false)
        var vt = Set<String>(), ve = Set<String>()
        for row in variationRows {
            let tokens = try parseScalarTokens(row.fields[0], file: variationURL.lastPathComponent, line: row.line, allowRanges: false)
            guard tokens.count == 2, tokens.allSatisfy({ $0.count == 1 }) else {
                throw malformed(variationURL.lastPathComponent, row.line, "variation record requires exactly two scalar tokens")
            }
            switch row.fields[1] {
            case "text style": vt.insert(tokens.map { String($0[0], radix: 16) }.joined(separator: " "))
            case "emoji style": ve.insert(tokens.map { String($0[0], radix: 16) }.joined(separator: " "))
            default: throw malformed(variationURL.lastPathComponent, row.line, "unknown variation status '\(row.fields[1])'")
            }
            guard row.fields[2].isEmpty else { throw malformed(variationURL.lastPathComponent, row.line, "variation third field must be empty") }
        }
        variationText = vt
        variationEmoji = ve

        var all: [(String, Int, String)] = []
        let qualifications: Set<String> = ["component", "fully-qualified", "minimally-qualified", "unqualified"]
        for (index, raw) in emojiTest.components(separatedBy: .newlines).enumerated() {
            guard let separator = raw.firstIndex(of: "#") else {
                if raw.trimmingCharacters(in: .whitespaces).isEmpty { continue }
                throw malformed(emojiTestURL.lastPathComponent, index + 1, "emoji-test data row requires comment separator")
            }
            let data = raw[..<separator].trimmingCharacters(in: .whitespaces)
            if data.isEmpty { continue }
            let annotationText = raw[raw.index(after: separator)...]
            let columns = data.components(separatedBy: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            guard columns.count == 2, columns.allSatisfy({ !$0.isEmpty }) else {
                throw malformed(emojiTestURL.lastPathComponent, index + 1, "expected two nonempty fields: \(raw)")
            }
            let tokens = try parseScalarTokens(columns[0], file: emojiTestURL.lastPathComponent, line: index + 1, allowRanges: false)
            guard tokens.allSatisfy({ $0.count == 1 }) else { throw malformed(emojiTestURL.lastPathComponent, index + 1, "emoji-test sequence tokens must be scalars") }
            guard qualifications.contains(columns[1]) else { throw malformed(emojiTestURL.lastPathComponent, index + 1, "unknown qualification '\(columns[1])'") }
            let annotation = annotationText.trimmingCharacters(in: .whitespaces)
            if columns[1] == "fully-qualified", annotation.contains("E17.0") {
                all.append((tokens.map { String($0[0], radix: 16) }.joined(separator: " "), index + 1, annotation))
            }
        }
        emoji17FullyQualified = all
        emoji17Multi = all.filter { $0.0.split(separator: " ").count > 1 }
        emoji17ZWJ = all.filter { $0.0.split(separator: " ").contains("200d") }
    }
    package func prop(_ cp: Int, _ table: RangeTable, _ fallback: String) -> String { table.value(cp, default: fallback) }
}

package struct Segmentation: Sendable { package let clusters:[[Int]]; package let boundaries:[Int] }


package enum DisplayKind: String, Sendable { case text, tab, lineBreak, sanitizedControl, zeroCell, fallback }
package enum StructuralEvent: Sendable, Equatable { case tab(Int), lineBreak, sanitizedControl }
package struct DisplayResult: Sendable {
    package let clusterIndex: Int
    package let scalarRange: Range<Int>
    package let rawScalars: [Int]
    package let kind: DisplayKind
    package let measuredCells: Int
    package let renderedScalars: [Int]
    package let structuralEvent: StructuralEvent?
    package let fallbackApplied: Bool
    package let softWrapBefore: Bool
}

package struct PlacementResult: Sendable {
    package let measuredCells: Int
    package let renderedCells: Int
    package let renderedScalars: [Int]
    package let fallbackApplied: Bool
    package let hasHead: Bool
    package let hasContinuation: Bool
}

package enum DisplayCell: Sendable, Equatable {
    case empty
    case head(owner: Int, scalars: [Int])
    case continuation(owner: Int)
}
package struct CellBuffer: Sendable {
    package private(set) var cells: [DisplayCell]
    package init(count: Int) { cells = Array(repeating: .empty, count: count) }
    package mutating func place(_ result: DisplayResult, at column: Int, service: WidthService, owner: Int? = nil) {
        guard column >= 0, column < cells.count else { return }
        let placement=service.placement(for:result,remaining:cells.count-column)
        guard placement.renderedCells > 0, column + placement.renderedCells <= cells.count else { return }
        let id = owner ?? result.clusterIndex
        cells[column] = .head(owner: id, scalars: placement.renderedScalars)
        if placement.hasContinuation { cells[column + 1] = .continuation(owner: id) }
    }
    package func hitSpan(startColumn: Int, width: Int) -> Range<Int> { startColumn..<(startColumn + width) }
    package func hitTarget(at column: Int) -> Int? {
        guard cells.indices.contains(column) else { return nil }
        switch cells[column] { case .head(let owner, _), .continuation(let owner): return owner; case .empty: return nil }
    }
    package mutating func clear(at column: Int) {
        guard cells.indices.contains(column) else { return }
        switch cells[column] {
        case .head(let owner, _):
            for i in cells.indices { if cells[i] == .head(owner: owner, scalars: { if case .head(_, let x) = cells[i] { return x }; return [] }()) || cells[i] == .continuation(owner: owner) { cells[i] = .empty } }
        case .continuation(let owner):
            for i in cells.indices { if cells[i] == .continuation(owner: owner) { cells[i] = .empty } else if case .head(let found, _) = cells[i], found == owner { cells[i] = .empty } }
        case .empty: break
        }
    }
}

package struct WidthService: Sendable {
    package let data: Unicode17Data
    package init(data: Unicode17Data) { self.data=data }
    private func p(_ cp:Int,_ table:RangeTable,_ fallback:String)->String { table.value(cp,default:fallback) }
    package func segment(_ scalars:[Int])->Segmentation {
        guard !scalars.isEmpty else { return Segmentation(clusters:[],boundaries:[0]) }
        var bounds=[0]
        if scalars.count>1 { for i in 1..<scalars.count where shouldBreak(scalars,i) { bounds.append(i) } }
        bounds.append(scalars.count)
        var clusters:[[Int]]=[]
        for i in 0..<(bounds.count-1) { clusters.append(Array(scalars[bounds[i]..<bounds[i+1]])) }
        return Segmentation(clusters:clusters,boundaries:bounds)
    }
    private func shouldBreak(_ s:[Int],_ i:Int)->Bool {
        let a=p(s[i-1],data.gcb,"Other"), b=p(s[i],data.gcb,"Other")
        if a == "CR" && b == "LF" { return false }
        if ["Control","CR","LF"].contains(a) || ["Control","CR","LF"].contains(b) { return true }
        if a == "L" && ["L","V","LV","LVT"].contains(b) { return false }
        if ["LV","V"].contains(a) && ["V","T"].contains(b) { return false }
        if ["LVT","T"].contains(a) && b == "T" { return false }
        if ["Extend","ZWJ"].contains(b) { return false }
        if b == "SpacingMark" { return false }
        if a == "Prepend" { return false }
        if p(s[i],data.incb,"None") == "Consonant" {
            var j=i-1, sawLinker=false
            while j>=0 {
                let x=p(s[j],data.incb,"None")
                if x == "Linker" { sawLinker=true; j-=1; continue }
                if x == "Extend" { j-=1; continue }
                if x == "Consonant" && sawLinker { return false }
                break
            }
        }
        if data.extendedPictographic.contains(s[i]) && a == "ZWJ" {
            var j=i-2
            while j>=0 && p(s[j],data.gcb,"Other") == "Extend" { j-=1 }
            if j>=0 && data.extendedPictographic.contains(s[j]) { return false }
        }
        if a == "Regional_Indicator" && b == "Regional_Indicator" {
            var count=0, j=i-1
            while j>=0 && p(s[j],data.gcb,"Other") == "Regional_Indicator" { count += 1; j -= 1 }
            if count % 2 == 1 { return false }
        }
        return true
    }
    private func key(_ cps:[Int])->String { cps.map{String($0,radix:16)}.joined(separator:" ") }
    private func ordinaryBase(_ cp:Int)->Bool {
        let gc=p(cp,data.generalCategory,"Cn"), g=p(cp,data.gcb,"Other")
        let allowed=gc.hasPrefix("L") || gc.hasPrefix("N") || gc.hasPrefix("P") || gc.hasPrefix("S") || gc == "Zs"
        return allowed && !data.defaultIgnorable.contains(cp) && !data.emojiModifier.contains(cp) && !["Extend","SpacingMark","Prepend","ZWJ","Control","CR","LF"].contains(g)
    }
    private func scalarWidth(_ cp:Int)->Int { ["W","F"].contains(p(cp,data.eaw,"N")) ? 2 : 1 }
    private func measuredWidth(of cluster:[Int])->Int {
        if cluster.isEmpty { return 0 }
        let k=key(cluster)
        if data.rgiSequences.contains(k) { return 2 }
        var suppressed=Set<Int>(), selectedVS16=false
        if cluster.count>=2 { for i in 0..<(cluster.count-1) {
            let pair=key([cluster[i],cluster[i+1]])
            if cluster[i+1] == 0xFE0E && data.variationText.contains(pair) { suppressed.insert(i) }
            if cluster[i+1] == 0xFE0F && data.variationEmoji.contains(pair) { selectedVS16=true }
        }}
        if selectedVS16 { return 2 }
        for (i,cp) in cluster.enumerated() where ordinaryBase(cp) && !suppressed.contains(i) && data.emojiPresentation.contains(cp) { return 2 }
        let bases=cluster.enumerated().filter{ordinaryBase($0.element)}.map{scalarWidth($0.element)}
        if let w=bases.max() { return min(2,max(1,w)) }
        let zeroOnly=cluster.allSatisfy { cp in
            let gc=p(cp,data.generalCategory,"Cn")
            return gc.hasPrefix("M") || data.defaultIgnorable.contains(cp) || p(cp,data.gcb,"Other") == "ZWJ" || data.emojiModifier.contains(cp)
        }
        return zeroOnly ? 0 : 1
    }
    package func width(of cluster:[Int])->Int { displayResult(cluster).measuredCells }
    package func clusterWidths(_ scalars:[Int])->[Int] { displayResults(scalars).map(\.measuredCells) }
    package func decodedUTF8(_ bytes:[UInt8])->[Int] {
        var out:[Int]=[], i=0
        while i<bytes.count {
            let b=bytes[i]
            if b<0x80 { out.append(Int(b)); i+=1; continue }
            let n:Int, minValue:Int
            if b>=0xC2 && b<=0xDF { n=2; minValue=0x80 }
            else if b>=0xE0 && b<=0xEF { n=3; minValue=0x800 }
            else if b>=0xF0 && b<=0xF4 { n=4; minValue=0x10000 }
            else { out.append(0xFFFD); i+=1; continue }
            guard i+n<=bytes.count else { out.append(0xFFFD); i+=1; continue }
            var cp=Int(b & (n==2 ? 0x1F : n==3 ? 0x0F : 0x07)); var valid=true
            for j in 1..<n { let x=bytes[i+j]; if x & 0xC0 != 0x80 { valid=false; break }; cp=(cp<<6)|Int(x&0x3F) }
            if !valid || cp<minValue || cp>0x10FFFF || (0xD800...0xDFFF).contains(cp) { out.append(0xFFFD); i+=1 } else { out.append(cp); i+=n }
        }
        return out
    }
    private func isRawControl(_ cp: Int) -> Bool { (0...0x1F).contains(cp) || (0x7F...0x9F).contains(cp) }
    private func makeDisplay(_ cluster: [Int], index: Int, range: Range<Int>, column: Int) -> DisplayResult {
        if cluster == [0x09] {
            let advance = 8 - (column % 8)
            return DisplayResult(clusterIndex:index, scalarRange:range, rawScalars:cluster, kind:.tab, measuredCells:advance, renderedScalars:[], structuralEvent:.tab(advance), fallbackApplied:false,softWrapBefore:false)
        }
        if cluster == [0x0A] || cluster == [0x0D,0x0A] {
            return DisplayResult(clusterIndex:index, scalarRange:range, rawScalars:cluster, kind:.lineBreak, measuredCells:0, renderedScalars:[], structuralEvent:.lineBreak, fallbackApplied:false,softWrapBefore:false)
        }
        if cluster.contains(where:isRawControl) {
            return DisplayResult(clusterIndex:index, scalarRange:range, rawScalars:cluster, kind:.sanitizedControl, measuredCells:1, renderedScalars:[0xFFFD], structuralEvent:.sanitizedControl, fallbackApplied:true,softWrapBefore:false)
        }
        let cells = measuredWidth(of:cluster)
        if cells == 0 {
            return DisplayResult(clusterIndex:index, scalarRange:range, rawScalars:cluster, kind:.zeroCell, measuredCells:0, renderedScalars:cluster, structuralEvent:nil, fallbackApplied:false,softWrapBefore:false)
        }
        let hasBase = cluster.contains(where:ordinaryBase)
        let fallback = !hasBase
        return DisplayResult(clusterIndex:index, scalarRange:range, rawScalars:cluster, kind:fallback ? .fallback : .text, measuredCells:cells, renderedScalars:fallback ? [0xFFFD] : cluster, structuralEvent:nil, fallbackApplied:fallback,softWrapBefore:false)
    }
    package func displayResult(_ cluster: [Int], clusterIndex: Int = 0, scalarRange: Range<Int>? = nil, column: Int = 0) -> DisplayResult {
        makeDisplay(cluster,index:clusterIndex,range:scalarRange ?? 0..<cluster.count,column:column)
    }
    package func displayResults(_ scalars: [Int], initialColumn: Int = 0, wrapColumns: Int? = nil) -> [DisplayResult] {
        let segmented = segment(scalars); var column = initialColumn; var results:[DisplayResult] = []
        for i in segmented.clusters.indices {
            let cluster = segmented.clusters[i], range = segmented.boundaries[i]..<segmented.boundaries[i+1]
            var result = makeDisplay(cluster,index:i,range:range,column:column); var softWrap = false
            if let columns = wrapColumns {
                precondition(columns > 0)
                if result.kind == .tab && column == columns { column = 0; softWrap = true; result = makeDisplay(cluster,index:i,range:range,column:column) }
                else if result.measuredCells > 0 && result.kind != .tab {
                    if result.measuredCells == 2 && columns == 1 {
                        if column == columns { column = 0; softWrap = true }
                        result = DisplayResult(clusterIndex:i,scalarRange:range,rawScalars:cluster,kind:.fallback,measuredCells:2,renderedScalars:[0xFFFD],structuralEvent:nil,fallbackApplied:true,softWrapBefore:false)
                    } else if column + result.measuredCells > columns && column > 0 {
                        column = 0; softWrap = true; result = makeDisplay(cluster,index:i,range:range,column:column)
                    }
                }
            }
            if softWrap { result = DisplayResult(clusterIndex:result.clusterIndex,scalarRange:result.scalarRange,rawScalars:result.rawScalars,kind:result.kind,measuredCells:result.measuredCells,renderedScalars:result.renderedScalars,structuralEvent:result.structuralEvent,fallbackApplied:result.fallbackApplied,softWrapBefore:true) }
            results.append(result)
            if result.kind == .lineBreak { column = 0 }
            else if result.kind == .tab, let columns = wrapColumns {
                let end = column + result.measuredCells, remainder = end % columns
                column = remainder == 0 ? columns : remainder
            } else if wrapColumns == 1 && result.measuredCells == 2 {
                // A width-two EGC remains measured as two cells, but its clipped
                // U+FFFD fallback occupies one physical cell in a one-column row.
                column += 1
            } else { column += result.measuredCells }
        }
        return results
    }
    package func structural(_ cp:Int,_ column:Int)->(cells:Int,lineBreak:Bool) {
        let result = displayResult([cp],column:column); return (result.measuredCells,result.kind == .lineBreak)
    }
    package func structural(_ scalars:[Int],column:Int)->(cells:Int,lineBreak:Bool) {
        let result = displayResult(scalars,column:column); return (result.measuredCells,result.kind == .lineBreak)
    }
    package func placement(for result:DisplayResult,remaining:Int)->PlacementResult {
        let cells=result.measuredCells
        if cells==2 && remaining==1 { return PlacementResult(measuredCells:2,renderedCells:1,renderedScalars:[0xFFFD],fallbackApplied:true,hasHead:true,hasContinuation:false) }
        if cells==2 { return PlacementResult(measuredCells:2,renderedCells:2,renderedScalars:result.renderedScalars,fallbackApplied:result.fallbackApplied,hasHead:true,hasContinuation:true) }
        return PlacementResult(measuredCells:cells,renderedCells:cells,renderedScalars:result.renderedScalars,fallbackApplied:result.fallbackApplied,hasHead:cells==1,hasContinuation:false)
    }
    package func placement(width:Int,remaining:Int)->(cells:Int,fallback:Bool,head:Bool,continuation:Bool) {
        let result = DisplayResult(clusterIndex:0,scalarRange:0..<0,rawScalars:[],kind:.text,measuredCells:max(0,width),renderedScalars:[0xFFFD],structuralEvent:nil,fallbackApplied:false,softWrapBefore:false)
        let placed = placement(for:result,remaining:remaining)
        return (placed.renderedCells,placed.fallbackApplied,placed.hasHead,placed.hasContinuation)
    }
    package func hitSpan(for result:DisplayResult,startColumn:Int,remaining:Int)->Range<Int> {
        let placed=placement(for:result,remaining:remaining); return startColumn..<(startColumn+placed.renderedCells)
    }
    package func hitSpan(width:Int,startColumn:Int,remaining:Int)->Range<Int> {
        let result=DisplayResult(clusterIndex:0,scalarRange:0..<0,rawScalars:[],kind:.text,measuredCells:max(0,width),renderedScalars:[0xFFFD],structuralEvent:nil,fallbackApplied:false,softWrapBefore:false)
        return hitSpan(for:result,startColumn:startColumn,remaining:remaining)
    }
    package func wrap(_ scalars:[Int],columns:Int)->[Int] {
        let results = displayResults(scalars,wrapColumns:columns)
        var rows=[0], col=0
        for result in results {
            if result.softWrapBefore { rows.append(col); col=0 }
            if result.kind == .lineBreak { rows.append(col); col=0; continue }
            if result.kind == .tab {
                var remaining = result.measuredCells
                while remaining > 0 {
                    let step = min(remaining,columns-col); col += step; remaining -= step
                    if remaining > 0 { rows.append(col); col=0 }
                }
                continue
            }
            col += result.measuredCells == 2 && columns == 1 ? 1 : result.measuredCells
        }
        rows.append(col); return rows
    }
    package func age17NonEmoji()->Int? {
        for r in data.age.ranges where r.value == "17.0" { if !data.emoji.contains(r.lower) && ordinaryBase(r.lower) { return r.lower } }
        return nil
    }
}

package struct GraphemeConformance: Sendable { package let total:Int; package let passed:Int; package let failures:[String] }
package func checkGraphemeBreakTest(_ url:URL,_ service:WidthService)->GraphemeConformance {
    guard let text=try? String(contentsOf:url,encoding:.utf8) else { return GraphemeConformance(total:0,passed:0,failures:["cannot read \(url.path)"]) }
    var total=0,passed=0,failures:[String]=[]
    for (lineNo,raw) in text.components(separatedBy:.newlines).enumerated() {
        let line=raw.components(separatedBy:"#")[0].trimmingCharacters(in:.whitespaces); if line.isEmpty { continue }
        let tokens=line.split(whereSeparator:\Character.isWhitespace).map(String.init); var cps:[Int]=[], expected=[0]
        for token in tokens { if token=="÷" { if expected.last != cps.count { expected.append(cps.count) } } else if token=="×" { continue } else if let cp=Int(token,radix:16) { cps.append(cp) } }
        if expected.last != cps.count { expected.append(cps.count) }
        total += 1; let actual=service.segment(cps).boundaries
        if actual==expected { passed += 1 } else if failures.count<20 { failures.append("line \(lineNo+1): expected \(expected), actual \(actual), \(raw)") }
    }
    return GraphemeConformance(total:total,passed:passed,failures:failures)
}
