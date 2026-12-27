import Foundation

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Update-vs-new-install validation
//  This extension is called by LCAppListView.installIpaFile after unpacking the IPA. It
// checks the extracted app's bundle ID against all installed (and hidden) apps.

enum LCUpdatesValidator {
    /// Returns nil if the download is fine to proceed.
    /// Returns a user-visible error string if the IPA does NOT correspond to an
    /// installed app (i.e. it's a fresh install disguised as an update).
    static func validateIfMarkedAsUpdate(
        downloadedBundleId: String,
        allApps: [LCAppModel]
    ) -> String? {
        // Not marked as an update → nothing to check
        // (Callers only invoke this when wasUpdate == true)
        let installedIds = allApps.compactMap { $0.appInfo.bundleIdentifier() }
        if installedIds.contains(downloadedBundleId) {
            return nil  // legitimate update
        }
        // The IPA is for an app that is not installed → not an update
        return "lc.updates.notAnUpdate.reason".loc
    }
}
