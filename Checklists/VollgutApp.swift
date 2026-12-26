//
//  VollgutApp.swift
//  Checklists
//
//  Created by Michael Siek on 04.05.26.
//

import SwiftUI
import CoreData

@main
struct VollgutApp: App {
    let persistenceController = PersistenceController.shared
    @StateObject private var languageManager = LanguageManager()
    @StateObject private var session = Session()
    @StateObject private var router = AppRouter()
    @StateObject private var syncMonitor = CloudSyncMonitor()
    @StateObject private var syncSafeguard = SyncSafeguard()

    var body: some Scene {
        WindowGroup {
            AppEntryView()
                .environment(\.managedObjectContext, persistenceController.container.viewContext)
                .environmentObject(languageManager)
                .environmentObject(session)
                .environmentObject(router)
                .environmentObject(syncMonitor)
                .environmentObject(syncSafeguard)
                .environment(\.locale, languageManager.locale)
                .task {
                    syncSafeguard.start(container: persistenceController.container,
                                        inMemory: persistenceController.inMemory)
                }
        }

        #if os(macOS)
        Settings {
            SettingsView()
                .environmentObject(languageManager)
                .environmentObject(session)
                .environmentObject(syncMonitor)
                .environment(\.locale, languageManager.locale)
                .frame(minWidth: 420, minHeight: 200)
        }
        #endif
    }
}

/// Routes between the login / first-run / authenticated app surface based
/// on session and on whether anyone in the store has a password yet.
struct AppEntryView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var lang: LanguageManager
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var safeguard: SyncSafeguard
    @EnvironmentObject private var syncMonitor: CloudSyncMonitor
    @AppStorage(AuthSettings.passwordRequiredKey) private var passwordRequired = true

    @State private var openRepeatingTasks: [Checklist] = []
    @State private var showingRepeatingPrompt = false
    @State private var pickedRepeatingChecklist: Checklist?
    @State private var showingWhatsNewPrompt = false
    @State private var showingReleaseNotes = false
    /// Prevents re-prompting on every foreground within one session; reset on
    /// each login so the next app start (which requires a fresh login) re-asks
    /// until the user confirms.
    @State private var whatsNewPromptedThisSession = false

    private func alarmMessage(_ alarm: SyncSafeguard.DeletionAlarm) -> String {
        var text = L("sync.alarm.body", lang)
        text += "\n\n\(alarm.total) — \(alarm.summary)"
        if let path = alarm.snapshotPath {
            text += "\n\n\(L("sync.alarm.snapshot", lang)): \(path)"
        }
        return text
    }

    var body: some View {
        Group {
            if session.isLoggedIn {
                RootView()
            } else if passwordRequired {
                // Password mode: gate on a user having a PIN; otherwise first run.
                if session.anyUserHasPassword(in: viewContext) {
                    LoginView()
                } else {
                    FirstRunSetupView()
                }
            } else {
                // Passwordless mode: just pick a user (first run only if none exist).
                if session.anyUserExists(in: viewContext) {
                    LoginView()
                } else {
                    FirstRunSetupView()
                }
            }
        }
        .id(lang.current)
        // Bottom edge, not top: a top inset here sits outside the
        // NavigationSplitView/Stack and collides with the navigation bar /
        // toolbar buttons. The bottom edge is clear on both platforms.
        .safeAreaInset(edge: .bottom) {
            if CloudEnvironment.isDevelopment {
                DevEnvironmentBanner()
                    .environmentObject(lang)
            }
        }
        .alert(L("sync.alarm.title", lang),
               isPresented: Binding(get: { safeguard.alarm != nil },
                                    set: { if !$0 { safeguard.alarm = nil } }),
               presenting: safeguard.alarm) { _ in
            Button(L("common.done", lang), role: .cancel) { safeguard.alarm = nil }
        } message: { alarm in
            Text(alarmMessage(alarm))
        }
        .task {
            OrphanProductLinker.linkAll(in: viewContext)
            if RepeatingRunDuplicateCleanup.isPending {
                // Judge on a synced store, not a half-imported one: a device
                // that has not yet seen the other's work would read a
                // half-finished run as blank and remove it.
                await syncMonitor.waitForFirstImport()
                RepeatingRunDuplicateCleanup.runIfNeeded(in: viewContext)
            }
            await runCatchUpAndPrompt()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                Task { await runCatchUpAndPrompt() }
            }
        }
        .onChange(of: session.isLoggedIn) { _, loggedIn in
            if loggedIn {
                whatsNewPromptedThisSession = false
                Task { await runCatchUpAndPrompt() }
            }
        }
        .sheet(isPresented: Binding(
            get: { showingRepeatingPrompt && !openRepeatingTasks.isEmpty },
            set: { if !$0 { showingRepeatingPrompt = false } }
        )) {
            OpenRepeatingTasksPrompt(openChecklists: openRepeatingTasks) { picked in
                pickedRepeatingChecklist = picked
            }
            .environmentObject(lang)
        }
        .alert(L("whatsnew.prompt.title", lang), isPresented: $showingWhatsNewPrompt) {
            Button(L("whatsnew.prompt.read", lang)) { showingReleaseNotes = true }
            Button(L("whatsnew.prompt.later", lang), role: .cancel) { }
        } message: {
            Text(String(format: L("whatsnew.prompt.message", lang), ReleaseNotes.current))
        }
        .sheet(isPresented: $showingReleaseNotes) {
            ReleaseNotesView(onConfirm: {
                if let uid = session.currentUser(in: viewContext)?.id {
                    WhatsNewGate.markSeen(build: WhatsNewGate.currentBuild, for: uid)
                }
            })
            .environmentObject(lang)
        }
    }

    private func runCatchUpAndPrompt() async {
        guard session.isLoggedIn else { return }

        // Only a catch-up that is about to create something has to wait: the
        // fire it is about to make may already exist on another device, and
        // until the first import lands this store cannot know. Every other
        // launch — and every offline one — carries on without a pause.
        if !RepeatingTaskScheduler.pendingFires(in: viewContext).isEmpty {
            await syncMonitor.waitForFirstImport()
        }
        RepeatingTaskScheduler.catchUp(in: viewContext)
        let request = Checklist.fetchRequest()
        request.predicate = NSPredicate(format: "repeatingTaskList != nil AND isDone == NO")
        request.sortDescriptors = [NSSortDescriptor(keyPath: \Checklist.createdAt, ascending: false)]
        let open = (try? viewContext.fetch(request)) ?? []
        openRepeatingTasks = open

        let currentUserID = session.currentUser(in: viewContext)?.id

        // "What's new" takes precedence over the repeating-tasks prompt so two
        // modals never appear at once. It is NOT marked seen here — only when
        // the user confirms reading it (see the release-notes sheet), so an
        // unconfirmed prompt reappears next start. The session flag stops it
        // re-firing on every foreground within one session.
        if let uid = currentUserID,
           !whatsNewPromptedThisSession,
           WhatsNewGate.shouldShow(build: WhatsNewGate.currentBuild, for: uid) {
            whatsNewPromptedThisSession = true
            showingWhatsNewPrompt = true
            return
        }

        // Sheet binding above re-evaluates whenever this flag flips OR
        // openRepeatingTasks changes, so a non-empty list is required at
        // presentation time — no empty-dialog edge case possible. The gate
        // limits presentation to once per calendar day, per user; the flag
        // is marked only when the prompt is actually shown.
        guard !open.isEmpty,
              let uid = currentUserID,
              RepeatingPromptGate.shouldShow(for: uid) else {
            showingRepeatingPrompt = false
            return
        }
        showingRepeatingPrompt = true
        RepeatingPromptGate.markShown(for: uid)
    }
}
