import SwiftUI
import UIKit
@preconcurrency import UserNotifications
import WidgetKit

/// A notification can arrive before the first TabView subscribes.
@MainActor final class MojiNotificationRoute: ObservableObject {
    static let shared = MojiNotificationRoute()
    @Published var pending: URL?
}

final class MojiApplicationDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let request = response.notification.request
        let plan = request.content.userInfo["checkInItemID"] as? String
        let identifier = request.identifier
        let date = response.notification.date
        DispatchQueue.main.async {
            let url: URL?
            if let plan, let id = UUID(uuidString: plan) {
                url = MojiDeepLink.planEditor(id)
            } else if identifier == AIWeeklyLetter.notificationIdentifier {
                url = URL(string: "moji://review?week=" + PlanWorkflow.weekKey(date))
            } else if identifier == PlanNotificationService.pomodoroIdentifier {
                url = URL(string: "moji://pomodoro")
            } else {
                url = MojiDeepLink.checklist
            }
            MojiNotificationRoute.shared.pending = url
            completionHandler()
        }
    }

    func applicationWillTerminate(_ application: UIApplication) {
        PomodoroLiveActivityController.prepareForTermination()
        Task {
            await PomodoroLiveActivityController.appWillTerminate()
        }
    }
}

@main
struct MojiApp: App {
    @UIApplicationDelegateAdaptor(MojiApplicationDelegate.self)
    private var applicationDelegate
    @StateObject private var store: PlanStore
    @StateObject private var pomodoro: PomodoroEngine
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(PlanSettingsKeys.appearanceMode, store: SharedPersistence.sharedDefaults)
    private var appearanceModeRaw = AppAppearanceMode.system.rawValue

    init() {
        // Copy data that earlier builds left in the app's own sandbox into the
        // re-signed App Group before any view reads settings, then let the
        // widget pick it up.
        if SharedPersistence.prepareStorage() {
            WidgetCenter.shared.reloadAllTimelines()
        }
        #if DEBUG
            // Explicit opt-in, used only inside the disposable visual-QA simulator.
            if ProcessInfo.processInfo.environment["MOJI_QA_SEED"] == "1",
                let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
                let data = try? Data(contentsOf: directory.appendingPathComponent("MojiVisualQA.json")),
                let fixture = try? SharedPersistence.previewBackup(data)
            {
                // The letter screens move the sample into the week being written about.
                SharedPersistence.replace(with: AIQAFixture.shifted(fixture, byDays: AIQAFixture.letterShiftDays))
                SharedPersistence.sharedDefaults.set("[\"生活\"]", forKey: PlanSettingsKeys.customCategories)
                let defaults = SharedPersistence.sharedDefaults
                defaults.set(AppAppearanceMode.system.rawValue, forKey: PlanSettingsKeys.appearanceMode)
                for key in [
                    PomodoroStorageKeys.phase, PomodoroStorageKeys.running,
                    PomodoroStorageKeys.remaining, PomodoroStorageKeys.target,
                    PomodoroStorageKeys.segmentStart, PomodoroStorageKeys.accumulated,
                    PomodoroStorageKeys.completed, PomodoroStorageKeys.title,
                    PomodoroStorageKeys.category, PomodoroStorageKeys.linkedPlanID,
                    PomodoroStorageKeys.phaseDuration, PomodoroStorageKeys.phaseDurationIsPlanOwned,
                    PomodoroStorageKeys.liveActivityVisible
                ] {
                    defaults.removeObject(forKey: key)
                }
            }
        #endif
        // The engine holds the store, so both are built here and live for the
        // whole app session. That is what lets the timer keep advancing while
        // the user is on another tab.
        let store = PlanStore()
        _store = StateObject(wrappedValue: store)
        _pomodoro = StateObject(wrappedValue: PomodoroEngine(store: store))

        MojiBars.configure()
    }

    var body: some Scene {
        WindowGroup {
            ContentView(store: store, pomodoro: pomodoro)
                #if DEBUG
                .modifier(MojiPreviewSize())
                #endif
                .tint(.planPrimary)
                .preferredColorScheme(preferredColorScheme)
                .task {
                    // A cold launch never fires scenePhase.onChange, so the
                    // first timer settle has to happen here too.
                    pomodoro.applicationDidBecomeActive()
                    await PomodoroLiveActivityController.reconcile()
                    handlePendingPomodoroTerminationRequest()
                }
                .onChange(of: scenePhase) { _, newPhase in
                    switch newPhase {
                    case .active:
                        store.reload()
                        // Settle a phase that ended while the app was away
                        // before anything renders, so the ring never shows a
                        // timer that has actually already finished.
                        pomodoro.applicationDidBecomeActive()
                        Task {
                            await PomodoroLiveActivityController.reconcile()
                        }
                        handlePendingPomodoroTerminationRequest()
                    case .background:
                        store.flushMemoEdits()
                        Task {
                            await PomodoroLiveActivityController.appDidEnterBackground()
                        }
                    default:
                        break
                    }
                }
        }
    }

    private var preferredColorScheme: ColorScheme? {
        switch AppAppearanceMode(rawValue: appearanceModeRaw) ?? .system {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    private func handlePendingPomodoroTerminationRequest() {
        let defaults = SharedPersistence.sharedDefaults
        guard
            defaults.bool(
                forKey: PomodoroStorageKeys.terminationConfirmationRequested
            )
        else { return }
        defaults.set(
            false,
            forKey: PomodoroStorageKeys.terminationConfirmationRequested
        )
        // Give the tab and segment subscriptions one run-loop turn on a cold
        // launch, then show the same keep/discard choice as the in-app button.
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .mojiOpenPomodoro, object: nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                NotificationCenter.default.post(
                    name: .mojiConfirmPomodoroTermination,
                    object: nil
                )
            }
        }
    }
}

#if DEBUG
/// Screen-size probe for the simulator's opt-in visual fixture.
private struct MojiPreviewSize: ViewModifier {
    @Environment(\.accessibilityReduceMotion) var motion
    @Environment(\.accessibilityReduceTransparency) var opaque
    @Environment(\.colorSchemeContrast) var contrast
    @Environment(\.dynamicTypeSize) var size

    func body(content: Content) -> some View {
        let env = ProcessInfo.processInfo.environment
        if env["MOJI_QA_SEED"] == "1" && env["MOJI_QA_SIZE"] == "375x667" {
            content.frame(maxWidth: 375, maxHeight: 667).clipped()
        } else {
            content.onAppear {
                if env["MOJI_QA_DAY_DRAG"] == "1" {
                    print("MojiQA reduced=\(motion) reduceTransparency=\(opaque) solid=\(opaque || contrast == .increased) contrast=\(contrast) size=\(size)")
                }
            }
        }
    }
}
#endif
