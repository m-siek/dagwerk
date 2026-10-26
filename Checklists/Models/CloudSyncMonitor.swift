//
//  CloudSyncMonitor.swift
//  Checklists
//

import Foundation
import CoreData
import Combine

/// Observes `NSPersistentCloudKitContainer` sync events so the UI can show
/// whether the local store is currently exchanging data with CloudKit and when
/// the last upload finished. Handy for confirming a restore/reseed has fully
/// pushed to the cloud before touching another device.
@MainActor
final class CloudSyncMonitor: ObservableObject {
    @Published private(set) var importing = false
    @Published private(set) var exporting = false
    @Published private(set) var lastImport: Date?
    @Published private(set) var lastExport: Date?
    @Published private(set) var lastError: String?

    /// True while any import/export is in flight.
    var isBusy: Bool { importing || exporting }

    private var observer: NSObjectProtocol?

    init() {
        observer = NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let event = note.userInfo?[
                NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                as? NSPersistentCloudKitContainer.Event else { return }
            MainActor.assumeIsolated { self?.handle(event) }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    private func handle(_ event: NSPersistentCloudKitContainer.Event) {
        let active = event.endDate == nil
        switch event.type {
        case .import: importing = active
        case .export: exporting = active
        case .setup: break
        @unknown default: break
        }
        guard !active else { return }
        if let error = event.error {
            lastError = error.localizedDescription
            return
        }
        lastError = nil
        switch event.type {
        case .import: lastImport = event.endDate
        case .export: lastExport = event.endDate
        default: break
        }
    }
}
