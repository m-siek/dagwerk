#!/usr/bin/env swift

// Standalone helper to dump exactly what PDFKit's `PDFDocument.string`
// produces for a given PDF — the same text the in-app importer sees.
//
// Usage:
//   swift Scripts/dump_pdf_text.swift /path/to/file.pdf
//
// Not a build target — invoked directly from the command line.

import Foundation
import PDFKit

guard CommandLine.arguments.count >= 2 else {
    FileHandle.standardError.write(
        Data("usage: dump_pdf_text.swift <path-to-pdf>\n".utf8))
    exit(64)
}

let url = URL(fileURLWithPath: CommandLine.arguments[1])
guard let document = PDFDocument(url: url) else {
    FileHandle.standardError.write(
        Data("Cannot open PDF at \(url.path)\n".utf8))
    exit(74)
}

print(document.string ?? "(PDFDocument.string returned nil — image-only PDF)")
