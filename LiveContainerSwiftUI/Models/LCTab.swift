import Foundation

struct LCTab: Identifiable {
    let id: String
    let title: String
    let systemImage: String
    var addOnItem: LCUITweakTabBarItem?
}

struct LCTabLayout {
    private static let orderKey = "LCTabOrder"
    private static let hiddenKey = "LCHiddenTabs"
    private static let startupKey = "LCStartupTab"
    private var order = UserDefaults.standard.stringArray(forKey: orderKey) ?? []
    private var hidden = Set(UserDefaults.standard.stringArray(forKey: hiddenKey) ?? [])

    // not persisted
    private var revealed: Set<String> = []

    var startupTabID = UserDefaults.standard.string(forKey: startupKey) ?? "apps" {
        didSet {
            UserDefaults.standard.set(startupTabID, forKey: Self.startupKey)
        }
    }

    func sorted(_ tabs: [LCTab]) -> [LCTab] {
        tabs.sorted {
            (order.firstIndex(of: $0.id) ?? Int.max) < (order.firstIndex(of: $1.id) ?? Int.max)
        }
    }

    func isVisible(_ id: String) -> Bool {
        id == "settings" || !hidden.contains(id) || revealed.contains(id)
    }

    mutating func setVisible(_ visible: Bool, for id: String) {
        guard id != "settings" else { return }
        revealed.remove(id)
        if visible {
            hidden.remove(id)
        } else {
            hidden.insert(id)
        }
        UserDefaults.standard.set(Array(hidden), forKey: Self.hiddenKey)
    }

    mutating func reveal(_ id: String) {
        if !isVisible(id) {
            revealed.insert(id)
        }
    }

    mutating func saveOrder(_ ids: [String]) {
        // Keep the slots of temporarily disabled AddOns.
        var remaining = ids.makeIterator()
        order = order.map { ids.contains($0) ? remaining.next() ?? $0 : $0 }
        order.append(contentsOf: remaining)
        UserDefaults.standard.set(order, forKey: Self.orderKey)
    }
}

extension SharedModel {
    var tabs: [LCTab] {
        let addOnItems = LCUITweakHelper.tabBarItems()
        // the built-in add-ons keep their usual places; a tab exists only if its dylib registered it
        func builtIn(_ tag: String, _ addOn: String, _ title: String) -> [LCTab] {
            guard LCAddOn.isBuiltInEnabled(addOn),
                  let item = addOnItems.first(where: { $0.tag == tag }) else { return [] }
            return [LCTab(id: tag, title: title, systemImage: item.tabBarSystemImage, addOnItem: item)]
        }
        var items: [LCTab] = []
        if multiLCStatus != 2 {
            items += builtIn("sources", LCAddOn.sources, "lc.tabView.sources".loc)
        }
        items.append(LCTab(id: "apps", title: "lc.tabView.apps".loc, systemImage: "square.stack.3d.up.fill"))
        if multiLCStatus != 2 {
            items.append(LCTab(id: "tweaks", title: "lc.tabView.tweaks".loc, systemImage: "wrench.and.screwdriver"))
        }
        items += builtIn("updates", LCAddOn.updates, "lc.tabView.updates".loc)
        items += addOnItems.filter { $0.tag != "sources" && $0.tag != "updates" }.map {
            LCTab(id: $0.tag, title: $0.tabBarText, systemImage: $0.tabBarSystemImage, addOnItem: $0)
        }
        items.append(LCTab(id: "settings", title: "lc.tabView.settings".loc, systemImage: "gearshape.fill"))
        return tabLayout.sorted(items)
    }

    var visibleTabs: [LCTab] {
        tabs.filter { tabLayout.isVisible($0.id) }
    }

    // Called after the user turns a tab or add-on off.
    func repairStartupTab() {
        let available = visibleTabs.map(\.id)
        guard !available.contains(tabLayout.startupTabID) else { return }
        tabLayout.startupTabID = available.contains("apps") ? "apps" : "settings"
    }

    func selectStartupTab() {
        let available = Set(visibleTabs.map(\.id))
        let wanted = available.contains(tabLayout.startupTabID) ? tabLayout.startupTabID
            : (available.contains("apps") ? "apps" : "settings")
        selectedTab = LCTabIdentifier(rawValue: wanted)
    }
}
