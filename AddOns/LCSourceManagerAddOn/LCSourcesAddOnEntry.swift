import SwiftUI
import UIKit
@testable import LiveContainerSwiftUI

// Looked up by name from this add-on's constructor.
@objc(LCSourcesAddOnEntry)
final class LCSourcesAddOnEntry: NSObject {
    @MainActor
    @objc static func makeViewController() -> UIViewController {
        let model = DataManager.shared.model
        // A hosting controller does not inherit the tab view's environment.
        let root = LCSourcesScreen()
            .environmentObject(model)
            .environmentObject(model.downloadHelper)
            .environmentObject(LCAppSortManager.shared)
        return UIHostingController(rootView: root)
    }
}

private struct LCSourcesScreen: View {
    @StateObject private var searchContext = SearchContext()

    var body: some View {
        LCSourcesView(searchContext: searchContext)
    }
}
