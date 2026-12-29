//
//  Shared.swift
//  LiveContainerSwiftUI
//
//  Created by s s on 2024/8/22.
//

import SwiftUI
import UniformTypeIdentifiers
import SafariServices
import Security
import Combine

struct LCPath {
    public static let docPath = {
        let fm = FileManager()
        return fm.urls(for: .documentDirectory, in: .userDomainMask).last!
    }()
    public static let bundlePath = docPath.appendingPathComponent("Applications")
    public static let dataPath = docPath.appendingPathComponent("Data/Application")
    public static let appGroupPath = docPath.appendingPathComponent("Data/AppGroup")
    public static let tweakPath = docPath.appendingPathComponent("Tweaks")
    
    public static let lcGroupDocPath = {
        let fm = FileManager()
        // it seems that Apple don't want to create one for us, so we just borrow our Store's
        if let appGroupPathUrl = LCSharedUtils.appGroupPath() {
            return appGroupPathUrl.appendingPathComponent("LiveContainer")
        } else if let appGroupPathUrl =
                    FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.SideStore.SideStore") {
            return appGroupPathUrl.appendingPathComponent("LiveContainer")
        } else {
            return docPath
        }
    }()
    public static let lcGroupBundlePath = lcGroupDocPath.appendingPathComponent("Applications")
    public static let lcGroupDataPath = lcGroupDocPath.appendingPathComponent("Data/Application")
    public static let lcGroupAppGroupPath = lcGroupDocPath.appendingPathComponent("Data/AppGroup")
    public static let lcGroupTweakPath = lcGroupDocPath.appendingPathComponent("Tweaks")

    @discardableResult
    static func reconcileBackupPolicy() -> Bool {
        let policy = LCBackupPolicyManager.policy(from: LCUtils.appGroupUserDefault)
        return LCBackupPolicyManager.applyPolicy(
            policy,
            homeURL: docPath.deletingLastPathComponent(),
            appGroupURL: LCSharedUtils.appGroupPath()
        )
    }
    
    public static func ensureAppGroupPaths() throws {
        defer { reconcileBackupPolicy() }
        let fm = FileManager()
        if !fm.fileExists(atPath: LCPath.lcGroupBundlePath.path) {
            try fm.createDirectory(at: LCPath.lcGroupBundlePath, withIntermediateDirectories: true)
        }
        if !fm.fileExists(atPath: LCPath.lcGroupDataPath.path) {
            try fm.createDirectory(at: LCPath.lcGroupDataPath, withIntermediateDirectories: true)
        }
        if !fm.fileExists(atPath: LCPath.lcGroupTweakPath.path) {
            try fm.createDirectory(at: LCPath.lcGroupTweakPath, withIntermediateDirectories: true)
        }
    }
}

class SharedModel: ObservableObject {
    static let guestURLSchemesKey = "LCGuestURLSchemes"
    static let guestURLLaunchMapKey = "LCGuestURLLaunchMap"
    static let guestBundleLaunchMapKey = "LCGuestBundleLaunchMap"
    static let guestDirectLaunchMapKey = "LCGuestDirectLaunchMap"

    @Published var selectedTab: LCTabIdentifier = .apps {
        didSet {
            guard selectedTab != oldValue else { return }
            tabLayout.reveal(selectedTab.rawValue)
            NotificationCenter.default.post(name: .LCUITabSelectionDidChange, object: selectedTab.rawValue)
        }
    }
    @Published var tabLayout = LCTabLayout()
    @Published var tabBadges: [String: String] = [:]
    @Published var deepLink: URL?
    
    @Published var isHiddenAppUnlocked = false
    @Published var developerMode = false
    // 0 = current liveContainer is the primary one,
    // 2 = current liveContainer is not the primary one
    @Published var multiLCStatus = 0
    @Published var isJITModalOpen = false
    
    @Published var enableMultipleWindow = false

    @Published var appDataFolderNames: [String] = []
    @Published var tweakFolderNames: [String] = []
    
    @Published var apps : [LCAppModel] = []
    @Published var arm32EmuApps : [LCAppModel] = []
    @Published var hiddenApps : [LCAppModel] = []
    
    @Published var pidCallback : ((NSNumber, Error?) -> Void)? = nil
    @Published var isMultiSelectMode = false
    @Published var isInAppSettings = false

    /// Shared across all views — loads once, refreshes on demand.
    @MainActor let sourcesViewModel = AltStoreSourcesViewModel()

    /// URLs queued for sequential installation by LCAppListView.
    /// Push URLs here from anywhere; LCAppListView drains them one-by-one.
    @Published var pendingInstallURLs: [URL] = []

    /// Structured install queue — carries isUpdate flag alongside each URL.
    /// LCAppListView observes this and drains it, processing each entry fully
    /// (download → wait → switch tab → install) before moving to the next.
    struct PendingInstall {
        let url: URL
        let isUpdate: Bool
        let appName: String
        let iconURL: URL?
    }
    @Published var pendingInstallQueue: [PendingInstall] = []

    /// Shared download helper — observed by both LCAppListView and LCUpdatesView.
    let downloadHelper = DownloadHelper()
    private var downloadHelperCancellable: AnyCancellable?
    private var sourcesViewModelCancellable: AnyCancellable?
    private var appListCancellable: AnyCancellable?

    
    static let isPhone: Bool = {
        // Deliberately UIDevice.model rather than userInterfaceIdiom: this is a
        // `static let`, cached for the whole process's life on first access.
        UIDevice.current.model.hasPrefix("iPhone")
    }()
    
    static let isLiquidGlassEnabled: Bool = {
        if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern:-2), "_UISolariumEnabled") {
            return unsafeBitCast(symbol, to: (@convention(c) () -> Bool).self)()
        }
        return false
    }()
    
    var mainWindowOpened = false
    
    public static let keychainAccessGroupCount = 128
    
    func updateMultiLCStatus() {
        if LCUtils.appUrlScheme()?.lowercased() != "livecontainer" {
            multiLCStatus = 2
        } else {
            multiLCStatus = 0
        }
    }
    
    init() {
        updateMultiLCStatus()
        // Forward any change from downloadHelper so views observing SharedModel
        // re-render when isDownloading / appName / progress etc. change.
        downloadHelperCancellable = downloadHelper.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
        // Also forward sourcesViewModel changes so LCUpdatesView re-renders
        // when sources or isRefreshingAll change.
        // one notification for a move between the two lists
        appListCancellable = Publishers.Merge($apps, $hiddenApps)
            .debounce(for: .milliseconds(50), scheduler: DispatchQueue.main)
            .sink { _ in NotificationCenter.default.post(name: .LCUIAppListDidChange, object: nil) }
        sourcesViewModelCancellable = sourcesViewModel.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
    }

    // Duplicate installs can share data folders.
    func dataFolderNames(usedByAppsOtherThan removed: Set<LCAppModel>) -> Set<String> {
        var names = Set<String>()
        for app in apps + hiddenApps where !removed.contains(app) {
            names.formUnion(app.appInfo.containers.map(\.folderName))
            if let dataUUID = app.appInfo.dataUUID {
                names.insert(dataUUID)
            }
        }
        return names
    }

    func syncSharedGuestURLIndex() {
        guard multiLCStatus != 2 else {
            return
        }

        let sharedDefaults = UserDefaults.lcShared() ?? .standard
        var launchMap = [String: String]()
        var bundleLaunchMap = [String: String]()
        var directLaunchMap = [String: String]()
        var schemes = Set<String>()

        for app in apps {
            guard let bundleName = app.appInfo.relativeBundlePath else {
                continue
            }

            if !app.appInfo.isHidden && !app.appInfo.isLocked && !app.appInfo.isJITNeeded {
                directLaunchMap[bundleName] = app.appInfo.dataUUID ?? ""
            }

            if let bundleIdentifier = app.appInfo.bundleIdentifier(), !bundleIdentifier.isEmpty {
                bundleLaunchMap[bundleIdentifier] = bundleName
            }

            guard let rawSchemes = app.appInfo.urlSchemes() as? [String] else {
                continue
            }

            for rawScheme in rawSchemes {
                let normalizedScheme = rawScheme.lowercased()
                guard !normalizedScheme.isEmpty else {
                    continue
                }
                schemes.insert(normalizedScheme)
                if launchMap[normalizedScheme] == nil {
                    launchMap[normalizedScheme] = bundleName
                }
            }
        }

        sharedDefaults.set(Array(schemes).sorted(), forKey: Self.guestURLSchemesKey)
        sharedDefaults.set(launchMap, forKey: Self.guestURLLaunchMapKey)
        sharedDefaults.set(bundleLaunchMap, forKey: Self.guestBundleLaunchMapKey)
        sharedDefaults.set(directLaunchMap, forKey: Self.guestDirectLaunchMapKey)
    }

}

class DataManager {
    static let shared = DataManager()
    let model = SharedModel()
}

extension LCUITweakHelper: LCUITabSelection {
    public static var selectedTab: String {
        DataManager.shared.model.selectedTab.rawValue
    }

    @discardableResult
    public static func setBadge(_ text: String?, forTab tag: String) -> Bool {
        let model = DataManager.shared.model
        guard model.tabs.contains(where: { $0.id == tag }) else { return false }
        if model.tabBadges[tag] != text {
            model.tabBadges[tag] = text
        }
        return true
    }

    @discardableResult
    public static func selectTab(_ tag: String) -> Bool {
        let model = DataManager.shared.model
        guard model.visibleTabs.contains(where: { $0.id == tag }) else { return false }
        model.selectedTab = LCTabIdentifier(rawValue: tag)
        return true
    }
}

class AlertHelper<T> : ObservableObject {
    @Published var show = false
    private var result : T?
    private var c : UnsafeContinuation<Void, Never>? = nil
    
    func open() async -> T? {
        await withUnsafeContinuation { c in
            self.c = c
            Task { await MainActor.run {
                self.show = true
            }}
        }
        return self.result
    }
    
    func close(result: T?) {
        if let c {
            self.result = result
            c.resume()
            self.c = nil
        }
        DispatchQueue.main.async {
            self.show = false
        }

    }
}

typealias YesNoHelper = AlertHelper<Bool>

class InputHelper : AlertHelper<String> {
    @Published var initVal = ""
    
    func open(initVal: String) async -> String? {
        self.initVal = initVal
        return await super.open()
    }
    
    override func open() async -> String? {
        self.initVal = ""
        return await super.open()
    }
}

extension String: @retroactive Error {}
extension String: @retroactive LocalizedError {
    public var errorDescription: String? { return self }
        
    private static var enBundle : Bundle? = {
        let language = "en"
        let path = Bundle.main.path(forResource:language, ofType: "lproj")
        let bundle = Bundle(path: path!)
        return bundle
    }()
    
    var loc: String {
        let message = NSLocalizedString(self, comment: "")
        if message != self {
            return message
        }

        if let forcedString = String.enBundle?.localizedString(forKey: self, value: nil, table: nil){
            return forcedString
        }else {
            return self
        }
    }
    
    func localizeWithFormat(_ arguments: CVarArg...) -> String{
        String.localizedStringWithFormat(self.loc, arguments)
    }
    
    func sanitizeNonACSII() -> String  {
        filter { $0.isASCII }
    }
}

extension UTType {
    static let ipa = UTType(filenameExtension: "ipa")!
    static let tipa = UTType(filenameExtension: "tipa")!
    static let dylib = UTType(filenameExtension: "dylib")!
    static let deb = UTType(filenameExtension: "deb")!
    static let zipArchive = UTType(filenameExtension: "zip")!
    static let lcFramework = UTType(filenameExtension: "framework", conformingTo: .package)!
    static let p12 = UTType(filenameExtension: "p12")!
}

extension Color {
    func readableTextColor() -> Color {
        let color = Color(.systemBackground)
        let percentage = 0.5
        
        // https://stackoverflow.com/a/78649412
        let components1 = UIColor(self).cgColor.components!
        var bgR: CGFloat = 0, bgG: CGFloat = 0, bgB: CGFloat = 0, bgA: CGFloat = 0
        UIColor(color).getRed(&bgR, green: &bgG, blue: &bgB, alpha: &bgA)
        var red = (1.0 - percentage) * components1[0] + percentage * bgR
        var green = (1.0 - percentage) * components1[1] + percentage * bgG
        var blue = (1.0 - percentage) * components1[2] + percentage * bgB
        //var alpha = (1.0 - percentage) * components1[3] + percentage * bgA
        //UIColor(mix(with: Color(.systemBackground), by: 0.5)).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        
        let brightness = (0.2126*red + 0.7152*green + 0.0722*blue);
        let brightnessOffset = brightness < 0.5 ? 0.4 : -0.4
        red = min(Double(red) + brightnessOffset, 1.0)
        green = min(Double(green) + brightnessOffset, 1.0)
        blue = min(Double(blue) + brightnessOffset, 1.0)
        return Color(red: red, green: green, blue: blue)
    }
}

struct ImageDocument: FileDocument {
    var data: Data
    
    static var readableContentTypes: [UTType] {
        [UTType.image] // Specify that the document supports image files
    }
    
    // Initialize with data
    init(uiImage: UIImage) {
        self.data = uiImage.pngData()!
    }
    
    // Function to read the data from the file
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
    }
    
    // Write data to the file
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        return FileWrapper(regularFileWithContents: data)
    }
}


struct SiteAssociationDetailItem : Codable {
    var appID: String?
    var appIDs: [String]?
    
    func getBundleIds() -> [String] {
        var ans: [String] = []
        if let appID {
            ans.append(bundleIdentifier(from: appID))
        }
        if let appIDs {
            ans.append(contentsOf: appIDs.map { bundleIdentifier(from: $0) })
        }
        return ans.filter { !$0.isEmpty }
    }

    private func bundleIdentifier(from appID: String) -> String {
        guard let separator = appID.firstIndex(of: ".") else {
            return ""
        }
        return String(appID[appID.index(after: separator)...])
    }
}

struct AppLinks : Codable {
    var details : [SiteAssociationDetailItem]?
}

struct SiteAssociation : Codable {
    var applinks: AppLinks?
}


struct JITStreamerEBLaunchAppResponse : Codable {
    let ok: Bool
    let launching: Bool
    let position: Int?
    let error: String?
}

struct JITStreamerEBStatusResponse : Codable {
    let ok: Bool
    let done: Bool
    let position: Int?
    let error: String?
}

struct JITStreamerEBMountResponse : Codable {
    let ok: Bool
    let mounting: Bool
    let error: String?
}



extension NSNotification {
    static let InstallAppNotification = Notification.Name.init("InstallAppNotification")
}

public struct LCTabIdentifier: Hashable, RawRepresentable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let sources = LCTabIdentifier(rawValue: "sources")
    public static let apps = LCTabIdentifier(rawValue: "apps")
    public static let tweaks = LCTabIdentifier(rawValue: "tweaks")
    public static let settings = LCTabIdentifier(rawValue: "settings")
    public static let search = LCTabIdentifier(rawValue: "search")
    public static let updates = LCTabIdentifier(rawValue: "updates")
}


enum BatchMoveError: LocalizedError {
    case emptySource(URL)
    case sourceDoesNotExist(URL)
    case sourceIsNotReachable(URL, underlying: Error)
    case sourceParentIsNotWritable(URL)
    case destinationAlreadyExists(URL)
    case destinationParentDoesNotExist(URL)
    case destinationParentIsNotDirectory(URL)
    case destinationParentIsNotWritable(URL)
    case duplicateSource(URL)
    case duplicateDestination(URL)
    case sourceEqualsDestination(URL)
    case moveWouldPlaceDirectoryInsideItself(source: URL, destination: URL)
    case moveFailed(source: URL, destination: URL, underlying: Error)

    var errorDescription: String? {
        switch self {
        case .emptySource(let url):
            return "Source URL is invalid: \(url)"
        case .sourceDoesNotExist(let url):
            return "Source does not exist: \(url.path)"
        case .sourceIsNotReachable(let url, let error):
            return "Source is not reachable: \(url.path). \(error)"
        case .sourceParentIsNotWritable(let url):
            return "Source parent is not writable: : \(url.path)"
        case .destinationAlreadyExists(let url):
            return "Destination already exists: \(url.path). Delete or rename this file/folder to continue."
        case .destinationParentDoesNotExist(let url):
            return "Destination parent directory does not exist: \(url.path)"
        case .destinationParentIsNotDirectory(let url):
            return "Destination parent is not a directory: \(url.path)"
        case .destinationParentIsNotWritable(let url):
            return "Destination parent is not writable: \(url.path)"
        case .duplicateSource(let url):
            return "Duplicate source URL in move list: \(url.path)"
        case .duplicateDestination(let url):
            return "Duplicate destination URL in move list: \(url.path)"
        case .sourceEqualsDestination(let url):
            return "Source and destination are the same: \(url.path)"
        case .moveWouldPlaceDirectoryInsideItself(let source, let destination):
            return "Cannot move directory \(source.path) inside itself at \(destination.path)"
        case .moveFailed(let source, let destination, let error):
            return "Failed to move \(source.path) to \(destination.path). \(error)"
        }
    }

}
