import SwiftUI
import UIKit

// Puts the UIKit grid inside the SwiftUI app list.
struct LCAppGridContainer: UIViewRepresentable {
    var apps: [LCAppModel]
    // nil when there is no hidden section
    var hidden: [LCAppModel]?
    var lockedCount: Int
    var footer: String
    var darkIcon: Bool
    var showLabels: Bool
    var columns: Int
    var layout: LCAppListLayout
    var canEditLayout: Bool
    var selection: Set<LCAppModel>?
    var toggle: (LCAppModel) -> Void
    @Binding var isEditing: Bool
    var launch: (LCAppModel) -> Void
    var openSettings: (LCAppModel) -> Void
    var updateAction: (LCAppModel) -> (() -> Void)?
    var menu: (LCAppModel) -> UIMenu
    var unlock: () -> Void
    var openLink: (String) async -> Void
    var saveOrder: ([String], Bool) -> Void

    @MainActor
    final class Coordinator: LCAppGridHost {
        var view: LCAppGridContainer
        let grid = LCAppGrid()

        init(_ view: LCAppGridContainer) {
            self.view = view
            grid.controller = self
        }

        var canEditLayout: Bool { view.canEditLayout }
        func launch(_ app: LCAppModel) { view.launch(app) }
        func openSettings(_ app: LCAppModel) { view.openSettings(app) }
        func updateAction(for app: LCAppModel) -> (() -> Void)? { view.updateAction(app) }
        func menu(for app: LCAppModel) -> UIMenu { view.menu(app) }
        func unlockHiddenApps() { view.unlock() }
        func toggleSelection(_ app: LCAppModel) { view.toggle(app) }
        func promptForLink(_ link: String) async { await view.openLink(link) }
        func saveOrder(_ identifiers: [String], hidden: Bool) { view.saveOrder(identifiers, hidden) }

        func setEditing(_ editing: Bool, animated: Bool) {
            guard !editing || canEditLayout else { return }
            grid.setEditingLayout(editing)
            // may be called while SwiftUI is updating this view
            DispatchQueue.main.async { self.view.isEditing = editing }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UICollectionView {
        context.coordinator.grid.collection
    }

    func updateUIView(_ collection: UICollectionView, context: Context) {
        context.coordinator.view = self
        let grid = context.coordinator.grid
        grid.display(apps, hidden: hidden, skeletonCount: lockedCount, footer: footer,
                     darkIcon: darkIcon, showLabels: showLabels, columns: columns, layout: layout,
                     selection: selection, animateChanges: true)
        grid.setEditingLayout(isEditing && canEditLayout)
    }
}
