//
//  CloudSyncMonitor.swift
//  Checklists
//

import Foundation
import CoreData
import CloudKit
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
    /// Set once an import has *finished*, successfully or not. A failed import
    /// is still an answer: waiting longer will not make the store any fresher.
    @Published private(set) var importSettled = false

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
        if event.type == .import { importSettled = true }
        if let error = event.error {
            guard !Self.isCoalescedRequest(error) else { return }
            lastError = Self.describe(error)
            return
        }
        lastError = nil
        switch event.type {
        case .import: lastImport = event.endDate
        case .export: lastExport = event.endDate
        default: break
        }
    }

    /// Resolves once the first import has finished, or after `timeout` —
    /// whichever comes first. Acting on the store before that means acting on
    /// a stale copy: `RepeatingTaskScheduler` would see another device's fire
    /// as still missed and spawn a twin run. The timeout is what keeps the app
    /// offline-first, where no import will ever arrive.
    func waitForFirstImport(timeout: Duration = .seconds(12)) async {
        guard !importSettled else { return }
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while !importSettled, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(200))
            if Task.isCancelled { return }
        }
    }

    /// What to put in front of the user. A `CKError.partialFailure` describes
    /// itself only as "Fehler 2": the batch failed, and which record and why
    /// live in `partialErrorsByItemID`. Dropping that left the sync screen
    /// saying nothing a person or a log could act on, so the distinct
    /// underlying messages come along - they are the ones that name the record
    /// type and the field, e.g. "Cannot create or modify field 'CD_x' in
    /// record 'CD_Y' in production schema".
    static func describe(_ error: Error) -> String {
        let summary = (error as NSError).localizedDescription
        guard let partials = (error as? CKError)?.partialErrorsByItemID,
              !partials.isEmpty else { return summary }

        var distinct: [String] = []
        for case let reason as NSError in partials.values {
            let line = "\(reason.localizedDescription) [\(reason.domain) \(reason.code)]"
            guard !distinct.contains(line) else { continue }
            distinct.append(line)
            if distinct.count == 3 { break }
        }
        return (["\(summary) (\(partials.count))"] + distinct).joined(separator: "\n")
    }

    /// The mirroring delegate drops a request when an identical one is already
    /// queued and reports that on the event as an *error*. It is routine
    /// coalescing, not a sync failure, but its `localizedDescription` reads
    /// "the request was aborted because it was deferred by the system" — which
    /// sat in front of the user as a sync error and, since `lastError` only
    /// clears on a successful event, stayed there. Every other code still
    /// surfaces: 134406 ("mirroring delegate never successfully initialized")
    /// is how the unusable dev store announced itself, and that must stay loud.
    static func isCoalescedRequest(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == NSCocoaErrorDomain && error.code == 134417
    }
}
