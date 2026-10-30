//
//  XLSXReader.swift
//  Checklists
//

import Foundation
import Compression

/// Minimal, dependency-free reader for the first worksheet of an `.xlsx` file.
/// An xlsx is a ZIP of XML parts; this reads the central directory, inflates
/// the needed parts with the `Compression` framework (ZIP method 8 = raw
/// DEFLATE = `COMPRESSION_ZLIB`), and parses `sharedStrings.xml` + the first
/// sheet with `XMLParser`. Numbers are returned as their raw string; shared
/// strings are resolved. Rows are padded to the widest row so column positions
/// line up. Good enough for vendor order spreadsheets; not a general xlsx lib.
enum XLSXReader {

    static func firstSheetRows(at url: URL) -> [[String]]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let bytes = [UInt8](data)
        let entries = centralDirectory(bytes)
        guard !entries.isEmpty else { return nil }

        let shared = entries["xl/sharedStrings.xml"]
            .flatMap { inflate(bytes, $0) }
            .map(sharedStrings) ?? []

        guard let sheetPath = firstSheetPath(bytes, entries),
              let entry = entries[sheetPath],
              let sheetData = inflate(bytes, entry) else { return nil }
        return grid(sheetData, shared: shared)
    }

    // MARK: - ZIP

    private struct Entry { let method: Int; let localHeaderOffset: Int; let compressedSize: Int; let uncompressedSize: Int }

    private static func u16(_ b: [UInt8], _ o: Int) -> Int { Int(b[o]) | Int(b[o+1]) << 8 }
    private static func u32(_ b: [UInt8], _ o: Int) -> Int {
        Int(b[o]) | Int(b[o+1]) << 8 | Int(b[o+2]) << 16 | Int(b[o+3]) << 24
    }

    private static func centralDirectory(_ b: [UInt8]) -> [String: Entry] {
        var out: [String: Entry] = [:]
        guard b.count > 22 else { return out }
        var i = b.count - 22
        while i >= 0, u32(b, i) != 0x06054b50 { i -= 1 }
        guard i >= 0 else { return out }
        let count = u16(b, i + 10)
        var p = u32(b, i + 16)
        for _ in 0..<count {
            guard p + 46 <= b.count, u32(b, p) == 0x02014b50 else { break }
            let method = u16(b, p + 10)
            let csize = u32(b, p + 20)
            let usize = u32(b, p + 24)
            let fn = u16(b, p + 28), ex = u16(b, p + 30), cm = u16(b, p + 32)
            let lho = u32(b, p + 42)
            guard p + 46 + fn <= b.count else { break }
            let name = String(bytes: b[(p + 46)..<(p + 46 + fn)], encoding: .utf8) ?? ""
            out[name] = Entry(method: method, localHeaderOffset: lho, compressedSize: csize, uncompressedSize: usize)
            p += 46 + fn + ex + cm
        }
        return out
    }

    private static func inflate(_ b: [UInt8], _ e: Entry) -> Data? {
        let base = e.localHeaderOffset
        guard base + 30 <= b.count, u32(b, base) == 0x04034b50 else { return nil }
        let fn = u16(b, base + 26), ex = u16(b, base + 28)
        let start = base + 30 + fn + ex
        guard start + e.compressedSize <= b.count else { return nil }
        let comp = Array(b[start..<(start + e.compressedSize)])
        if e.method == 0 { return Data(comp) }                // stored
        guard e.uncompressedSize > 0 else { return nil }
        let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: e.uncompressedSize)
        defer { dst.deallocate() }
        let n = comp.withUnsafeBufferPointer { src in
            compression_decode_buffer(dst, e.uncompressedSize,
                                      src.baseAddress!, comp.count,
                                      nil, COMPRESSION_ZLIB)
        }
        return n > 0 ? Data(bytes: dst, count: n) : nil
    }

    // MARK: - Sheet resolution

    private static func firstSheetPath(_ bytes: [UInt8], _ entries: [String: Entry]) -> String? {
        // Resolve the first <sheet>'s r:id via workbook.xml + its rels.
        if let wbEntry = entries["xl/workbook.xml"], let wbData = inflate(bytes, wbEntry),
           let relEntry = entries["xl/_rels/workbook.xml.rels"], let relData = inflate(bytes, relEntry),
           let rid = firstSheetRelationshipID(wbData),
           let target = relationshipTarget(relData, id: rid) {
            let path = target.hasPrefix("/") ? String(target.dropFirst()) : "xl/\(target)"
            if entries[path] != nil { return path }
        }
        return entries["xl/worksheets/sheet1.xml"] != nil ? "xl/worksheets/sheet1.xml" : nil
    }

    private final class FirstSheetParser: NSObject, XMLParserDelegate {
        var rid: String?
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes a: [String: String]) {
            guard rid == nil, name == "sheet" else { return }
            rid = a["r:id"] ?? a["id"]
        }
    }
    private static func firstSheetRelationshipID(_ data: Data) -> String? {
        let p = FirstSheetParser(); let x = XMLParser(data: data); x.delegate = p; x.parse()
        return p.rid
    }

    private final class RelsParser: NSObject, XMLParserDelegate {
        let wanted: String; var target: String?
        init(_ wanted: String) { self.wanted = wanted }
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes a: [String: String]) {
            if name == "Relationship", a["Id"] == wanted { target = a["Target"] }
        }
    }
    private static func relationshipTarget(_ data: Data, id: String) -> String? {
        let p = RelsParser(id); let x = XMLParser(data: data); x.delegate = p; x.parse()
        return p.target
    }

    // MARK: - XML content

    private final class SharedStringsParser: NSObject, XMLParserDelegate {
        var strings: [String] = []
        private var current = ""
        private var inT = false
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String]) {
            if name == "si" { current = "" }
            if name == "t" { inT = true }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { if inT { current += string } }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?,
                    qualifiedName: String?) {
            if name == "t" { inT = false }
            if name == "si" { strings.append(current) }
        }
    }
    private static func sharedStrings(_ data: Data) -> [String] {
        let p = SharedStringsParser(); let x = XMLParser(data: data); x.delegate = p; x.parse()
        return p.strings
    }

    private final class SheetParser: NSObject, XMLParserDelegate {
        let shared: [String]
        init(shared: [String]) { self.shared = shared }
        var rows: [[Int: String]] = []
        private var row: [Int: String] = [:]
        private var colRef = "", cellType = "", value = ""
        private var inV = false
        var maxCol = 0

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes a: [String: String]) {
            switch name {
            case "row": row = [:]
            case "c": colRef = a["r"] ?? ""; cellType = a["t"] ?? ""; value = ""
            case "v", "t": inV = true
            default: break
            }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { if inV { value += string } }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?,
                    qualifiedName: String?) {
            switch name {
            case "v", "t": inV = false
            case "c":
                var v = value
                if cellType == "s", let idx = Int(value), idx < shared.count { v = shared[idx] }
                let col = Self.columnIndex(colRef)
                if col >= 0 { row[col] = v; maxCol = max(maxCol, col) }
            case "row": rows.append(row)
            default: break
            }
        }

        static func columnIndex(_ ref: String) -> Int {
            let letters = ref.prefix { $0.isLetter }.uppercased()
            guard !letters.isEmpty else { return -1 }
            var n = 0
            for scalar in letters.unicodeScalars { n = n * 26 + Int(scalar.value - 64) }
            return n - 1
        }
    }

    private static func grid(_ data: Data, shared: [String]) -> [[String]] {
        let p = SheetParser(shared: shared)
        let x = XMLParser(data: data); x.delegate = p; x.parse()
        let width = p.maxCol + 1
        return p.rows.map { dict in
            (0..<width).map { dict[$0] ?? "" }
        }
    }
}
