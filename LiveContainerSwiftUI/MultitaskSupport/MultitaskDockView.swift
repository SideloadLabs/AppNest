//
//  MultitaskDockView.swift
//  LiveContainer
//
//  Created by boa-z on 2025/6/28.
//

import Foundation
import SwiftUI
import UIKit
import Combine

// MARK: - App Info Provider
@MainActor
final class AppInfoProvider {
    
    static let shared = AppInfoProvider()
    
    private var infoCacheByUUID = [String: LCAppInfo]()
    private var infoCacheByName = [String: LCAppInfo]()
    
    private init() {}
    
    public func findAppInfo(appName: String, dataUUID: String) -> LCAppInfo? {
        if let appInfo = findAppInfoFromSharedModel(appName: appName, dataUUID: dataUUID) {
            return appInfo
        }
        if let appInfo = findAppInfo(byUUID: dataUUID) {
            return appInfo
        }
        return findAppInfo(byName: appName)
    }
    
    public func findAppInfo(byUUID dataUUID: String) -> LCAppInfo? {
        if let cachedInfo = infoCacheByUUID[dataUUID] {
            return cachedInfo
        }
        
        guard let appGroupPath = LCSharedUtils.appGroupPath()?.path else { return nil }
        
        let searchPaths = [
            "\(appGroupPath)/LiveContainer/Data/Application/\(dataUUID)/LCAppInfo.plist",
            "\(appGroupPath)/Containers/\(dataUUID)/LCAppInfo.plist",
            "\(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.path ?? "")/Data/Application/\(dataUUID)/LCAppInfo.plist"
        ]
        
        for path in searchPaths {
            if FileManager.default.fileExists(atPath: path),
               let appInfoDict = NSDictionary(contentsOfFile: path),
               let bundlePath = appInfoDict["bundlePath"] as? String,
               let appInfo = LCAppInfo(bundlePath: bundlePath) {
                infoCacheByUUID[dataUUID] = appInfo
                return appInfo
            }
        }
        return nil
    }

    public func findAppInfo(byName appName: String) -> LCAppInfo? {
        if let cachedInfo = infoCacheByName[appName] {
            return cachedInfo
        }

        var searchPaths: [String] = []
        if let appGroupPath = LCSharedUtils.appGroupPath()?.path {
            searchPaths.append("\(appGroupPath)/LiveContainer/Applications")
        }
        if let docPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.path {
            searchPaths.append("\(docPath)/Applications")
        }

        for appsPath in searchPaths {
            guard let appDirs = try? FileManager.default.contentsOfDirectory(atPath: appsPath) else { continue }
            
            for appDir in appDirs where appDir.hasSuffix(".app") {
                if let appInfo = LCAppInfo(bundlePath: "\(appsPath)/\(appDir)"), appInfo.displayName() == appName {
                    infoCacheByName[appName] = appInfo
                    return appInfo
                }
            }
        }
        return nil
    }

    private func findAppInfoFromSharedModel(appName: String, dataUUID: String) -> LCAppInfo? {
        let allApps = DataManager.shared.model.apps + DataManager.shared.model.hiddenApps
        
        for appModel in allApps {
            if appModel.appInfo.containers.contains(where: { $0.folderName == dataUUID }) {
                return appModel.appInfo
            }
        }
        
        for appModel in allApps {
            if appModel.appInfo.displayName() == appName {
                return appModel.appInfo
            }
        }
        return nil
    }
    
    public func clearCache() {
        infoCacheByUUID.removeAll()
        infoCacheByName.removeAll()
    }
}

// MARK: - App Model for Dock
@MainActor @objc final class DockAppModel: NSObject, ObservableObject, Identifiable {
    let id = UUID()
    @objc let appName: String
    @objc let appUUID: String
    let appInfo: LCAppInfo?
    let view: UIView?
    
    @objc init(appName: String, appUUID: String, appInfo: LCAppInfo? = nil, view: UIView?) {
        self.appName = appName
        self.appUUID = appUUID
        self.appInfo = appInfo
        self.view = view
        super.init()
    }
}

// MARK: - Host System Overlays
// Host status bar / home indicator visibility, applied by the root SwiftUI view.
@objc public class LCHostSystemOverlayState: NSObject, ObservableObject {
    @objc public static let shared = LCHostSystemOverlayState()
    @Published public private(set) var statusBarHidden = false
    @Published public private(set) var homeIndicatorHidden = false

    // Returns true if anything changed.
    func update(statusBarHidden: Bool, homeIndicatorHidden: Bool) -> Bool {
        guard statusBarHidden != self.statusBarHidden || homeIndicatorHidden != self.homeIndicatorHidden else { return false }
        self.statusBarHidden = statusBarHidden
        self.homeIndicatorHidden = homeIndicatorHidden
        return true
    }
}

// LCFullscreenStatusBarMode values
enum LCFullscreenStatusBarMode: Int {
    case followApp = 0
    case alwaysHide = 1
    case alwaysShow = 2
}

struct LCHostSystemOverlayModifier: ViewModifier {
    @ObservedObject var state = LCHostSystemOverlayState.shared

    func body(content: Content) -> some View {
        if #available(iOS 16.0, *) {
            content
                .statusBarHidden(state.statusBarHidden)
                .persistentSystemOverlays(state.homeIndicatorHidden ? .hidden : .automatic)
        } else {
            content.statusBarHidden(state.statusBarHidden)
        }
    }
}

// MARK: - MultitaskDockView Manager
@available(iOS 16.0, *)
@objc public class MultitaskDockManager: NSObject, ObservableObject {
     //⭐️⭐️⭐️⤵️
     @Published var menuUpdateTrigger: UUID = UUID()
    @objc public func refreshMenu() {
        DispatchQueue.main.async {
            self.menuUpdateTrigger = UUID()
        }
    }
    //⭐️⭐️⭐️⤴️
    
    @objc public static let shared = MultitaskDockManager()
    
    @Published var apps: [DockAppModel] = []
    @Published var isVisible: Bool = false
    @Published @objc var isCollapsed: Bool = false
    @Published var isDockHidden: Bool = false
    @Published var settingsChanged: Bool = false

    @objc public var windowHostingView = VirtualWindowsHostView()
    internal var hostingController: UIHostingController<AnyView>?
    private var systemOverlayTimer: Timer?

    public struct Constants {
        // MARK: - Layout & Sizing
        static let defaultDockWidth: CGFloat = 90.0
        static let minAdaptiveDockWidth: CGFloat = 50.0
        static let minAdaptiveIconSize: CGFloat = 10.0
        static let maxIconSize: CGFloat = 100.0
        static let minCollapsedHeight: CGFloat = 60.0
        static let minCollapsedButtonSize: CGFloat = 44.0
        static let maxCollapsedButtonSize: CGFloat = 80.0
        static let initialDockShowHeight: CGFloat = 120.0

        // MARK: - Margins & Padding
        static let adaptiveWidthVerticalMargin: CGFloat = 20.0
        static let dockVerticalMargin: CGFloat = 30.0
        static let dockContentSpacing: CGFloat = 8.0
        static let dockVerticalPadding: CGFloat = 30.0
        // Extra padding is derived from dockVerticalPadding to match the SwiftUI layout exactly
        
        // MARK: - Ratios & Factors
        static let iconToWidthRatio: CGFloat = 0.75
        static let collapsedButtonToWidthRatio: CGFloat = 0.7
        static let maxHeightRatioOfAvailableArea: CGFloat = 0.85
        
        // MARK: - Animation & Interaction
        static var dockHiddenOffset: CGFloat {
            get {
                let ans = LCUtils.appGroupUserDefault.double(forKey: "LCDockWidth")
                if ans != 0 {
                    return ans * 2 / 3
                } else {
                    return 50
                }
            }
        }
        static var hideGestureThreshold: CGFloat {
            get {
                let ans = LCUtils.appGroupUserDefault.double(forKey: "LCDockWidth")
                if ans != 0 {
                    return ans / 5
                } else {
                    return 16
                }
            }
        }
        static let edgeSwipeThreshold: CGFloat = 30.0
        
        static let standardAnimationDuration: TimeInterval = 0.3
        static let longAnimationDuration: TimeInterval = 0.4
        static let shortAnimationDuration1: TimeInterval = 0.15
        static let shortAnimationDuration2: TimeInterval = 0.1
        
        static let standardSpringDamping: CGFloat = 0.8
        static let showHideSpringDamping: CGFloat = 0.7
        static let standardSpringVelocity: CGFloat = 0.3
        static let showHideSpringVelocity: CGFloat = 0.5
        
        static let initialScale: CGFloat = 0.8
        static let bringToFrontScale: CGFloat = 1.02
    }
    
    // Original dock width from user settings (without auto-adjustment)
    private var originalDockWidth: CGFloat {
        let storedValue = LCUtils.appGroupUserDefault.double(forKey: "LCDockWidth")
        return storedValue > 0 ? CGFloat(storedValue) : Constants.defaultDockWidth
    }
    
    // Calculate adaptive dock width (auto-adjust when exceeding safe area)
    public var dockWidth: CGFloat {
        guard !apps.isEmpty else { return originalDockWidth }
        
        let totalVerticalMargin = Constants.adaptiveWidthVerticalMargin * 2
        let availableHeight = self.safeAreaHeight - totalVerticalMargin
        
        let maxSafeHeight = availableHeight * Constants.maxHeightRatioOfAvailableArea
        
        let userWidth = originalDockWidth
        let iconSize = calculateIconSize(for: userWidth)
        let requiredHeight = expandedDockHeight(for: userWidth, iconSize: iconSize)
        
        if requiredHeight > maxSafeHeight && !apps.isEmpty {
            let buttonSize = calculateButtonSize(for: userWidth)
            let baseHeight = expandedDockBaseHeight(for: userWidth, buttonSize: buttonSize)
            let availableForIcons = maxSafeHeight - baseHeight
            let maxAllowedIconSize = availableForIcons / CGFloat(apps.count)
            
            let targetIconSize = max(Constants.minAdaptiveIconSize, maxAllowedIconSize)
            
            let targetWidth = targetIconSize / Constants.iconToWidthRatio
            
            return max(Constants.minAdaptiveDockWidth, targetWidth)
        }
        
        return userWidth
    }
    
    // Calculate icon size based on dock width
    private func calculateIconSize(for width: CGFloat) -> CGFloat {
        let iconSize = width * Constants.iconToWidthRatio
        return max(Constants.minAdaptiveIconSize, min(Constants.maxIconSize, iconSize))
    }

    private func calculateButtonSize(for width: CGFloat) -> CGFloat {
        let targetSize = width * Constants.collapsedButtonToWidthRatio
        return max(Constants.minCollapsedButtonSize, min(Constants.maxCollapsedButtonSize, targetSize))
    }

    private func expandedDockBaseHeight(for width: CGFloat, buttonSize: CGFloat) -> CGFloat {
        let spacingCount = max(self.apps.count + 1, 0)
        let totalSpacingHeight = CGFloat(spacingCount) * Constants.dockContentSpacing
        return Constants.dockVerticalPadding + buttonSize * 2 + totalSpacingHeight
    }

    private func expandedDockHeight(for width: CGFloat, iconSize: CGFloat) -> CGFloat {
        let buttonSize = calculateButtonSize(for: width)
        let baseHeight = expandedDockBaseHeight(for: width, buttonSize: buttonSize)
        let iconHeight = CGFloat(self.apps.count) * iconSize
        return baseHeight + iconHeight
    }

    private func collapsedDockHeight(for width: CGFloat) -> CGFloat {
        let buttonSize = calculateButtonSize(for: width)
        return Constants.dockVerticalPadding + buttonSize
    }
    

    // Calculate adaptive icon size
    public var adaptiveIconSize: CGFloat {
        return calculateIconSize(for: dockWidth)
    }

    public var keyWindow: UIWindow? {
        (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.windows.first
    }

    public var safeAreaInsets: UIEdgeInsets {
        if #available(iOS 11.0, *) {
            return keyWindow?.safeAreaInsets ?? .zero
        }
        return .zero
    }

    private var safeAreaHeight: CGFloat {
        keyWindow!.bounds.height - safeAreaInsets.top - safeAreaInsets.bottom
    }
    
    override init() {
        super.init()
        keyWindow!.rootViewController!.view.subviews.first!.addSubview(self.windowHostingView)
        setupDockView()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(userDefaultsDidChange),
            name: UserDefaults.didChangeNotification,
            object: LCUtils.appGroupUserDefault
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(deviceOrientationDidChange),
            name: UIDevice.orientationDidChangeNotification,
            object: nil
        )
        // Client settings have no reliable change callback across iOS versions, so poll.
        systemOverlayTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
            self?.updateHostSystemOverlays()
        }
    }

    // Hide host status bar / home indicator when the frontmost window is in full screen.
    @objc public func updateHostSystemOverlays() {
        var hideStatusBar = false
        var hideHomeIndicator = false
        if isDockEnabled(), isCollapsed,
           let frontView = windowHostingView.subviews.last, !frontView.isHidden, frontView.alpha > 0.1,
           let vc = frontView._viewDelegate() as? DecoratedAppSceneViewController, vc.isMaximized {
            let mode = LCFullscreenStatusBarMode(rawValue: LCUtils.appGroupUserDefault.integer(forKey: "LCFullscreenStatusBarMode")) ?? .followApp
            switch mode {
            case .followApp:
                hideStatusBar = vc.appSceneVC.clientPrefersStatusBarHidden()
                hideHomeIndicator = vc.appSceneVC.clientPrefersHomeIndicatorAutoHidden()
            case .alwaysHide:
                hideStatusBar = true
                hideHomeIndicator = true
            case .alwaysShow:
                break
            }
        }
        guard LCHostSystemOverlayState.shared.update(statusBarHidden: hideStatusBar, homeIndicatorHidden: hideHomeIndicator) else { return }
        // Host safe area may change with the status bar; refresh maximized windows after it settles.
        DispatchQueue.main.asyncAfter(deadline: .now() + Constants.standardAnimationDuration) {
            self.apps.forEach { app in
                if let vc = app.view?._viewDelegate() as? DecoratedAppSceneViewController, vc.isMaximized {
                    vc.updateVerticalConstraints()
                }
        registerGuestTouchObserver()
            }
        }
    }

    deinit {
        systemOverlayTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
        NotificationCenter.default.removeObserver(self, name: UIDevice.orientationDidChangeNotification, object: nil)
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterRemoveObserver(center, Unmanaged.passUnretained(self).toOpaque(), nil, nil)
    }

    private func registerGuestTouchObserver() {
        guard !isObservingGuestTouches else { return }
        isObservingGuestTouches = true
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterAddObserver(
            center,
            Unmanaged.passUnretained(self).toOpaque(),
            { _, _, _, _, _ in
                Task { @MainActor in
                    MultitaskDockManager.shared.noteGuestTouchActivity()
                }
            },
            Self.guestTouchNotificationName as CFString,
            nil,
            .deliverImmediately
        )
    }

    @objc nonisolated private func deviceOrientationDidChange() {
        Task { @MainActor [weak self] in
            guard let self, self.isVisible else { return }
            self.updateDockFrame()
        }
    }
    
    @objc nonisolated private func userDefaultsDidChange() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.settingsChanged.toggle()
            if !self.isAutoHideEnabled || self.isHideCollapsedDockEnabled {
                self.cancelAutoHideTimer()
                if self.isAutoHidden {
                    self.isAutoHidden = false
                }
            } else if self.isVisible && self.isCollapsed && self.isDockHidden && !self.isAutoHidden {
                self.scheduleAutoHideIfNeeded()
            }
            if self.isVisible {
                self.updateDockFrame()
            }
        }
    }
    
    private func setupDockView() {
        let dockView = AnyView(MultitaskDockSwiftView()
            .environmentObject(self))
        
        let controller = UIHostingController(rootView: dockView)
        controller.view.autoresizingMask = [.flexibleTopMargin, .flexibleLeftMargin, .flexibleRightMargin, .flexibleBottomMargin]
        controller.view.backgroundColor = .clear

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleDockPan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.cancelsTouchesInView = true
        controller.view.addGestureRecognizer(pan)
        self.dockPanGesture = pan
        self.hostingController = controller
    }

    private func updateDockFrame(animated: Bool = true) {
        guard let hostingController = hostingController,
              let screenBounds = keyWindow?.bounds else { return }
        let currentDockWidth = self.dockWidth
        
        let dockHeight = calculateTargetDockHeight(forWidth: currentDockWidth)

        let currentFrame = hostingController.view.frame
        let isOnRightSide = (currentFrame.midX > screenBounds.width / 2) || (currentFrame.isEmpty)
        let targetX = calculateTargetX(isDockHidden: self.isDockHidden,
                                    isOnRightSide: isOnRightSide,
                                    dockWidth: currentDockWidth,
                                    screenWidth: screenBounds.width)

        let targetY = calculateTargetY(for: currentFrame,
                                    dockHeight: dockHeight,
                                    screenHeight: screenBounds.height)
        
        let newFrame = CGRect(x: targetX, y: targetY, width: currentDockWidth, height: dockHeight)
        
        applyNewFrame(newFrame, for: hostingController, animated: animated)
        syncInteractionAndWakeOverlays(animated: animated)
    }

    // MARK: - Frame Calculation Helpers

    private func calculateTargetDockHeight(forWidth width: CGFloat) -> CGFloat {
        if isCollapsed {
            let collapsedHeight = collapsedDockHeight(for: width)
            return max(Constants.minCollapsedHeight, collapsedHeight)
        } else {
            let currentIconSize = calculateIconSize(for: width)
            return expandedDockHeight(for: width, iconSize: currentIconSize)
        }
    }

    func calculateTargetX(isDockHidden: Bool, isOnRightSide: Bool, dockWidth: CGFloat, screenWidth: CGFloat) -> CGFloat {

        let safeInsets = self.safeAreaInsets
        var ans : CGFloat
        if isOnRightSide {
            ans = screenWidth - dockWidth
            if self.hostingController?.view.window?.windowScene?.lcInterfaceOrientation == UIInterfaceOrientation.landscapeLeft {
                ans -= safeInsets.right
            }
            
            if isDockHidden {
                ans += Constants.dockHiddenOffset
            }
        } else {
            ans = 0
            if self.hostingController?.view.window?.windowScene?.lcInterfaceOrientation == UIInterfaceOrientation.landscapeRight {
                ans += safeInsets.left
            }
            if isDockHidden {
                ans -= Constants.dockHiddenOffset
            }
        }
        
        return ans;

    }

    private func calculateTargetY(for currentFrame: CGRect, dockHeight: CGFloat, screenHeight: CGFloat) -> CGFloat {
        let safeAreaMinY = self.safeAreaInsets.top + Constants.dockVerticalMargin
        let safeAreaMaxY = screenHeight - self.safeAreaInsets.bottom - dockHeight - Constants.dockVerticalMargin
        
        if currentFrame.height > 0 {
            let desiredY = currentFrame.midY - dockHeight / 2
            return max(safeAreaMinY, min(safeAreaMaxY, desiredY))
        } else {
            let safeAreaCenterY = safeAreaMinY + (safeAreaMaxY - safeAreaMinY) / 2
            return max(safeAreaMinY, min(safeAreaMaxY, safeAreaCenterY - dockHeight / 2))
        }
    }

    private func applyNewFrame(_ newFrame: CGRect, for hostingController: UIHostingController<AnyView>, animated: Bool) {
        if animated {
            UIView.animate(
                withDuration: Constants.standardAnimationDuration,
                delay: 0,
                usingSpringWithDamping: Constants.standardSpringDamping,
                initialSpringVelocity: Constants.standardSpringVelocity,
                options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState]
            ) {
                hostingController.view.frame = newFrame
            }
        } else {
            hostingController.view.frame = newFrame
        }
    }
    
    @objc public func addRunningApp(_ appName: String, appUUID: String, view: UIView?) {
        let appInfo = AppInfoProvider.shared.findAppInfo(appName: appName, dataUUID: appUUID)
        addRunningAppWithInfo(appInfo, appUUID: appUUID, view: view)
    }
    
    @objc public func removeRunningApp(_ appUUID: String) {
        guard isDockEnabled() else { return }
        
        self.apps.removeAll { $0.appUUID == appUUID }
        
        if self.apps.isEmpty {
            self.hideDock()
        } else if self.isVisible {
            self.updateDockFrame()
        }
    }
    
    @objc public func showDock() {
        guard isDockEnabled() else { return }
        guard !isVisible, let hostingController = hostingController else { return }
        
        guard let keyWindow = self.keyWindow else { return }
        
        self.isVisible = true
        self.isAutoHidden = false
        
        let screenBounds = keyWindow.bounds
        let currentDockWidth = self.dockWidth
        let initialHeight = Constants.initialDockShowHeight
        
        // If not already in view hierarchy, add it
        if hostingController.view.superview == nil {
            keyWindow.addSubview(hostingController.view)
            hostingController.view.frame = CGRect(
                x: screenBounds.width - currentDockWidth,
                y: (screenBounds.height - initialHeight) / 2,
                width: currentDockWidth,
                height: initialHeight
            )
        }
        
        self.updateDockFrame(animated: false) 
        
        self.setupEdgeGestureRecognizers()
        
        hostingController.view.alpha = 0
        let initialScale = Constants.initialScale
        hostingController.view.transform = CGAffineTransform(scaleX: initialScale, y: initialScale)
        
        UIView.animate(
            withDuration: Constants.standardAnimationDuration,
            delay: 0,
            usingSpringWithDamping: Constants.showHideSpringDamping,
            initialSpringVelocity: Constants.showHideSpringVelocity,
            options: .curveEaseOut
        ) {
            hostingController.view.alpha = 1
            hostingController.view.transform = .identity
        }
        self.scheduleAutoHideIfNeeded()
    }
    
    @objc public func hideDock() {
        guard isVisible, let hostingController = hostingController else { return }
        self.cancelAutoHideTimer()
        self.isAutoHidden = false
        self.isDockHidden = false
        self.removeTrackedEdgeGestures()
        
        UIView.animate(
            withDuration: Constants.standardAnimationDuration,
            delay: 0,
            usingSpringWithDamping: Constants.showHideSpringDamping,
            initialSpringVelocity: Constants.showHideSpringVelocity,
            options: .curveEaseOut
        ) {
            hostingController.view.alpha = 0
            let finalScale = Constants.initialScale
            hostingController.view.transform = CGAffineTransform(scaleX: finalScale, y: finalScale)
            // Move off-screen to hide, but keep in view hierarchy
            let screenBounds = self.keyWindow?.bounds ?? .zero
            let currentDockWidth = self.dockWidth
            let targetX = self.calculateTargetX(isDockHidden: true, isOnRightSide: hostingController.view.frame.midX > screenBounds.width / 2, dockWidth: currentDockWidth, screenWidth: screenBounds.width)
            let targetY = hostingController.view.frame.origin.y // Keep current Y
            hostingController.view.frame.origin = CGPoint(x: targetX, y: targetY)
        } completion: { _ in
            self.isVisible = false
            hostingController.view.transform = .identity
        }
    }

    private func cancelAutoHideTimer() {
        autoHideGeneration &+= 1
        autoHideWorkItem?.cancel()
        autoHideWorkItem = nil
    }

    func scheduleAutoHideIfNeeded() {
        cancelAutoHideTimer()
        guard isVisible, isCollapsed, isDockHidden, isAutoHideEnabled, !isHideCollapsedDockEnabled, !isUserInteracting, !isAutoHidden else {
            return
        }
        let generation = autoHideGeneration
        let delay = autoHideDelaySeconds
        let workItem = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.autoHideGeneration == generation else { return }
                self.autoHideWorkItem = nil
                guard self.isVisible, self.isCollapsed, self.isDockHidden, self.isAutoHideEnabled, !self.isHideCollapsedDockEnabled, !self.isUserInteracting else {
                    return
                }
                self.isAutoHidden = true
                self.syncInteractionAndWakeOverlays()
            }
        }
        autoHideWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    @objc public func noteHostTouchActivity() {
        if dockPanGesture?.state != .began && dockPanGesture?.state != .changed {
            isUserInteracting = false
        }
        guard isVisible, isCollapsed, isDockHidden, isAutoHideEnabled, !isHideCollapsedDockEnabled else {
            return
        }
        let now = CACurrentMediaTime()
        if !isAutoHidden && (now - lastActivityResetTime) < 0.25 {
            return
        }
        noteUserActivity(wakeDock: true)
    }

    @objc public func noteGuestTouchActivity() {
        guard isVisible else { return }
        noteHostTouchActivity()
    }

    func noteUserActivity(wakeDock: Bool = true) {
        guard isVisible else { return }
        if wakeDock && isAutoHidden {
            isAutoHidden = false
            syncInteractionAndWakeOverlays()
        }
        lastActivityResetTime = CACurrentMediaTime()
        scheduleAutoHideIfNeeded()
    }

    @objc public func animateFrame(to finalFrame: CGRect) {
        guard let hostingController = self.hostingController else { return }
        
        UIView.animate(
            withDuration: Constants.standardAnimationDuration,
            delay: 0,
            usingSpringWithDamping: Constants.standardSpringDamping,
            initialSpringVelocity: Constants.standardSpringVelocity,
            options: .curveEaseOut
        ) {
            hostingController.view.frame = finalFrame
        }
    }

    @objc public func updateFrameAfterAnimation(finalOffset: CGSize) {
        guard let hostingController = self.hostingController else { return }
        
        let newFrame = hostingController.view.frame.offsetBy(dx: finalOffset.width, dy: finalOffset.height)
        
        hostingController.view.frame = newFrame
    }

    func handleSwipeToHideOrShowGesture(for originalFrame: CGRect, translation: CGSize) -> Bool {
        let screenWidth = keyWindow!.bounds.width
        let isOnRightSide = originalFrame.origin.x > screenWidth / 2
        let isSwipingAway = (isOnRightSide && translation.width > 0) || (!isOnRightSide && translation.width < 0)
        
        if isSwipingAway {
            guard !self.isDockHidden else { return false }
            self.hideDockToSide()
            let impactFeedback = UIImpactFeedbackGenerator(style: .medium)
            impactFeedback.impactOccurred()
            return true
        } else {
            guard self.isDockHidden else { return false }
            self.showDockFromHidden()
            let impactFeedback = UIImpactFeedbackGenerator(style: .light)
            impactFeedback.impactOccurred()
            return true
        }
    }
    
    // Check if gesture is for cross-screen movement (left to right or vice versa)
    func isPositionChangeGesture(for originalFrame: CGRect, translation: CGSize) -> Bool {
        
        let screenWidth = keyWindow!.bounds.width
        let isOnRightSide = originalFrame.origin.x > screenWidth / 2
        
        guard !self.isDockHidden else { return false }
        
        let isMovingToOtherSide = (isOnRightSide && translation.width < 0) || (!isOnRightSide && translation.width > 0)
        guard isMovingToOtherSide else { return false }
        
        let draggedX = originalFrame.origin.x + translation.width
        let screenCenter = screenWidth / 2
        
        if isOnRightSide {
            return draggedX < screenCenter
        } else {
            return (draggedX + originalFrame.width) > screenCenter
        }
    }
    
    // Find and bring corresponding multitask view to front
    func bringMultitaskViewToFront(uuid: String, from center: CGPoint? = nil) -> Bool {
        guard let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene else {
            return false
        }

        for window in windowScene.windows {
            if let targetView = findMultitaskView(in: window, withUUID: uuid) {
                passURLSchemeToView(targetView)
                animateViewAppearance(targetView, from: center, in: window)
                return true
            }
        }
        
        return false
    }

    private func passURLSchemeToView(_ view: UIView) {
        if let launchUrl = UserDefaults.standard.string(forKey: "launchAppUrlScheme") {
            UserDefaults.standard.removeObject(forKey: "launchAppUrlScheme")
            if let decoratedVC = view._viewDelegate() as? DecoratedAppSceneViewController {
                decoratedVC.appSceneVC.openURLScheme(launchUrl)
            }
        }
    }

    private func animateViewAppearance(_ view: UIView, from center: CGPoint?, in window: UIWindow) {
        let isHidden = view.isHidden || view.alpha < 0.1
        let decoratedVC = view._viewDelegate() as? DecoratedAppSceneViewController
        let isMaximized = decoratedVC?.isMaximized ?? false
        
        // when a fullscreen multitask app is brought to front, optionally hide other windows
        if UserDefaults.lcShared().bool(forKey: "LCMaxOneAppOnStage") && isMaximized {
            MultitaskDockManager.shared.minimizeAllWindows(except: decoratedVC)
        }
        
        if isHidden {
            view.layer.removeAllAnimations()
            view.isHidden = true
            view.transform = .identity
            let origFrame = view.frame
            let pipManager = PiPManager.shared!
            if let decoratedVC = view._viewDelegate(), pipManager.isPiP(withDecoratedVC: decoratedVC) {
                pipManager.stopPiP()
            } else {
                view.transform = CGAffineTransform(scaleX: 0.1, y: 0.1)
                view.isHidden = false
                let smaller = min(view.frame.size.width, view.frame.size.height)
                view.frame.size = CGSize(width: smaller, height: smaller)
                if let center { view.center = center }
            }
            
            self.bringViewToFront(view, in: window)
            UIView.animate(
                withDuration: Constants.standardAnimationDuration,
                delay: 0,
                usingSpringWithDamping: 1.0,
                initialSpringVelocity: 0,
                options: .curveEaseInOut,
                animations: {
                    view.alpha = 1.0
                    view.transform = .identity
                    view.frame = origFrame
                }
            )
        } else {
            bringViewToFront(view, in: window)
            
            UIView.animate(withDuration: Constants.shortAnimationDuration1, animations: {
                let scale = Constants.bringToFrontScale
                view.transform = CGAffineTransform(scaleX: scale, y: scale)
            }) { _ in
                UIView.animate(withDuration: Constants.shortAnimationDuration2) {
                    view.transform = .identity
                }
            }
        }
    }

    private func bringViewToFront(_ view: UIView, in window: UIWindow) {
        if let superview = view.superview {
            superview.bringSubviewToFront(view)
        }
        if let windowSuperview = window.superview {
            windowSuperview.bringSubviewToFront(window)
        }
    }
    
    // Recursively find multitask view
    private func findMultitaskView(in view: UIView, withUUID uuid: String) -> UIView? {
        apps.first { $0.appUUID == uuid }?.view
    }
    
    // Get view's dataUUID property through reflection
    private func getDataUUID(from view: UIView) -> String? {
        let mirror = Mirror(reflecting: view)
        
        if let child = (mirror.children.first { $0.label == "dataUUID" })?.value as? String {
            return child
        }
        
        if view.responds(to: NSSelectorFromString("dataUUID")) {
            return view.value(forKey: "dataUUID") as? String
        }
        
        return nil
    }
    
    @objc public func addRunningAppWithInfo(_ appInfo: LCAppInfo?, appUUID: String, view: UIView?) {
        guard isDockEnabled() else { return }
        
        if apps.contains(where: { $0.appUUID == appUUID }) {
            return
        }
        
        let appName = appInfo?.displayName() ?? "Unknown App"
        let appModel = DockAppModel(appName: appName, appUUID: appUUID, appInfo: appInfo, view: view)
        
        self.apps.append(appModel)
        
        if self.apps.count == 1 {
            self.showDock()
        } else if self.isVisible {
            self.updateDockFrame()
        }
    }
    
    @objc public func minimizeAllWindows(except: DecoratedAppSceneViewController? = nil) {
        self.noteUserActivity(wakeDock: true)
        self.apps.forEach { app in
            if let vc = app.view?._viewDelegate() as? DecoratedAppSceneViewController,
               vc != except {
                app.view?.layer.removeAllAnimations()
                vc.minimizeWindow()
            }
        }
    }
    
    @objc public func toggleDockCollapse() {
        self.isCollapsed.toggle()
        if !self.isCollapsed {
            self.cancelAutoHideTimer()
            self.isAutoHidden = false
        }
        self.updateDockFrame()
        self.notifyDockCollapseChanged()
        self.syncInteractionAndWakeOverlays()
        if self.isCollapsed && self.isDockHidden {
            self.scheduleAutoHideIfNeeded()
        }
    }
    
    @objc public func notifyDockCollapseChanged() {
        self.updateDockFrame()
        // find fullscreen apps and hide its UINavigationBar
        self.apps.forEach { app in
            if let vc = app.view?._viewDelegate() as? DecoratedAppSceneViewController, vc.isMaximized {
                vc.updateVerticalConstraints()
            }
        }
        updateHostSystemOverlays()
    }

    // Toggle dock hide/show state
    @objc public func toggleDockVisibility() {
        self.isDockHidden.toggle()
        if self.isDockHidden {
            self.isAutoHidden = false
            self.updateDockFrame()
            self.syncInteractionAndWakeOverlays()
            self.scheduleAutoHideIfNeeded()
        } else {
            self.cancelAutoHideTimer()
            self.isAutoHidden = false
            self.updateDockFrame()
            self.syncInteractionAndWakeOverlays()
        }
    }
    
    @objc public func showDockFromHidden() {
        self.cancelAutoHideTimer()
        self.isDockHidden = false
        self.isAutoHidden = false
        self.updateDockFrame()
        self.syncInteractionAndWakeOverlays()
    }
    
    @objc public func hideDockToSide() {
        self.cancelAutoHideTimer()
        self.isAutoHidden = false
        self.isDockHidden = true
        self.updateDockFrame()
        self.syncInteractionAndWakeOverlays()
        self.scheduleAutoHideIfNeeded()
    }

    private func removeTrackedEdgeGestures() {
        if let left = leftEdgeGesture {
            left.view?.removeGestureRecognizer(left)
            leftEdgeGesture = nil
        }
        if let right = rightEdgeGesture {
            right.view?.removeGestureRecognizer(right)
            rightEdgeGesture = nil
        }
        edgeWakeView?.removeFromSuperview()
        edgeWakeView = nil
        edgeWakeTapGesture = nil
    }
    
    // Add edge gesture recognition areas & a host-owned edge wake strip only when the dock is completely invisible
    private func setupEdgeGestureRecognizers() {
        removeTrackedEdgeGestures()
        guard let keyWindow = self.keyWindow else { return }
        
        if isVisible && isCompletelyInvisible {
            let dockFrame = hostingController?.view.frame ?? .zero
            let isOnRightSide = (dockFrame.midX > keyWindow.bounds.width / 2) || dockFrame.isEmpty

            if dockFrame.isEmpty || !isOnRightSide {
                let leftEdgeGesture = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handleEdgeSwipe(_:)))
                leftEdgeGesture.edges = .left
                leftEdgeGesture.cancelsTouchesInView = false
                keyWindow.addGestureRecognizer(leftEdgeGesture)
                self.leftEdgeGesture = leftEdgeGesture
            }

            if dockFrame.isEmpty || isOnRightSide {
                let rightEdgeGesture = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handleEdgeSwipe(_:)))
                rightEdgeGesture.edges = .right
                rightEdgeGesture.cancelsTouchesInView = false
                keyWindow.addGestureRecognizer(rightEdgeGesture)
                self.rightEdgeGesture = rightEdgeGesture
            }

            updateEdgeWakeView(forDockFrame: dockFrame)
        }
    }

    /// Maintains a thin, visually imperceptible host-owned view (`alpha = 0.015 > 0.01`) above
    /// `windowHostingView` along the dock's screen edge when completely invisible (`opacity == 0`)
    /// so BackBoardD routes edge taps and inward swipes to LiveContainer even over fullscreen guest apps.
    private func updateEdgeWakeView(forDockFrame dockFrame: CGRect) {
        guard isVisible, isCompletelyInvisible, let keyWindow = self.keyWindow else {
            edgeWakeView?.removeFromSuperview()
            edgeWakeView = nil
            edgeWakeTapGesture = nil
            return
        }

        let wakeView: UIView
        if let existing = edgeWakeView {
            wakeView = existing
            if wakeView.superview !== keyWindow {
                keyWindow.addSubview(wakeView)
            }
        } else {
            let created = UIView()
            created.backgroundColor = UIColor(white: 0.5, alpha: 0.015)
            created.isUserInteractionEnabled = true

            let pan = UIPanGestureRecognizer(target: self, action: #selector(handleEdgeWakePan(_:)))
            created.addGestureRecognizer(pan)

            keyWindow.addSubview(created)
            edgeWakeView = created
            wakeView = created
        }

        let shouldAllowTapWake = isHideCollapsedDockEnabled && isCollapsed && isDockHidden
        if shouldAllowTapWake {
            if edgeWakeTapGesture == nil {
                let tap = UITapGestureRecognizer(target: self, action: #selector(handleEdgeWakeTap(_:)))
                wakeView.addGestureRecognizer(tap)
                edgeWakeTapGesture = tap
            }
        } else if let tap = edgeWakeTapGesture {
            wakeView.removeGestureRecognizer(tap)
            edgeWakeTapGesture = nil
        }

        let screenBounds = keyWindow.bounds
        let isOnRightSide = (dockFrame.midX > screenBounds.width / 2) || dockFrame.isEmpty
        let stripWidth: CGFloat = isHideCollapsedDockEnabled ? 20.0 : 14.0
        let safeTop = safeAreaInsets.top + 8.0
        let safeBottom = safeAreaInsets.bottom + 8.0
        let maxHeight = max(140.0, screenBounds.height - safeTop - safeBottom)
        let stripHeight = min(max(160.0, dockFrame.height + 80.0), maxHeight)
        let centerY = dockFrame.height > 0 ? dockFrame.midY : screenBounds.midY
        let clampedY = max(safeTop, min(screenBounds.height - safeBottom - stripHeight, centerY - stripHeight / 2.0))
        let stripX = isOnRightSide ? (screenBounds.width - stripWidth) : 0.0

        wakeView.frame = CGRect(x: stripX, y: clampedY, width: stripWidth, height: stripHeight)
        keyWindow.bringSubviewToFront(wakeView)
    }

    @objc private func handleEdgeWakeTap(_ gesture: UITapGestureRecognizer) {
        guard isCompletelyInvisible else { return }
        wakeDockFromEdgeInteraction()
    }

    @objc private func handleEdgeWakePan(_ gesture: UIPanGestureRecognizer) {
        guard isCompletelyInvisible, gesture.state == .began || gesture.state == .changed else { return }
        guard let view = gesture.view, let windowBounds = keyWindow?.bounds else { return }
        let translation = gesture.translation(in: view)
        let isOnRightSide = view.frame.midX > windowBounds.width / 2
        let pulledInward = (isOnRightSide && translation.x < -12.0) || (!isOnRightSide && translation.x > 12.0)
        if pulledInward {
            gesture.isEnabled = false
            gesture.isEnabled = true
            wakeDockFromEdgeInteraction()
        }
    }

    private func wakeDockFromEdgeInteraction() {
        let feedback = UIImpactFeedbackGenerator(style: .light)
        feedback.impactOccurred()
        showDockFromHidden()
    }
    
    @objc private func handleEdgeSwipe(_ gesture: UIScreenEdgePanGestureRecognizer) {
        guard isCompletelyInvisible, gesture.state == .began || gesture.state == .changed else {
            return
        }
        
        let translation = gesture.translation(in: gesture.view)
        let swipeDistance = abs(translation.x)
        
        if swipeDistance > Constants.edgeSwipeThreshold {
            wakeDockFromEdgeInteraction()
        }
    }
    
    // MARK: - Multitask Mode Check
    private func isDockEnabled() -> Bool {
        let multitaskMode = MultitaskMode(rawValue: LCUtils.appGroupUserDefault.integer(forKey: "LCMultitaskMode")) ?? .virtualWindow
        return multitaskMode == .virtualWindow
    }
    
}

// MARK: - SwiftUI Dock View
@available(iOS 16.0, *)
public struct MultitaskDockSwiftView: View {
    @EnvironmentObject var dockManager: MultitaskDockManager
    @State private var dragOffset = CGSize.zero
    @State private var isMoving: Bool = false
    @AppStorage("LCHideCollapsedDock", store: LCUtils.appGroupUserDefault) var hideCollapsedDock: Bool = false
    
    // Calculate dynamic padding based on user settings
    private var dynamicPadding: CGFloat {
        let basePadding: CGFloat = 4
        let extraPadding = (dockManager.dockWidth - MultitaskDockManager.Constants.defaultDockWidth) * 0.2
        return max(basePadding, basePadding + extraPadding)
    }
    
    public var body: some View {
        dockRootView
    }

    private var dockRootView: some View {
        GeometryReader { geometry in
            dockStyledContent(in: geometry)
        }
        .ignoresSafeArea()
        .gesture(dragGesture)
        .modifier(
            DockRootAnimationModifier(
                isCollapsed: dockManager.isCollapsed,
                isDockHidden: dockManager.isDockHidden,
                dockWidth: dockManager.dockWidth,
                settingsChanged: dockManager.settingsChanged
            )
        )
    }

    @ViewBuilder
    private func dockStyledContent(in geometry: GeometryProxy) -> some View {
#if compiler(>=6.2)
        if #available(iOS 26.0, *), SharedModel.isLiquidGlassEnabled {
            dockBaseContent(in: geometry)
                .lcGlassEffect(in: RoundedRectangle(cornerRadius: 15))
        } else {
            dockBaseContent(in: geometry)
                .background(dockBackgroundView)
        }
#else
        dockBaseContent(in: geometry)
            .background(dockBackgroundView)
#endif
    }

    private func dockBaseContent(in geometry: GeometryProxy) -> some View {
        dockMainContent
            .padding(.vertical, 15)
            .padding(.horizontal, dynamicPadding)
            .frame(width: dockManager.dockWidth)
            .scaleEffect(dockManager.isVisible ? 1.0 : 0.8)
            .opacity(dockManager.isDockHidden ? (hideCollapsedDock && dockManager.isCollapsed ? 0.01 : 0.4) : 1.0)
            .offset(dragOffset)
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
    }

    private var dockBackgroundView: some View {
        RoundedRectangle(cornerRadius: 15)
            .fill(Color.black.opacity(dockManager.isDockHidden ? 0.3 : 0.7))
            .overlay(
                RoundedRectangle(cornerRadius: 15)
                    .stroke(Color.white.opacity(dockManager.isDockHidden ? 0.1 : 0.3), lineWidth: 1)
            )
    }

    @ViewBuilder
    private var dockMainContent: some View {
            let containerRadius = (dockManager.adaptiveIconSize * 0.2667) + dynamicPadding
            LCGlassContainer(spacing: 8) {
                if dockManager.isCollapsed {
                    CollapsedDockView(isHidden: dockManager.isDockHidden)
                        .lcGlassEffectID("multitaskDockSurface", in: dockGlassNamespace)
                        .onTapGesture {
                            if dockManager.isAutoHidden {
                                dockManager.noteUserActivity(wakeDock: true)
                            } else if dockManager.isDockHidden {
                                dockManager.showDockFromHidden()
                            } else {
                                dockManager.toggleDockCollapse()
                            }
                    }
            } else {
                expandedDockContent
            }
        }
    }

    private var expandedDockContent: some View {
        VStack(spacing: 8) {
            CollapseButtonView()
                .onTapGesture {
                    dockManager.toggleDockCollapse()
                }

            MinimizeAllButtonView()
                .onTapGesture {
                    dockManager.minimizeAllWindows()
                }

            ForEach(dockManager.apps) { app in
                AppIconView(app: app)
            }
        }
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 5)
            .onChanged { value in
                handleDragChanged(value)
            }
            .onEnded { value in
                handleDragEnded(value)
            }
    }

    private func handleDragChanged(_ value: DragGesture.Value) {
        isMoving = true
        dragOffset = value.translation
    }

    private func handleDragEnded(_ value: DragGesture.Value) {
        isMoving = true

        let hostingFrame = dockManager.hostingController?.view.frame ?? .zero
        let currentPhysicalFrame = hostingFrame.offsetBy(dx: dragOffset.width, dy: dragOffset.height)

        if dockManager.isPositionChangeGesture(for: hostingFrame, translation: value.translation) {
            handlePositionChangeGesture(from: hostingFrame, currentPhysicalFrame: currentPhysicalFrame)
            return
        }

        if dockManager.handleSwipeToHideOrShowGesture(for: hostingFrame, translation: value.translation) {
            animateDragOffsetReset(duration: MultitaskDockManager.Constants.longAnimationDuration)
            return
        }

        handleDockSnapToEdge(from: hostingFrame, currentPhysicalFrame: currentPhysicalFrame)
    }

    private func handlePositionChangeGesture(from hostingFrame: CGRect, currentPhysicalFrame: CGRect) {
        guard let screenBounds = dockManager.keyWindow?.bounds else {
            dragOffset = .zero
            isMoving = false
            return
        }

        let targetX = dockManager.calculateTargetX(
            isDockHidden: false,
            isOnRightSide: currentPhysicalFrame.midX > screenBounds.width / 2,
            dockWidth: dockManager.dockWidth,
            screenWidth: screenBounds.width
        )
        let targetY = clampedY(for: currentPhysicalFrame, within: screenBounds)

        let finalPhysicalPosition = CGPoint(x: targetX, y: targetY)
        let newOffset = CGSize(
            width: finalPhysicalPosition.x - hostingFrame.origin.x,
            height: finalPhysicalPosition.y - hostingFrame.origin.y
        )

        animateDockOffset(newOffset, duration: MultitaskDockManager.Constants.longAnimationDuration, updateFrameAfterAnimation: true)
    }

    private func handleDockSnapToEdge(from hostingFrame: CGRect, currentPhysicalFrame: CGRect) {
        guard let screenBounds = dockManager.keyWindow?.bounds else {
            dragOffset = .zero
            isMoving = false
            return
        }

        let targetY = clampedY(for: currentPhysicalFrame, within: screenBounds)
        let isOnRightSide = hostingFrame.origin.x > screenBounds.width / 2
        let targetX = dockManager.calculateTargetX(
            isDockHidden: true,
            isOnRightSide: isOnRightSide,
            dockWidth: currentPhysicalFrame.width,
            screenWidth: screenBounds.width
        )

        let finalPhysicalPosition = CGPoint(x: targetX, y: targetY)
        let newOffset = CGSize(
            width: finalPhysicalPosition.x - hostingFrame.origin.x,
            height: finalPhysicalPosition.y - hostingFrame.origin.y
        )

        animateDockOffset(newOffset, duration: MultitaskDockManager.Constants.longAnimationDuration, updateFrameAfterAnimation: true)
    }

    private func clampedY(for frame: CGRect, within screenBounds: CGRect) -> CGFloat {
        let safeAreaInsets = dockManager.safeAreaInsets
        let dockVerticalMargin = MultitaskDockManager.Constants.dockVerticalMargin
        let minY = safeAreaInsets.top + dockVerticalMargin
        let maxY = screenBounds.height - safeAreaInsets.bottom - frame.height - dockVerticalMargin
        return max(minY, min(maxY, frame.origin.y))
    }

    private func animateDragOffsetReset(duration: TimeInterval) {
        withAnimation(.spring(response: duration, dampingFraction: MultitaskDockManager.Constants.standardSpringDamping)) {
            dragOffset = .zero
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
            isMoving = false
        }
    }

    private func animateDockOffset(_ offset: CGSize, duration: TimeInterval, updateFrameAfterAnimation: Bool) {
        withAnimation(.spring(response: duration, dampingFraction: MultitaskDockManager.Constants.standardSpringDamping)) {
            dragOffset = offset
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
            if updateFrameAfterAnimation {
                dockManager.updateFrameAfterAnimation(finalOffset: offset)
            }
            dragOffset = .zero
            isMoving = false
        }
    }
    
    public init() {}
}

@available(iOS 16.0, *)
private struct DockRootAnimationModifier: ViewModifier {
    let isCollapsed: Bool
    let isDockHidden: Bool
    let dockWidth: CGFloat
    let settingsChanged: Bool

    private var standardDockAnimation: Animation {
        .spring(
            response: MultitaskDockManager.Constants.standardAnimationDuration,
            dampingFraction: MultitaskDockManager.Constants.standardSpringDamping
        )
    }

    private var longDockAnimation: Animation {
        .spring(
            response: MultitaskDockManager.Constants.longAnimationDuration,
            dampingFraction: MultitaskDockManager.Constants.standardSpringDamping
        )
    }

    func body(content: Content) -> some View {
        content
            .animation(standardDockAnimation, value: isCollapsed)
            .animation(standardDockAnimation, value: isDockHidden)
            .animation(longDockAnimation, value: dockWidth)
            .animation(longDockAnimation, value: settingsChanged)
    }
}

// MARK: - Collapsed Dock View
@available(iOS 16.0, *)
struct CollapsedDockView: View {
    let isHidden: Bool
    @EnvironmentObject var dockManager: MultitaskDockManager
    
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(
                    LinearGradient(
                        gradient: Gradient(colors: [
                            Color.blue.opacity(isHidden ? 0.4 : 0.8),
                            Color.blue.opacity(isHidden ? 0.3 : 0.6)
                        ]),
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: dockManager.adaptiveIconSize, height: dockManager.adaptiveIconSize)
            
            Group {
                if isHidden {
                    Image(systemName: "eye.slash")
                        .foregroundColor(.white.opacity(0.8))
                        .font(.system(size: dockManager.adaptiveIconSize * 0.35, weight: .bold))
                } else {
                    Image(systemName: "chevron.up")
                        .foregroundColor(.white)
                        .font(.system(size: dockManager.adaptiveIconSize * 0.4, weight: .bold))
                }
            }
            .shadow(color: .black.opacity(0.3), radius: 1, x: 0, y: 1)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.white.opacity(isHidden ? 0.2 : 0.3), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.3), radius: 3, x: 0, y: 2)
        .scaleEffect(isHidden ? 0.9 : 1.0)
        .animation(.easeInOut(duration: 0.2), value: isHidden)
        .animation(.spring(response: MultitaskDockManager.Constants.longAnimationDuration, dampingFraction: MultitaskDockManager.Constants.standardSpringDamping), value: dockManager.adaptiveIconSize)
    }
}

// MARK: - Collapse Button View
@available(iOS 16.0, *)
struct CollapseButtonView: View {
    @EnvironmentObject var dockManager: MultitaskDockManager
    
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8)  
                .fill(Color.gray.opacity(0.8))
                .frame(width: dockManager.adaptiveIconSize, height: dockManager.adaptiveIconSize)
            
            Image(systemName: "chevron.down")
                .foregroundColor(.white)
                .font(.system(size: dockManager.adaptiveIconSize * 0.4, weight: .semibold))
        }
        .overlay(
            RoundedRectangle(cornerRadius: 8)  
                .stroke(Color.white.opacity(0.2), lineWidth: 1)
        )
        .animation(.spring(response: MultitaskDockManager.Constants.longAnimationDuration, dampingFraction: MultitaskDockManager.Constants.standardSpringDamping), value: dockManager.adaptiveIconSize)
    }
}

// MARK: - Minimize All Button View
@available(iOS 16.0, *)
struct MinimizeAllButtonView: View {
    @EnvironmentObject var dockManager: MultitaskDockManager
    
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.gray.opacity(0.8))
                .frame(width: dockManager.adaptiveIconSize, height: dockManager.adaptiveIconSize)
            
            Image(systemName: "rectangle.stack.badge.minus")
                .foregroundColor(.white)
                .font(.system(size: dockManager.adaptiveIconSize * 0.4, weight: .semibold))
        }
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.white.opacity(0.2), lineWidth: 1)
        )
    }
}

// MARK: - Icon Cache Manager
class IconCacheManager {
    static let shared = IconCacheManager()
    private var cache: [String: UIImage] = [:]
    private let cacheQueue = DispatchQueue(label: "icon.cache.queue", attributes: .concurrent)
    
    private init() {}
    
    func getIcon(for key: String) -> UIImage? {
        return cacheQueue.sync {
            return cache[key]
        }
    }
    
    func setIcon(_ icon: UIImage, for key: String) {
        cacheQueue.async(flags: .barrier) {
            self.cache[key] = icon
        }
    }
    
    func clearCache() {
        cacheQueue.async(flags: .barrier) {
            self.cache.removeAll()
        }
    }
}
// MARK: - App Icon View
@available(iOS 16.0, *)
struct AppIconView: View {
    let app: DockAppModel
    @State private var isPressed = false
    @State private var appIcon: UIImage?
    @State private var isLoading = true
    @EnvironmentObject var dockManager: MultitaskDockManager
    @AppStorage("darkModeIcon", store: LCUtils.appGroupUserDefault) var darkModeIcon = false
    
    private var iconSize: CGFloat {
        return dockManager.adaptiveIconSize
    }
    
    var body: some View {
        Group {
            if isLoading && appIcon == nil {
                LoadingIconView()
            } else if let icon = appIcon {
                GeometryReader { g in
                    IconImageView(icon: icon)
                        .clipShape(RoundedRectangle(cornerRadius: g.size.width * 0.2667))
                }
            } else {
                RoundedRectangle(cornerRadius: 16)
                .fill(Color.gray.opacity(0.3))
            }
        }
        .frame(width: iconSize, height: iconSize)
        //⭐️⭐️⭐️⤵️
        .contextMenu {
            ControlMenuContent(app: app)
        }
        .onPressGesture(
            onPress: { isPressed = true },
            onRelease: { location in 
                isPressed = false
                let _ = dockManager.bringMultitaskViewToFront(uuid: app.appUUID, from: location)
            }
        )
        //⭐️⭐️⭐️⤴️
        .shadow(color: .black.opacity(0.3), radius: 4, x: 0, y: 3)
        .scaleEffect(isPressed ? 1.15 : 1.0)
        .animation(.easeInOut(duration: 0.1), value: isPressed)
        .animation(.easeInOut(duration: MultitaskDockManager.Constants.standardAnimationDuration), value: dockManager.settingsChanged)
        .onAppear {
            loadAppIcon()
        }
        .onPressGesture(
            onPress: { 
                isPressed = true
            },
            onRelease: { location in 
                isPressed = false
                let impactFeedback = UIImpactFeedbackGenerator(style: .medium)
                impactFeedback.impactOccurred()
                let _ = dockManager.bringMultitaskViewToFront(uuid: app.appUUID, from: location)
            }
        )
        .contentShape(Rectangle())
    }
    
    private func loadAppIcon() {
        let cacheKey = "\(app.appName)_\(app.appUUID)"
        
        if let cachedIcon = IconCacheManager.shared.getIcon(for: cacheKey) {
            self.appIcon = cachedIcon
            self.isLoading = false
            return
        }
        
        var finalIcon: UIImage?
        if let appInfo = self.app.appInfo {
            finalIcon = appInfo.iconIsDarkIcon(darkModeIcon)
        } else if let foundAppInfo = AppInfoProvider.shared.findAppInfo(appName: self.app.appName, dataUUID: self.app.appUUID) {
            finalIcon = foundAppInfo.iconIsDarkIcon(darkModeIcon)
        }
        
        self.isLoading = false
        if let icon = finalIcon {
            self.appIcon = icon
            IconCacheManager.shared.setIcon(icon, for: cacheKey)
        }
    }
}

// MARK: - Press Gesture Helper
extension View {
    func onPressGesture(onPress: @escaping () -> Void, onRelease: @escaping (_ location: CGPoint) -> Void) -> some View {
        self.simultaneousGesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { value in
                    if value.translation == CGSize.zero {
                        onPress()
                    }
                }
                .onEnded { value in
                    onRelease(value.startLocation)
                }
        )
    }
}

// MARK: - Loading Icon View
struct LoadingIconView: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.gray.opacity(0.3))
            
            ProgressView()
                .progressViewStyle(.circular)
                .tint(.white)
                .scaleEffect(1.2)
        }
    }
}
