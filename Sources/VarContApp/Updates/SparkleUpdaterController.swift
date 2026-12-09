#if VARCONT_USE_SPARKLE
import AppKit
import Sparkle
import SwiftUI

/// Coordinates Sparkle 2 automatic update checks while protecting active VarCont simulations
/// from unexpected mid-run restarts.
@MainActor
@Observable
final class SparkleUpdaterController: NSObject, SPUUpdaterDelegate {
    private var controller: SPUStandardUpdaterController!
    @ObservationIgnored private var canCheckObservation: NSKeyValueObservation?
    @ObservationIgnored private var pendingInstallHandler: (() -> Void)?

    var canCheckForUpdates: Bool = false

    /// Queried before Sparkle relaunches for a downloaded update; postpones restart while `true`.
    @ObservationIgnored var isBusySolving: () -> Bool = { false }

    override init() {
        super.init()
        let feedURL = (Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let edKey = (Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let shouldStart = (Bundle.main.bundleURL.pathExtension == "app") && !feedURL.isEmpty && !edKey.isEmpty

        let standardController = SPUStandardUpdaterController(
            startingUpdater: shouldStart,
            updaterDelegate: self,
            userDriverDelegate: nil
        )
        self.controller = standardController
        if shouldStart {
            self.canCheckForUpdates = standardController.updater.canCheckForUpdates
            self.canCheckObservation = standardController.updater.observe(
                \.canCheckForUpdates,
                options: [.initial, .new]
            ) { [weak self] updater, _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.canCheckForUpdates = updater.canCheckForUpdates
                }
            }
        }
    }

    deinit {
        canCheckObservation?.invalidate()
    }

    func checkForUpdates() {
        controller.checkForUpdates(nil)
    }

    /// Invoke any Sparkle update relaunch postponed while a simulation was active.
    func notifySolveFinished() {
        guard !isBusySolving(), let handler = pendingInstallHandler else { return }
        pendingInstallHandler = nil
        handler()
    }

    func updater(
        _ updater: SPUUpdater,
        shouldPostponeRelaunchForUpdate item: SUAppcastItem,
        untilInvokingBlock installHandler: @escaping () -> Void
    ) -> Bool {
        if isBusySolving() {
            pendingInstallHandler = installHandler
            return true
        }
        return false
    }
}

struct CheckForUpdatesCommandView: View {
    let updater: SparkleUpdaterController

    var body: some View {
        Button("Check for Updates…") {
            updater.checkForUpdates()
        }
        .disabled(!updater.canCheckForUpdates)
    }
}
#endif
