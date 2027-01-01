import SwiftUI
import UIKit
import UniformTypeIdentifiers

extension LCAppListViewController: LCAppBannerDelegate, UIDocumentPickerDelegate {
    private func actions(for app: LCAppModel) -> LCAppBannerActions {
        if let appActions, appActions.model === app {
            return appActions
        }
        let model = sharedModel
        let actions = LCAppBannerActions(
            model: app, delegate: self,
            appDataFolders: Binding(get: { model.appDataFolderNames }, set: { model.appDataFolderNames = $0 }),
            tweakFolders: Binding(get: { model.tweakFolderNames }, set: { model.tweakFolderNames = $0 }),
            updateAction: updateAction(for: app))
        appActions = actions
        // the alerts and sheets of these actions (uninstall, export, clone) live in a hidden SwiftUI view
        actionsHost.rootView = AnyView(Color.clear
            .modifier(LCAppActionsPresentation(actions: actions))
            .id(ObjectIdentifier(actions))
            .environmentObject(model))
        return actions
    }

    func menu(for app: LCAppModel) -> UIMenu {
        let base = actions(for: app).makeContextMenu()
        guard canEditLayout else { return base }
        let edit = UIAction(title: "lc.appList.editLayout".loc, image: UIImage(systemName: "square.grid.2x2")) { [weak self] _ in
            self?.startEditingLayout()
        }
        return UIMenu(children: base.children + [UIMenu(options: .displayInline, children: [edit])])
    }

    func launch(_ app: LCAppModel) {
        if #available(iOS 16.0, *), let folder = app.uiSelectedContainer?.folderName,
           MultitaskManager.isUsing(container: folder) {
            if #available(iOS 16.1, *), MultitaskWindowManager.openExistingAppWindow(dataUUID: folder) {
                return
            }
            if MultitaskDockManager.shared.bringMultitaskViewToFront(uuid: folder) {
                return
            }
        }
        guard !app.isAppRunning else { return }
        navigationItem.searchController?.searchBar.resignFirstResponder()
        let appActions = actions(for: app)
        Task { await appActions.runApp() }
    }

    func openSettings(_ app: LCAppModel) {
        guard !isEditing, !app.isAppRunning, !app.isSigningInProgress,
              navigationController?.topViewController === self else { return }
        actions(for: app).openSettings()
    }

    func updateAction(for app: LCAppModel) -> (() -> Void)? {
        guard LCAddOn.isBuiltInEnabled(LCAddOn.updates) else { return nil }
        guard let bundleId = app.appInfo.bundleIdentifier(),
              let installedVersion = app.appInfo.version() else { return nil }
        guard let updateVersion = LCAppListView.bestUpdateVersion(
            for: bundleId,
            installedVersion: installedVersion,
            installedName: app.appInfo.displayName(),
            sources: sharedModel.sourcesViewModel.sources
        ) else { return nil }
        let downloadURL = updateVersion.downloadURL
        return {
            // Stay on current tab — redirect will happen after download completes
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                // Find the source app to get its icon URL
                let sourceIconURL: URL? = DataManager.shared.model.sourcesViewModel.sources
                    .compactMap { $0.source }
                    .flatMap { $0.apps }
                    .first { $0.bundleIdentifier == app.appInfo.bundleIdentifier() }?
                    .iconURL
                NotificationCenter.default.post(
                    name: NSNotification.InstallAppNotification,
                    object: [
                        "url": downloadURL,
                        "appName": app.appInfo.displayName() as Any,
                        "isUpdate": true,
                        "iconURL": sourceIconURL as Any
                    ]
                )
            }
        }
    }

    // MARK: - LCAppBannerDelegate

    func openNavigationView(view: AnyView) {
        let detail = view
            .environmentObject(sharedModel)
            .environmentObject(input.sceneDelegate)
            .environmentObject(sharedModel.downloadHelper)
        navigationController?.pushViewController(UIHostingController(rootView: detail), animated: true)
    }

    func closeNavigationView() {
        navigationController?.popToViewController(self, animated: true)
    }

    // MARK: - IPA picker

    func chooseIPA() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.ipa, .tipa], asCopy: true)
        picker.delegate = self
        promptPresenter.present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        if let url = urls.first {
            Task { await startInstallApp(url) }
        }
    }
}
