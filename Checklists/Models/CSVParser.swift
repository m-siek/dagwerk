//
//  CSVParser.swift
//  Checklists
//

import Foundation

/// RFC 4180-ish CSV parser. Pure Swift, no dependencies.
///
/// - Auto-detects whether the delimiter is a comma or semicolon (German
///   Excel exports use `;`, US-Excel uses `,`).
/// - Handles quoted fields with embedded delimiters and escaped double-quotes
///   (`""` inside a quoted field decodes to a single `"`).
/// - Tolerates LF, CRLF, and CR-only line endings.
/// - Strips a leading UTF-8 BOM if present.
/// - Treats a trailing newline at end-of-file as no extra row.
///
/// Implementation note: scans `unicodeScalars`, not `Character`s, because
/// Swift collapses `\r\n` into a single extended grapheme cluster — which
/// makes Character-based scanning miss CRLF line endings entirely.
enum CSVParser {

    static func parse(_ raw: String) -> [[String]] {
        guard !raw.isEmpty else { return [] }
        let scalars = Array(raw.unicodeScalars)
        var i = 0
        // Strip optional UTF-8 BOM.
        if !scalars.isEmpty, scalars[0].value == 0xFEFF {
            i = 1
        }
        let delimiter = detectDelimiter(in: scalars[i...])

        var rows: [[String]] = []
        var current: [String] = []
        var field = ""
        var inQuotes = false

        while i < scalars.count {
            let ch = scalars[i]
            i += 1

            if inQuotes {
                if ch == "\"" {
                    if i < scalars.count, scalars[i] == "\"" {
                        field.unicodeScalars.append("\"")
                        i += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.unicodeScalars.append(ch)
                }
                continue
            }

            switch ch {
            case "\"" where field.isEmpty:
                inQuotes = true
            case delimiter:
                current.append(field)
                field = ""
            case "\n":
                current.append(field)
                field = ""
                rows.append(current)
                current = []
            case "\r":
                current.append(field)
                field = ""
                rows.append(current)
                current = []
                // Eat a paired \n (CRLF) so we don't emit a phantom blank row.
                if i < scalars.count, scalars[i] == "\n" {
                    i += 1
                }
            default:
                field.unicodeScalars.append(ch)
            }
        }

        if !field.isEmpty || !current.isEmpty {
            current.append(field)
            rows.append(current)
        }
        return rows
    }

    private static func detectDelimiter(in scalars: ArraySlice<Unicode.Scalar>) -> Unicode.Scalar {
        var commas = 0
        var semis = 0
        var inQuotes = false
        for ch in scalars {
            if ch == "\n" || ch == "\r" {
                if commas > 0 || semis > 0 { break }
                continue
            }
            if ch == "\"" {
                inQuotes.toggle()
                continue
            }
            if inQuotes { continue }
            if ch == "," { commas += 1 }
            else if ch == ";" { semis += 1 }
        }
        return semis > commas ? ";" : ","
    }
}
