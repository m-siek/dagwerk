//
//  BackupService.swift
//  Checklists
//

import Foundation
import CoreData
import UniformTypeIdentifiers

/// Full-store logical backup / restore, independent of CloudKit and the
/// bundle identifier. The backup is a document *package*: `manifest.json`
/// (all records) plus a `blobs/` folder for large binary values (e.g.
/// `VendorCertificate.pdfData`).
///
/// Serialization is **model-driven** — it introspects the Core Data model
/// rather than hard-coding each entity — so new attributes/entities are
/// captured automatically. Every entity has a stable `id` UUID, which is the
/// key used to rebuild relationships on restore. Restore is **replace-all**:
/// the store is wiped and rebuilt from the backup.
enum BackupService {

    static let backupUTType = UTType("app.ankerwerk.vollgut.dagwark.backup") ?? .package
    static let formatVersion = 1
    /// Binary values larger than this go to `blobs/`; smaller ones (password
    /// hashes/salts) are inlined as base64 in the manifest.
    private static let blobThreshold = 4096

    enum BackupError: LocalizedError {
        case noModel
        case malformed
        var errorDescription: String? {
            switch self {
            case .noModel: return "Data model unavailable."
            case .malformed: return "The backup file is missing or malformed."
            }
        }
    }

    struct Archive {
        var manifest: Data
        var blobs: [String: Data]
    }

    private static func isoFormatter() -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }

    // MARK: - Export

    static func makeArchive(in context: NSManagedObjectContext) throws -> Archive {
        guard let model = context.persistentStoreCoordinator?.managedObjectModel else {
            throw BackupError.noModel
        }
        let iso = isoFormatter()
        var records: [String: [[String: Any]]] = [:]
        var blobs: [String: Data] = [:]

        for entity in model.entities {
            guard let name = entity.name else { continue }
            let request = NSFetchRequest<NSManagedObject>(entityName: name)
            let objects = try context.fetch(request)
            var rows: [[String: Any]] = []

            for object in objects {
                var row: [String: Any] = [:]

                for (attrName, attr) in entity.attributesByName {
                    guard let value = object.value(forKey: attrName) else { continue }
                    switch attr.attributeType {
                    case .UUIDAttributeType:
                        if let u = value as? UUID { row[attrName] = u.uuidString }
                    case .dateAttributeType:
                        if let d = value as? Date { row[attrName] = iso.string(from: d) }
                    case .binaryDataAttributeType:
                        if let data = value as? Data {
                            if data.count > blobThreshold {
                                let idPart = (object.value(forKey: "id") as? UUID)?.uuidString
                                    ?? UUID().uuidString
                                let fileName = "\(name)_\(idPart)_\(attrName).bin"
                                blobs[fileName] = data
                                row[attrName] = ["__blob": fileName]
                            } else {
                                row[attrName] = data.base64EncodedString()
                            }
                        }
                    default:
                        row[attrName] = value   // String / NSNumber / Bool — JSON-native
                    }
                }

                // To-one relationships → target's id. To-many sides are
                // omitted; Core Data restores the inverse automatically.
                for (relName, rel) in entity.relationshipsByName where !rel.isToMany {
                    if let target = object.value(forKey: relName) as? NSManagedObject,
                       let tid = target.value(forKey: "id") as? UUID {
                        row[relName] = tid.uuidString
                    }
                }
                rows.append(row)
            }
            records[name] = rows
        }

        let manifest: [String: Any] = [
            "formatVersion": formatVersion,
            "createdAt": iso.string(from: Date()),
            "records": records
        ]
        let data = try JSONSerialization.data(withJSONObject: manifest,
                                              options: [.prettyPrinted, .sortedKeys])
        return Archive(manifest: data, blobs: blobs)
    }

    static func fileWrapper(for archive: Archive) -> FileWrapper {
        let manifest = FileWrapper(regularFileWithContents: archive.manifest)
        manifest.preferredFilename = "manifest.json"

        var blobWrappers: [String: FileWrapper] = [:]
        for (fileName, data) in archive.blobs {
            blobWrappers[fileName] = FileWrapper(regularFileWithContents: data)
        }
        let blobsDir = FileWrapper(directoryWithFileWrappers: blobWrappers)

        return FileWrapper(directoryWithFileWrappers: [
            "manifest.json": manifest,
            "blobs": blobsDir
        ])
    }

    // MARK: - Restore (replace-all)

    @discardableResult
    static func restore(from wrapper: FileWrapper,
                        into context: NSManagedObjectContext) throws -> [String: Int] {
        guard let model = context.persistentStoreCoordinator?.managedObjectModel else {
            throw BackupError.noModel
        }
        guard let manifestData = wrapper.fileWrappers?["manifest.json"]?.regularFileContents,
              let manifest = try JSONSerialization.jsonObject(with: manifestData) as? [String: Any],
              let records = manifest["records"] as? [String: [[String: Any]]] else {
            throw BackupError.malformed
        }
        let blobDir = wrapper.fileWrappers?["blobs"]
        func blob(_ name: String) -> Data? { blobDir?.fileWrappers?[name]?.regularFileContents }

        let iso = isoFormatter()
        let isoPlain = ISO8601DateFormatter()
        isoPlain.formatOptions = [.withInternetDateTime]
        func parseDate(_ s: String) -> Date? { iso.date(from: s) ?? isoPlain.date(from: s) }

        let entitiesByName: [String: NSEntityDescription] = Dictionary(
            uniqueKeysWithValues: model.entities.compactMap { e in e.name.map { ($0, e) } })

        // 1. Wipe every entity.
        for name in entitiesByName.keys {
            let request = NSFetchRequest<NSManagedObject>(entityName: name)
            for object in try context.fetch(request) { context.delete(object) }
        }

        // 2a. Recreate objects + attributes, indexed by id.
        var index: [String: [String: NSManagedObject]] = [:]
        var counts: [String: Int] = [:]
        for (name, rows) in records {
            guard let entity = entitiesByName[name] else { continue }
            var byId: [String: NSManagedObject] = [:]
            for row in rows {
                let object = NSManagedObject(entity: entity, insertInto: context)
                for (attrName, attr) in entity.attributesByName {
                    guard let raw = row[attrName], !(raw is NSNull) else { continue }
                    switch attr.attributeType {
                    case .UUIDAttributeType:
                        if let s = raw as? String { object.setValue(UUID(uuidString: s), forKey: attrName) }
                    case .dateAttributeType:
                        if let s = raw as? String { object.setValue(parseDate(s), forKey: attrName) }
                    case .binaryDataAttributeType:
                        if let dict = raw as? [String: Any], let fn = dict["__blob"] as? String {
                            object.setValue(blob(fn), forKey: attrName)
                        } else if let s = raw as? String {
                            object.setValue(Data(base64Encoded: s), forKey: attrName)
                        }
                    default:
                        object.setValue(raw, forKey: attrName)
                    }
                }
                if let idStr = row["id"] as? String { byId[idStr] = object }
            }
            index[name] = byId
            counts[name] = rows.count
        }

        // 2b. Wire to-one relationships by resolving ids.
        for (name, rows) in records {
            guard let entity = entitiesByName[name], let byId = index[name] else { continue }
            for row in rows {
                guard let idStr = row["id"] as? String, let object = byId[idStr] else { continue }
                for (relName, rel) in entity.relationshipsByName where !rel.isToMany {
                    guard let targetId = row[relName] as? String,
                          let destName = rel.destinationEntity?.name,
                          let target = index[destName]?[targetId] else { continue }
                    object.setValue(target, forKey: relName)
                }
            }
        }

        try context.save()
        return counts
    }
}
