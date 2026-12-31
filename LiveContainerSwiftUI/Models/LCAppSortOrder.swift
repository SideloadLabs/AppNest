import Foundation

enum LCAppSortOrder: String, CaseIterable {
    case installationDate
    case lastLaunched
    case alphabetical
    case reverseAlphabetical

    var title: String { "lc.appList.sort.\(rawValue)".loc }

    func date(for app: LCAppModel) -> Date? {
        switch self {
        case .installationDate: return app.appInfo.installationDate
        case .lastLaunched: return app.appInfo.lastLaunched
        case .alphabetical, .reverseAlphabetical: return nil
        }
    }

    func precedes(_ lhs: LCAppModel, _ rhs: LCAppModel) -> Bool {
        let lhsDate = date(for: lhs) ?? .distantPast
        let rhsDate = date(for: rhs) ?? .distantPast
        if lhsDate != rhsDate {
            return lhsDate > rhsDate
        }
        let nameOrder = lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName)
        if nameOrder == .orderedSame {
            return (lhs.appInfo.bundlePath() ?? "") < (rhs.appInfo.bundlePath() ?? "")
        }
        return nameOrder == (self == .reverseAlphabetical ? .orderedDescending : .orderedAscending)
    }
}

extension LCAppSortOrder {
    // Carries over the choice and hand-made order of AppNest's former sort manager.
    // A missing "LCAppListSortOrder" means custom order.
    static func migrate() {
        let defaults = LCUtils.appGroupUserDefault
        guard let old = defaults.string(forKey: "LCAppSortType") else { return }
        let new: LCAppSortOrder?
        switch old {
        case "alphabetical": new = .alphabetical
        case "reverse_alphabetical": new = .reverseAlphabetical
        case "last_launched": new = .lastLaunched
        case "installationDate": new = .installationDate
        default: new = nil
        }
        if let new {
            defaults.set(new.rawValue, forKey: "LCAppListSortOrder")
        }
        if old == "custom", let saved = defaults.stringArray(forKey: "LCCustomSortOrder") {
            // same "bundle id:relative path" identifiers; unknown ones are ignored
            for key in ["LCAppGridOrder", "LCHiddenAppGridOrder"] where defaults.object(forKey: key) == nil {
                defaults.set(saved, forKey: key)
            }
        }
        defaults.removeObject(forKey: "LCAppSortType")
    }
}
