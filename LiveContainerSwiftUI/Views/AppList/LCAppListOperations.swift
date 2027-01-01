import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct AppReplaceOption: Hashable {
    var isReplace: Bool
    var nameOfFolderToInstall: String
    var appToReplace: LCAppModel?
}

struct DuplicateFolderChoice: Hashable {
    // nil means a folder of its own
    var source: LCAppModel?
}

extension LCAppListViewController {
    private var strictlyHidden: Bool {
        !sharedModel.isHiddenAppUnlocked && LCUtils.appGroupUserDefault.bool(forKey: "LCStrictHiding")
    }

    func autoCleanEnabledAppsOnStartup() async {
        if didRunAutoCleanOnStartup {
            return
        }
        didRunAutoCleanOnStartup = true
        
        let appsToConsider = sharedModel.apps + sharedModel.hiddenApps
        for app in appsToConsider {
            if !app.uiAutoCleanCacheOnLaunch {
                continue
            }
            guard let bundlePath = app.appInfo.bundlePath() else {
                continue
            }
            
            let containerTargets = app.uiContainers.map { container in
                LCAppContainerTarget(url: container.containerURL, needsSecurityScope: container.storageBookMark != nil)
            }
            
            do {
                let cleanupResult = try await Task.detached(priority: .utility) {
                    try lcClearAppCacheAndTemp(bundlePath: bundlePath, containerTargets: containerTargets)
                }.value
                
                app.appInfo.clearIconCache()
                app.appInfo.recordAutoClean(withBytesSaved: cleanupResult.removedBytes)
                app.objectWillChange.send()
            } catch {
                NSLog("[LC] auto-clean failed for %@: %@", app.displayName, error.localizedDescription)
            }
        }
    }

    func openWebView(urlString: String) async {
        guard var urlToOpen = URLComponents(string: urlString), urlToOpen.url != nil else {
            errorInfo = "lc.appList.urlInvalidError".loc
            errorShow = true
            return
        }
        if urlToOpen.scheme == nil || urlToOpen.scheme! == "" {
            urlToOpen.scheme = "https"
        }
        
        if urlToOpen.scheme?.lowercased() == "itms-services" {
            await installFromPlist(urlStr: urlString)
            return
        }
        
        if urlToOpen.scheme != "https" && urlToOpen.scheme != "http" {
            var appToLaunch : LCAppModel? = nil
            var appListsToConsider = [sharedModel.apps]
            if !strictlyHidden {
                appListsToConsider.append(sharedModel.hiddenApps)
            }
            appLoop:
            for appList in appListsToConsider {
                for app in appList {
                    if let schemes = app.appInfo.urlSchemes() {
                        for scheme in schemes {
                            if let scheme = scheme as? String, scheme == urlToOpen.scheme {
                                appToLaunch = app
                                break appLoop
                            }
                        }
                    }
                }
            }


            guard let appToLaunch = appToLaunch else {
                errorInfo = "lc.appList.schemeCannotOpenError %@".localizeWithFormat(urlToOpen.scheme!)
                errorShow = true
                return
            }
            
            if appToLaunch.appInfo.isLocked && !sharedModel.isHiddenAppUnlocked {
                do {
                    if !(try await LCUtils.authenticateUser()) {
                        return
                    }
                } catch {
                    errorInfo = error.localizedDescription
                    errorShow = true
                    return
                }
            }
            
            do {
                try await appToLaunch.runApp(urlStr: urlToOpen.url!.absoluteString)
            } catch {
                errorInfo = error.localizedDescription
                errorShow = true
            }
            
            return
        }
        showBrowser(urlToOpen.url!)
    }

    func startInstallApp(_ fileUrl:URL) async {
        do {
            self.installing = true
            try await installIpaFile(fileUrl)
            try FileManager.default.removeItem(at: fileUrl)
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
            self.installing = false
        }
    }

    nonisolated func decompress(_ path: String, _ destination: String ,_ progress: Progress) async -> Int32 {
        extract(path, destination, progress)
    }

    func installIpaFile(_ url:URL, wasUpdate: Bool = false) async throws {
        let fm = FileManager()
        
        let installProgress = Progress.discreteProgress(totalUnitCount: 100)
        self.progressView.progress = 0
        self.installObserver = installProgress.observe(\.fractionCompleted) { [weak self] p, _ in
            DispatchQueue.main.async {
                self?.progressView.progress = Float(p.fractionCompleted)
            }
        }
        let decompressProgress = Progress.discreteProgress(totalUnitCount: 100)
        installProgress.addChild(decompressProgress, withPendingUnitCount: 80)
        let payloadPath = fm.temporaryDirectory.appendingPathComponent("Payload")
        if fm.fileExists(atPath: payloadPath.path) {
            try fm.removeItem(at: payloadPath)
        }
        
        // decompress
        guard await decompress(url.path, fm.temporaryDirectory.path, decompressProgress) == 0 else {
            throw "lc.appList.urlFileIsNotIpaError".loc
        }

        let payloadContents = try fm.contentsOfDirectory(atPath: payloadPath.path)
        var appBundleName : String? = nil
        for fileName in payloadContents {
            if fileName.hasSuffix(".app") {
                appBundleName = fileName
                break
            }
        }
        guard let appBundleName = appBundleName else {
            throw "lc.appList.bundleNotFondError".loc
        }

        let appFolderPath = payloadPath.appendingPathComponent(appBundleName)
        
        guard let newAppInfo = LCAppInfo(bundlePath: appFolderPath.path) else {
            throw "lc.appList.infoPlistCannotReadError".loc
        }

        // ── Update validation ───────────────────────────────────────────────── If this install was triggered
        // from the Updates tab (wasUpdate == true), verify the extracted IPA's bundle ID matches an
        if wasUpdate, let downloadedBundleId = newAppInfo.bundleIdentifier() {
            let allApps = sharedModel.apps + sharedModel.hiddenApps
            if let reason = LCUpdatesValidator.validateIfMarkedAsUpdate(
                downloadedBundleId: downloadedBundleId,
                allApps: allApps
            ) {
                // Clean up extracted payload
                try? fm.removeItem(at: payloadPath)
                self.installing = false
                throw reason
            }
        }
        // ─────────────────────────────────────────────────────────────────────

        var appRelativePath = "\(newAppInfo.bundleIdentifier()!.sanitizeNonACSII()).app"
        var outputFolder = LCPath.bundlePath.appendingPathComponent(appRelativePath)
        var appToReplace : LCAppModel? = nil
        // Folder exist! show alert for user to choose which bundle to replace
        var sameBundleIdApp = sharedModel.apps.filter { app in
            return app.appInfo.bundleIdentifier()! == newAppInfo.bundleIdentifier()
        }
        if sameBundleIdApp.count == 0 {
            sameBundleIdApp = sharedModel.hiddenApps.filter { app in
                return app.appInfo.bundleIdentifier()! == newAppInfo.bundleIdentifier()
            }
            
            // we found a hidden app, we need to authenticate before proceeding
            if sameBundleIdApp.count > 0 && !sharedModel.isHiddenAppUnlocked {
                do {
                    if !(try await LCUtils.authenticateUser()) {
                        self.installing = false
                        return
                    }
                } catch {
                    errorInfo = error.localizedDescription
                    errorShow = true
                    self.installing = false
                    return
                }
            }
            
        }
        
        if fm.fileExists(atPath: outputFolder.path) || sameBundleIdApp.count > 0 {
            appRelativePath = "\(newAppInfo.bundleIdentifier()!)_\(Int(CFAbsoluteTimeGetCurrent())).app"

            // When this is an update (triggered from the Updates tab), automatically
            // replace the first matching installed app without showing the dialog.
            if wasUpdate, let existingApp = sameBundleIdApp.first {
                let replaceOption = AppReplaceOption(
                    isReplace: true,
                    nameOfFolderToInstall: existingApp.appInfo.relativeBundlePath,
                    appToReplace: existingApp
                )
                if existingApp.uiIsShared {
                    outputFolder = LCPath.lcGroupBundlePath.appendingPathComponent(replaceOption.nameOfFolderToInstall)
                } else {
                    outputFolder = LCPath.bundlePath.appendingPathComponent(replaceOption.nameOfFolderToInstall)
                }
                appRelativePath = replaceOption.nameOfFolderToInstall
                appToReplace = existingApp
                try fm.removeItem(at: outputFolder)
            } else {
                let replaceAlert = UIAlertController(title: "lc.appList.installation".loc,
                                                     message: "lc.appList.installReplaceTip".loc, preferredStyle: .alert)
                var choices: [(String, UIAlertAction.Style, AppReplaceOption)] = [
                    ("lc.appList.installAsNew".loc, .default, AppReplaceOption(isReplace: false, nameOfFolderToInstall: appRelativePath))
                ]
                for app in sameBundleIdApp {
                    let path: String = app.appInfo.relativeBundlePath
                    choices.append((path, .destructive, AppReplaceOption(isReplace: true, nameOfFolderToInstall: path, appToReplace: app)))
                }

                guard let installOptionChosen = await choose(replaceAlert, choices: choices, cancel: "lc.appList.abortInstallation".loc) else {
                    // user cancelled
                    self.installing = false
                    try fm.removeItem(at: payloadPath)
                    return
                }
                
                if let appToReplace = installOptionChosen.appToReplace, appToReplace.uiIsShared {
                    outputFolder = LCPath.lcGroupBundlePath.appendingPathComponent(installOptionChosen.nameOfFolderToInstall)
                } else {
                    outputFolder = LCPath.bundlePath.appendingPathComponent(installOptionChosen.nameOfFolderToInstall)
                }
                appRelativePath = installOptionChosen.nameOfFolderToInstall
                appToReplace = installOptionChosen.appToReplace
                if installOptionChosen.isReplace {
                    try fm.removeItem(at: outputFolder)
                }
            }
        }

        // Installing a duplicate: ask which data folder it should use.
        var folderSource: LCAppModel?
        if appToReplace == nil {
            // apps that were never opened have no folder to share yet
            let candidates = sameBundleIdApp.filter { $0.appInfo.dataUUID != nil }
            if !candidates.isEmpty {
                let folderAlert = UIAlertController(title: "lc.appList.duplicateFolder".loc,
                                                    message: "lc.appList.duplicateFolderTip".loc, preferredStyle: .alert)
                var folderChoices: [(String, UIAlertAction.Style, DuplicateFolderChoice)] = candidates.map { source in
                    ("lc.appList.duplicateFolderSame %@".localizeWithFormat(folderLabel(source)), .default, DuplicateFolderChoice(source: source))
                }
                folderChoices.append(("lc.appList.duplicateFolderNew".loc, .default, DuplicateFolderChoice(source: nil)))
                // the previous alert has to finish dismissing first
                try? await Task.sleep(nanoseconds: 400_000_000)
                guard let choice = await choose(folderAlert, choices: folderChoices, cancel: "lc.appList.abortInstallation".loc) else {
                    self.installing = false
                    try fm.removeItem(at: payloadPath)
                    return
                }
                folderSource = choice.source
                // a shared app's folder is only reachable from another shared app
                if let folderSource, folderSource.uiIsShared {
                    outputFolder = LCPath.lcGroupBundlePath.appendingPathComponent(appRelativePath)
                }
            }
        }

        // If updating an existing app: show progress bar on its banner.
        // Set synchronously on main actor so the UI updates before file move.
        if let appToReplace {
            await MainActor.run {
                appToReplace.setSigningState(true, progress: 0.0)
                self.installing = false
            }
            // Feed installProgress percentage into the app model's signProgress
            let observer = installProgress.observe(\.fractionCompleted) { p, _ in
                DispatchQueue.main.async {
                    appToReplace.setSigningState(true, progress: p.fractionCompleted)
                }
            }
            _ = observer // retain
        }

        // Move it!
        try fm.moveItem(at: appFolderPath, to: outputFolder)
        let finalNewApp = LCAppInfo(bundlePath: outputFolder.path)
        finalNewApp?.relativeBundlePath = appRelativePath
        
        guard let finalNewApp else {
            errorInfo = "lc.appList.appInfoInitError".loc
            errorShow = true
            return
        }
        
        // patch and sign it
        var signError : String? = nil
        var signSuccess = false
        await withUnsafeContinuation({ c in
            if appToReplace?.uiDontSign ?? false || LCUtils.appGroupUserDefault.bool(forKey: "LCDontSignApp") {
                finalNewApp.dontSign = true
            }
            finalNewApp.patchExecAndSignIfNeed(completionHandler: { success, error in
                signError = error
                signSuccess = success
                c.resume()
            }, progressHandler: { signProgress in
                installProgress.addChild(signProgress!, withPendingUnitCount: 20)
            }, forceSign: false)
        })
        
        // we leave it unsigned even if signing failed
        if let signError {
            if signSuccess {
                errorInfo = "\("lc.appList.signSuccessWithError".loc)\n\n\(signError)"
            } else {
                errorInfo = signError.loc
            }
            errorShow = true
        }
        
        if let appToReplace {
            LCAppModel.copy(fromApp: appToReplace, toAppInfo: finalNewApp)
        } else {
            // An IPA exported from LiveContainer carries LCAppInfo.plist, including the source app's
            // data folders. A separate install starts without them and gets its own on first launch.
            finalNewApp.containerInfo = nil
            finalNewApp.dataUUID = nil
            if let folderSource {
                finalNewApp.containerInfo = folderSource.appInfo.containerInfo
                finalNewApp.dataUUID = folderSource.appInfo.dataUUID
                finalNewApp.isShared = folderSource.uiIsShared
            }
            // enable SDK version spoof by default
            finalNewApp.spoofSDKVersion = true
            // Set TweakLoader defaults for new apps (disable by default for security)
            finalNewApp.dontInjectTweakLoader = true
            finalNewApp.dontLoadTweakLoader = true
        }
        finalNewApp.installationDate = Date.now
        
        do {
            if let appToReplace {
                // Clear per-app progress state before swapping the model out
                appToReplace.setSigningState(false, progress: 0.0)

                let newAppModel = LCAppModel(appInfo: finalNewApp, delegate: self)
                if appToReplace.uiIsHidden {
                    sharedModel.hiddenApps.removeAll { $0 == appToReplace }
                    sharedModel.hiddenApps.append(newAppModel)
                } else {
                    sharedModel.apps.removeAll { $0 == appToReplace }
                    sharedModel.apps.append(newAppModel)
                }
            } else {
                let newAppModel = LCAppModel(appInfo: finalNewApp, delegate: self)
                sharedModel.apps.append(newAppModel)
            }
            self.sharedModel.syncSharedGuestURLIndex()
            self.installing = false
        }
    }

    private func folderLabel(_ app: LCAppModel) -> String {
        let containers = app.appInfo.containers
        let folder = containers.first { $0.folderName == app.appInfo.dataUUID }?.name ?? app.appInfo.dataUUID ?? ""
        return "\(app.displayName): \(folder)"
    }

    func startInstallFromUrl() async {
        guard let installUrlStr = await askForURL(title: "lc.appList.installUrlInputTip".loc, placeholder: "https://"), installUrlStr.count > 0 else {
            return
        }
        if let url = URL(string:installUrlStr), url.scheme?.lowercased() == "itms-services" {
            await installFromPlist(urlStr: installUrlStr)
            return
        }
        await installFromUrl(urlStr: installUrlStr)
    }

    func installFromPlist(urlStr: String) async {
        if self.installing {
            return
        }
        
        if sharedModel.multiLCStatus == 2 {
            errorInfo = "lc.appList.manageInPrimaryTip".loc
            errorShow = true
            return
        }
        
        var plistUrlStr = urlStr.trimmingCharacters(in: .whitespacesAndNewlines)
        
        if plistUrlStr.lowercased().hasPrefix("itms-services://") {
            if let urlComponents = URLComponents(string: plistUrlStr),
               let queryItems = urlComponents.queryItems,
               let urlParam = queryItems.first(where: { $0.name == "url" })?.value {
                plistUrlStr = urlParam
            } else {
                errorInfo = "lc.appList.plistInvalidError".loc
                errorShow = true
                return
            }
        }
        
        guard let plistUrl = URL(string: plistUrlStr) else {
            errorInfo = "lc.appList.urlInvalidError".loc
            errorShow = true
            return
        }
        
        do {
            let (data, _) = try await URLSession.shared.data(from: plistUrl)
            
            guard let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  let items = plist["items"] as? [[String: Any]],
                  let firstItem = items.first,
                  let assets = firstItem["assets"] as? [[String: Any]] else {
                errorInfo = "lc.appList.plistParseError".loc
                errorShow = true
                return
            }
            
            var ipaUrlStr: String?
            for asset in assets {
                if let kind = asset["kind"] as? String, kind == "software-package",
                   let url = asset["url"] as? String {
                    ipaUrlStr = url
                    break
                }
            }
            
            guard let ipaUrlStr else {
                errorInfo = "lc.appList.plistNoIpaError".loc
                errorShow = true
                return
            }
            
            await installFromUrl(urlStr: ipaUrlStr)
            
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
        }
    }

    func installFromUrl(urlStr: String, isUpdate: Bool = false) async {
        // ignore any install request if we are installing another app
        if self.installing {
            return
        }
        
        if sharedModel.multiLCStatus == 2 {
            errorInfo = "lc.appList.manageInPrimaryTip".loc
            errorShow = true
            return
        }
        
        guard var installUrl = URL(string: urlStr) else {
            errorInfo = "lc.appList.urlInvalidError".loc
            errorShow = true
            return
        }
        
        // Don't set installing yet — the download phase shows
        // progress via the persistent DownloadTrayView overlay.
        defer {
            self.installing = false
        }
        
        if installUrl.isFileURL {
            // install from local, we directly call local install method
            let fileExtension = installUrl.pathExtension.lowercased()
            if fileExtension != "ipa" && fileExtension != "tipa" {
                errorInfo = "lc.appList.urlFileIsNotIpaError".loc
                errorShow = true
                return
            }
            
            let fm = FileManager.default
            var didStartAccessing = false
            if !fm.isReadableFile(atPath: installUrl.path),
               let bookmarkData = LCUtils.appGroupUserDefault.data(forKey: "LCLaunchExtensionFileBookmark") {
                do {
                    var isStale = false
                    let resolvedURL = try URL(
                        resolvingBookmarkData: bookmarkData,
                        options: URL.BookmarkResolutionOptions(rawValue: 1 << 10),
                        relativeTo: nil,
                        bookmarkDataIsStale: &isStale
                    )
                    installUrl = resolvedURL
                    didStartAccessing = resolvedURL.startAccessingSecurityScopedResource()
                } catch {
                    errorInfo =  "Failed to resolve shared IPA bookmark: \(error.localizedDescription)"
                    errorShow = true
                    return
                }
            }

            if !fm.isReadableFile(atPath: installUrl.path) && !didStartAccessing {
                didStartAccessing = installUrl.startAccessingSecurityScopedResource()
            }

            if !fm.isReadableFile(atPath: installUrl.path) && !didStartAccessing {
                errorInfo = "lc.appList.ipaAccessError".loc
                errorShow = true
                return
            }
            
            defer {
                if didStartAccessing {
                    installUrl.stopAccessingSecurityScopedResource()
                }
            }
            
            do {
                try await installIpaFile(installUrl)
            } catch {
                errorInfo = error.localizedDescription
                errorShow = true
            }
            
            do {
                // delete ipa if it's in inbox
                var shouldDelete = false
                if let documentsDirectory = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
                    let inboxURL = documentsDirectory.appendingPathComponent("Inbox")
                    shouldDelete = installUrl.deletingLastPathComponent().standardizedFileURL == inboxURL.standardizedFileURL
                }
                if shouldDelete {
                    try fm.removeItem(at: installUrl)
                }
            } catch {
                errorInfo = error.localizedDescription
                errorShow = true
            }
            return
        }
        
        do {
            let fileManager = FileManager.default
            // Use a unique filename to prevent collisions between concurrent downloads
            let ext = installUrl.pathExtension.isEmpty ? "ipa" : installUrl.pathExtension
            let destinationURL = fileManager.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(ext)

            // Build a display name for the tray. If a caller
            // pre-set _pendingLegacyName (e.g.
            let presetName = downloadHelper._pendingLegacyName
            let rawName    = installUrl.lastPathComponent
            let displayName = !presetName.isEmpty ? presetName
                : (rawName.hasSuffix(".ipa")  ? String(rawName.dropLast(4))
                :  rawName.hasSuffix(".tipa") ? String(rawName.dropLast(5))
                :  rawName)
            downloadHelper._pendingLegacyName = ""

            // Use the isUpdate parameter passed directly — more reliable than shared state
            let wasUpdate = isUpdate || downloadHelper.isUpdate
            downloadHelper.isUpdate = false

            // Consume pending icon URL now (before enqueue clears it) so the
            // icon is reliably attached to the item regardless of thread timing.
            let pendingIcon = downloadHelper._pendingIconURL
            downloadHelper._pendingIconURL = nil

            let item = DownloadItem(
                url: installUrl,
                destinationURL: destinationURL,
                appName: displayName,
                iconURL: pendingIcon,
                isUpdate: wasUpdate
            )
            let itemID = downloadHelper.enqueue(item: item)

            // Phase 1: wait until the item appears in the queue AND is marked active.
            // _start sets isActive via DispatchQueue.main.async, so we must poll.
            var becameActive = false
            for _ in 0..<100 { // up to 5 seconds
                try? await Task.sleep(nanoseconds: 50_000_000)
                if downloadHelper.items.contains(where: { $0.id == itemID && $0.isActive }) {
                    becameActive = true
                    break
                }
                // Also bail early if it was cancelled before becoming active
                if downloadHelper.items.first(where: { $0.id == itemID })?.isCancelled == true {
                    return
                }
            }
            guard becameActive else { return } // timed out — bail silently

            // Phase 2: wait until download finishes (item no longer active)
            while downloadHelper.items.contains(where: { $0.id == itemID && $0.isActive }) {
                try? await Task.sleep(nanoseconds: 50_000_000)
            }

            // Bail silently if cancelled
            guard !(downloadHelper.items.first(where: { $0.id == itemID })?.isCancelled ?? false)
            else { return }

            // Verify the downloaded file actually exists before proceeding
            guard fileManager.fileExists(atPath: destinationURL.path) else {
                errorInfo = "Download completed but file not found at destination."
                errorShow = true
                return
            }

            // Download done — start install/sign phase.
            // Switch to apps tab so the per-app sign progress bar is visible.
            await MainActor.run {
                withAnimation { DataManager.shared.model.selectedTab = .apps }
            }
            self.installing = true
            self.progressView.progress = 0
            try await installIpaFile(destinationURL, wasUpdate: wasUpdate)
            try? fileManager.removeItem(at: destinationURL)
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
        }
        
    }

    func removeApp(app: LCAppModel) {
        do {
            self.sharedModel.apps.removeAll { now in
                return app == now
            }
            self.sharedModel.hiddenApps.removeAll { now in
                return app == now
            }
            self.sharedModel.syncSharedGuestURLIndex()
        }
    }

    func launchAppWithBundleId(bundleId : String, container : String?, openURL: String? = nil, forceJIT: Bool? = nil) async {
        if bundleId == "" {
            return
        }
        var appFound : LCAppModel? = nil
        var isFoundAppLocked = false
        for app in sharedModel.apps {
            if app.appInfo.relativeBundlePath == bundleId {
                appFound = app
                if app.appInfo.isLocked {
                    isFoundAppLocked = true
                }
                break
            }
        }
        if appFound == nil && !strictlyHidden {
            for app in sharedModel.hiddenApps {
                if app.appInfo.relativeBundlePath == bundleId {
                    appFound = app
                    isFoundAppLocked = true
                    break
                }
            }
        }
        
        if appFound == nil && bundleId == "builtinSideStore" {
            appFound = LCAppModel(appInfo: BuiltInSideStoreAppInfo.shared, delegate: self)
        }
        
        if isFoundAppLocked && !sharedModel.isHiddenAppUnlocked {
            do {
                let result = try await LCUtils.authenticateUser()
                if !result {
                    return
                }
            } catch {
                errorInfo = error.localizedDescription
                errorShow = true
                return
            }
        }
        
        guard let appFound else {
            errorInfo = "lc.appList.appNotFoundError".loc
            errorShow = true
            return
        }

        let targetContainer = container ?? appFound.uiDefaultDataFolder
        if let openURL,
           let targetContainer,
           var runningLC = LCSharedUtils.getContainerUsingLCScheme(withFolderName: targetContainer) {
            runningLC = (runningLC as NSString).deletingPathExtension
            let encodedOpenURL = Data(openURL.utf8).base64EncodedString()
            var components = URLComponents()
            components.scheme = runningLC
            components.host = "livecontainer-launch"
            components.queryItems = [
                URLQueryItem(name: "bundle-name", value: bundleId),
                URLQueryItem(name: "container-folder-name", value: targetContainer),
                URLQueryItem(name: "open-url", value: encodedOpenURL)
            ]
            if let forceJIT {
                components.queryItems?.append(URLQueryItem(name: "jit", value: forceJIT ? "true" : "false"))
            }
            if let urlToOpen = components.url, UIApplication.shared.canOpenURL(urlToOpen) {
                await UIApplication.shared.open(urlToOpen)
                return
            }
        }

        if let openURL {
            UserDefaults.standard.setValue(openURL, forKey: "launchAppUrlScheme")
        }

        
        let targetDataUUID = container ?? appFound.appInfo.dataUUID ?? ""


        // switch mode
    if UserDefaults.standard.bool(forKey: "LCLaunchInMultitaskMode") {
        do {
            try await appFound.runApp(multitask: nil, containerFolderName: container, urlStr: openURL, forceJIT: forceJIT)
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
        }
    } else {
        do {
            try await appFound.runApp(containerFolderName: container, urlStr: openURL, forceJIT: forceJIT)
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
        }
    }
}

    func authenticateUser() async {
        do {
            if !(try await LCUtils.authenticateUser()) {
                return
            }
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
            return
        }
    }

    private func multitaskPIDJITBundleId(for appToLaunch: LCAppModel) -> String {
        appToLaunch.appInfo.relativeBundlePath ?? appToLaunch.bundleIdentifier
    }

    private func targetGuestBundleIdForPIDJIT() -> String {
        if let selectedBundlePath = UserDefaults.standard.string(forKey: "selected") {
            let appListsToConsider: [[LCAppModel]] = [sharedModel.apps, sharedModel.hiddenApps]
            for appList in appListsToConsider {
                if let app = appList.first(where: { $0.appInfo.relativeBundlePath == selectedBundlePath }) {
                    return app.bundleIdentifier
                }
            }
        }
        return Bundle.main.bundleIdentifier ?? ""
    }

    private func multitaskPIDJITRelayScheme(for appToLaunch: LCAppModel) -> String? {
        let currentScheme = LCUtils.appUrlScheme()?.lowercased()
        let runningScheme = LCSharedUtils.getContainerUsingLCScheme(withFolderName: appToLaunch.uiDefaultDataFolder)
        if let runningScheme,
           runningScheme.lowercased() != currentScheme {
            return runningScheme
        }

        var freeScheme: String?
        LCUtils.forEachInstalledLC(isFree: true) { scheme, shouldBreak in
            if scheme.lowercased() != currentScheme {
                freeScheme = scheme
                shouldBreak = true
            }
        }
        return freeScheme
    }

    private func openJITInAnotherLC(encodedURL: String, appToLaunch: LCAppModel, errorMessage: String) async -> Bool {
        let freeScheme = multitaskPIDJITRelayScheme(for: appToLaunch)
        guard let freeScheme else {
            errorInfo = errorMessage
            errorShow = true
            return false
        }

        guard let launchURL = URL(string: "\(freeScheme)://open-url?url=\(encodedURL)") else {
            errorInfo = "lc.appList.urlInvalidError".loc
            errorShow = true
            return false
        }

        LCUtils.appGroupUserDefault.set(multitaskPIDJITBundleId(for: appToLaunch), forKey: "LCLaunchExtensionBundleID")
        LCUtils.appGroupUserDefault.set(Date.now, forKey: "LCLaunchExtensionLaunchDate")
        await UIApplication.shared.open(launchURL)
        return true
    }

    func jitLaunch(withPID pid: Int, withScript script: String? = nil, appName: String) async {
        do {
            let encodedData = script?.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)
            
            if let jitEnabler = JITEnablerType(rawValue: LCUtils.appGroupUserDefault.integer(forKey: "LCJITEnablerType")) {
                if jitEnabler == .StosDebug || jitEnabler == .StosDebugLC {
                    let encoded = encodedData.map { "&script=\($0)" } ?? ""
                    if jitEnabler == .StosDebugLC {
                        if let app = sharedModel.apps.first(where: { app in
                            app.appInfo.urlSchemes().contains("stosdebug") &&
                            (sharedModel.multiLCStatus != 2 || app.appInfo.isShared)
                        }) {
                            let urlString = "stosdebug://enableJIT?bundleId=\(multitaskPIDJITBundleId(for: app))&appName=\(appName)&pid=\(pid)&relaunchApp=false&forcePID=true\(encoded)"
                            let encodedStr = Data(urlString.utf8).base64EncodedString().addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
                            Task { _ = await openJITInAnotherLC(encodedURL: encodedStr, appToLaunch: app, errorMessage: "No free LiveContainer is available. Please either: \n(1)close one, \n(2)install a new one, \n(3)choose another method to enable JIT.") }
                        } else {
                            errorInfo = "StosDebug is not found. Please install it first and switch it to shared app."
                            errorShow = true
                            return
                        }
                    } else {
                        if let url = URL(string: "stosdebug://enableJIT?bundleId=\(Bundle.main.bundleIdentifier!)&appName=\(appName)&pid=\(pid)&forcePID=true\(encoded)") {
                            await UIApplication.shared.open(url)
                        }
                    }
                    return
                }

                let encoded = encodedData.map { "&script-data=\($0)" } ?? ""
                if let url = URL(string: "stikjit://enable-jit?bundle-id=\(Bundle.main.bundleIdentifier!)&pid=\(pid)\(encoded)") {
                    if jitEnabler == .StikJITLC {
                        if let app = sharedModel.apps.first(where: { app in
                            app.appInfo.urlSchemes().contains("stikjit") &&
                            (sharedModel.multiLCStatus != 2 || app.appInfo.isShared)
                        }) {
                            Task { await openWebView(urlString: url.absoluteString) }
                        } else {
                        let targetBundleId = UserDefaults.standard.string(forKey: "selected") ?? targetGuestBundleIdForPIDJIT()
                        let encodedAppName = appName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? appName
                        var urlString = "stosdebug://enableJIT?bundleId=\(targetBundleId)&appName=\(encodedAppName)&pid=\(pid)&relaunchApp=false&forcePID=true"
                        if let encodedData, !encodedData.isEmpty {
                            urlString += "&script=\(encodedData)"
                        }
                        if let url = URL(string: urlString) {
                            await UIApplication.shared.open(url)
                        }
                    }
                    return
                }
            }

            let encodedStikDirect = encodedData.map { "&script-data=\($0)" } ?? ""
                if jitEnabler == .StikJITLC {
                    if let app = sharedModel.apps.first(where: { app in
                        return app.appInfo.urlSchemes().contains("stikjit") &&
                        (sharedModel.multiLCStatus != 2 || app.appInfo.isShared)
                    }) {
                        let urlString = "stikjit://enable-jit?bundle-id=\(multitaskPIDJITBundleId(for: app))&pid=\(pid)\(encodedStikDirect)"
                        let encodedStr = Data(urlString.utf8).base64EncodedString().addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
                        Task { _ = await openJITInAnotherLC(encodedURL: encodedStr, appToLaunch: app, errorMessage: "No free LiveContainer is available. Please either: \n(1)close one, \n(2)install a new one, \n(3)choose another method to enable JIT.") }
                    } else {
                        errorInfo = "StikDebug is not found. Please install it first and switch it to shared app."
                        errorShow = true
                        return
                        }
                    } else if let url = URL(string: "stikjit://enable-jit?bundle-id=\(Bundle.main.bundleIdentifier!)&pid=\(pid)\(encodedStikDirect)") {
                    await UIApplication.shared.open(url)
                }
            }
        }
    }

    /// Installs URLs from sharedModel.pendingInstallURLs one at a time.
    /// Each URL is dequeued before starting so concurrent calls self-cancel.
    /// All items in the pending queue come from the Updates tab so isUpdate=true.
    func drainInstallQueue() async {
        while true {
            guard !sharedModel.pendingInstallURLs.isEmpty else { return }
            let url = sharedModel.pendingInstallURLs.removeFirst()
            // All items from pendingInstallURLs come from Updates tab — always isUpdate=true
            await installFromUrl(urlStr: url.absoluteString, isUpdate: true)
        }
    }

    /// Drains the structured PendingInstall queue one entry at a time.
    /// Each entry carries its own isUpdate flag, appName, and iconURL so
    /// there is no shared-state race. The full flow is: download → wait for
    /// completion → switch to apps tab → install/sign.
    func drainPendingInstallQueue() async {
        // Only one drain loop at a time — subsequent calls exit immediately
        guard !isDrainingInstallQueue else { return }
        isDrainingInstallQueue = true
        defer { isDrainingInstallQueue = false }

        while true {
            guard !sharedModel.pendingInstallQueue.isEmpty else { return }
            let entry = sharedModel.pendingInstallQueue.removeFirst()
            if !entry.appName.isEmpty {
                downloadHelper._pendingLegacyName = entry.appName
            }
            if let icon = entry.iconURL {
                downloadHelper._pendingIconURL = icon
            }
            await installFromUrl(urlStr: entry.url.absoluteString, isUpdate: entry.isUpdate)
        }
    }

    func handleURL(url : URL) {
        if url.isFileURL {
            Task { await installFromUrl(urlStr: url.absoluteString) }
            return
        }
        
        if url.scheme == "sidestore" && UserDefaults.sideStoreExist() {
            UserDefaults.standard.setValue(url.absoluteString, forKey: "launchAppUrlScheme")
            LCUtils.openSideStore(delegate: self)
            return
        }
        
        if url.host == "open-web-page" || url.host == "open-url" {
            if let urlComponent = URLComponents(url: url, resolvingAgainstBaseURL: false), let queryItem = urlComponent.queryItems?.first {
                if queryItem.value?.isEmpty ?? true {
                    return
                }
                
                if let decodedData = Data(base64Encoded: queryItem.value ?? ""),
                   let decodedUrl = String(data: decodedData, encoding: .utf8) {
                    Task { await openWebView(urlString: decodedUrl) }
                }
            }
        } else if url.host == "livecontainer-launch" {
            if let components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                var bundleId : String? = nil
                var containerName : String? = nil
                var openURL : String? = nil
                var forceJIT: Bool? = nil
                for queryItem in components.queryItems ?? [] {
                    if queryItem.name == "bundle-name", let bundleId1 = queryItem.value {
                        bundleId = bundleId1
                    } else if queryItem.name == "container-folder-name", let containerName1 = queryItem.value {
                        containerName = containerName1
                    } else if queryItem.name == "open-url", let encodedOpenURL = queryItem.value,
                              let decodedData = Data(base64Encoded: encodedOpenURL) {
                        openURL = String(data: decodedData, encoding: .utf8)
                    } else if queryItem.name == "jit", let forceJIT1 = queryItem.value {
                        if forceJIT1 == "true" {
                            forceJIT = true
                        } else if forceJIT1 == "false" {
                            forceJIT = false
                        }
                    }
                }
                if let bundleId, bundleId != "ui"{
                    Task { await launchAppWithBundleId(bundleId: bundleId, container: containerName, openURL: openURL, forceJIT: forceJIT) }
                }
            }
        } else if url.host == "install" {
            if let components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                var installUrl : String? = nil
                for queryItem in components.queryItems ?? [] {
                    if queryItem.name == "url", let installUrl1 = queryItem.value {
                        installUrl = installUrl1
                    }
                }
                if let installUrl {
                    Task { await installFromUrl(urlStr: installUrl) }
                }
            }
        }
    }
}
