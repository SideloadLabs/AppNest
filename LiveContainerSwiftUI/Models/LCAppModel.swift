import Foundation
import CoreLocation
import SwiftUI
import UIKit

@MainActor
protocol LCAppModelDelegate {
    func closeNavigationView()
    func changeAppVisibility(app : LCAppModel)
    func appLaunchAvailabilityDidChange()
    func jitLaunch(appName: String, classicMode: UInt) async
    func jitLaunch(withScript script: String, appName: String, classicMode: UInt) async
    func jitLaunch(withPID pid: Int, withScript script: String?, appName: String) async
    func showRunWhenMultitaskAlert() async -> Bool?
}

class LCAppModel: ObservableObject, Hashable, @unchecked Sendable {
    
    @Published var appInfo : LCAppInfo
    
    @Published var isAppRunning = false
    @Published var isSigningInProgress = false
    @Published var signProgress = 0.0
    private var observer : NSKeyValueObservation?
    
    @Published var uiIsJITNeeded : Bool {
        didSet {
            appInfo.isJITNeeded = uiIsJITNeeded
        }
    }
    @Published var uiHelperProcessesSupport: Bool {
        didSet {
            appInfo.helperProcessesSupport = uiHelperProcessesSupport
        }
    }
    @Published var uiClassicMode : Bool {
        didSet {
            appInfo.classicMode = uiClassicMode
        }
    }
    @Published var uiIsHidden : Bool
    @Published var uiIsLocked : Bool
    @Published var uiIsShared : Bool
    @Published var uiDefaultDataFolder : String? {
        didSet {
            appInfo.dataUUID = uiDefaultDataFolder
            delegate?.appLaunchAvailabilityDidChange()
        }
    }
    @Published var uiContainers : [LCContainer]
    @Published var uiSelectedContainer : LCContainer?
    @Published var uiAddonSettingsContainerFolderName : String
    @Published var uiIs32bit : Bool
    @Published var uiIs32bitEmulator : Bool
    @Published var uiTweakFolder : String? {
        didSet {
            appInfo.tweakFolder = uiTweakFolder
        }
    }
    @Published var uiDoSymlinkInbox : Bool {
        didSet {
            appInfo.doSymlinkInbox = uiDoSymlinkInbox
        }
    }
    @Published var uiIgnoreUpdates : Bool {
        didSet {
            appInfo.ignoreUpdates = uiIgnoreUpdates
        }
    }
    @Published var uiUseLCBundleId : Bool {
        didSet {
            appInfo.doUseLCBundleId = uiUseLCBundleId
        }
    }

    @Published var uiFixFilePickerNew : Bool {
        didSet {
            appInfo.fixFilePickerNew = uiFixFilePickerNew
        }
    }
    @Published var uiFixLocalNotification : Bool {
        didSet {
            appInfo.fixLocalNotification = uiFixLocalNotification
        }
    }
    @Published var uiFixBackgroundTaskIdentifiers : Bool {
        didSet {
            appInfo.fixBackgroundTaskIdentifiers = uiFixBackgroundTaskIdentifiers
        }
    }

    @Published var uiEnableBackgroundKeepAlive : Bool {
        didSet {
            appInfo.enableBackgroundKeepAlive = uiEnableBackgroundKeepAlive
        }
    }
    @Published var uiHideLiveContainer : Bool {
        didSet {
            appInfo.hideLiveContainer = uiHideLiveContainer
        }
    }
    @Published var uiTweakLoaderInjectFailed : Bool
    @Published var uiDontInjectTweakLoader : Bool {
        didSet {
            appInfo.dontInjectTweakLoader = uiDontInjectTweakLoader
        }
    }
    @Published var uiDontLoadTweakLoader : Bool {
        didSet {
            appInfo.dontLoadTweakLoader = uiDontLoadTweakLoader
        }
    }
    @Published var uiOrientationLock : LCOrientationLock {
        didSet {
            appInfo.orientationLock = uiOrientationLock
        }
    }
    @Published var uiForceLandscapeMode: Bool {
        didSet {
            appInfo.forceLandscapeMode = uiForceLandscapeMode
        }
    }
    @Published var uiSelectedLanguage : String {
        didSet {
            appInfo.selectedLanguage = uiSelectedLanguage
        }
    }
    
    @Published var uiDontSign : Bool {
        didSet {
            appInfo.dontSign = uiDontSign
        }
    }
    
    @Published var jitLaunchScriptJs: String? {
        didSet {
            appInfo.jitLaunchScriptJs = jitLaunchScriptJs
        }
    }
    
    @Published var uiSelected32BitEmulator : String {
        didSet {
            appInfo.selected32BitEmulator = uiSelected32BitEmulator
        }
    }
    
    @Published var uiSpoofSDKVersion : Bool {
        didSet {
            appInfo.spoofSDKVersion = uiSpoofSDKVersion
        }
    }
    
    @Published var uiRemark : String {
        didSet {
            appInfo.remark = uiRemark
        }
    }
    
    @Published var uiCustomDisplayName : String {
        didSet {
            appInfo.customDisplayName = uiCustomDisplayName
        }
    }
    
    @Published var uiCustomIconName : String? {
        didSet {
            appInfo.customIconName = uiCustomIconName
            iconRevision += 1
        }
    }
    
    @Published var uiCustomColor : Color? {
        didSet {
            let newColor: UIColor? = uiCustomColor.map { UIColor($0) }
            appInfo.customColor = newColor
        }
    }
    
    // Separate from uiCustomIconName because swapping one custom image for
    // another leaves the name unchanged but must still refresh views.
    @Published private(set) var iconRevision = 0
    

    @Published var uiAutoCleanCacheOnLaunch: Bool {
        didSet {
            appInfo.autoCleanCacheOnLaunch = uiAutoCleanCacheOnLaunch
        }
    }
    
    @Published var uiIsMultitaskModeSpecificed : MultitaskSpecified {
        didSet {
            appInfo.multitaskSpecified = uiIsMultitaskModeSpecificed;
        }
    }

    public var shouldLaunchInMultitaskMode : Bool {
        get {
            if #available(iOS 16.0, *) {
                return uiIsMultitaskModeSpecificed == .yes ||
                (uiIsMultitaskModeSpecificed == .default && UserDefaults.standard.bool(forKey: "LCLaunchInMultitaskMode"))
            } else {
                return false
            }
        }
    }

    public var bundleIdentifier: String {
        get {
            return appInfo.bundleIdentifier() ?? "?"
        }
    }

    public var version: String {
        get {
            return appInfo.version() ?? "?"
        }
    }

    public var displayName: String {
        get {
            return appInfo.displayName() ?? "?"
        }
    }
    
    public var originalDisplayName: String {
        get {
            return appInfo.originalDisplayName() ?? "?"
        }
    }
    
    public var availableIconNames: [String] {
        get {
            return appInfo.alternateIconNames()
        }
    }
    
    public var hasCustomization: Bool {
        get {
            return appInfo.hasCustomization()
        }
    }

    @Published var supportedLanguages : [String]?

    // MARK: GPS Addon Section
    @Published var uiSpoofGPS : Bool {
        didSet {
            appInfo.spoofGPS = uiSpoofGPS
        }
    }
    @Published var uiSpoofLatitude : CLLocationDegrees {
        didSet {
            appInfo.spoofLatitude = uiSpoofLatitude
        }
    }
    @Published var uiSpoofLongitude : CLLocationDegrees {
        didSet {
            appInfo.spoofLongitude = uiSpoofLongitude
        }
    }
    @Published var uiSpoofAltitude : CLLocationDistance {
        didSet {
            appInfo.spoofAltitude = uiSpoofAltitude
        }
    }
    @Published var uiSpoofLocationName : String {
        didSet {
            appInfo.spoofLocationName = uiSpoofLocationName
        }
    }
    
    // MARK: Camera Addon Section
    @Published var uiSpoofCamera : Bool {
        didSet {
            appInfo.spoofCamera = uiSpoofCamera
        }
    }
    @Published var uiSpoofCameraType : String {
        didSet {
            appInfo.spoofCameraType = uiSpoofCameraType
        }
    }
    @Published var uiSpoofCameraImagePath : String {
        didSet {
            appInfo.spoofCameraImagePath = uiSpoofCameraImagePath
        }
    }
    @Published var uiSpoofCameraVideoPath : String {
        didSet {
            appInfo.spoofCameraVideoPath = uiSpoofCameraVideoPath
        }
    }
    @Published var uiSpoofCameraLoop : Bool {
        didSet {
            appInfo.spoofCameraLoop = uiSpoofCameraLoop
        }
    }
    @Published var uiSpoofCameraUseVideoAudio : Bool {
        didSet {
            appInfo.spoofCameraUseVideoAudio = uiSpoofCameraUseVideoAudio
        }
    }
    
    @Published var uiSpoofCameraMode : String {
        didSet {
            appInfo.spoofCameraMode = uiSpoofCameraMode
        }
    }

    // MARK: Camera Transform Options
    @Published var uiSpoofCameraTransformOrientation: String {
        didSet {
            appInfo.spoofCameraTransformOrientation = uiSpoofCameraTransformOrientation
        }
    }
    @Published var uiSpoofCameraTransformScale: String {
        didSet {
            appInfo.spoofCameraTransformScale = uiSpoofCameraTransformScale
        }
    }
    @Published var uiSpoofCameraTransformFlip: String {
        didSet {
            appInfo.spoofCameraTransformFlip = uiSpoofCameraTransformFlip
        }
    }

    @Published var isProcessingVideo = false
    @Published var videoProcessingProgress: Double = 0.0

    // MARK: SSL Addon
    @Published var uiBypassSSLPinning: Bool {
        didSet {
            appInfo.bypassSSLPinning = uiBypassSSLPinning
        }
    }

    // MARK: Device Spoofing Addon (Ghost-style)
    @Published var uiDeviceSpoofingEnabled: Bool {
        didSet {
            appInfo.deviceSpoofingEnabled = uiDeviceSpoofingEnabled
        }
    }
    @Published var uiDeviceSpoofProfile: String {
        didSet {
            appInfo.deviceSpoofProfile = uiDeviceSpoofProfile
        }
    }
    @Published var uiDeviceSpoofCustomVersion: String {
        didSet {
            appInfo.deviceSpoofCustomVersion = uiDeviceSpoofCustomVersion
        }
    }
    @Published var uiDeviceSpoofDeviceName: Bool {
        didSet {
            appInfo.deviceSpoofDeviceName = uiDeviceSpoofDeviceName
        }
    }
    @Published var uiDeviceSpoofDeviceNameValue: String {
        didSet {
            appInfo.deviceSpoofDeviceNameValue = uiDeviceSpoofDeviceNameValue
        }
    }
    @Published var uiDeviceSpoofCarrier: Bool {
        didSet {
            appInfo.deviceSpoofCarrier = uiDeviceSpoofCarrier
        }
    }
    @Published var uiDeviceSpoofCarrierName: String {
        didSet {
            appInfo.deviceSpoofCarrierName = uiDeviceSpoofCarrierName
        }
    }
    @Published var uiDeviceSpoofMCC: String {
        didSet {
            appInfo.deviceSpoofMCC = uiDeviceSpoofMCC
        }
    }
    @Published var uiDeviceSpoofMNC: String {
        didSet {
            appInfo.deviceSpoofMNC = uiDeviceSpoofMNC
        }
    }
    @Published var uiDeviceSpoofCarrierCountry: String {
        didSet {
            appInfo.deviceSpoofCarrierCountry = uiDeviceSpoofCarrierCountry
        }
    }
    @Published var uiDeviceSpoofIdentifiers: Bool {
        didSet {
            appInfo.deviceSpoofIdentifiers = uiDeviceSpoofIdentifiers
            if !isApplyingAddonContainerSettings {
                syncCurrentContainerIDFVWithDeviceSpoofing()
            }
        }
    }
    @Published var uiDeviceSpoofVendorID: String {
        didSet {
            appInfo.deviceSpoofVendorID = uiDeviceSpoofVendorID
            if !isApplyingAddonContainerSettings {
                syncCurrentContainerIDFVWithDeviceSpoofing()
            }
        }
    }
    @Published var uiDeviceSpoofAdvertisingID: String {
        didSet {
            appInfo.deviceSpoofAdvertisingID = uiDeviceSpoofAdvertisingID
        }
    }
    @Published var uiDeviceSpoofAdTrackingMode: String {
        didSet {
            appInfo.deviceSpoofAdTrackingMode = uiDeviceSpoofAdTrackingMode
        }
    }
    @Published var uiDeviceSpoofPersistentDeviceID: String {
        didSet {
            appInfo.deviceSpoofPersistentDeviceID = uiDeviceSpoofPersistentDeviceID
        }
    }
    @Published var uiDeviceSpoofInstallationID: String {
        didSet {
            appInfo.deviceSpoofInstallationID = uiDeviceSpoofInstallationID
        }
    }
    @Published var uiDeviceSpoofSecurityEnabled: Bool {
        didSet {
            appInfo.deviceSpoofSecurityEnabled = uiDeviceSpoofSecurityEnabled
            if isApplyingAddonContainerSettings {
                return
            }
            uiDeviceSpoofCloudToken = uiDeviceSpoofSecurityEnabled
            uiDeviceSpoofDeviceChecker = uiDeviceSpoofSecurityEnabled
            uiDeviceSpoofAppAttest = uiDeviceSpoofSecurityEnabled
            uiDeviceSpoofScreenCapture = uiDeviceSpoofSecurityEnabled
            uiDeviceSpoofMessage = uiDeviceSpoofSecurityEnabled
            uiDeviceSpoofMail = uiDeviceSpoofSecurityEnabled
            uiDeviceSpoofBugsnag = uiDeviceSpoofSecurityEnabled
            uiDeviceSpoofCrane = uiDeviceSpoofSecurityEnabled
            uiDeviceSpoofPasteboard = uiDeviceSpoofSecurityEnabled
            uiDeviceSpoofAlbum = uiDeviceSpoofSecurityEnabled
            uiDeviceSpoofAppium = uiDeviceSpoofSecurityEnabled
            uiDeviceSpoofKeyboard = uiDeviceSpoofSecurityEnabled
            uiDeviceSpoofUserDefaults = uiDeviceSpoofSecurityEnabled
            uiDeviceSpoofEntitlements = uiDeviceSpoofSecurityEnabled
            uiDeviceSpoofFileTimestamps = uiDeviceSpoofSecurityEnabled
            if !uiDeviceSpoofSecurityEnabled {
                // Keep Siri privacy protection opt-in, but always disable it when the master toggle is off.
                uiDeviceSpoofSiriPrivacyProtection = false
            }
        }
    }
    @Published var uiDeviceSpoofCloudToken: Bool {
        didSet {
            appInfo.deviceSpoofCloudToken = uiDeviceSpoofCloudToken
        }
    }
    @Published var uiDeviceSpoofDeviceChecker: Bool {
        didSet {
            appInfo.deviceSpoofDeviceChecker = uiDeviceSpoofDeviceChecker
        }
    }
    @Published var uiDeviceSpoofAppAttest: Bool {
        didSet {
            appInfo.deviceSpoofAppAttest = uiDeviceSpoofAppAttest
        }
    }
    @Published var uiDeviceSpoofSiriPrivacyProtection: Bool {
        didSet {
            appInfo.deviceSpoofSiriPrivacyProtection = uiDeviceSpoofSiriPrivacyProtection
        }
    }
    @Published var uiDeviceSpoofTimezone: Bool {
        didSet {
            appInfo.deviceSpoofTimezone = uiDeviceSpoofTimezone
        }
    }
    @Published var uiDeviceSpoofTimezoneValue: String {
        didSet {
            appInfo.deviceSpoofTimezoneValue = uiDeviceSpoofTimezoneValue
        }
    }
    @Published var uiDeviceSpoofLocale: Bool {
        didSet {
            appInfo.deviceSpoofLocale = uiDeviceSpoofLocale
        }
    }
    @Published var uiDeviceSpoofLocaleValue: String {
        didSet {
            appInfo.deviceSpoofLocaleValue = uiDeviceSpoofLocaleValue
        }
    }
    @Published var uiDeviceSpoofLocaleCurrencyCode: String {
        didSet {
            appInfo.deviceSpoofLocaleCurrencyCode = uiDeviceSpoofLocaleCurrencyCode
        }
    }
    @Published var uiDeviceSpoofLocaleCurrencySymbol: String {
        didSet {
            appInfo.deviceSpoofLocaleCurrencySymbol = uiDeviceSpoofLocaleCurrencySymbol
        }
    }
    @Published var uiDeviceSpoofPreferredCountry: String {
        didSet {
            appInfo.deviceSpoofPreferredCountry = uiDeviceSpoofPreferredCountry
        }
    }
    @Published var uiDeviceSpoofCellularTypeEnabled: Bool {
        didSet {
            appInfo.deviceSpoofCellularTypeEnabled = uiDeviceSpoofCellularTypeEnabled
        }
    }
    @Published var uiDeviceSpoofCellularType: Int {
        didSet {
            appInfo.deviceSpoofCellularType = Int32(uiDeviceSpoofCellularType)
        }
    }
    @Published var uiDeviceSpoofNetworkInfo: Bool {
        didSet {
            appInfo.deviceSpoofNetworkInfo = uiDeviceSpoofNetworkInfo
        }
    }
    @Published var uiDeviceSpoofWiFiAddressEnabled: Bool {
        didSet {
            appInfo.deviceSpoofWiFiAddressEnabled = uiDeviceSpoofWiFiAddressEnabled
        }
    }
    @Published var uiDeviceSpoofCellularAddressEnabled: Bool {
        didSet {
            appInfo.deviceSpoofCellularAddressEnabled = uiDeviceSpoofCellularAddressEnabled
        }
    }
    @Published var uiDeviceSpoofMACAddressEnabled: Bool {
        didSet {
            appInfo.deviceSpoofMACAddressEnabled = uiDeviceSpoofMACAddressEnabled
        }
    }
    @Published var uiDeviceSpoofWiFiAddress: String {
        didSet {
            appInfo.deviceSpoofWiFiAddress = uiDeviceSpoofWiFiAddress
        }
    }
    @Published var uiDeviceSpoofCellularAddress: String {
        didSet {
            appInfo.deviceSpoofCellularAddress = uiDeviceSpoofCellularAddress
        }
    }
    @Published var uiDeviceSpoofWiFiSSID: String {
        didSet {
            appInfo.deviceSpoofWiFiSSID = uiDeviceSpoofWiFiSSID
        }
    }
    @Published var uiDeviceSpoofWiFiBSSID: String {
        didSet {
            appInfo.deviceSpoofWiFiBSSID = uiDeviceSpoofWiFiBSSID
        }
    }
    @Published var uiDeviceSpoofMACAddress: String {
        didSet {
            appInfo.deviceSpoofMACAddress = uiDeviceSpoofMACAddress
        }
    }
    @Published var uiDeviceSpoofCanvasFingerprintProtection: Bool {
        didSet {
            appInfo.deviceSpoofCanvasFingerprintProtection = uiDeviceSpoofCanvasFingerprintProtection
        }
    }
    @Published var uiDeviceSpoofScreenCapture: Bool {
        didSet {
            appInfo.deviceSpoofScreenCapture = uiDeviceSpoofScreenCapture
        }
    }
    @Published var uiDeviceSpoofMessage: Bool {
        didSet {
            appInfo.enableSpoofMessage = uiDeviceSpoofMessage
        }
    }
    @Published var uiDeviceSpoofMail: Bool {
        didSet {
            appInfo.enableSpoofMail = uiDeviceSpoofMail
        }
    }
    @Published var uiDeviceSpoofBugsnag: Bool {
        didSet {
            appInfo.enableSpoofBugsnag = uiDeviceSpoofBugsnag
        }
    }
    @Published var uiDeviceSpoofCrane: Bool {
        didSet {
            appInfo.enableSpoofCrane = uiDeviceSpoofCrane
        }
    }
    @Published var uiDeviceSpoofPasteboard: Bool {
        didSet {
            appInfo.enableSpoofPasteboard = uiDeviceSpoofPasteboard
        }
    }
    @Published var uiDeviceSpoofAlbum: Bool {
        didSet {
            appInfo.enableSpoofAlbum = uiDeviceSpoofAlbum
        }
    }
    @Published var uiDeviceSpoofAppium: Bool {
        didSet {
            appInfo.enableSpoofAppium = uiDeviceSpoofAppium
        }
    }
    @Published var uiDeviceSpoofKeyboard: Bool {
        didSet {
            appInfo.enableSpoofKeyboard = uiDeviceSpoofKeyboard
        }
    }
    @Published var uiDeviceSpoofUserDefaults: Bool {
        didSet {
            appInfo.enableSpoofUserDefaults = uiDeviceSpoofUserDefaults
        }
    }
    @Published var uiDeviceSpoofEntitlements: Bool {
        didSet {
            appInfo.enableSpoofEntitlements = uiDeviceSpoofEntitlements
        }
    }
    @Published var uiDeviceSpoofFileTimestamps: Bool {
        didSet {
            appInfo.deviceSpoofFileTimestamps = uiDeviceSpoofFileTimestamps
        }
    }
    @Published var uiDeviceSpoofProximity: Bool {
        didSet {
            appInfo.deviceSpoofProximity = uiDeviceSpoofProximity
        }
    }
    @Published var uiDeviceSpoofOrientation: Bool {
        didSet {
            appInfo.deviceSpoofOrientation = uiDeviceSpoofOrientation
        }
    }
    @Published var uiDeviceSpoofGyroscope: Bool {
        didSet {
            appInfo.deviceSpoofGyroscope = uiDeviceSpoofGyroscope
        }
    }
    @Published var uiDeviceSpoofProcessorEnabled: Bool {
        didSet {
            appInfo.deviceSpoofProcessorEnabled = uiDeviceSpoofProcessorEnabled
        }
    }
    @Published var uiDeviceSpoofProcessorCount: Int {
        didSet {
            appInfo.deviceSpoofProcessorCount = Int32(uiDeviceSpoofProcessorCount)
        }
    }
    @Published var uiDeviceSpoofMemoryEnabled: Bool {
        didSet {
            appInfo.deviceSpoofMemoryEnabled = uiDeviceSpoofMemoryEnabled
        }
    }
    @Published var uiDeviceSpoofMemoryCount: String {
        didSet {
            appInfo.deviceSpoofMemoryCount = uiDeviceSpoofMemoryCount
        }
    }
    @Published var uiDeviceSpoofKernelVersionEnabled: Bool {
        didSet {
            appInfo.deviceSpoofKernelVersionEnabled = uiDeviceSpoofKernelVersionEnabled
        }
    }
    @Published var uiDeviceSpoofKernelVersion: String {
        didSet {
            appInfo.deviceSpoofKernelVersion = uiDeviceSpoofKernelVersion
        }
    }
    @Published var uiDeviceSpoofKernelRelease: String {
        didSet {
            appInfo.deviceSpoofKernelRelease = uiDeviceSpoofKernelRelease
        }
    }
    @Published var uiDeviceSpoofBuildVersion: String {
        didSet {
            appInfo.deviceSpoofBuildVersion = uiDeviceSpoofBuildVersion
        }
    }
    @Published var uiDeviceSpoofAlbumBlacklist: [String] {
        didSet {
            appInfo.deviceSpoofAlbumBlacklist = uiDeviceSpoofAlbumBlacklist
        }
    }

    // MARK: Extended Spoofing (Ghost + Project-X parity)
    @Published var uiDeviceSpoofBootTime: Bool {
        didSet {
            appInfo.deviceSpoofBootTime = uiDeviceSpoofBootTime
        }
    }
    @Published var uiDeviceSpoofBootTimeRange: String {
        didSet {
            appInfo.deviceSpoofBootTimeRange = uiDeviceSpoofBootTimeRange
        }
    }
    @Published var uiDeviceSpoofBootTimeRandomize: Bool {
        didSet {
            appInfo.deviceSpoofBootTimeRandomize = uiDeviceSpoofBootTimeRandomize
        }
    }
    @Published var uiDeviceSpoofUserAgent: Bool {
        didSet {
            appInfo.deviceSpoofUserAgent = uiDeviceSpoofUserAgent
        }
    }
    @Published var uiDeviceSpoofUserAgentValue: String {
        didSet {
            appInfo.deviceSpoofUserAgentValue = uiDeviceSpoofUserAgentValue
        }
    }
    @Published var uiDeviceSpoofBattery: Bool {
        didSet {
            appInfo.deviceSpoofBattery = uiDeviceSpoofBattery
        }
    }
    @Published var uiDeviceSpoofBatteryRandomize: Bool {
        didSet {
            appInfo.deviceSpoofBatteryRandomize = uiDeviceSpoofBatteryRandomize
        }
    }
    @Published var uiDeviceSpoofBatteryLevel: Float {
        didSet {
            appInfo.deviceSpoofBatteryLevel = uiDeviceSpoofBatteryLevel
        }
    }
    @Published var uiDeviceSpoofBatteryState: Int {
        didSet {
            appInfo.deviceSpoofBatteryState = Int32(uiDeviceSpoofBatteryState)
        }
    }
    @Published var uiDeviceSpoofStorage: Bool {
        didSet {
            appInfo.deviceSpoofStorage = uiDeviceSpoofStorage
        }
    }
    @Published var uiDeviceSpoofStorageCapacity: String {
        didSet {
            appInfo.deviceSpoofStorageCapacity = uiDeviceSpoofStorageCapacity
        }
    }
    @Published var uiDeviceSpoofStorageRandomFree: Bool {
        didSet {
            appInfo.deviceSpoofStorageRandomFree = uiDeviceSpoofStorageRandomFree
        }
    }
    @Published var uiDeviceSpoofStorageFreeGB: String {
        didSet {
            appInfo.deviceSpoofStorageFreeGB = uiDeviceSpoofStorageFreeGB
        }
    }
    @Published var uiDeviceSpoofBrightness: Bool {
        didSet {
            appInfo.deviceSpoofBrightness = uiDeviceSpoofBrightness
        }
    }
    @Published var uiDeviceSpoofBrightnessRandomize: Bool {
        didSet {
            appInfo.deviceSpoofBrightnessRandomize = uiDeviceSpoofBrightnessRandomize
        }
    }
    @Published var uiDeviceSpoofBrightnessValue: Float {
        didSet {
            appInfo.deviceSpoofBrightnessValue = uiDeviceSpoofBrightnessValue
        }
    }
    @Published var uiDeviceSpoofThermal: Bool {
        didSet {
            appInfo.deviceSpoofThermal = uiDeviceSpoofThermal
        }
    }
    @Published var uiDeviceSpoofThermalState: Int {
        didSet {
            appInfo.deviceSpoofThermalState = Int32(uiDeviceSpoofThermalState)
        }
    }
    @Published var uiDeviceSpoofLowPowerMode: Bool {
        didSet {
            appInfo.deviceSpoofLowPowerMode = uiDeviceSpoofLowPowerMode
        }
    }
    @Published var uiDeviceSpoofLowPowerModeValue: Bool {
        didSet {
            appInfo.deviceSpoofLowPowerModeValue = uiDeviceSpoofLowPowerModeValue
        }
    }

    var delegate : LCAppModelDelegate?
    private var isApplyingAddonContainerSettings = false
    
    init(appInfo : LCAppInfo, delegate: LCAppModelDelegate? = nil) {
        self.appInfo = appInfo
        self.delegate = delegate

        if !appInfo.isLocked && appInfo.isHidden {
            appInfo.isLocked = true
        }

        self.uiIsJITNeeded = appInfo.isJITNeeded
        self.uiHelperProcessesSupport = appInfo.helperProcessesSupport
        self.uiClassicMode = appInfo.classicMode
        self.uiIsHidden = appInfo.isHidden
        self.uiIsLocked = appInfo.isLocked
        self.uiIsShared = appInfo.isShared
        self.uiSelectedLanguage = appInfo.selectedLanguage ?? ""
        self.uiForceLandscapeMode = appInfo.forceLandscapeMode
        self.uiDefaultDataFolder = appInfo.dataUUID
        self.uiContainers = appInfo.containers
        self.uiAddonSettingsContainerFolderName = appInfo.dataUUID ?? appInfo.containers.first?.folderName ?? ""
        self.uiTweakFolder = appInfo.tweakFolder
        self.uiDoSymlinkInbox = appInfo.doSymlinkInbox
        self.uiIgnoreUpdates = appInfo.ignoreUpdates
        self.uiOrientationLock = appInfo.orientationLock
        self.uiIsMultitaskModeSpecificed = appInfo.multitaskSpecified
        self.uiUseLCBundleId = appInfo.doUseLCBundleId
        self.uiFixFilePickerNew = appInfo.fixFilePickerNew
        self.uiFixLocalNotification = appInfo.fixLocalNotification
        self.uiFixBackgroundTaskIdentifiers = appInfo.fixBackgroundTaskIdentifiers
        self.uiEnableBackgroundKeepAlive = appInfo.enableBackgroundKeepAlive
        self.uiHideLiveContainer = appInfo.hideLiveContainer
        self.uiDontInjectTweakLoader = appInfo.dontInjectTweakLoader
        self.uiTweakLoaderInjectFailed = appInfo.info()["LCTweakLoaderCantInject"] as? Bool ?? false
        self.uiDontLoadTweakLoader = appInfo.dontLoadTweakLoader
        self.uiDontSign = appInfo.dontSign
        self.uiAutoCleanCacheOnLaunch = appInfo.autoCleanCacheOnLaunch
        self.uiDebugModeEnabled = appInfo.debugModeEnabled
        self.uiExportTweakSymbolsGlobally = appInfo.exportTweakSymbolsGlobally
        self.jitLaunchScriptJs = appInfo.jitLaunchScriptJs
        self.uiSelected32BitEmulator = appInfo.selected32BitEmulator ?? ""
        self.uiSpoofSDKVersion = appInfo.spoofSDKVersion
        self.uiRemark = appInfo.remark ?? ""
        self.uiCustomDisplayName = appInfo.customDisplayName ?? ""
        self.uiCustomIconName = appInfo.customIconName
        // LCAppInfo is unannotated ObjC, so bind through an explicit optional
        // rather than mapping over an implicitly unwrapped one
        let customColor: UIColor? = appInfo.customColor
        self.uiCustomColor = customColor.map { Color(uiColor: $0) }
        self.uiAutoCleanCacheOnLaunch = appInfo.autoCleanCacheOnLaunch
        self.uiIs32bit = appInfo.is32bit
        self.uiIs32bitEmulator = appInfo.is32bitEmulator
        
        // MARK: GPS Addon Section
        self.uiSpoofGPS = appInfo.spoofGPS
        self.uiSpoofLatitude = appInfo.spoofLatitude
        self.uiSpoofLongitude = appInfo.spoofLongitude
        self.uiSpoofAltitude = appInfo.spoofAltitude
        self.uiSpoofLocationName = appInfo.spoofLocationName ?? ""
        
        // MARK: Camera Addon Section
        self.uiSpoofCamera = appInfo.spoofCamera
        self.uiSpoofCameraType = appInfo.spoofCameraType ?? "video"
        self.uiSpoofCameraImagePath = appInfo.spoofCameraImagePath ?? ""
        self.uiSpoofCameraVideoPath = appInfo.spoofCameraVideoPath ?? ""
        self.uiSpoofCameraLoop = appInfo.spoofCameraLoop
        self.uiSpoofCameraUseVideoAudio = appInfo.spoofCameraUseVideoAudio
        self.uiSpoofCameraMode = appInfo.spoofCameraMode ?? "standard"
        // MARK: Camera transformation options initialization
        self.uiSpoofCameraTransformOrientation = appInfo.spoofCameraTransformOrientation
        self.uiSpoofCameraTransformScale = appInfo.spoofCameraTransformScale
        self.uiSpoofCameraTransformFlip = appInfo.spoofCameraTransformFlip
        
        // MARK: SSL Addon Section
        self.uiBypassSSLPinning = appInfo.bypassSSLPinning

        // MARK: Device Addon Section (Ghost-style)
        self.uiDeviceSpoofingEnabled = appInfo.deviceSpoofingEnabled
        let storedDeviceProfile = appInfo.deviceSpoofProfile ?? "iPhone 17"
        let supportedDeviceProfiles: Set<String> = [
            "iPhone 17 Pro Max",
            "iPhone 17 Pro",
            "iPhone 17",
            "iPhone 17 Air",
            "iPhone 16 Pro Max",
            "iPhone 16 Pro",
            "iPhone 16",
            "iPhone 16e",
            "iPhone 15 Pro Max",
            "iPhone 15 Pro",
            "iPhone 14 Pro Max",
            "iPhone 14 Pro",
            "iPhone 13 Pro Max",
            "iPhone 13 Pro"
        ]
        let normalizedDeviceProfile = supportedDeviceProfiles.contains(storedDeviceProfile) ? storedDeviceProfile : "iPhone 17"
        self.uiDeviceSpoofProfile = normalizedDeviceProfile
        self.uiDeviceSpoofCustomVersion = appInfo.deviceSpoofCustomVersion ?? "26.3"
        self.uiDeviceSpoofDeviceName = appInfo.deviceSpoofDeviceName
        self.uiDeviceSpoofDeviceNameValue = appInfo.deviceSpoofDeviceNameValue ?? "iPhone"
        self.uiDeviceSpoofCarrier = appInfo.deviceSpoofCarrier
        self.uiDeviceSpoofCarrierName = appInfo.deviceSpoofCarrierName ?? "Verizon"
        self.uiDeviceSpoofMCC = appInfo.deviceSpoofMCC ?? "311"
        self.uiDeviceSpoofMNC = appInfo.deviceSpoofMNC ?? "480"
        self.uiDeviceSpoofCarrierCountry = appInfo.deviceSpoofCarrierCountry ?? "us"
        self.uiDeviceSpoofIdentifiers = appInfo.deviceSpoofIdentifiers
        self.uiDeviceSpoofVendorID = appInfo.deviceSpoofVendorID ?? ""
        self.uiDeviceSpoofAdvertisingID = appInfo.deviceSpoofAdvertisingID ?? ""
        self.uiDeviceSpoofAdTrackingMode = appInfo.deviceSpoofAdTrackingMode ?? "auto"
        self.uiDeviceSpoofPersistentDeviceID = appInfo.deviceSpoofPersistentDeviceID ?? ""
        self.uiDeviceSpoofInstallationID = appInfo.deviceSpoofInstallationID ?? ""
        self.uiDeviceSpoofSecurityEnabled = appInfo.deviceSpoofSecurityEnabled
        self.uiDeviceSpoofCloudToken = appInfo.deviceSpoofCloudToken
        self.uiDeviceSpoofDeviceChecker = appInfo.deviceSpoofDeviceChecker
        self.uiDeviceSpoofAppAttest = appInfo.deviceSpoofAppAttest
        self.uiDeviceSpoofSiriPrivacyProtection = appInfo.deviceSpoofSiriPrivacyProtection
        self.uiDeviceSpoofTimezone = appInfo.deviceSpoofTimezone
        self.uiDeviceSpoofTimezoneValue = appInfo.deviceSpoofTimezoneValue ?? "America/New_York"
        self.uiDeviceSpoofLocale = appInfo.deviceSpoofLocale
        self.uiDeviceSpoofLocaleValue = appInfo.deviceSpoofLocaleValue ?? "en_US"
        self.uiDeviceSpoofLocaleCurrencyCode = appInfo.deviceSpoofLocaleCurrencyCode ?? ""
        self.uiDeviceSpoofLocaleCurrencySymbol = appInfo.deviceSpoofLocaleCurrencySymbol ?? ""
        self.uiDeviceSpoofPreferredCountry = appInfo.deviceSpoofPreferredCountry ?? ""
        self.uiDeviceSpoofCellularTypeEnabled = appInfo.deviceSpoofCellularTypeEnabled
        self.uiDeviceSpoofCellularType = Int(appInfo.deviceSpoofCellularType)
        self.uiDeviceSpoofNetworkInfo = appInfo.deviceSpoofNetworkInfo
        self.uiDeviceSpoofWiFiAddressEnabled = appInfo.deviceSpoofWiFiAddressEnabled
        self.uiDeviceSpoofCellularAddressEnabled = appInfo.deviceSpoofCellularAddressEnabled
        self.uiDeviceSpoofMACAddressEnabled = appInfo.deviceSpoofMACAddressEnabled
        self.uiDeviceSpoofWiFiAddress = appInfo.deviceSpoofWiFiAddress ?? ""
        self.uiDeviceSpoofCellularAddress = appInfo.deviceSpoofCellularAddress ?? ""
        self.uiDeviceSpoofWiFiSSID = appInfo.deviceSpoofWiFiSSID ?? "Public Network"
        self.uiDeviceSpoofWiFiBSSID = appInfo.deviceSpoofWiFiBSSID ?? "22:66:99:00"
        self.uiDeviceSpoofMACAddress = appInfo.deviceSpoofMACAddress ?? ""
        self.uiDeviceSpoofCanvasFingerprintProtection = appInfo.deviceSpoofCanvasFingerprintProtection
        self.uiDeviceSpoofScreenCapture = appInfo.deviceSpoofScreenCapture
        self.uiDeviceSpoofMessage = appInfo.enableSpoofMessage
        self.uiDeviceSpoofMail = appInfo.enableSpoofMail
        self.uiDeviceSpoofBugsnag = appInfo.enableSpoofBugsnag
        self.uiDeviceSpoofCrane = appInfo.enableSpoofCrane
        self.uiDeviceSpoofPasteboard = appInfo.enableSpoofPasteboard
        self.uiDeviceSpoofAlbum = appInfo.enableSpoofAlbum
        self.uiDeviceSpoofAppium = appInfo.enableSpoofAppium
        self.uiDeviceSpoofKeyboard = appInfo.enableSpoofKeyboard
        self.uiDeviceSpoofUserDefaults = appInfo.enableSpoofUserDefaults
        self.uiDeviceSpoofEntitlements = appInfo.enableSpoofEntitlements
        self.uiDeviceSpoofFileTimestamps = appInfo.deviceSpoofFileTimestamps
        self.uiDeviceSpoofProximity = appInfo.deviceSpoofProximity
        self.uiDeviceSpoofOrientation = appInfo.deviceSpoofOrientation
        self.uiDeviceSpoofGyroscope = appInfo.deviceSpoofGyroscope
        self.uiDeviceSpoofProcessorEnabled = appInfo.deviceSpoofProcessorEnabled
        self.uiDeviceSpoofProcessorCount = Int(appInfo.deviceSpoofProcessorCount)
        self.uiDeviceSpoofMemoryEnabled = appInfo.deviceSpoofMemoryEnabled
        self.uiDeviceSpoofMemoryCount = appInfo.deviceSpoofMemoryCount ?? "8"
        self.uiDeviceSpoofKernelVersionEnabled = appInfo.deviceSpoofKernelVersionEnabled
        self.uiDeviceSpoofKernelVersion = appInfo.deviceSpoofKernelVersion ?? ""
        self.uiDeviceSpoofKernelRelease = appInfo.deviceSpoofKernelRelease ?? ""
        self.uiDeviceSpoofBuildVersion = appInfo.deviceSpoofBuildVersion ?? ""
        self.uiDeviceSpoofAlbumBlacklist = (appInfo.deviceSpoofAlbumBlacklist as? [String]) ?? []

        // Extended spoofing
        self.uiDeviceSpoofBootTime = appInfo.deviceSpoofBootTime
        self.uiDeviceSpoofBootTimeRange = appInfo.deviceSpoofBootTimeRange ?? "medium"
        self.uiDeviceSpoofBootTimeRandomize = appInfo.deviceSpoofBootTimeRandomize
        self.uiDeviceSpoofUserAgent = appInfo.deviceSpoofUserAgent
        self.uiDeviceSpoofUserAgentValue = appInfo.deviceSpoofUserAgentValue ?? ""
        self.uiDeviceSpoofBattery = appInfo.deviceSpoofBattery
        self.uiDeviceSpoofBatteryRandomize = appInfo.deviceSpoofBatteryRandomize
        self.uiDeviceSpoofBatteryLevel = appInfo.deviceSpoofBatteryLevel
        self.uiDeviceSpoofBatteryState = Int(appInfo.deviceSpoofBatteryState)
        self.uiDeviceSpoofStorage = appInfo.deviceSpoofStorage
        self.uiDeviceSpoofStorageCapacity = Self.resolvedStorageCapacity(for: normalizedDeviceProfile,
                                                                         storedCapacity: appInfo.deviceSpoofStorageCapacity)
        self.uiDeviceSpoofStorageRandomFree = appInfo.deviceSpoofStorageRandomFree
        self.uiDeviceSpoofStorageFreeGB = appInfo.deviceSpoofStorageFreeGB ?? ""
        self.uiDeviceSpoofBrightness = appInfo.deviceSpoofBrightness
        self.uiDeviceSpoofBrightnessRandomize = appInfo.deviceSpoofBrightnessRandomize
        self.uiDeviceSpoofBrightnessValue = appInfo.deviceSpoofBrightnessValue
        self.uiDeviceSpoofThermal = appInfo.deviceSpoofThermal
        self.uiDeviceSpoofThermalState = Int(appInfo.deviceSpoofThermalState)
        self.uiDeviceSpoofLowPowerMode = appInfo.deviceSpoofLowPowerMode
        self.uiDeviceSpoofLowPowerModeValue = appInfo.deviceSpoofLowPowerModeValue

        for container in uiContainers {
            if container.folderName == uiDefaultDataFolder {
                self.uiSelectedContainer = container;
                break
            }
        }
        self.refreshAddonSettingsContainerSelection()
    }

    private func resolvedAddonSettingsContainerFolderName() -> String? {
        if let currentDataFolder = appInfo.dataUUID, !currentDataFolder.isEmpty {
            return currentDataFolder
        }
        if let uiDefaultDataFolder, !uiDefaultDataFolder.isEmpty {
            return uiDefaultDataFolder
        }
        if !uiAddonSettingsContainerFolderName.isEmpty {
            return uiAddonSettingsContainerFolderName
        }
        return nil
    }

    private func addonContainer(withFolderName folderName: String) -> LCContainer? {
        return uiContainers.first { $0.folderName == folderName }
    }

    private func normalizedDeviceSpoofProfile(_ profile: String?) -> String {
        let storedDeviceProfile = profile ?? "iPhone 17"
        let supportedDeviceProfiles: Set<String> = [
            "iPhone 17 Pro Max",
            "iPhone 17 Pro",
            "iPhone 17",
            "iPhone 17 Air",
            "iPhone 16 Pro Max",
            "iPhone 16 Pro",
            "iPhone 16",
            "iPhone 16e",
            "iPhone 15 Pro Max",
            "iPhone 15 Pro",
            "iPhone 14 Pro Max",
            "iPhone 14 Pro",
            "iPhone 13 Pro Max",
            "iPhone 13 Pro"
        ]
        return supportedDeviceProfiles.contains(storedDeviceProfile) ? storedDeviceProfile : "iPhone 17"
    }

    static func minimumStorageCapacity(for profile: String) -> String {
        switch profile {
        case "iPhone 17 Pro Max", "iPhone 17 Pro", "iPhone 17", "iPhone 17 Air":
            return "256"
        case "iPhone 16 Pro Max", "iPhone 15 Pro Max":
            return "256"
        case "iPhone 16 Pro", "iPhone 16", "iPhone 16e",
             "iPhone 15 Pro",
             "iPhone 14 Pro Max", "iPhone 14 Pro",
             "iPhone 13 Pro Max", "iPhone 13 Pro":
            return "128"
        default:
            return "256"
        }
    }

    private static func resolvedStorageCapacity(for profile: String, storedCapacity: String?) -> String {
        guard let storedCapacity else {
            return Self.minimumStorageCapacity(for: profile)
        }
        let normalized = storedCapacity.trimmingCharacters(in: .whitespacesAndNewlines)
        let supportedCapacities: Set<String> = ["64", "128", "256", "512", "1024"]
        if supportedCapacities.contains(normalized) {
            return normalized
        }
        return Self.minimumStorageCapacity(for: profile)
    }

    private func applyAddonSettingsFromAppInfo() {
        isApplyingAddonContainerSettings = true

        // GPS
        self.uiSpoofGPS = appInfo.spoofGPS
        self.uiSpoofLatitude = appInfo.spoofLatitude
        self.uiSpoofLongitude = appInfo.spoofLongitude
        self.uiSpoofAltitude = appInfo.spoofAltitude
        self.uiSpoofLocationName = appInfo.spoofLocationName ?? ""

        // Camera
        self.uiSpoofCamera = appInfo.spoofCamera
        self.uiSpoofCameraType = appInfo.spoofCameraType ?? "video"
        self.uiSpoofCameraImagePath = appInfo.spoofCameraImagePath ?? ""
        self.uiSpoofCameraVideoPath = appInfo.spoofCameraVideoPath ?? ""
        self.uiSpoofCameraLoop = appInfo.spoofCameraLoop
        self.uiSpoofCameraUseVideoAudio = appInfo.spoofCameraUseVideoAudio
        self.uiSpoofCameraMode = appInfo.spoofCameraMode ?? "standard"
        self.uiSpoofCameraTransformOrientation = appInfo.spoofCameraTransformOrientation
        self.uiSpoofCameraTransformScale = appInfo.spoofCameraTransformScale
        self.uiSpoofCameraTransformFlip = appInfo.spoofCameraTransformFlip

        // Device spoofing
        self.uiForceLandscapeMode = appInfo.forceLandscapeMode
        self.uiDeviceSpoofingEnabled = appInfo.deviceSpoofingEnabled
        self.uiDeviceSpoofProfile = normalizedDeviceSpoofProfile(appInfo.deviceSpoofProfile)
        self.uiDeviceSpoofCustomVersion = appInfo.deviceSpoofCustomVersion ?? "26.3"
        self.uiDeviceSpoofDeviceName = appInfo.deviceSpoofDeviceName
        self.uiDeviceSpoofDeviceNameValue = appInfo.deviceSpoofDeviceNameValue ?? "iPhone"
        self.uiDeviceSpoofCarrier = appInfo.deviceSpoofCarrier
        self.uiDeviceSpoofCarrierName = appInfo.deviceSpoofCarrierName ?? "Verizon"
        self.uiDeviceSpoofMCC = appInfo.deviceSpoofMCC ?? "311"
        self.uiDeviceSpoofMNC = appInfo.deviceSpoofMNC ?? "480"
        self.uiDeviceSpoofCarrierCountry = appInfo.deviceSpoofCarrierCountry ?? "us"
        self.uiDeviceSpoofIdentifiers = appInfo.deviceSpoofIdentifiers
        self.uiDeviceSpoofVendorID = appInfo.deviceSpoofVendorID ?? ""
        self.uiDeviceSpoofAdvertisingID = appInfo.deviceSpoofAdvertisingID ?? ""
        self.uiDeviceSpoofAdTrackingMode = appInfo.deviceSpoofAdTrackingMode ?? "auto"
        self.uiDeviceSpoofPersistentDeviceID = appInfo.deviceSpoofPersistentDeviceID ?? ""
        self.uiDeviceSpoofInstallationID = appInfo.deviceSpoofInstallationID ?? ""
        self.uiDeviceSpoofSecurityEnabled = appInfo.deviceSpoofSecurityEnabled
        self.uiDeviceSpoofCloudToken = appInfo.deviceSpoofCloudToken
        self.uiDeviceSpoofDeviceChecker = appInfo.deviceSpoofDeviceChecker
        self.uiDeviceSpoofAppAttest = appInfo.deviceSpoofAppAttest
        self.uiDeviceSpoofSiriPrivacyProtection = appInfo.deviceSpoofSiriPrivacyProtection
        self.uiDeviceSpoofTimezone = appInfo.deviceSpoofTimezone
        self.uiDeviceSpoofTimezoneValue = appInfo.deviceSpoofTimezoneValue ?? "America/New_York"
        self.uiDeviceSpoofLocale = appInfo.deviceSpoofLocale
        self.uiDeviceSpoofLocaleValue = appInfo.deviceSpoofLocaleValue ?? "en_US"
        self.uiDeviceSpoofLocaleCurrencyCode = appInfo.deviceSpoofLocaleCurrencyCode ?? ""
        self.uiDeviceSpoofLocaleCurrencySymbol = appInfo.deviceSpoofLocaleCurrencySymbol ?? ""
        self.uiDeviceSpoofPreferredCountry = appInfo.deviceSpoofPreferredCountry ?? ""
        self.uiDeviceSpoofCellularTypeEnabled = appInfo.deviceSpoofCellularTypeEnabled
        self.uiDeviceSpoofCellularType = Int(appInfo.deviceSpoofCellularType)
        self.uiDeviceSpoofNetworkInfo = appInfo.deviceSpoofNetworkInfo
        self.uiDeviceSpoofWiFiAddressEnabled = appInfo.deviceSpoofWiFiAddressEnabled
        self.uiDeviceSpoofCellularAddressEnabled = appInfo.deviceSpoofCellularAddressEnabled
        self.uiDeviceSpoofMACAddressEnabled = appInfo.deviceSpoofMACAddressEnabled
        self.uiDeviceSpoofWiFiAddress = appInfo.deviceSpoofWiFiAddress ?? ""
        self.uiDeviceSpoofCellularAddress = appInfo.deviceSpoofCellularAddress ?? ""
        self.uiDeviceSpoofWiFiSSID = appInfo.deviceSpoofWiFiSSID ?? "Public Network"
        self.uiDeviceSpoofWiFiBSSID = appInfo.deviceSpoofWiFiBSSID ?? "22:66:99:00"
        self.uiDeviceSpoofMACAddress = appInfo.deviceSpoofMACAddress ?? ""
        self.uiDeviceSpoofCanvasFingerprintProtection = appInfo.deviceSpoofCanvasFingerprintProtection
        self.uiDeviceSpoofScreenCapture = appInfo.deviceSpoofScreenCapture
        self.uiDeviceSpoofMessage = appInfo.enableSpoofMessage
        self.uiDeviceSpoofMail = appInfo.enableSpoofMail
        self.uiDeviceSpoofBugsnag = appInfo.enableSpoofBugsnag
        self.uiDeviceSpoofCrane = appInfo.enableSpoofCrane
        self.uiDeviceSpoofPasteboard = appInfo.enableSpoofPasteboard
        self.uiDeviceSpoofAlbum = appInfo.enableSpoofAlbum
        self.uiDeviceSpoofAppium = appInfo.enableSpoofAppium
        self.uiDeviceSpoofKeyboard = appInfo.enableSpoofKeyboard
        self.uiDeviceSpoofUserDefaults = appInfo.enableSpoofUserDefaults
        self.uiDeviceSpoofEntitlements = appInfo.enableSpoofEntitlements
        self.uiDeviceSpoofFileTimestamps = appInfo.deviceSpoofFileTimestamps
        self.uiDeviceSpoofProximity = appInfo.deviceSpoofProximity
        self.uiDeviceSpoofOrientation = appInfo.deviceSpoofOrientation
        self.uiDeviceSpoofGyroscope = appInfo.deviceSpoofGyroscope
        self.uiDeviceSpoofProcessorEnabled = appInfo.deviceSpoofProcessorEnabled
        self.uiDeviceSpoofProcessorCount = Int(appInfo.deviceSpoofProcessorCount)
        self.uiDeviceSpoofMemoryEnabled = appInfo.deviceSpoofMemoryEnabled
        self.uiDeviceSpoofMemoryCount = appInfo.deviceSpoofMemoryCount ?? "8"
        self.uiDeviceSpoofKernelVersionEnabled = appInfo.deviceSpoofKernelVersionEnabled
        self.uiDeviceSpoofKernelVersion = appInfo.deviceSpoofKernelVersion ?? ""
        self.uiDeviceSpoofKernelRelease = appInfo.deviceSpoofKernelRelease ?? ""
        self.uiDeviceSpoofBuildVersion = appInfo.deviceSpoofBuildVersion ?? ""
        self.uiDeviceSpoofAlbumBlacklist = (appInfo.deviceSpoofAlbumBlacklist as? [String]) ?? []
        self.uiDeviceSpoofBootTime = appInfo.deviceSpoofBootTime
        self.uiDeviceSpoofBootTimeRange = appInfo.deviceSpoofBootTimeRange ?? "medium"
        self.uiDeviceSpoofBootTimeRandomize = appInfo.deviceSpoofBootTimeRandomize
        self.uiDeviceSpoofUserAgent = appInfo.deviceSpoofUserAgent
        self.uiDeviceSpoofUserAgentValue = appInfo.deviceSpoofUserAgentValue ?? ""
        self.uiDeviceSpoofBattery = appInfo.deviceSpoofBattery
        self.uiDeviceSpoofBatteryRandomize = appInfo.deviceSpoofBatteryRandomize
        self.uiDeviceSpoofBatteryLevel = appInfo.deviceSpoofBatteryLevel
        self.uiDeviceSpoofBatteryState = Int(appInfo.deviceSpoofBatteryState)
        self.uiDeviceSpoofStorage = appInfo.deviceSpoofStorage
        self.uiDeviceSpoofStorageCapacity = Self.resolvedStorageCapacity(for: self.uiDeviceSpoofProfile,
                                                                         storedCapacity: appInfo.deviceSpoofStorageCapacity)
        self.uiDeviceSpoofStorageRandomFree = appInfo.deviceSpoofStorageRandomFree
        self.uiDeviceSpoofStorageFreeGB = appInfo.deviceSpoofStorageFreeGB ?? ""
        self.uiDeviceSpoofBrightness = appInfo.deviceSpoofBrightness
        self.uiDeviceSpoofBrightnessRandomize = appInfo.deviceSpoofBrightnessRandomize
        self.uiDeviceSpoofBrightnessValue = appInfo.deviceSpoofBrightnessValue
        self.uiDeviceSpoofThermal = appInfo.deviceSpoofThermal
        self.uiDeviceSpoofThermalState = Int(appInfo.deviceSpoofThermalState)
        self.uiDeviceSpoofLowPowerMode = appInfo.deviceSpoofLowPowerMode
        self.uiDeviceSpoofLowPowerModeValue = appInfo.deviceSpoofLowPowerModeValue

        isApplyingAddonContainerSettings = false
    }

    func switchAddonSettingsContainer(to folderName: String) {
        let targetFolder = folderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !targetFolder.isEmpty else { return }
        guard uiContainers.contains(where: { $0.folderName == targetFolder }) else { return }

        let currentFolder = appInfo.dataUUID ?? uiDefaultDataFolder
        if let currentFolder, !currentFolder.isEmpty {
            appInfo.saveAddonSettings(forContainer: currentFolder)
        }

        let targetContainer = addonContainer(withFolderName: targetFolder)
        let fallbackSpoofIDFV = targetContainer?.spoofIdentifierForVendor ?? false
        let fallbackVendorID = targetContainer?.spoofedIdentifier ?? ""
        appInfo.loadAddonSettings(
            forContainer: targetFolder,
            fallbackSpoofIdentifierForVendor: fallbackSpoofIDFV,
            fallbackVendorID: fallbackVendorID
        )

        uiSelectedContainer = targetContainer ?? uiSelectedContainer
        uiDefaultDataFolder = targetFolder
        appInfo.dataUUID = targetFolder
        uiAddonSettingsContainerFolderName = targetFolder

        applyAddonSettingsFromAppInfo()
        syncCurrentContainerIDFVWithDeviceSpoofing()
    }

    func refreshAddonSettingsContainerSelection() {
        if uiContainers.isEmpty {
            uiAddonSettingsContainerFolderName = ""
            return
        }

        if let currentFolder = resolvedAddonSettingsContainerFolderName(),
           uiContainers.contains(where: { $0.folderName == currentFolder }) {
            let shouldSwitch =
                appInfo.dataUUID != currentFolder ||
                uiDefaultDataFolder != currentFolder ||
                uiSelectedContainer?.folderName != currentFolder

            if shouldSwitch {
                switchAddonSettingsContainer(to: currentFolder)
            } else {
                uiAddonSettingsContainerFolderName = currentFolder
                if uiSelectedContainer == nil {
                    uiSelectedContainer = addonContainer(withFolderName: currentFolder)
                }
            }
            return
        }

        if let uiDefaultDataFolder,
           uiContainers.contains(where: { $0.folderName == uiDefaultDataFolder }) {
            switchAddonSettingsContainer(to: uiDefaultDataFolder)
            return
        }

        switchAddonSettingsContainer(to: uiContainers[0].folderName)
    }

    private func resolvedKeychainGroupId(for container: LCContainer) -> Int {
        let existing = container.keychainGroupId
        if existing >= 0 {
            return existing
        }

        var usedGroupIds = Set<Int>()
        for other in uiContainers where other.folderName != container.folderName {
            let groupId = other.keychainGroupId
            if groupId >= 0 {
                usedGroupIds.insert(groupId)
            }
        }

        if SharedModel.keychainAccessGroupCount > 1 {
            for candidate in 1..<SharedModel.keychainAccessGroupCount {
                if !usedGroupIds.contains(candidate) {
                    return candidate
                }
            }
        }
        return 0
    }

    func syncCurrentContainerIDFVWithDeviceSpoofing() {
        guard let folderName = resolvedAddonSettingsContainerFolderName(),
              let container = addonContainer(withFolderName: folderName) else {
            return
        }

        let normalizedVendorID = uiDeviceSpoofVendorID.trimmingCharacters(in: .whitespacesAndNewlines)
        container.spoofIdentifierForVendor = uiDeviceSpoofIdentifiers
        if uiDeviceSpoofIdentifiers {
            if normalizedVendorID.isEmpty {
                if container.spoofedIdentifier == nil || container.spoofedIdentifier?.isEmpty == true {
                    container.spoofedIdentifier = UUID().uuidString
                }
            } else {
                container.spoofedIdentifier = normalizedVendorID
            }
        } else if !normalizedVendorID.isEmpty {
            container.spoofedIdentifier = normalizedVendorID
        }

        let keychainGroupId = resolvedKeychainGroupId(for: container)
        container.makeLCContainerInfoPlist(
            appIdentifier: appInfo.bundleIdentifier() ?? "",
            keychainGroupId: keychainGroupId
        )
        appInfo.containers = uiContainers

        if uiDeviceSpoofIdentifiers,
           (uiDeviceSpoofVendorID.isEmpty || uiDeviceSpoofVendorID != container.spoofedIdentifier) {
            isApplyingAddonContainerSettings = true
            uiDeviceSpoofVendorID = container.spoofedIdentifier ?? ""
            isApplyingAddonContainerSettings = false
            appInfo.deviceSpoofVendorID = uiDeviceSpoofVendorID
        }
    }
    
    // Not a stored @Published: a model exists for every app from launch and
    // generating an icon is expensive. LCAppInfo memoizes and drops it on change.
    var uiIcon: UIImage {
        return appInfo.iconIsDarkIcon(LCUtils.appGroupUserDefault.bool(forKey: "darkModeIcon")) ?? UIImage()
    }
    
    func bannerColor() -> Color {
        if let uiCustomColor {
            return uiCustomColor
        }
        return extractMainHueColor()
    }
    
    func extractMainHueColor() -> Color {
        let isDarkIcon = LCUtils.appGroupUserDefault.bool(forKey: "darkModeIcon")
        if !isDarkIcon, let cachedColor = appInfo.cachedColor {
            return Color(uiColor: cachedColor)
        } else if isDarkIcon, let cachedColor = appInfo.cachedColorDark {
            return Color(uiColor: cachedColor)
        }
        
        guard let cgImage = appInfo.iconIsDarkIcon(isDarkIcon).cgImage else { return Color.clear }
        
        let width = 1
        let height = 1
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var pixelData = [UInt8](repeating: 0, count: 4)
        
        guard let context = CGContext(data: &pixelData, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 4, space: colorSpace, bitmapInfo: bitmapInfo) else {
            return Color.clear
        }
        
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        
        let red = CGFloat(pixelData[0]) / 255.0
        let green = CGFloat(pixelData[1]) / 255.0
        let blue = CGFloat(pixelData[2]) / 255.0
        
        let averageColor = UIColor(red: red, green: green, blue: blue, alpha: 1.0)
        
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        var alpha: CGFloat = 0
        averageColor.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        
        if brightness < 0.1 && saturation < 0.1 {
            return Color.red
        }
        
        if brightness < 0.3 {
            brightness = 0.3
        }
        
        let ans = Color(hue: hue, saturation: saturation, brightness: brightness)
        if isDarkIcon {
            appInfo.cachedColorDark = UIColor(ans)
        } else {
            appInfo.cachedColor = UIColor(ans)
        }
        
        return ans
    }
    
    func setCustomIcon(image: UIImage) throws {
        guard appInfo.setCustomIconImage(image) else {
            throw "lc.appSettings.customIconSaveErr".loc
        }
        // re-runs the didSet even when the name is unchanged and only the image differs
        uiCustomIconName = appInfo.customIconName
    }
    
    func resetName() {
        uiCustomDisplayName = ""
    }
    
    func resetColor() {
        uiCustomColor = nil
    }
    
    func resetIcon() {
        _ = appInfo.setCustomIconImage(nil)
        uiCustomIconName = nil
    }
    
    func resetCustomization() {
        appInfo.resetCustomization()
        uiCustomDisplayName = ""
        uiCustomColor = nil
        uiCustomIconName = nil
    }
    
    static func == (lhs: LCAppModel, rhs: LCAppModel) -> Bool {
        return lhs === rhs
    }
    
    func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(self))
    }
    
    // Determines whether this launch should run in Force Landscape Mode
    // (portrait-aspect letterbox, black bars on the sides) and writes the
    // shared flags the guest-process hooks (and multitask window layout
    // code) read at runtime. Applies in both single-app and multitask
    // launches -- MultitaskManager.isMultitasking() can route even an
    // ordinary tap through the multitask path whenever another app is
    // already multitasking, so gating this on isMultitask made the toggle
    // silently do nothing in that common case.
    //
    // Also records whether *this* launch is itself going through the
    // multitask host (AppSceneViewController). That controller does its own
    // Force Landscape Mode centering (it knows the actual tile bounds; the
    // guest process doesn't), so the guest-side hooks use this flag to stay
    // out of its way instead of re-letterboxing an already-correctly-
    // letterboxed frame.
    //
    // Both flags are scoped per app (by bundle identifier) rather than
    // written under one global key: multitasking can have several guest
    // apps active simultaneously, each its own process/tile, and a single
    // global flag would let one app's launch silently flip the setting for
    // every other app already running elsewhere.
    func syncLandscapeMode(isMultitask: Bool?) {
        let appId = appInfo.bundleIdentifier() ?? ""
        LCUtils.appGroupUserDefault.set(uiForceLandscapeMode, forKey: "LCForceLandscapeMode_\(appId)")
        LCUtils.appGroupUserDefault.set(isMultitask ?? false, forKey: "LCIsMultitaskLaunch_\(appId)")
        // These are read by the guest process almost immediately after it spawns;
        // make sure the write has actually propagated through the app-group
        // suite before we hand off, rather than relying on the OS to flush it
        // in time on its own.
        LCUtils.appGroupUserDefault.synchronize()
    }
    
    // You should let LCAppModel.runApp to decide whether to run in multitask mode, but you may override the multitask parameter if necessary
    func runApp(multitask: Bool? = nil, containerFolderName : String? = nil, bundleIdOverride : String? = nil, urlStr : String? = nil, forceJIT: Bool? = nil) async throws{
        if isAppRunning {
            return
        }
        
        // Apps whose bundle is missing (not installed / removed / stale entry) used to crash
        // on force unwraps further down. Fail with a normal error instead.
        if !(appInfo is BuiltInSideStoreAppInfo) {
            guard let installedBundlePath = appInfo.bundlePath(),
                  FileManager.default.fileExists(atPath: installedBundlePath),
                  appInfo.bundleIdentifier() != nil else {
                throw "lc.appList.appNotFoundError".loc
            }
        }
        
        if uiContainers.isEmpty {
            let newName = NSUUID().uuidString
            let newContainer = LCContainer(folderName: newName, name: newName, isShared: uiIsShared)
            uiContainers.append(newContainer)
            if uiSelectedContainer == nil {
                uiSelectedContainer = newContainer;
            }
            appInfo.containers = uiContainers;
            newContainer.makeLCContainerInfoPlist(appIdentifier: appInfo.bundleIdentifier() ?? bundleIdentifier, keychainGroupId: Int.random(in: 0..<SharedModel.keychainAccessGroupCount))
            switchAddonSettingsContainer(to: newName)
        }
        if let containerFolderName {
            uiSelectedContainer = uiContainers.first { $0.folderName == containerFolderName } ?? uiSelectedContainer
        }
        let currentDataFolder = containerFolderName ?? uiSelectedContainer?.folderName
        let is32bit = appInfo.is32bit

        let classicMode = appInfo.defaultClassicMode
        var shouldMultitask = classicMode == 0 ? (multitask ?? shouldLaunchInMultitaskMode) : false
        let jitEnabler = JITEnablerType(rawValue: LCUtils.appGroupUserDefault.integer(forKey: "LCJITEnablerType"))
        let supportsPIDJIT = jitEnabler == .StikJIT || jitEnabler == .StikJITLC || jitEnabler == .StosDebug || jitEnabler == .StosDebugLC
        if (appInfo.isJITNeeded || is32bit) && !supportsPIDJIT {
            shouldMultitask = false
        }

        if MultitaskManager.isMultitasking() || shouldMultitask,
           let currentDataFolder {
            if await bringExistingMultitaskWindowIfNeeded(dataUUID: currentDataFolder, urlScheme: urlStr) {
                return
            }
            
        }
        
        // this is rerouted to bringing app to front, so not needed here?
//        if(MultitaskManager.isUsing(container: uiSelectedContainer!.folderName)) {
//            throw "lc.container.inUse".loc + "\n MultiTask"
//        }
        
        // if the selected container is in use (either other lc or multitask), open the host lc associated with it
        if
            let fn = uiSelectedContainer?.folderName,
            var runningLC = LCSharedUtils.getContainerUsingLCScheme(withFolderName: fn)
        {
            runningLC = (runningLC as NSString).deletingPathExtension
            
            var openURLComp = URLComponents()
            openURLComp.scheme = runningLC
            if let urlStr {
                openURLComp.host = "open-url"
                openURLComp.queryItems = [
                    URLQueryItem(name: "url", value: Data(urlStr.utf8).base64EncodedString())
                ]
            }
            if let targetURL = openURLComp.url, await UIApplication.shared.open(targetURL) {
                return
            }
        }

        // find a free lc to run non-multitasking shared app. If none, ask user if they want to terminate all multitasking apps
        if MultitaskManager.isMultitasking() && !shouldMultitask {
            if self.uiIsShared {
                var freeScheme: String? = nil
                LCUtils.forEachInstalledLC(isFree: true) { scheme, shouldBreak in
                    freeScheme = scheme
                    shouldBreak = true
                }
                if let freeScheme {
                    LCUtils.appGroupUserDefault.set(freeScheme, forKey: "LCLaunchExtensionScheme")
                    LCUtils.appGroupUserDefault.set(self.appInfo.relativeBundlePath, forKey: "LCLaunchExtensionBundleID")
                    LCUtils.appGroupUserDefault.set(uiSelectedContainer?.folderName, forKey: "LCLaunchExtensionContainerName")
                    if let urlStr {
                        LCUtils.appGroupUserDefault.set(urlStr, forKey: "LCLaunchExtensionLaunchURL")
                    }
                    LCUtils.appGroupUserDefault.set(Date.now, forKey: "LCLaunchExtensionLaunchDate")
                    var launchURLComp = URLComponents()
                    launchURLComp.scheme = freeScheme
                    launchURLComp.host = "livecontainer-launch"
                    var queryItems: [URLQueryItem] = []
                    if let bundlePath = self.appInfo.relativeBundlePath {
                        queryItems.append(URLQueryItem(name: "bundle-name", value: bundlePath))
                    }
                    if let folderName = uiSelectedContainer?.folderName {
                        queryItems.append(URLQueryItem(name: "container-folder-name", value: folderName))
                    }

                    launchURLComp.queryItems = queryItems

                    if let url = launchURLComp.url {
                        await UIApplication.shared.open(url)
                    } else {
                        throw "Unable to build URL from launchURLComp???"
                    }
                    return
                }
            }
            
            guard let ans = await delegate?.showRunWhenMultitaskAlert(), ans else {
                return
            }
        }

        await MainActor.run {
            isAppRunning = true
        }
        do {
            syncLandscapeMode(isMultitask: shouldMultitask)
            try await signApp(force: false)
            
            if let bundleIdOverride {
                UserDefaults.standard.set(bundleIdOverride, forKey: "selected")
            } else {
                UserDefaults.standard.set(self.appInfo.relativeBundlePath, forKey: "selected")
            }
            if let urlStr {
                UserDefaults.standard.setValue(urlStr, forKey: "launchAppUrlScheme")
            }
            UserDefaults.standard.set(uiSelectedContainer?.folderName, forKey: "selectedContainer")
            var jitNeeded = appInfo.isJITNeeded || appInfo.is32bit
            if let forceJIT {
                jitNeeded = forceJIT
            }
#if targetEnvironment(simulator)
            jitNeeded = false
#endif
            if jitNeeded {
                if shouldMultitask, #available(iOS 17.4, *) {
                    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                        LCUtils.launchMultitaskGuestApp(appInfo.displayName()) { pidNumber, error in
                            if let error {
                                continuation.resume(throwing: error)
                                return
                            }
                            guard let pidNumber = pidNumber else {
                                continuation.resume(throwing: "Failed to obtain PID from LiveProcess")
                                return
                            }
                            Task { @MainActor [weak self] in
                                guard let self else {
                                    continuation.resume()
                                    return
                                }
                                if let scriptData = self.jitLaunchScriptJs, !scriptData.isEmpty {
                                    await self.delegate?.jitLaunch(withPID: pidNumber.intValue, withScript: scriptData, appName: self.appInfo.displayName())
                                } else {
                                    await self.delegate?.jitLaunch(withPID: pidNumber.intValue, withScript: nil, appName: self.appInfo.displayName())
                                }
                                continuation.resume()
                            }
                        }
                    }
                } else {
                    // Non-multitask JIT flow remains unchanged
                    if let scriptData = jitLaunchScriptJs, !scriptData.isEmpty {
                        await delegate?.jitLaunch(withScript: scriptData, appName: self.appInfo.displayName(), classicMode: classicMode)
                    } else {
                        await delegate?.jitLaunch(appName: self.appInfo.displayName(), classicMode: classicMode)
                    }
                }
            } else if shouldMultitask, #available(iOS 16.0, *) {
                try await LCUtils.launchMultitaskGuestApp(appInfo.displayName())
            } else {
                if #available(iOS 26.0, *), FileManager.default.fileExists(atPath: "\(appInfo.bundlePath() ?? "")/Frameworks/MetalANGLE.framework/MetalANGLE") {
                    let fileContents = "\(appInfo.bundlePath() ?? "")/Frameworks/MetalANGLE.framework/MetalANGLE".data(using: .utf8)
                    let fileURL = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("preloadLibraries.txt")
                    try fileContents?.write(to: fileURL)
                }
                LCSharedUtils.launchToGuestApp(withClassicMode: classicMode)
            }
            
            // Record the launch time
            appInfo.lastLaunched = Date()
            await MainActor.run {
                isAppRunning = false
            }
        } catch {
            // Ensure the running flag is cleared *before* control returns to the
            // caller, so a retry right after a failed launch isn't silently
            // swallowed by the isAppRunning guard at the top of this function.
            await MainActor.run {
                isAppRunning = false
            }
            throw error
        }
    }
    
    func forceResign() async throws {
        if isAppRunning {
            return
        }
        isAppRunning = true
        defer {
            Task{ await MainActor.run {
                self.isAppRunning = false
            }}

        }
        try await signApp(force: true)
    }
    
    func signApp(force: Bool = false) async throws {
        var signError : String? = nil
        var signSuccess = false
        defer {
            Task{ await MainActor.run {
                self.isSigningInProgress = false
            }}
        }
        
        await withUnsafeContinuation({ c in
            appInfo.patchExecAndSignIfNeed(completionHandler: { success, error in
                signError = error;
                signSuccess = success;
                c.resume()
            }, progressHandler: { signProgress in
                guard let signProgress else {
                    return
                }
                self.isSigningInProgress = true
                self.observer = signProgress.observe(\.fractionCompleted) { p, v in
                    DispatchQueue.main.async {
                        self.signProgress = signProgress.fractionCompleted
                    }
                }
            }, forceSign: force)
        })
        if let signError {
            if !signSuccess {
                throw signError.loc
            }
        }
        
        // sign its tweak
        guard let tweakFolder = appInfo.tweakFolder else {
            return
        }
        
        let tweakFolderUrl : URL
        if(appInfo.isShared) {
            tweakFolderUrl = LCPath.lcGroupTweakPath.appendingPathComponent(tweakFolder)
        } else {
            tweakFolderUrl = LCPath.tweakPath.appendingPathComponent(tweakFolder)
        }
        try await LCUtils.signTweaks(tweakFolderUrl: tweakFolderUrl, force: force) { p in
            Task{ await MainActor.run {
                self.isSigningInProgress = true
            }}
        }
        
        // sign global tweak
        try await LCUtils.signTweaks(tweakFolderUrl: LCPath.tweakPath, force: force) { p in
            Task{ await MainActor.run {
                self.isSigningInProgress = true
            }}
        }
    }

    func setLocked(newLockState: Bool) async {
        // if locked state in appinfo already match with the new state, we just the change
        if appInfo.isLocked == newLockState {
            return
        }

        if newLockState {
            appInfo.isLocked = true
            delegate?.appLaunchAvailabilityDidChange()
        } else {
            // authenticate before cancelling locked state
            do {
                let result = try await LCUtils.authenticateUser()
                if !result {
                    uiIsLocked = true
                    return
                }
            } catch {
                uiIsLocked = true
                return
            }

            // auth pass, we need to cancel app's lock and hidden state
            appInfo.isLocked = false
            if appInfo.isHidden {
                await toggleHidden()
            }
            delegate?.appLaunchAvailabilityDidChange()
        }
        LCLaunchCatalogSync.syncFromSharedModel()
    }

    func toggleHidden() async {
        delegate?.closeNavigationView()
        if appInfo.isHidden {
            appInfo.isHidden = false
            uiIsHidden = false
        } else {
            appInfo.isHidden = true
            uiIsHidden = true
        }
        delegate?.changeAppVisibility(app: self)
        LCLaunchCatalogSync.syncFromSharedModel()
    }

    func loadSupportedLanguages() throws {
        let fm = FileManager.default
        if supportedLanguages != nil {
            return
        }
        supportedLanguages = []
        let fileURLs = try fm.contentsOfDirectory(at: URL(fileURLWithPath: appInfo.bundlePath()!) , includingPropertiesForKeys: nil)
        for fileURL in fileURLs {
            let attributes = try fm.attributesOfItem(atPath: fileURL.path)
            let fileType = attributes[.type] as? FileAttributeType
            if(fileType == .typeDirectory && fileURL.lastPathComponent.hasSuffix(".lproj")) {
                supportedLanguages?.append(fileURL.deletingPathExtension().lastPathComponent)
            }
        }
        
    }
    
    private func bringExistingMultitaskWindowIfNeeded(dataUUID: String, urlScheme: String?) async -> Bool {
        guard #available(iOS 16.0, *) else { return false }
        return await MainActor.run {
            if let urlScheme {
                UserDefaults.standard.setValue(urlScheme, forKey: "launchAppUrlScheme")
            }
            var found = false
            if #available(iOS 16.1, *) {
                found = MultitaskWindowManager.openExistingAppWindow(dataUUID: dataUUID)
            }
            if !found {
                found = MultitaskDockManager.shared.bringMultitaskViewToFront(uuid: dataUUID)
            }
            if let _ = urlScheme, !found  {
                UserDefaults.standard.removeObject(forKey: "launchAppUrlScheme")
            }
            return found
        }
    }
    
    static func copy(fromApp: LCAppModel, toAppInfo: LCAppInfo) {
        // copy previous configration to new app
        toAppInfo.autoSaveDisabled = true
        toAppInfo.isLocked = fromApp.appInfo.isLocked
        toAppInfo.isHidden = fromApp.appInfo.isHidden
        toAppInfo.isShared = fromApp.appInfo.isShared
        
        toAppInfo.containerInfo = fromApp.appInfo.containerInfo
        toAppInfo.tweakFolder = fromApp.appInfo.tweakFolder
        toAppInfo.dataUUID = fromApp.appInfo.dataUUID
        
        toAppInfo.spoofSDKVersion = fromApp.appInfo.spoofSDKVersion
        toAppInfo.doSymlinkInbox = fromApp.appInfo.doSymlinkInbox

        toAppInfo.selectedLanguage = fromApp.appInfo.selectedLanguage

        toAppInfo.orientationLock = fromApp.appInfo.orientationLock
        toAppInfo.dontInjectTweakLoader = fromApp.appInfo.dontInjectTweakLoader
        toAppInfo.hideLiveContainer = fromApp.appInfo.hideLiveContainer
        toAppInfo.dontLoadTweakLoader = fromApp.appInfo.dontLoadTweakLoader
        toAppInfo.dontSign = fromApp.appInfo.dontSign
        toAppInfo.doUseLCBundleId = fromApp.appInfo.doUseLCBundleId
        toAppInfo.fixFilePickerNew = fromApp.appInfo.fixFilePickerNew
        toAppInfo.fixLocalNotification = fromApp.appInfo.fixLocalNotification
        toAppInfo.fixBackgroundTaskIdentifiers = fromApp.appInfo.fixBackgroundTaskIdentifiers
        
        toAppInfo.isJITNeeded = fromApp.appInfo.isJITNeeded
        toAppInfo.jitLaunchScriptJs = fromApp.appInfo.jitLaunchScriptJs
        toAppInfo.helperProcessesSupport = fromApp.appInfo.helperProcessesSupport
        
        toAppInfo.multitaskSpecified = fromApp.appInfo.multitaskSpecified
        toAppInfo.classicMode = fromApp.appInfo.classicMode
        toAppInfo.selected32BitEmulator = fromApp.appInfo.selected32BitEmulator
        toAppInfo.remark = fromApp.appInfo.remark
        toAppInfo.autoCleanCacheOnLaunch = fromApp.appInfo.autoCleanCacheOnLaunch
        toAppInfo.lastAutoCleanDate = fromApp.appInfo.lastAutoCleanDate
        toAppInfo.autoCleanTotalBytesSaved = fromApp.appInfo.autoCleanTotalBytesSaved
        toAppInfo.debugModeEnabled = fromApp.appInfo.debugModeEnabled
        toAppInfo.exportTweakSymbolsGlobally = fromApp.appInfo.exportTweakSymbolsGlobally
        toAppInfo.sourceURL = fromApp.appInfo.sourceURL
        toAppInfo.ignoredUpdateVersion = fromApp.appInfo.ignoredUpdateVersion
        
        toAppInfo.lastLaunched = fromApp.appInfo.lastLaunched
        
        toAppInfo.autoSaveDisabled = false
        toAppInfo.save()
    }
}
