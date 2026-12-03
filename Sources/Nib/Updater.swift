import AppKit
import Combine
import Sparkle

/// Auto-updates through Sparkle. The feed (SUFeedURL) and the public signing key
/// (SUPublicEDKey) are in Info.plist; scripts/release.sh publishes appcast.xml.
@MainActor
final class AppUpdater: NSObject, ObservableObject {
    static let shared = AppUpdater()

    @Published private(set) var canCheckForUpdates = false
    @Published var automaticallyChecks = true {
        didSet {
            guard let updater = controller?.updater,
                  updater.automaticallyChecksForUpdates != automaticallyChecks else { return }
            updater.automaticallyChecksForUpdates = automaticallyChecks
        }
    }
    @Published private(set) var lastChecked: Date?

    private var controller: SPUStandardUpdaterController?
    private var observations: [NSKeyValueObservation] = []

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    /// Starts scheduled checks. Not called in snapshot or test modes.
    func start() {
        guard controller == nil else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: true,
                                                      updaterDelegate: self,
                                                      userDriverDelegate: self)
        self.controller = controller
        let updater = controller.updater
        automaticallyChecks = updater.automaticallyChecksForUpdates
        lastChecked = updater.lastUpdateCheckDate
        canCheckForUpdates = updater.canCheckForUpdates
        observations = [
            updater.observe(\.canCheckForUpdates, options: [.new]) { [weak self] updater, _ in
                let value = updater.canCheckForUpdates
                Task { @MainActor in self?.canCheckForUpdates = value }
            },
            updater.observe(\.lastUpdateCheckDate, options: [.new]) { [weak self] updater, _ in
                let value = updater.lastUpdateCheckDate
                Task { @MainActor in self?.lastChecked = value }
            },
        ]
        if Self.isUpdateTest {
            print("update-test: running \(currentVersion), checking \(ProcessInfo.processInfo.environment["NIB_FEED_URL"] ?? "default feed")")
            updater.automaticallyDownloadsUpdates = true
            updater.checkForUpdatesInBackground()
        }
    }

    func checkForUpdates() {
        NSApp.activate(ignoringOtherApps: true)
        controller?.checkForUpdates(nil)
    }
}

extension AppUpdater: SPUUpdaterDelegate {
    /// Testing the update path end to end (see README → Releasing):
    ///   NIB_FEED_URL     read this feed instead of the one in Info.plist
    ///   NIB_UPDATE_TEST  check right away and install without asking
    nonisolated static var isUpdateTest: Bool { ProcessInfo.processInfo.environment["NIB_UPDATE_TEST"] != nil }

    nonisolated func feedURLString(for updater: SPUUpdater) -> String? {
        ProcessInfo.processInfo.environment["NIB_FEED_URL"]
    }

    nonisolated func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                             immediateInstallationBlock: @escaping () -> Void) -> Bool {
        guard Self.isUpdateTest else { return false }
        print("update-test: installing \(item.displayVersionString)")
        immediateInstallationBlock()
        return true
    }

    nonisolated func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        if Self.isUpdateTest { print("update-test: aborted: \(error.localizedDescription)") }
    }
}

extension AppUpdater: SPUStandardUserDriverDelegate {
    // Nib lives in the menu bar, so bring the update window forward when a
    // scheduled check finds something instead of leaving it behind other apps.
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool { true }

    nonisolated func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        guard handleShowingUpdate, !state.userInitiated else { return }
        DispatchQueue.main.async { NSApp.activate(ignoringOtherApps: true) }
    }
}
