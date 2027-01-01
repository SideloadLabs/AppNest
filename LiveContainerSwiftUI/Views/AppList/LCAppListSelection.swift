import SwiftUI
import UIKit
import UniformTypeIdentifiers

// AppNest multi-select: delete, lock/hide and ignore updates
extension LCAppListViewController {
    func toggleSelection(_ app: LCAppModel) {
        guard isMultiSelectMode, !isDeleting else { return }
        if selectedAppsForDeletion.contains(app) {
            selectedAppsForDeletion.remove(app)
        } else {
            selectedAppsForDeletion.insert(app)
        }
    }

    func cancelSelecting() {
        withAnimation {
            isMultiSelectMode = false
            selectedAppsForDeletion.removeAll()
            deleteAppData = false
            isDeleteArmed = false
            isLockArmed = false
        }
        sharedModel.isMultiSelectMode = false
    }

    // First press arms delete (enabling the data toggle); the second confirms, or disarms with nothing selected.
    func tapTrash() {
        withAnimation {
            if !isDeleteArmed {
                isDeleteArmed = true
                isLockArmed = false
            } else if selectedAppsForDeletion.isEmpty {
                isDeleteArmed = false
                deleteAppData = false
            } else {
                Task { await confirmDeleteSelectedApps() }
            }
        }
    }

    // same arm-then-act pattern as trash
    func tapLock() {
        withAnimation {
            if !isLockArmed {
                isLockArmed = true
                isDeleteArmed = false
                deleteAppData = false
            } else if selectedAppsForDeletion.isEmpty {
                isLockArmed = false
            } else {
                Task { await toggleLockHideSelectedApps() }
            }
        }
    }

    func deleteSelectedApps() async {
        guard !selectedAppsForDeletion.isEmpty else {
            do {
                errorInfo = "No apps selected. Tap apps in the list to select them first."
                errorShow = true
            }
            return
        }
        
        // Snapshot the set so UI changes mid-loop don't affect iteration
        let appsToDelete = selectedAppsForDeletion
        let removeData = deleteAppData
        // Snapshot container info before deletion (bundle removal would make re-reading unreliable)
        let stillUsed = sharedModel.dataFolderNames(usedByAppsOtherThan: Set(appsToDelete))
        let containerSnapshots: [LCAppModel: [LCContainer]] = Dictionary(uniqueKeysWithValues: appsToDelete.map { ($0, $0.appInfo.containers.filter { !stillUsed.contains($0.folderName) }) })
        let legacyUUIDs: [LCAppModel: String?] = Dictionary(uniqueKeysWithValues: appsToDelete.map { ($0, $0.appInfo.dataUUID) })
        
        isDeleting = true
        
        let fm = FileManager()
        for app in appsToDelete {
            guard let bundlePath = app.appInfo.bundlePath() else { continue }
            do {
                try fm.removeItem(atPath: bundlePath)
                removeApp(app: app)
                if removeData {
                    for container in containerSnapshots[app] ?? [] {
                        // containerURL already accounts for isShared (private vs group path)
                        try? fm.removeItem(at: container.containerURL)

                        // App group isolation folders (both private and shared variants)
                        let privateAppGroup = LCPath.appGroupPath.appendingPathComponent(container.folderName)
                        try? fm.removeItem(at: privateAppGroup)

                        let sharedAppGroup = LCPath.lcGroupAppGroupPath.appendingPathComponent(container.folderName)
                        try? fm.removeItem(at: sharedAppGroup)

                        LCUtils.removeAppKeychain(dataUUID: container.folderName)
                        do {
                            sharedModel.appDataFolderNames.removeAll { $0 == container.folderName }
                        }
                    }
                    // Legacy: handle apps whose containerInfo was nil but dataUUID exists.
                    // Bootstrap stores these under both private and shared data paths.
                    if let legacyUUID = legacyUUIDs[app] ?? nil, !stillUsed.contains(legacyUUID) {
                        let privateLegacy = LCPath.dataPath.appendingPathComponent(legacyUUID)
                        try? fm.removeItem(at: privateLegacy)

                        let sharedLegacy = LCPath.lcGroupDataPath.appendingPathComponent(legacyUUID)
                        try? fm.removeItem(at: sharedLegacy)

                        do {
                            sharedModel.appDataFolderNames.removeAll { $0 == legacyUUID }
                        }
                    }
                }
            } catch {
                // continue deleting others even if one fails
            }
        }
        
        do {
            withAnimation {
                selectedAppsForDeletion.removeAll()
                isMultiSelectMode = false
                deleteAppData = false
                isDeleteArmed = false
                isDeleting = false
            }
            sharedModel.isMultiSelectMode = false
        }
    }

    /// Handles both directions with per-group action choice dialogs:
    /// - Visible apps → show lock dialog (Lock & Hide / Lock Only / Hide Only / Cancel)
    /// - Hidden apps  → show unhide dialog (Unlock & Unhide / Unhide Only / Cancel)
    /// Both groups are processed simultaneously if both are selected.
    func toggleLockHideSelectedApps() async {
        guard !selectedAppsForDeletion.isEmpty else { return }

        let visibleApps = selectedAppsForDeletion.filter { !$0.appInfo.isHidden }
        let hiddenApps  = selectedAppsForDeletion.filter {  $0.appInfo.isHidden }

        // Ask for lock action if any visible apps are selected
        var lockAction: String? = nil
        if !visibleApps.isEmpty {
            let alert = UIAlertController(title: "Lock / Hide Apps",
                                          message: "Choose what to do with the selected \(visibleApps.count) app(s).", preferredStyle: .alert)
            lockAction = await choose(alert, choices: [("Lock & Hide", .destructive, "lockAndHide"), ("Lock Only", .default, "lockOnly")])
            guard lockAction != nil else { return } // cancelled
        }

        // Ask for unhide action if any hidden apps are selected
        var unhideAction: String? = nil
        if !hiddenApps.isEmpty {
            let alert = UIAlertController(title: "Unhide / Unlock Apps",
                                          message: "Choose what to do with the selected \(hiddenApps.count) hidden app(s).", preferredStyle: .alert)
            unhideAction = await choose(alert, choices: [("Unlock & Unhide", .destructive, "unlockAndUnhide"), ("Unhide Only", .default, "unhideOnly")])
            guard unhideAction != nil else { return } // cancelled
        }

        isDeleting = true

        do {
            // Process visible apps
            if let action = lockAction {
                for app in visibleApps {
                    if action == "lockAndHide" {
                        // Lock switch ON + Hide switch ON → move to hidden section
                        app.applyBatchState(locked: true, hidden: true)
                        sharedModel.apps.removeAll { $0 == app }
                        if !sharedModel.hiddenApps.contains(app) {
                            sharedModel.hiddenApps.append(app)
                        }
                        if let schemes = app.appInfo.urlSchemes() as? [String] {
                            UserDefaults.lcShared().mutableArrayValue(forKey: "LCGuestURLSchemes")
                                .removeObjects(in: schemes)
                        }
                    } else if action == "lockOnly" {
                        // Lock switch ON, Hide switch OFF — app stays visible
                        app.applyBatchState(locked: true, hidden: false)
                    }
                }
            }

            // Process hidden apps
            if let action = unhideAction {
                for app in hiddenApps {
                    if action == "unhideOnly" {
                        // Hide switch OFF only — lock switch unchanged
                        app.applyBatchState(locked: app.appInfo.isLocked, hidden: false)
                    } else if action == "unlockAndUnhide" {
                        // Both switches OFF
                        app.applyBatchState(locked: false, hidden: false)
                    }

                    // Move from hidden list back to visible
                    sharedModel.hiddenApps.removeAll { $0 == app }
                    if !sharedModel.apps.contains(app) {
                        sharedModel.apps.append(app)
                    }
                    // Restore URL schemes
                    if let schemes = app.appInfo.urlSchemes() as? [String] {
                        let existing = UserDefaults.lcShared()
                            .array(forKey: "LCGuestURLSchemes") as? [String] ?? []
                        let toAdd = schemes.filter { !existing.contains($0) }
                        UserDefaults.lcShared().mutableArrayValue(forKey: "LCGuestURLSchemes")
                            .addObjects(from: toAdd)
                    }
                }
            }

            withAnimation {
                selectedAppsForDeletion.removeAll()
                isMultiSelectMode = false
                isDeleting = false
            }
            sharedModel.isMultiSelectMode = false
        }
    }

    /// Sets the "Ignore Updates" setting for every selected app — they'll stop
    /// appearing in the Updates tab entirely, for any version, until this is
    /// turned back off (per-app, from LCAppSettingsView, or via the inverse
    /// bulk action below).
    func ignoreUpdatesForSelectedApps() {
        guard !selectedAppsForDeletion.isEmpty else { return }
        for app in selectedAppsForDeletion {
            app.appInfo.ignoreUpdates = true
            app.uiIgnoreUpdates = true
        }
        exitMultiSelectAfterMenuAction()
    }

    /// Inverse of the above — clears "Ignore Updates" for every selected app
    /// so they can appear in the Updates tab again.
    func unignoreUpdatesForSelectedApps() {
        guard !selectedAppsForDeletion.isEmpty else { return }
        for app in selectedAppsForDeletion {
            app.appInfo.ignoreUpdates = false
            app.uiIgnoreUpdates = false
        }
        exitMultiSelectAfterMenuAction()
    }

    /// Exiting multiselect flips this toolbar slot's content from a Menu to
    /// a different view (spinner/SideStore/Help). Both ignore/unignore
    /// actions above are triggered from inside that same Menu's own popover
    /// — flipping the toolbar's branch synchronously, on the same run loop
    /// turn as the tap, races the popover's own dismissal animation on iPad
    /// and is what was making the button vanish after being pressed. Giving
    /// the popover a moment to fully close first avoids that race.
    func exitMultiSelectAfterMenuAction() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            withAnimation {
                self.selectedAppsForDeletion.removeAll()
                self.isMultiSelectMode = false
            }
            self.sharedModel.isMultiSelectMode = false
        }
    }

    func confirmDeleteSelectedApps() async {
        let confirmed = await presentConfirmationOnTop(
            title: "lc.appList.deleteSelectedConfirm".loc,
            message: "lc.appList.deleteSelectedMessage %lld".localizeWithFormat(selectedAppsForDeletion.count),
            confirm: "lc.common.delete".loc)
        if confirmed {
            await deleteSelectedApps()
        }
    }
}
