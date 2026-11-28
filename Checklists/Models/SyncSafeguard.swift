//
//  SyncSafeguard.swift
//  Checklists
//

import Foundation
import CoreData
import Combine

/// Guards the shared production dataset against destructive CloudKit syncs.
///
/// **What is and is not possible.** `NSPersistentCloudKitContainer` exposes no
/// pre-flight hook: mirroring applies an import on its own queue and only then
/// posts `NSPersistentStoreRemoteChangeNotification`. There is no delegate to
/// veto a record deletion, so a cloud-driven delete cannot be *blocked* in the
/// app. What is achievable is to make such a delete (a) immediately visible and
/// (b) fully reversible:
///
///   * **Snapshot** — a `BackupService` archive is written at launch, before
///     the first import can land, and the newest few are retained. Any
///     destructive sync is therefore recoverable.
///   * **Tripwire** — persistent history (already enabled on the store) is
///     scanned after every remote change for deletions authored by the CloudKit
///     mirroring importer, and anything found raises `alarm`.
///
/// Prevention proper lives server-side: revoking Delete for the authenticated
/// role in the CloudKit Console stops any client destroying records at all,
/// which suits this app because it is archive-not-delete by design.
///
/// The alarm deliberately does **not** offer one-tap restore: a replace-all
/// restore propagates `RecordDelete` for everything it supersedes, so it must
/// stay a deliberate act through the normal backup screen.
@MainActor
final class SyncSafeguard: ObservableObject {

    struct DeletionAlarm: Identifiable {
        let id = UUID()
        let detectedAt: Date
        /// Entity name → number of records the sync deleted.
        let counts: [String: Int]
        /// Newest snapshot taken before the deletion landed, if any.
        let snapshotPath: String?

        var total: Int { counts.values.reduce(0, +) }
        var summary: String {
            counts.sorted { $0.key < $1.key }
                .map { "\($0.key): \($0.value)" }
                .joined(separator: ", ")
        }
    }

    /// Any cloud-authored deletion trips the alarm. The app archives rather
    /// than deletes, so a real inbound delete is rare and always worth seeing.
    private static let alarmThreshold = 1
    private static let snapshotsToKeep = 5
    private static let tokenKey = "SyncSafeguard.historyToken"

    @Published var alarm: DeletionAlarm?
    @Published private(set) var lastSnapshot: Date?
    @Published private(set) var lastSnapshotError: String?

    private var container: NSPersistentCloudKitContainer?
    private var observer: NSObjectProtocol?

    /// Installs the tripwire and takes the launch snapshot. No-op for the
    /// in-memory preview store, which has nothing to protect.
    func start(container: NSPersistentCloudKitContainer, inMemory: Bool) {
        guard !inMemory else { return }
        self.container = container

        observer = NotificationCenter.default.addObserver(
            forName: .NSPersistentStoreRemoteChange,
            object: container.persistentStoreCoordinator,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scanHistoryForDeletions() }
        }

        Task { await takeSnapshot() }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    // MARK: - Snapshots

    static var snapshotDirectory: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                                  in: .userDomainMask).first else { return nil }
        // Dev and Prod snapshots are kept apart for the same reason their
        // stores are: they describe different datasets.
        return base
            .appendingPathComponent("Snapshots", isDirectory: true)
            .appendingPathComponent(CloudEnvironment.current.label, isDirectory: true)
    }

    static func existingSnapshots() -> [URL] {
        guard let directory = snapshotDirectory,
              let entries = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]) else { return [] }
        return entries
            .filter { $0.pathExtension == "vollgutbackup" }
            .sorted { lhs, rhs in
                let l = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? .distantPast
                let r = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? .distantPast
                return l > r
            }
    }

    func takeSnapshot() async {
        guard let container, let directory = Self.snapshotDirectory else { return }
        // viewContext, not a background context: the project compiles with
        // `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`, so `BackupService` is
        // main-actor isolated and a `perform` closure calling it hops to the
        // main actor. Handing it background-context objects there would be a
        // Core Data threading violation; viewContext's queue *is* the main
        // queue, so this is the one that is actually correct.
        let context = container.viewContext
        do {
            let archive = try BackupService.makeArchive(in: context)
            try FileManager.default.createDirectory(at: directory,
                                                    withIntermediateDirectories: true)
            let stamp = ISO8601DateFormatter()
            stamp.formatOptions = [.withYear, .withMonth, .withDay,
                                   .withTime, .withTimeZone]
            let name = stamp.string(from: Date())
                .replacingOccurrences(of: ":", with: "-")
            let url = directory.appendingPathComponent("\(name).vollgutbackup")
            try BackupService.fileWrapper(for: archive).write(
                to: url, options: .atomic, originalContentsURL: nil)
            prune()
            lastSnapshot = Date()
            lastSnapshotError = nil
        } catch {
            lastSnapshotError = error.localizedDescription
        }
    }

    private func prune() {
        let snapshots = Self.existingSnapshots()
        guard snapshots.count > Self.snapshotsToKeep else { return }
        for url in snapshots.dropFirst(Self.snapshotsToKeep) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: - Tripwire

    private func scanHistoryForDeletions() {
        guard let container else { return }
        // Same isolation reasoning as `takeSnapshot`: stay on viewContext so
        // the fetched transactions are read on the queue that owns them.
        // History scans are small - only the changes since the stored token.
        let context = container.viewContext
        let request = NSPersistentHistoryChangeRequest.fetchHistory(after: storedToken())
        guard let result = try? context.execute(request) as? NSPersistentHistoryResult,
              let transactions = result.result as? [NSPersistentHistoryTransaction] else { return }

        var counts: [String: Int] = [:]
        for transaction in transactions where Self.isCloudImport(transaction) {
            for change in transaction.changes ?? [] where change.changeType == .delete {
                counts[change.changedObjectID.entity.name ?? "?", default: 0] += 1
            }
        }
        if let newToken = transactions.last?.token { store(token: newToken) }
        raiseAlarmIfNeeded(counts)
    }

    /// True when a history transaction was written by the CloudKit mirroring
    /// importer rather than by the app. Both the author and the context name
    /// are checked, and matched loosely, so this does not depend on the exact
    /// private string Core Data happens to use.
    private static func isCloudImport(_ transaction: NSPersistentHistoryTransaction) -> Bool {
        let fields = [transaction.author, transaction.contextName]
            .compactMap { $0?.lowercased() }
        return fields.contains { $0.contains("cloudkit") || $0.contains("mirroring") }
    }

    private func raiseAlarmIfNeeded(_ counts: [String: Int]) {
        let total = counts.values.reduce(0, +)
        guard total >= Self.alarmThreshold else { return }
        alarm = DeletionAlarm(detectedAt: Date(),
                              counts: counts,
                              snapshotPath: Self.existingSnapshots().first?.path)
    }

    // MARK: - History token

    private func storedToken() -> NSPersistentHistoryToken? {
        guard let data = UserDefaults.standard.data(forKey: Self.tokenKey) else { return nil }
        return try? NSKeyedUnarchiver.unarchivedObject(
            ofClass: NSPersistentHistoryToken.self, from: data)
    }

    private func store(token: NSPersistentHistoryToken) {
        guard let data = try? NSKeyedArchiver.archivedData(
            withRootObject: token, requiringSecureCoding: true) else { return }
        UserDefaults.standard.set(data, forKey: Self.tokenKey)
    }
}
