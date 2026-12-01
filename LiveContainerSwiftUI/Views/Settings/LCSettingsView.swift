//
//  LCSettingsView.swift
//  LiveContainerSwiftUI
//
//  Created by s s on 2024/8/21.
//

import Foundation
import SwiftUI
import UserNotifications

enum JITEnablerType : Int, CaseIterable, Identifiable, Sendable {
    var id: Int { rawValue }
    case SideJITServer = 0
    case StikJIT = 1
    case JITStreamerEBLegacy = 2
    case StikJITLC = 3
    case SideStore = 4
    case StosDebug = 5
    case StosDebugLC = 6

    var displayName: String {
        switch self {
        case .StikJIT: "StikDebug"
        case .StikJITLC: "StikDebug (Another LiveContainer/Multitask)"
        case .StosDebug: "StosDebug"
        case .StosDebugLC: "StosDebug (Another LiveContainer/Multitask)"
        case .SideStore: "SideStore"
        case .JITStreamerEBLegacy: "JitStreamer-EB (Relaunch)"
        case .SideJITServer: "SideJITServer/JITStreamer 2.0"
        }
    }
}

enum LCAppListInterfaceStyle : Int, CaseIterable, Identifiable {
    var id: Int { rawValue }
    case list = 0
    case grid = 1
    case compact = 2

    var displayName: String {
        switch self {
        case .list: "lc.settings.interface.list".loc
        case .grid: "lc.settings.interface.grid".loc
        case .compact: "lc.settings.interface.compact".loc
        }
    }
}

struct LCSettingsView: View {
    @State var errorShow = false
    @State var errorInfo = ""
    @State var successShow = false
    @State var successInfo = ""

    @State private var certificateDataFound: Bool

    @StateObject private var certificateImportAlert = YesNoHelper()
    @StateObject private var certificateImportFromBuiltInSideStoreAlert = YesNoHelper()
    @State private var devScreenActive = false
    @StateObject private var certificateRemoveAlert = YesNoHelper()
    @StateObject private var certificateImportFileAlert = AlertHelper<URL>()
    @StateObject private var certificateImportPasswordAlert = InputHelper()

    @AppStorage("LCSwitchAppWithoutAsking") var silentSwitchApp = false
    @AppStorage("LCOpenWebPageWithoutAsking") var silentOpenWebPage = false
    @AppStorage("LCDontSignApp", store: LCUtils.appGroupUserDefault) var dontSignApp = false
    @AppStorage("LCEditBeforeInstall", store: LCUtils.appGroupUserDefault) var editBeforeInstall = false
    @AppStorage("dynamicColors", store: LCUtils.appGroupUserDefault) var dynamicColors = true
    @AppStorage("darkModeIcon", store: LCUtils.appGroupUserDefault) var darkModeIcon = false
    @ObservedObject private var theme = LCTheme.shared

    @AppStorage("LCSideJITServerAddress", store: LCUtils.appGroupUserDefault) var sideJITServerAddress : String = ""
    @AppStorage("LCDeviceUDID", store: LCUtils.appGroupUserDefault) var deviceUDID: String = ""
    @AppStorage("LCJITEnablerType", store: LCUtils.appGroupUserDefault) var JITEnabler: JITEnablerType = .SideJITServer

    @State var store : Store

    @AppStorage("LCLoadTweaksToSelf") var injectToLCItelf = false
    @AppStorage("LCIgnoreJITOnLaunch") var ignoreJITOnLaunch = false
    @AppStorage("LCSelected32BitEmulator", store: LCUtils.appGroupUserDefault) var selected32BitEmulator : String = ""
    @AppStorage("LCKeepSelectedWhenQuit") var keepSelectedWhenQuit = false
    @AppStorage("LCWaitForDebugger") var waitForDebugger = false
    @AppStorage("LCSharePrivateDataWithLiveProcess") var sharePrivateDataWithLiveProcess = false
    @AppStorage("BKNoWatchdogs") var disableLiveProcessWatchdog = false
    @AppStorage("LCDebugLogEnabled", store: LCUtils.appGroupUserDefault) var debugLogEnabled = true

    @EnvironmentObject private var sharedModel : SharedModel
    @ObservedObject private var presetStore = LCProfilePresetStore.shared

    @State private var isViewAppeared = false

    let storeName = LCUtils.getStoreName()

    private var defaultProfileBadgeText: String {
        switch presetStore.globalDefaultMode {
        case .off: return "Off"
        case .randomCoherentPhone: return "Auto-Random"
        case .preset: return presetStore.selectedDefaultPreset?.name ?? "Preset"
        }
    }

    @ViewBuilder
    private var defaultProfileSection: some View {
        Section {
            NavigationLink {
                LCDefaultProfileSettingsView()
            } label: {
                HStack {
                    Text("Default Container Profile")
                    Spacer()
                    Text(defaultProfileBadgeText)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        } header: {
            Text("Privacy & Device Presets")
        } footer: {
            Text("Automatically apply a hardware preset or coherent randomized identity whenever new app containers are created.")
        }
    }

    init() {
        _certificateDataFound = State(initialValue: LCUtils.certificateData() != nil && LCSharedUtils.certificatePassword() != nil)
        _store = State(initialValue: LCUtils.store())
    }

    var body: some View {
        LCNavStack {
            Form {
                if sharedModel.multiLCStatus != 2 {
                    Section{
                        if !certificateDataFound {
                            Button {
                                Task{ await importCertificate() }
                            } label: {
                                Text("lc.settings.importCertificate".loc)
                            }
                        } else {
                            // SideStore/AltStore import option
                            Button {
                                Task{ await removeCertificate() }
                            } label: {
                                Text("lc.settings.removeCertificate".loc)
                            }
                        }
                        if store == .AltStore || store == .SideStore {
                            Button {
                                Task{ await importCertificateFromSideStore() }
                            } label: {
                                if certificateDataFound {
                                    Text("lc.settings.refreshCertificateFromStore %@".localizeWithFormat(storeName))
                                } else {
                                    Text("lc.settings.importCertificateFromStore %@".localizeWithFormat(storeName))
                                }
                            }
                            
                            // Manual certificate import option (always show)
                            Button {
                                Task{ await importCertificate() }
                            } label: {
                                Text("lc.settings.importCertificate".loc)
                            }
                            
                            // Remove certificate option (only if certificate exists)
                            if certificateDataFound {
                                Button {
                                    Task{ await removeCertificate() }
                                } label: {
                                    Text("lc.settings.removeCertificate".loc)
                                }
                                .foregroundColor(.red)
                            }
                        
                        }

                        NavigationLink {
                            LCJITLessDiagnoseView()
                        } label: {
                            Text("lc.settings.jitlessDiagnose".loc)
                        }

                    } header: {
                        Text("lc.settings.jitLess".loc)
                    } footer: {
                        Text("lc.settings.jitLessDesc".loc)
                    }
                }
                if (store != .Unknown && store != .ADP) || LCUtils.isAppGroupAltStoreLike() {
                    Section{
                        NavigationLink {
                            LCMultiLCManagementView()
                        } label: {
                            if sharedModel.multiLCStatus == 0 {
                                Text("lc.settings.multiLC".loc)
                            } else if sharedModel.multiLCStatus == 2 {
                                Text("lc.settings.multiLCIsSecond".loc)
                            }

                        }
                        .disabled(sharedModel.multiLCStatus == 2)

                        if(sharedModel.multiLCStatus == 2) {
                            NavigationLink {
                                LCJITLessDiagnoseView()
                            } label: {
                                Text("lc.settings.jitlessDiagnose".loc)
                            }
                        }
                    } footer: {
                        Text("lc.settings.multiLCDesc".loc)
                    }
                }
                
                if #available(iOS 16.1, *) {
                    Section {
                        NavigationLink {
                            LCMultitaskSettingView()
                        } label: {
                            Text("lc.appBanner.multitask".loc)
                        }
                    } footer: {
                        Text("lc.settings.multitaskDesc".loc)
                    }
                }
                
                Section {
                    if JITEnabler == .SideJITServer || JITEnabler == .JITStreamerEBLegacy {
                        HStack {
                            Text("lc.settings.JitAddress".loc)
                            Spacer()
                            TextField(JITEnabler == .SideJITServer ? "http://x.x.x.x:8080" : "http://[fd00::]:9172", text: $sideJITServerAddress)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                    if JITEnabler == .SideJITServer {
                        HStack {
                            Text("lc.settings.JitUDID".loc)
                            Spacer()
                            TextField("", text: $deviceUDID)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                    Picker(selection: $JITEnabler) {
                        ForEach(JITEnablerType.allCases) { enablerType in
                            Text(enablerType.displayName).tag(enablerType)
                        }
                    } label: {
                        Text("lc.settings.jitEnabler".loc)
                    }
                    
                    // DEBUGGER STATUS INDICATOR
                    HStack {
                        Text("Debugger Attached")
                        Spacer()
                        Circle()
                            .fill(isDebuggerAttached() ? Color.green : Color.red)
                            .frame(width: 12, height: 12)
                    }

                } header: {
                    Text("JIT")
                } footer: {
                    Text("lc.settings.JitDesc".loc)
                }
                
                Section {
                    Picker(selection: $selected32BitEmulator) {
                        ForEach(sharedModel.arm32EmuApps, id: \.self) { app in
                            Text("lc.common.none".loc).tag("")
                            Text(app.appInfo.displayName()).tag(app.appInfo.relativeBundlePath!)
                        }
                    } label: {
                        Text("lc.settings.selected32BitEmulator".loc)
                    }
                }
                
                Section{
                    Toggle(isOn: $dynamicColors) {
                        Text("lc.settings.dynamicColors".loc)
                    }
                    if #available(iOS 18.0, *) {
                        Toggle(isOn: $darkModeIcon) {
                            Text("lc.settings.darkModeIcon".loc)
                        }
                    }
                    // App layout
                    VStack(alignment: .leading, spacing: 10) {
                        Text("App Layout")
                            .font(.system(size: 15, weight: .semibold))
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 8)], alignment: .leading, spacing: 8) {
                            ForEach(LCAppLayoutMode.allCases) { mode in
                                Button {
                                    withAnimation { theme.appLayout = mode }
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: mode.systemImage)
                                        Text(mode.rawValue)
                                    }
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(theme.appLayout == mode ? Color.white : Color.primary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(theme.appLayout == mode ? theme.accent : Color(UIColor.secondarySystemFill))
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    Toggle(isOn: $theme.doubleTapStatusBarToExit) {
                        Text("lc.settings.interface.doubleTapStatusBarToExit".loc)
                    }
                } header: {
                    Text("lc.settings.interface".loc)
                } footer: {
                    Text("lc.settings.dynamicColors.desc".loc)
                }

                Section {
                    Toggle(isOn: $silentSwitchApp) {
                        Text("lc.settings.silentSwitchApp".loc)
                    }
                    Toggle(isOn: $silentOpenWebPage) {
                        Text("lc.settings.silentOpenWebPage".loc)
                    }
                } header: {
                    Text("lc.common.miscellaneous".loc)
                } footer: {
                    Text("lc.settings.silentSwitchAppDesc".loc)
                }

                Section {
                    Toggle(isOn: $dontSignApp) {
                        Text("lc.settings.dontSign".loc)
                    }
                } footer: {
                    Text("lc.settings.dontSignDesc".loc)
                }

                Section {
                    NavigationLink {
                        LCDataManagementView()
                    } label: {
                        Text("lc.settings.dataManagement".loc)
                    }
                }

                Section {
                    Toggle(isOn: $debugLogEnabled) {
                        Text("Debug Log")
                    }
                    NavigationLink {
                        LCDebugLogView()
                    } label: {
                        Text("View Debug Log")
                    }
                } footer: {
                    Text("On-device logs from the host app, guest app, and multitask process — readable and shareable without a Mac. Takes effect the next time each process launches.")
                }
                
                Section {
                    HStack {
                        Image("GitHub")
                        Button("LiveContainer/LiveContainer") {
                            openGitHub()
                        }
                    }
                    HStack {
                        Image("Twitter")
                        Button("khanhduytran0") {
                            openTwitter()
                        }
                    }
                Section {
                    Toggle(isOn: $editBeforeInstall) {
                        Text("lc.settings.editBeforeInstall".loc)
                    }
                } footer: {
                    Text("lc.settings.editBeforeInstallDesc".loc)
                }

                    HStack {
                        Image("GitHub")
                        Button("Huge_Black") {
                            openGitHub2()
                        }
                    }
                } header: {
                    Text("lc.settings.about".loc)
                }
                Section {
                    HStack {
                        Image("GitHub")
                        Button("M0d-4") {
                            openForkOwnerGitHub()
                        }
                    }
                    HStack {
                        Image("GitHub")
                        Button("M0d-4/AppNest") {
                            openForkedRepo()
                        }
                    }
                } header: {
                    Text("About Fork and the Fork's Owner")
                }

                Section {
                    Text(LCUtils.getVersionInfo())
                        .foregroundStyle(.gray)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .center)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 5) {
                            withAnimation { sharedModel.developerMode = true }
                        }
                }
                .listRowBackground(Color.clear)

                if sharedModel.developerMode {
                    Section {
                        NavigationLink(isActive: $devScreenActive) {
                            LCDeveloperSettingsView(
                                errorShow: $errorShow,
                                errorInfo: $errorInfo,
                                successShow: $successShow,
                                successInfo: $successInfo,
                                onExportCert: { export() },
                                onExportDyld: { exportDyld() },
                                onExportMainBundle: { exportMainBundle() },
                                onResetSymbolOffsets: { resetSymbolOffsets() },
                                onShowFLEX: { presentFLEXOverlay() },
                                onNukeSideStore: { Task { await nukeSideStore() } },
                                onHide: {
                                    devScreenActive = false
                                    withAnimation { sharedModel.developerMode = false }
                                }
                            )
                        } label: {
                            Text("lc.settings.dev.title".loc)
                        }
                    }
                }
            }
            .navigationTitle("lc.tabView.settings".loc)
            // While the developer screen is open it shows these alerts itself.
            .alert("lc.common.error".loc, isPresented: Binding(get: { errorShow && !devScreenActive }, set: { errorShow = $0 })){
            } message: {
                Text(errorInfo)
            }
            .alert("lc.common.success".loc, isPresented: Binding(get: { successShow && !devScreenActive }, set: { successShow = $0 })){
            } message: {
                Text(successInfo)
            }
            .alert("lc.settings.importCertificate".loc, isPresented: $certificateImportAlert.show) {
                Button {
                    certificateImportAlert.close(result: true)
                } label: {
                    Text("lc.common.ok".loc)
                }

                Button("lc.common.cancel".loc, role: .cancel) {
                    certificateImportAlert.close(result: false)
                }
            } message: {
                Text("lc.settings.importCertificateDesc".loc)
            }
            .alert("lc.settings.removeCertificate".loc, isPresented: $certificateRemoveAlert.show) {
                Button(role: .destructive) {
                    certificateRemoveAlert.close(result: true)
                } label: {
                    Text("lc.common.ok".loc)
                }

                Button("lc.common.cancel".loc, role: .cancel) {
                    certificateRemoveAlert.close(result: false)
                }
            } message: {
                Text("lc.settings.removeCertificateDesc".loc)
            }
            .alert("lc.settings.importCertFromBuiltinSideStore".loc, isPresented: $certificateImportFromBuiltInSideStoreAlert.show) {
                Button {
                    certificateImportFromBuiltInSideStoreAlert.close(result: true)
                } label: {
                    Text("lc.common.ok".loc)
                }
                Button("lc.common.cancel".loc, role: .cancel) {
                    certificateImportFromBuiltInSideStoreAlert.close(result: false)
                }
            } message: {
                Text("lc.settings.importCertFromBuiltinSideStoreDesc".loc)
            }
            .betterFileImporter(isPresented: $certificateImportFileAlert.show, types: [.p12], multiple: false, callback: { fileUrls in
                certificateImportFileAlert.close(result: fileUrls[0])
            }, onDismiss: {
                certificateImportFileAlert.close(result: nil)
            })
            .textFieldAlert(
                isPresented: $certificateImportPasswordAlert.show,
                title: "lc.settings.importCertificateInputPassword".loc,
                text: $certificateImportPasswordAlert.initVal,
                placeholder: "",
                action: { newText in
                    certificateImportPasswordAlert.close(result: newText)
                },
                actionCancel: {_ in
                    certificateImportPasswordAlert.close(result: nil)
                    certificateImportPasswordAlert.show = false
                }
            )
        }
        .onAppear() {
            if !isViewAppeared {
                guard sharedModel.selectedTab == .settings, let link = sharedModel.deepLink else { return }
                sharedModel.deepLink = nil
                handleURL(url: link)
                isViewAppeared = true
            }
        }
        .onChange(of: sharedModel.deepLink) { link in
            guard sharedModel.selectedTab == .settings, let link else { return }
            sharedModel.deepLink = nil
            handleURL(url: link)
        }
    }

    func openGitHub() {
        UIApplication.shared.open(URL(string: "https://github.com/LiveContainer/LiveContainer")!)
    }

    func openGitHub2() {
        UIApplication.shared.open(URL(string: "https://github.com/hugeBlack")!)
    }

    func openTwitter() {
        UIApplication.shared.open(URL(string: "https://twitter.com/khanhduytran0")!)
    }

    func openForkOwnerGitHub() {
        UIApplication.shared.open(URL(string: "https://github.com/M0d-4")!)
    }

    func openForkedRepo() {
        UIApplication.shared.open(URL(string: "https://github.com/M0d-4/AppNest")!)
    }

    func isDebuggerAttached() -> Bool {
        // Method 1: Check P_TRACED flag (works for lldb, etc)
        var info = kinfo_proc()
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        var size = MemoryLayout<kinfo_proc>.stride

        let result = sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0)

        if result == 0 && (info.kp_proc.p_flag & P_TRACED) != 0 {
            return true
        }

        // Method 2: Check for JIT-enabled memory (works for StikDebug)
        // If we can allocate executable memory, JIT is enabled
        let testSize = 1024
        let ptr = mmap(nil, testSize, PROT_READ | PROT_WRITE | PROT_EXEC, 
                      MAP_PRIVATE | MAP_ANONYMOUS | MAP_JIT, -1, 0)

        if ptr != MAP_FAILED {
            munmap(ptr, testSize)
            return true
        }

        return false
    }

    
    /// Where the exports end up: the LiveContainer folder in the Files app.
    private func devSuccess(_ text: String) { successInfo = text; successShow = true }
    private func devError(_ text: String) { errorInfo = text; errorShow = true }
    
    private func devCopy(_ source: URL, as name: String, into dir: URL) throws {
        let fm = FileManager.default
        let dest = dir.appendingPathComponent(name)
        // copyItem throws if the destination exists, which made every second press do nothing.
        if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
        try fm.copyItem(at: source, to: dest)
    }
    
    func export() {
        let fm = FileManager.default
        guard let documentsURL = fm.urls(for: .documentDirectory, in: .userDomainMask).first else {
            devError("Documents folder not found.")
            return
        }
        var done: [String] = []
        var failed: [String] = []
        
        if let embeddedURL = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision") {
            do { try devCopy(embeddedURL, as: "embedded.mobileprovision", into: documentsURL); done.append("embedded.mobileprovision") }
            catch { failed.append("embedded.mobileprovision: \(error.localizedDescription)") }
        } else {
            failed.append("embedded.mobileprovision: not found in the app bundle")
        }
        
        if let certData = LCUtils.certificateData() {
            do { try certData.write(to: documentsURL.appendingPathComponent("cert.p12")); done.append("cert.p12") }
            catch { failed.append("cert.p12: \(error.localizedDescription)") }
        } else {
            failed.append("cert.p12: no certificate imported")
        }

        if let certPassword = LCSharedUtils.certificatePassword() {
            do { try certPassword.write(to: documentsURL.appendingPathComponent("pass.txt"), atomically: true, encoding: .utf8); done.append("pass.txt") }
            catch { failed.append("pass.txt: \(error.localizedDescription)") }
        } else {
            failed.append("pass.txt: no certificate password stored")
        }
        
        if done.isEmpty {
            devError(failed.joined(separator: "\n"))
        } else {
            var text = "Exported to the LiveContainer folder in Files:\n• " + done.joined(separator: "\n• ")
            if !failed.isEmpty { text += "\n\nSkipped:\n• " + failed.joined(separator: "\n• ") }
            devSuccess(text)
        }
    }

    func exportMainBundle() {
        let url = Bundle.main.bundleURL
        guard let documentsURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            devError("Documents folder not found.")
            return
        }
        do {
            try devCopy(url, as: url.lastPathComponent, into: documentsURL)
            devSuccess("Exported \(url.lastPathComponent) to the LiveContainer folder in Files.")
        } catch {
            devError(error.localizedDescription)
        }
    }

    func resetSymbolOffsets() {
        LCUtils.appGroupUserDefault.removeObject(forKey: "symbolOffsetCache")
        devSuccess("Symbol offset cache cleared. It is rebuilt the next time an app launches.")
    }

    func presentFLEXOverlay() {
        guard let flexClass = NSClassFromString("FLEXManager") as? NSObject.Type,
              let manager = flexClass.perform(NSSelectorFromString("sharedManager"))?.takeUnretainedValue() as? NSObject else {
            devError("FLEX is not included in this build.")
            return
        }
        manager.perform(NSSelectorFromString("showExplorer"))
    }

    func importCertificate() async {
        guard let doImport = await certificateImportAlert.open(), doImport else {
            return
        }
        guard let certificateURL = await certificateImportFileAlert.open() else {
            return
        }
        guard let certificatePassword = await certificateImportPasswordAlert.open() else {
            return
        }
        let certificateData : Data
        do {
            certificateData = try Data(contentsOf: certificateURL)
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
            return
        }

        guard let _ = LCUtils.getCertTeamId(withKeyData: certificateData, password: certificatePassword) else {
            errorInfo = "lc.settings.invalidCertError".loc
            errorShow = true
            return
        }

        LCSharedUtils.saveCertificateData(certificateData, password: certificatePassword)
        certificateDataFound = true

        UserDefaults.standard.set(LCSharedUtils.appGroupID(), forKey: "LCAppGroupID")
    }

    func importCertificateFromSideStore() async {
        if UserDefaults.sideStoreExist() {
            if let ans = await certificateImportFromBuiltInSideStoreAlert.open(), ans {
                let query: [String: Any] = [
                    kSecClass as String: kSecClassGenericPassword,
                    kSecAttrAccount as String: "signingCertificate",
                    kSecReturnData as String: true,
                    kSecMatchLimit as String: kSecMatchLimitOne,
                    kSecAttrService as String: "com.kdt.livecontainer",
                    kSecAttrSynchronizable as String: kSecAttrSynchronizableAny
                ]

                var item: CFTypeRef?
                let status = SecItemCopyMatching(query as CFDictionary, &item)

                guard status == errSecSuccess else {
                    if status == errSecItemNotFound {
                        errorInfo = "lc.settings.importCertFromBuiltinSideStore.certNotFounndErr".loc
                        errorShow = true
                    } else {
                        errorInfo = "Keychain read error: \(status)"
                        errorShow = true
                    }
                    return
                }

                guard let data = item as? Data else {
                    errorInfo = "Failed to decode certificate data"
                    errorShow = true
                    return
                }

                let passwordQuery: [String: Any] = [
                    kSecClass as String: kSecClassGenericPassword,
                    kSecAttrAccount as String: "signingCertificatePassword",
                    kSecReturnData as String: true,
                    kSecMatchLimit as String: kSecMatchLimitOne,
                    kSecAttrService as String: "com.kdt.livecontainer",
                    kSecAttrSynchronizable as String: kSecAttrSynchronizableAny
                ]
                
                var passwordItem: CFTypeRef?
                let passwordStatus = SecItemCopyMatching(passwordQuery as CFDictionary, &passwordItem)
                var password = ""
                if passwordStatus == errSecSuccess,
                   let passwordData = passwordItem as? Data,
                   let pwd = String(data: passwordData, encoding: .utf8) {
                    password = pwd
                }

                onSideStoreCertificateCallback(certificateData: data, password: password)

                return
            }
        }

        let storeScheme : String
        if store == .AltStore {
            storeScheme = "altstore-classic"
        } else {
            storeScheme = "sidestore"
        }

        guard let url = URL(string: "\(storeScheme.lowercased())://certificate?callback_template=livecontainer%3A%2F%2Fcertificate%3Fcert%3D%24%28BASE64_CERT%29%26password%3D%24%28PASSWORD%29") else {
            errorInfo = "Failed to initialize certificate import URL."
            errorShow = true
            return
        }
        await UIApplication.shared.open(url)
    }
    func onSideStoreCertificateCallback(certificateData: Data, password: String) {
        LCSharedUtils.saveCertificateData(certificateData, password: password)
        certificateDataFound = true
    }

    func removeCertificate() async {
        guard let doRemove = await certificateRemoveAlert.open(), doRemove else {
            return
        }

        LCSharedUtils.clearCertificateData()
        certificateDataFound = false

        UserDefaults.standard.set(nil, forKey: "LCAppGroupID")
    }

    /// Called after the developer screen has asked for confirmation itself
    /// (the old confirmation alert lived on this form and never appeared over the pushed screen).
    func nukeSideStore() async {
        do {
            let fm = FileManager.default
            let sidestoreAppGroupURL = LCPath.lcGroupDocPath.deletingLastPathComponent()
            var removed: [String] = []
            for name in ["Database", "Apps"] {
                let target = sidestoreAppGroupURL.appendingPathComponent(name)
                if fm.fileExists(atPath: target.path) {
                    try fm.removeItem(at: target)
                    removed.append(name)
                }
            }
            devSuccess(removed.isEmpty ? "Nothing to remove: no SideStore data found." : "Removed SideStore data: " + removed.joined(separator: ", "))
        } catch {
            devError(error.localizedDescription)
        }
    }

    func exportDyld() {
        let url = URL(fileURLWithPath: "/usr/lib/dyld")
        guard let documentsURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            devError("Documents folder not found.")
            return
        }
        do {
            try devCopy(url, as: url.lastPathComponent, into: documentsURL)
            devSuccess("Exported dyld to the LiveContainer folder in Files.")
        } catch {
            devError(error.localizedDescription)
        }
    }

    func handleURL(url: URL) {
        if url.host == "certificate" {
            if let components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                let queryItems = components.queryItems?.reduce(into: [String: String]()) { $0[$1.name.lowercased()] = $1.value } ?? [:]
                guard let encodedCert = queryItems["cert"]?.removingPercentEncoding,
                      let password = queryItems["password"],
                      let certData = Data(base64Encoded: encodedCert)
                else { return }

                onSideStoreCertificateCallback(certificateData: certData, password: password)

            }
        }
    }
}
