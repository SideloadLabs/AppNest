//
//  ContentView.swift
//  LiveContainerSwiftUI
//
//  Created by s s on 2024/8/21.
//

import Combine
import SwiftUI
import UniformTypeIdentifiers
import Intents

class SearchContext: ObservableObject {
    @Published var query: String = ""
    @Published var debouncedQuery: String = ""
    @Published var isTyping: Bool = false

    private var cancellables = Set<AnyCancellable>()

    init() {
        $query
            .debounce(for: .seconds(0.2), scheduler: DispatchQueue.main)
            .sink { [weak self] value in
                self?.isTyping = true
                self?.debouncedQuery = value
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    self?.isTyping = false
                }
            }
            .store(in: &cancellables)
    }
}

// AppNest's app list: LiveContainer's UIKit list screen with the download tray on top
struct LCAppListView: View {
    // kept for the tab view; the UIKit search bar holds the query
    @ObservedObject var searchContext: SearchContext
    @StateObject private var state = LCAppListState()
    @EnvironmentObject private var sharedModel: SharedModel

    init(searchContext: SearchContext) {
        self.searchContext = searchContext
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            LCAppListHost(state: state)
                // the UIKit navigation stack insets its own content
                .ignoresSafeArea()
            if sharedModel.multiLCStatus != 2 && !state.isSelecting {
                DownloadTrayView(
                    manager: sharedModel.downloadHelper,
                    onInstallIPA: { state.controller?.chooseIPA() },
                    onInstallURL: { Task { await state.controller?.startInstallFromUrl() } }
                )
            }
        }
        .onChange(of: sharedModel.deepLink) { _ in state.controller?.handlePendingRequests() }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.InstallAppNotification)) { obj in
            if let info = obj.object as? [String: Any], let installUrl = info["url"] as? URL {
                sharedModel.pendingInstallQueue.append(SharedModel.PendingInstall(
                    url: installUrl, isUpdate: (info["isUpdate"] as? Bool) == true,
                    appName: info["appName"] as? String ?? "", iconURL: info["iconURL"] as? URL))
            }
        }
        // @Published emits before the value is stored, so read the queues on the next turn
        .onReceive(sharedModel.$pendingInstallURLs.receive(on: DispatchQueue.main)) { urls in
            guard !urls.isEmpty else { return }
            Task { await state.controller?.drainInstallQueue() }
        }
        .onReceive(sharedModel.$pendingInstallQueue.receive(on: DispatchQueue.main)) { queue in
            guard !queue.isEmpty else { return }
            Task { await state.controller?.drainPendingInstallQueue() }
        }
        .onDrop(of: [.url], isTargeted: nil) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in await state.controller?.askAndOpenLink(url.absoluteString) }
            }
            return true
        }
    }
}

extension LCAppListView {
    /// Compares two semantic version strings (e.g. "1.2.3").
    /// Returns true if `sourceVersion` is newer than `installedVersion`.
    static func isSourceVersionNewer(_ sourceVersion: String, than installedVersion: String) -> Bool {
        let sourceComponents = sourceVersion.split(separator: ".").compactMap { Int($0) }
        let installedComponents = installedVersion.split(separator: ".").compactMap { Int($0) }
        let maxLength = max(sourceComponents.count, installedComponents.count)
        for i in 0..<maxLength {
            let s = i < sourceComponents.count ? sourceComponents[i] : 0
            let installed = i < installedComponents.count ? installedComponents[i] : 0
            if s != installed { return s > installed }
        }
        return false
    }

    /// Searches all loaded sources and returns the newest available version
    /// for the given bundle ID that is newer than `installedVersion`.
    /// When the same app appears in multiple sources, the overall newest wins.
    static func bestUpdateVersion(
        for bundleId: String,
        installedVersion: String,
        installedName: String? = nil,
        sources: [AltStoreSourcesViewModel.SourceItem]
    ) -> AltStoreSourceAppVersion? {
        var best: AltStoreSourceAppVersion? = nil
        for item in sources {
            guard let source = item.source else { continue }
            guard let sourceApp = source.apps.first(where: { $0.bundleIdentifier == bundleId }) else { continue }
            // Name check: if the installed app name is known, require source name to match
            // (ignoring spaces) to avoid cross-fork updates (e.g. modded → different mod).
            if let installedName {
                let normalize: (String) -> String = { $0.filter { !$0.isWhitespace }.lowercased() }
                guard normalize(sourceApp.name) == normalize(installedName) else { continue }
            }
            // Prefer the versions array (sorted newest-first); fall back to latestVersion for legacy sources
            let candidates = sourceApp.versions.isEmpty
                ? [sourceApp.latestVersion].compactMap { $0 }
                : sourceApp.versions
            for candidate in candidates {
                guard isSourceVersionNewer(candidate.version, than: installedVersion) else { continue }
                if let current = best {
                    if isSourceVersionNewer(candidate.version, than: current.version) {
                        best = candidate
                    }
                } else {
                    best = candidate
                }
                break // versions are sorted newest-first; first valid one is the best from this source
            }
        }
        return best
    }
}

final class LCAppListState: ObservableObject {
    @Published var isSelecting = false
    weak var controller: LCAppListViewController?
}

struct LCAppListHost: UIViewControllerRepresentable {
    let state: LCAppListState
    @EnvironmentObject private var sharedModel: SharedModel
    @EnvironmentObject var sceneDelegate: SceneDelegate
    // nil is the custom (hand-arranged) order
    @AppStorage("LCAppListSortOrder", store: LCUtils.appGroupUserDefault) var listSort: LCAppSortOrder?
    @AppStorage("LCAppListLayout", store: LCUtils.appGroupUserDefault) var layout: LCAppListLayout = .grid
    @AppStorage("LCAppGridShowLabels", store: LCUtils.appGroupUserDefault) var showLabels = false
    @AppStorage("LCIconColumns", store: LCUtils.appGroupUserDefault) var columns = LCAppGridLayout.defaultColumns
    @AppStorage("darkModeIcon", store: LCUtils.appGroupUserDefault) var darkIcon = false
    // read so that toggling it refreshes the list
    @AppStorage("LCStrictHiding", store: LCUtils.appGroupUserDefault) var strictHiding = false

    func selectLayout(_ value: LCAppListLayout) { layout = value }
    func selectListSort(_ value: LCAppSortOrder?) { listSort = value }

    func makeUIViewController(context: Context) -> UINavigationController {
        let controller = LCAppListViewController(input: self)
        state.controller = controller
        return UINavigationController(rootViewController: controller)
    }

    func updateUIViewController(_ navigation: UINavigationController, context: Context) {
        (navigation.viewControllers.first as? LCAppListViewController)?.update(self)
    }
}

final class LCAppListViewController: UIViewController, LCAppGridHost, LCAppModelDelegate, UISearchResultsUpdating {
    var input: LCAppListHost
    var sharedModel: SharedModel { DataManager.shared.model }
    var downloadHelper: DownloadHelper { sharedModel.downloadHelper }

    // installing
    var installing = false { didSet { setNeedsRefresh() } }
    var installObserver: NSKeyValueObservation?
    var isDrainingInstallQueue = false
    var didRunAutoCleanOnStartup = false
    var errorInfo = ""
    var errorShow = false {
        didSet {
            if errorShow {
                errorShow = false
                showError(message: errorInfo)
            }
        }
    }

    // multi-select
    var isMultiSelectMode = false {
        didSet {
            if isMultiSelectMode && isEditing { setEditing(false, animated: false) }
            input.state.isSelecting = isMultiSelectMode
            setNeedsRefresh()
        }
    }
    var selectedAppsForDeletion: Set<LCAppModel> = [] { didSet { setNeedsRefresh() } }
    var isDeleting = false { didSet { setNeedsRefresh() } }
    var isDeleteArmed = false { didSet { setNeedsRefresh() } }
    var isLockArmed = false { didSet { setNeedsRefresh() } }
    var deleteAppData = false { didSet { setNeedsRefresh() } }

    // presentation
    var appActions: LCAppBannerActions?
    let actionsHost = UIHostingController(rootView: AnyView(EmptyView()))
    weak var webController: UIViewController?

    private var searchQuery = ""
    private var refreshPending = false
    private var didLoadApps = false
    private let grid = LCAppGrid()
    private let searchController = UISearchController(searchResultsController: nil)
    private let sortButton = UIButton(type: .system)
    let progressView = UIProgressView(progressViewStyle: .bar)
    private var toolbarSignature = ""

    init(input: LCAppListHost) {
        self.input = input
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    var canEditLayout: Bool {
        sharedModel.multiLCStatus == 0 && searchQuery.isEmpty && !isMultiSelectMode
    }
    func unlockHiddenApps() { if !isEditing { Task { await authenticateUser() } } }
    func promptForLink(_ link: String) async {
        if URL(string: link)?.scheme?.lowercased() == "itms-services" {
            await installFromPlist(urlStr: link)
        } else {
            await installFromUrl(urlStr: link)
        }
    }
    func saveOrder(_ identifiers: [String], hidden: Bool) { gridOrder(hidden: hidden).save(identifiers) }

    private func gridOrder(hidden: Bool) -> LCAppGridOrder {
        LCAppGridOrder(hidden: hidden, defaults: LCUtils.appGroupUserDefault, canWrite: canEditLayout)
    }

    // Rearranging edits the custom order, so the list switches to it.
    func startEditingLayout() {
        if input.layout == .list {
            input.selectListSort(nil)
        }
        setEditing(true, animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "lc.appList.myApps".loc
        navigationController?.navigationBar.prefersLargeTitles = true
        navigationItem.largeTitleDisplayMode = .always
        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        definesPresentationContext = true
        if #available(iOS 16.0, *) {
            navigationItem.preferredSearchBarPlacement = .stacked
        }
        navigationItem.hidesSearchBarWhenScrolling = true

        var sortStyle = UIButton.Configuration.plain()
        sortStyle.contentInsets = .zero
        sortStyle.imagePlacement = .trailing
        sortStyle.imagePadding = 4
        sortStyle.titleLineBreakMode = .byTruncatingTail
        sortStyle.image = UIImage(systemName: "chevron.up.chevron.down",
                                  withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption1))
        sortButton.configuration = sortStyle
        sortButton.showsMenuAsPrimaryAction = true
        sortButton.accessibilityLabel = "lc.storage.sortBy".loc
        sortButton.translatesAutoresizingMaskIntoConstraints = false

        // another window may have changed the shared layout
        NotificationCenter.default.addObserver(self, selector: #selector(sceneActivated),
                                               name: UIScene.didActivateNotification, object: nil)
        grid.controller = self
        let collection = grid.collection
        // Search animates the top inset while the keyboard resizes the host.
        // Keep the grid's top edge fixed even if its height and position animate out of sync.
        collection.layer.anchorPoint = CGPoint(x: 0.5, y: 0)
        collection.frame = view.bounds
        collection.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(collection)
        addChild(actionsHost)
        actionsHost.view.frame = .zero
        actionsHost.view.backgroundColor = .clear
        view.addSubview(actionsHost.view)
        actionsHost.didMove(toParent: self)
        setContentScrollView(collection, for: .top)
        update(input)
    }

    // runs once: app models report back to this controller
    private func loadApps() {
        guard !didLoadApps else { return }
        didLoadApps = true
        for app in sharedModel.apps + sharedModel.hiddenApps {
            app.delegate = self
        }
        Task { await autoCleanEnabledAppsOnStartup() }
    }

    @objc private func sceneActivated(_ notification: Notification) {
        guard let scene = view.window?.windowScene, notification.object as? UIScene === scene else { return }
        refresh()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Attach after the initial scroll position is set so search starts collapsed.
        if navigationItem.searchController == nil {
            navigationItem.searchController = searchController
        }
        navigationController?.navigationBar.attachProgressView(progressView)
        attachSortButton()
        handlePendingRequests()
    }

    func handlePendingRequests() {
        if let webPage = UserDefaults.standard.string(forKey: "webPageToOpen") {
            UserDefaults.standard.removeObject(forKey: "webPageToOpen")
            Task { await openWebView(urlString: webPage) }
        }
        if sharedModel.selectedTab == .apps, let link = sharedModel.deepLink {
            sharedModel.deepLink = nil
            closeNavigationView()
            handleURL(url: link)
        }
        if !sharedModel.pendingInstallURLs.isEmpty { Task { await drainInstallQueue() } }
        if !sharedModel.pendingInstallQueue.isEmpty { Task { await drainPendingInstallQueue() } }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        attachSortButton()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        sortButton.removeFromSuperview()
        progressView.removeFromSuperview()
        if isEditing { setEditing(false, animated: false) }
    }

    func update(_ input: LCAppListHost) {
        self.input = input
        refresh()
    }

    func appDidLaunch() {
        if input.layout == .list && input.listSort == .lastLaunched { setNeedsRefresh() }
    }

    func appLaunchAvailabilityDidChange() {
        sharedModel.syncSharedGuestURLIndex()
    }

    // coalesces several property changes into one pass
    private func setNeedsRefresh() {
        guard !refreshPending else { return }
        refreshPending = true
        DispatchQueue.main.async { [weak self] in
            self?.refreshPending = false
            self?.refresh()
        }
    }

    // Sorting applies to the list; the grid is always arranged by hand.
    private func arranged(_ apps: [LCAppModel], hidden: Bool) -> [LCAppModel] {
        var result = apps
        if input.layout == .list, let listSort = input.listSort {
            result = result.sorted(by: listSort.precedes)
        }
        if !searchQuery.isEmpty && (!hidden || sharedModel.isHiddenAppUnlocked) {
            result = result.filter {
                $0.appInfo.displayName().localizedCaseInsensitiveContains(searchQuery) ||
                $0.appInfo.bundleIdentifier()!.localizedCaseInsensitiveContains(searchQuery)
            }
        }
        // With nothing saved yet, the current sort order becomes the starting arrangement.
        if input.layout == .grid || input.listSort == nil {
            result = gridOrder(hidden: hidden).restore(result, id: \.gridIdentifier)
        }
        return result
    }

    func refresh() {
        guard isViewLoaded else { return }
        loadApps()
        let unlocked = sharedModel.isHiddenAppUnlocked
        let strict = LCUtils.appGroupUserDefault.bool(forKey: "LCStrictHiding")
        let apps = arranged(sharedModel.apps, hidden: false)
        let hiddenApps = arranged(sharedModel.hiddenApps, hidden: true)
        let count = unlocked ? apps.count + hiddenApps.count : apps.count
        var footer: String = count > 0 || !searchQuery.isEmpty
            ? "lc.appList.appCounter %lld".localizeWithFormat(count)
            : (sharedModel.multiLCStatus == 2 ? "lc.appList.convertToSharedToShowInLC2".loc : "lc.appList.installTip".loc)
        if sharedModel.multiLCStatus == 2 {
            footer += "\n\n" + "lc.appList.manageInPrimaryTip".loc
        }
        // strict hiding leaves no trace of the hidden section until it is unlocked
        var hiddenSection: [LCAppModel]? = nil
        if !sharedModel.hiddenApps.isEmpty && (unlocked || !strict) {
            hiddenSection = unlocked ? hiddenApps : []
        }

        // room for the download tray
        additionalSafeAreaInsets.bottom = sharedModel.multiLCStatus != 2 && !isMultiSelectMode ? 80 : 0
        progressView.isHidden = !installing
        grid.display(apps, hidden: hiddenSection, skeletonCount: unlocked ? 0 : sharedModel.hiddenApps.count,
                     footer: footer, darkIcon: input.darkIcon, showLabels: input.showLabels, columns: input.columns,
                     layout: input.layout, selection: isMultiSelectMode ? selectedAppsForDeletion : nil, animateChanges: true)
        if isEditing && !canEditLayout {
            setEditing(false, animated: false)
        } else {
            grid.setEditingLayout(isEditing)
        }
        updateToolbar()
    }

    override func setEditing(_ editing: Bool, animated: Bool) {
        guard editing != isEditing, !editing || canEditLayout else { return }
        super.setEditing(editing, animated: animated)
        if editing {
            view.endEditing(true)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
        searchController.searchBar.isUserInteractionEnabled = !editing
        grid.setEditingLayout(editing)
        updateToolbar()
    }

    func updateSearchResults(for searchController: UISearchController) {
        let text = (searchController.searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if searchQuery != text {
            searchQuery = text
            refresh()
        }
    }

    // MARK: - Navigation bar

    private func updateToolbar() {
        let hideSort = input.layout != .list || isEditing || isMultiSelectMode
        if sortButton.isHidden != hideSort {
            UIView.transition(with: sortButton, duration: 0.25, options: .transitionCrossDissolve) {
                self.sortButton.isHidden = hideSort
            }
        }
        let sortTitle = input.listSort?.title ?? "lc.appList.sort.custom".loc
        // rebuilding the items closes open menus, so only do it when something they show changed
        let signature = "\(isEditing)|\(isMultiSelectMode ? String(selectedAppsForDeletion.isEmpty) : "-")|\(installing)|\(isDeleting)|\(isDeleteArmed)|\(isLockArmed)|\(deleteAppData)|\(input.layout.rawValue)|\(sortTitle)|\(canEditLayout)|\(input.darkIcon)"
        guard signature != toolbarSignature else { return }
        toolbarSignature = signature

        sortButton.configuration?.title = sortTitle
        sortButton.accessibilityValue = sortTitle
        sortButton.menu = makeSortMenu()

        if isEditing {
            navigationItem.setLeftBarButtonItems(nil, animated: true)
            let done = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
                self?.setEditing(false, animated: true)
            })
            navigationItem.setRightBarButtonItems([done], animated: true)
        } else if isMultiSelectMode {
            navigationItem.setLeftBarButtonItems([makeIgnoreUpdatesItem(enabled: !selectedAppsForDeletion.isEmpty && !isDeleting)], animated: true)
            let cancel = makeItem("xmark.circle.fill", "lc.common.cancel".loc, tint: .systemRed) { $0.cancelSelecting() }
            cancel.isEnabled = !isDeleting
            let lock = makeItem("lock.shield.fill", "Lock / Hide Apps",
                                tint: isLockArmed ? .systemOrange : .secondaryLabel) { $0.tapLock() }
            lock.isEnabled = !isDeleting && !isDeleteArmed
            let trash = makeItem("trash", "lc.common.delete".loc,
                                 tint: isDeleteArmed ? .systemRed : .secondaryLabel) { $0.tapTrash() }
            trash.isEnabled = !isDeleting && !isLockArmed
            let data = makeItem(deleteAppData ? "externaldrive.fill.badge.minus" : "externaldrive.badge.minus",
                                "lc.common.delete".loc,
                                tint: deleteAppData ? .systemRed : .label) { $0.deleteAppData.toggle() }
            data.isEnabled = !isDeleting && isDeleteArmed
            navigationItem.setRightBarButtonItems([cancel, lock, trash, data], animated: true)
        } else {
            var left = [UIBarButtonItem]()
            if installing {
                let spinner = UIActivityIndicatorView(style: .medium)
                spinner.startAnimating()
                left.append(UIBarButtonItem(customView: spinner))
            } else if UserDefaults.sideStoreExist() {
                left.append(makeSideStoreItem())
            } else {
                left.append(makeItem("questionmark", "lc.helpView.title".loc) { $0.showHelp() })
            }
            navigationItem.setLeftBarButtonItems(left, animated: true)
            let select = makeItem("checkmark.circle", "Select", tint: .systemGreen) {
                $0.isMultiSelectMode = true
                $0.sharedModel.isMultiSelectMode = true
            }
            let link = makeItem("link", "lc.appList.openLink".loc) { c in Task { await c.askAndOpenLink() } }
            navigationItem.setRightBarButtonItems([select, makeLayoutItem(), link], animated: true)
        }
    }

    // the action reads the newest input, not the one the item was built with
    private func makeItem(_ symbol: String, _ label: String, tint: UIColor? = nil,
                          action: @escaping (LCAppListViewController) -> Void) -> UIBarButtonItem {
        let item = UIBarButtonItem(image: UIImage(systemName: symbol), primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            action(self)
        })
        item.tintColor = tint
        item.accessibilityLabel = label
        return item
    }

    private func makeIgnoreUpdatesItem(enabled: Bool) -> UIBarButtonItem {
        let menu = UIMenu(title: "lc.tabView.updates".loc, children: [
            UIAction(title: "lc.appList.ignoreUpdatesSelected".loc) { [weak self] _ in self?.ignoreUpdatesForSelectedApps() },
            UIAction(title: "lc.appList.unignoreUpdatesSelected".loc) { [weak self] _ in self?.unignoreUpdatesForSelectedApps() }
        ])
        let item = UIBarButtonItem(image: UIImage(systemName: "bell.slash"), menu: menu)
        item.isEnabled = enabled
        return item
    }

    private func makeLayoutItem() -> UIBarButtonItem {
        func image(_ layout: LCAppListLayout) -> UIImage? {
            UIImage(systemName: layout == .grid ? "square.grid.2x2" : "list.bullet")
        }
        let choices = LCAppListLayout.allCases.map { mode in
            UIAction(title: mode.displayName, image: image(mode), state: input.layout == mode ? .on : .off) { [weak self] _ in
                self?.input.selectLayout(mode)
                self?.setNeedsRefresh()
            }
        }
        let edit = UIAction(title: "lc.appList.editLayout".loc, image: UIImage(systemName: "pencil"),
                            attributes: canEditLayout ? [] : .disabled) { [weak self] _ in
            self?.startEditingLayout()
        }
        let item = UIBarButtonItem(image: image(input.layout), menu: UIMenu(children: [
            UIMenu(options: [.displayInline, .singleSelection], children: choices),
            UIMenu(options: .displayInline, children: [edit])
        ]))
        item.accessibilityLabel = "lc.appList.layout".loc
        item.accessibilityValue = input.layout.displayName
        return item
    }

    private func attachSortButton() {
        // Search temporarily detaches the large title row. Keep all constraints inside it.
        guard let bar = navigationController?.navigationBar, bar.topItem === navigationItem,
              let row = bar.subviews.first(where: {
                  String(describing: type(of: $0)).hasSuffix("NavigationBarLargeTitleView")
              }),
              sortButton.superview !== row else { return }
        let inset = LCAppGridLayout.horizontalInset
        let font = UIFont.systemFont(ofSize: UIFont.preferredFont(forTextStyle: .largeTitle).pointSize, weight: .bold)
        let titleWidth = (title ?? "").size(withAttributes: [.font: font]).width
        row.addSubview(sortButton)
        let availableWidth = sortButton.widthAnchor.constraint(lessThanOrEqualTo: row.safeAreaLayoutGuide.widthAnchor,
                                                               constant: -(titleWidth + 2 * inset + 12))
        availableWidth.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            sortButton.trailingAnchor.constraint(equalTo: row.safeAreaLayoutGuide.trailingAnchor, constant: -inset),
            sortButton.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -5),
            sortButton.heightAnchor.constraint(equalToConstant: 44),
            sortButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
            availableWidth
        ])
    }

    private func makeSortMenu() -> UIMenu {
        let orders: [LCAppSortOrder?] = [nil] + LCAppSortOrder.allCases
        let choices = orders.map { order in
            UIAction(title: order?.title ?? "lc.appList.sort.custom".loc,
                     state: input.listSort == order ? .on : .off) { [weak self] _ in
                self?.input.selectListSort(order)
            }
        }
        return UIMenu(options: .singleSelection, children: choices)
    }

    private func makeSideStoreItem() -> UIBarButtonItem {
        let button = UIButton(type: .custom)
        button.accessibilityLabel = "SideStore"
        button.addAction(UIAction { [weak self] _ in guard let self else { return }
            LCUtils.openSideStore(delegate: self) }, for: .primaryActionTriggered)

        let icon = BuiltInSideStoreAppInfo.shared.iconIsDarkIcon(input.darkIcon)
        let imageView = UIImageView(image: icon?.withRenderingMode(.alwaysOriginal) ?? UIImage(systemName: "app"))
        let side = min(32, UIFont.preferredFont(forTextStyle: .body, compatibleWith: traitCollection).lineHeight.rounded())
        imageView.contentMode = .scaleAspectFit
        imageView.clipsToBounds = true
        imageView.layer.cornerCurve = .continuous
        imageView.layer.cornerRadius = side * 16 / 60
        imageView.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(imageView)
        let height = button.heightAnchor.constraint(equalToConstant: 44)
        height.priority = .defaultHigh
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 44),
            height,
            imageView.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            imageView.widthAnchor.constraint(equalToConstant: side),
            imageView.heightAnchor.constraint(equalToConstant: side)
        ])
        return UIBarButtonItem(customView: button)
    }
}

extension View {
    func apply<V: View>(@ViewBuilder _ block: (Self) -> V) -> V { block(self) }
}
