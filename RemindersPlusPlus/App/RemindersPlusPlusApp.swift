import SwiftUI
import SwiftData
import UserNotifications
import RemindersPlusPlusCore

@main
struct RemindersPlusPlusApp: App {
    @Environment(\.scenePhase) private var scenePhase
    let modelContainer: ModelContainer

    init() {
        AppGroupStorage.prepareApplicationSupportDirectory()
        do {
            let configuration = ModelConfiguration(
                groupContainer: .identifier(AppConfiguration.appGroupID)
            )
            modelContainer = try ModelContainer(
                for: Reminder.self, ReminderList.self, ProcessingJob.self,
                configurations: configuration
            )
        } catch {
            fatalError("Failed to create ModelContainer: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .onAppear {
                    RecordingSessionStore.clearActionButtonState()
                    Task {
                        await ActionButtonRecordingHandler.continueFromAppOpenIfNeeded()
                        await requestNotificationPermission()
                        ListSeeder.seedIfNeeded(modelContext: modelContainer.mainContext)
                        ListSeeder.ensureGeneralListExists(modelContext: modelContainer.mainContext)
                        await syncNotificationsAndCleanup()
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: .actionButtonOpenRecordingRequested)) { _ in
                    Task {
                        await ActionButtonRecordingHandler.continueFromAppOpenIfNeeded()
                    }
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active {
                        Task {
                            await ActionButtonRecordingHandler.continueFromAppOpenIfNeeded()
                            await syncNotificationsAndCleanup()
                        }
                    }
                }
        }
        .modelContainer(modelContainer)
    }

    private func requestNotificationPermission() async {
        _ = try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound, .badge])
    }

    @MainActor
    private func syncNotificationsAndCleanup() async {
        ProcessingJobCleanupService.cleanup(modelContext: modelContainer.mainContext)
        if let reminders = try? modelContainer.mainContext.fetch(FetchDescriptor<Reminder>()) {
            await NotificationSchedulingService.rescheduleAll(reminders: reminders)
        }
    }
}
