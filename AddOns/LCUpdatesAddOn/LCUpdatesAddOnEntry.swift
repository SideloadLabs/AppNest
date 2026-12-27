import SwiftUI
import UIKit
@testable import LiveContainerSwiftUI

// Looked up by name from this add-on's constructor.
@objc(LCUpdatesAddOnEntry)
final class LCUpdatesAddOnEntry: NSObject {
    @MainActor
    @objc static func makeViewController() -> UIViewController {
        let model = DataManager.shared.model
        // A hosting controller does not inherit the tab view's environment.
        let root = LCUpdatesView()
            .environmentObject(model)
            .environmentObject(model.downloadHelper)
            .environmentObject(LCAppSortManager.shared)
        return UIHostingController(rootView: root)
    }
}
