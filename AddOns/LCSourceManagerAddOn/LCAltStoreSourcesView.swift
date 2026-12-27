import Foundation
import SwiftUI
import UIKit
import CryptoKit
@testable import LiveContainerSwiftUI

/// Compact, ksign-style Sources screen: instead of one long scrolling page where every
/// source expands inline into a giant stack of app banners, this shows each source as a
/// single compact row (icon + name + app count). Tapping a row pushes a dedicated
/// `LCSourceDetailView` that lists just that source's apps, with its own search.
/// An "All Repositories" row at the top gives a combined view across every source, mirroring
/// how apps like ksign/Feather structure their Sources tab.
struct LCSourcesView: View {
    @State private var errorMessage: String?
    @State private var sourcePendingRemoval: AltStoreSourcesViewModel.SourceItem?
    @ObservedObject public var searchContext: SearchContext
    @State private var isManagingSources = false
    
    @EnvironmentObject private var sharedModel : SharedModel
    // Use the shared instance (not a locally-owned @StateObject) so the Sources tab stays in sync with the
    // Updates tab and App List, which both read sources/updates from sharedModel.sourcesViewModel
    private var viewModel: AltStoreSourcesViewModel { sharedModel.sourcesViewModel }
    
    @State private var isViewAppeared = false
    
    private var trimmedQuery: String {
        searchContext.debouncedQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    private var isFiltering: Bool {
        !trimmedQuery.isEmpty
    }
    
    /// Top-level search now filters the (short) list of sources by name/URL, the way ksign's
    /// Sources list does. Searching within a single source's apps happens on its own detail
    /// screen, which has its own independent search field.
    private var filteredSourceItems: [AltStoreSourcesViewModel.SourceItem] {
        guard isFiltering else { return viewModel.sources }
        let lower = trimmedQuery.lowercased()
        return viewModel.sources.filter { item in
            item.displayName.lowercased().contains(lower) || item.url.absoluteString.lowercased().contains(lower)
        }
    }
    
    var body: some View {
        NavigationView {
            Group {
                if viewModel.sources.isEmpty {
                    emptyStateView
                } else {
                    ScrollView {
                        LazyVGrid(columns: lcTwoColumnGrid, spacing: 12) {
                            NavigationLink {
                                LCSourceDetailView(
                                    items: viewModel.sources,
                                    viewModel: viewModel,
                                    onInstall: install(app:)
                                )
                            } label: {
                                LCSourceCompactRow(
                                    iconSystemImage: "square.grid.2x2.fill",
                                    title: "lc.sources.allRepositories".loc,
                                    subtitle: "lc.sources.allRepositories.subtitle".loc
                                )
                                .modifier(LCSourceCardStyle())
                            }
                            .buttonStyle(.plain)
                            ForEach(filteredSourceItems, id: \.id) { item in
                                NavigationLink {
                                    LCSourceDetailView(
                                        items: [item],
                                        viewModel: viewModel,
                                        onInstall: install(app:)
                                    )
                                } label: {
                                    LCSourceCompactRow(item: item)
                                        .modifier(LCSourceCardStyle())
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button("lc.sources.refresh".loc, systemImage: "arrow.clockwise") {
                                        Task { await viewModel.refreshSource(item) }
                                    }
                                    Button("lc.sources.copyUrl".loc, systemImage: "doc.on.doc") {
                                        UIPasteboard.general.string = item.url.absoluteString
                                    }
                                    Button("lc.sources.removeSource".loc, systemImage: "trash", role: .destructive) {
                                        sourcePendingRemoval = item
                                    }
                                }
                            }
                        }
                        .padding()
                        if filteredSourceItems.isEmpty {
                            Text("lc.sources.noMatches".loc)
                                .foregroundStyle(.secondary)
                                .padding()
                        }
                    }
                }
            }
            .navigationTitle("lc.tabView.sources".loc)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if viewModel.isRefreshingAll {
                        ProgressView()
                    } else {
                        Button("lc.sources.refreshAll".loc, systemImage: "arrow.clockwise") {
                            Task { await viewModel.refreshAllSources() }
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("lc.sources.addSource".loc, systemImage: "plus") {
                        isManagingSources = true
                    }
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .alert("lc.common.error".loc, isPresented: Binding<Bool>(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } })
        ) {
            Button("lc.common.ok".loc, role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .alert("lc.sources.removeConfirmation.title".loc, isPresented: Binding(
            get: { sourcePendingRemoval != nil },
            set: { if !$0 { sourcePendingRemoval = nil } })
        ) {
            Button("lc.common.remove".loc, role: .destructive) {
                if let sourcePendingRemoval {
                    viewModel.removeSource(sourcePendingRemoval)
                }
                sourcePendingRemoval = nil
            }
            Button("lc.common.cancel".loc, role: .cancel) {
                sourcePendingRemoval = nil
            }
        } message: {
            if let name = sourcePendingRemoval?.displayName {
                Text("lc.sources.removeConfirmation.message %@".localizeWithFormat(name))
            } else {
                Text("lc.sources.removeConfirmation.message %@".localizeWithFormat(""))
            }
        }
        .sheet(isPresented: $isManagingSources) {
            if #available(iOS 16.0, *) {
                ManageSourcesSheet(
                    viewModel: viewModel,
                    isPresented: $isManagingSources,
                    onAdd: { rawValue in
                        await handleAddSource(rawValue)
                    }
                )
                .presentationDetents([.large])
            } else {
                ManageSourcesSheet(
                    viewModel: viewModel,
                    isPresented: $isManagingSources,
                    onAdd: { rawValue in
                        await handleAddSource(rawValue)
                    }
                )
            }
        }
        .searchable(text: $searchContext.query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("lc.sources.searchPrompt".loc))

        .onAppear {
            if !isViewAppeared {
                guard sharedModel.selectedTab == .sources, let link = sharedModel.deepLink else { return }
                sharedModel.deepLink = nil
                handleURL(url: link)
                isViewAppeared = true
            }
        }
        .onChange(of: sharedModel.deepLink) { link in
            guard sharedModel.selectedTab == .sources, let link else { return }
            sharedModel.deepLink = nil
            handleURL(url: link)
        }
    }
    
    private var emptyStateView: some View {
        VStack(spacing: 12) {
            Image(systemName: "link.badge.plus")
                .font(.system(size: 48))
                .foregroundColor(.secondary)
            Text("lc.sources.empty".loc)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("lc.sources.addSource".loc) {
                isManagingSources = true
            }
            .buttonStyle(.borderedProminent)
            .padding(.top, 4)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }
    
    @MainActor
    private func handleAddSource(_ rawValue: String) async -> Bool {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let error = await viewModel.addSource(from: trimmed)
        if let error {
            errorMessage = error
            return false
        }
        return true
    }
    
    @MainActor
    private func install(app: AltStoreSourceApp) {
        guard let downloadURL = app.latestVersion?.downloadURL else {
            errorMessage = "lc.sources.error.missingDownload".loc
            return
        }
        withAnimation {
            DataManager.shared.model.selectedTab = .apps
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            NotificationCenter.default.post(name: NSNotification.InstallAppNotification, object: ["url": downloadURL])
        }
    }
    
    func handleURL(url : URL) {
        if url.host == "source" {
            if let components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                var sourceUrl : String? = nil
                for queryItem in components.queryItems ?? [] {
                    if queryItem.name == "url", let installUrl1 = queryItem.value {
                        sourceUrl = installUrl1
                    }
                }
                if let sourceUrl {
                    DataManager.shared.model.selectedTab = .sources
                    Task { await handleAddSource(sourceUrl) }
                }
            }
        }
    }
}

/// Single-line row used for every entry in the compact sources list: a rounded icon,
/// the source's name, and a lightweight status subtitle (app count, loading, or error).
private struct LCSourceCardStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color(UIColor.secondarySystemGroupedBackground)))
            .contentShape(RoundedRectangle(cornerRadius: 16))
    }
}

private struct LCSourceCompactRow: View {
    private let iconURL: URL?
    private let iconSystemImage: String?
    private let title: String
    private let subtitle: String
    private let isLoading: Bool
    private let hasError: Bool
    
    init(item: AltStoreSourcesViewModel.SourceItem) {
        self.iconURL = item.primaryIconURL
        self.iconSystemImage = nil
        self.title = item.displayName
        self.isLoading = item.isLoading
        self.hasError = item.error != nil
        if let error = item.error {
            self.subtitle = error
        } else if let source = item.source {
            self.subtitle = "lc.sources.appCount %lld".localizeWithFormat(source.apps.count)
        } else if item.isLoading {
            self.subtitle = "lc.sources.loading".loc
        } else if let host = item.url.host {
            self.subtitle = host
        } else {
            self.subtitle = item.url.absoluteString
        }
    }
    
    init(iconSystemImage: String, title: String, subtitle: String) {
        self.iconURL = nil
        self.iconSystemImage = iconSystemImage
        self.title = title
        self.subtitle = subtitle
        self.isLoading = false
        self.hasError = false
    }
    
    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let iconSystemImage {
                    Image(systemName: iconSystemImage)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 40, height: 40)
                        .background(
                            LinearGradient(
                                colors: [Color.accentColor, Color.accentColor.opacity(0.6)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                } else {
                    SourceIconView(url: iconURL)
                        .frame(width: 40, height: 40)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 9))
            
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    if hasError {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundColor(.orange)
                    }
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(hasError ? .orange : .secondary)
                        .lineLimit(1)
                }
            }
            
            Spacer()
            
            if isLoading {
                ProgressView()
            }
        }
        .padding(.vertical, 4)
    }
}

/// Pushed screen showing the apps for either a single source or, when `items` contains every
/// source, the combined "All Repositories" view. Replaces the old inline expand-in-place list.
private struct LCSourceDetailView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @AppStorage("LCAppListInterfaceStyle", store: LCUtils.appGroupUserDefault) private var interfaceStyle: LCAppListInterfaceStyle = .list
    @AppStorage("LCAppGridShowLabels", store: LCUtils.appGroupUserDefault) private var appGridShowLabels = false
    let items: [AltStoreSourcesViewModel.SourceItem]
    @ObservedObject var viewModel: AltStoreSourcesViewModel
    let onInstall: (AltStoreSourceApp) -> Void
    
    @State private var searchText = ""
    @State private var sourcePendingRemoval: AltStoreSourcesViewModel.SourceItem?
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var sharedModel: SharedModel
    @AppStorage("LCSourcesInstalledAppAction", store: LCUtils.appGroupUserDefault) private var installedAppAction: String = "install"
    
    private struct ResolvedApp: Identifiable {
        let id: UUID
        let app: AltStoreSourceApp
        let source: AltStoreSource
    }
    
    private var isCombinedView: Bool {
        items.count > 1
    }
    
    private var navigationTitle: String {
        if isCombinedView {
            return "lc.sources.allRepositories".loc
        }
        return items.first?.displayName ?? "lc.tabView.sources".loc
    }
    
    private var isAnyLoading: Bool {
        items.contains { $0.isLoading }
    }
    
    private func installedApp(forBundleIdentifier bundleIdentifier: String) -> LCAppModel? {
        (sharedModel.apps + sharedModel.hiddenApps).first { model in
            model.appInfo.bundleIdentifier() == bundleIdentifier
        }
    }
    
    private func runInstalledApp(_ model: LCAppModel) {
        withAnimation {
            sharedModel.selectedTab = .apps
        }
        Task { @MainActor in
            try? await model.runApp()
        }
    }
    
    private var singleItemError: (AltStoreSourcesViewModel.SourceItem, String)? {
        guard !isCombinedView, let item = items.first, let error = item.error else { return nil }
        return (item, error)
    }
    
    private var allApps: [ResolvedApp] {
        items.flatMap { item -> [ResolvedApp] in
            guard let source = item.source else { return [] }
            return source.apps.map { ResolvedApp(id: $0.id, app: $0, source: source) }
        }
    }
    
    private var filteredApps: [ResolvedApp] {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return allApps }
        let lower = trimmed.lowercased()
        return allApps.filter { resolved in
            let app = resolved.app
            if app.name.lowercased().contains(lower) { return true }
            if app.bundleIdentifier.lowercased().contains(lower) { return true }
            if let developer = app.developerName?.lowercased(), developer.contains(lower) { return true }
            if let subtitle = app.subtitle?.lowercased(), subtitle.contains(lower) { return true }
            return false
        }
    }
    
    var body: some View {
        Group {
            if let (item, error) = singleItemError {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 40))
                        .foregroundColor(.orange)
                    Text("lc.sources.section.error".loc)
                        .font(.headline)
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("lc.sources.refresh".loc) {
                        Task { await viewModel.refreshSource(item) }
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if allApps.isEmpty && isAnyLoading {
                ProgressView("lc.sources.loading".loc)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredApps.isEmpty {
                Text("lc.sources.section.noApps".loc)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding()
            } else {
                ScrollView {
                    if !isCombinedView,
                       let source = items.first?.source,
                       let description = source.description,
                       !description.isEmpty {
                        Text(description)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding([.horizontal, .top])
                    }
                    if interfaceStyle == .grid {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: appGridShowLabels ? 90 : 92), spacing: appGridShowLabels ? 20 : 18)], spacing: appGridShowLabels ? 32 : 22) {
                            ForEach(filteredApps) { resolved in
                                LCStoreGridTile(title: resolved.app.name, showLabels: appGridShowLabels) {
                                    if installedAppAction == "run", let inst = installedApp(forBundleIdentifier: resolved.app.bundleIdentifier) {
                                        runInstalledApp(inst)
                                    } else {
                                        onInstall(resolved.app)
                                    }
                                } icon: {
                                    SourceIconView(url: resolved.app.iconURL)
                                }
                            }
                        }
                        .padding()
                    } else {
                    LazyVGrid(columns: lcTwoColumnGrid, spacing: 12) {
                        ForEach(filteredApps) { resolved in
                            VStack(alignment: .leading, spacing: 4) {
                                LCSourceAppBanner(
                                    app: resolved.app,
                                    source: resolved.source,
                                    installAction: onInstall,
                                    installedApp: installedApp(forBundleIdentifier: resolved.app.bundleIdentifier),
                                    installedAppAction: installedAppAction,
                                    runAction: runInstalledApp
                                )
                                if isCombinedView {
                                    Text(resolved.source.name)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .padding(.leading, 4)
                                }
                            }
                        }
                    }
                    .padding()
                    }
                }
            }
        }
        .navigationTitle(navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: Text("lc.sources.searchApps".loc))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { LCInterfaceStyleToggle() }
            ToolbarItem(placement: .topBarTrailing) {
                if isAnyLoading {
                    ProgressView()
                } else {
                    Menu {
                        Button("lc.sources.refresh".loc, systemImage: "arrow.clockwise") {
                            Task {
                                for item in items {
                                    await viewModel.refreshSource(item)
                                }
                            }
                        }
                        if !isCombinedView, let item = items.first {
                            if let website = item.source?.website {
                                Button("lc.sources.visitWebsite".loc, systemImage: "safari") {
                                    UIApplication.shared.open(website)
                                }
                            }
                            Button("lc.sources.copyUrl".loc, systemImage: "doc.on.doc") {
                                UIPasteboard.general.string = item.url.absoluteString
                            }
                            Button("lc.sources.removeSource".loc, systemImage: "trash", role: .destructive) {
                                sourcePendingRemoval = item
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
        .alert("lc.sources.removeConfirmation.title".loc, isPresented: Binding(
            get: { sourcePendingRemoval != nil },
            set: { if !$0 { sourcePendingRemoval = nil } })
        ) {
            Button("lc.common.remove".loc, role: .destructive) {
                if let sourcePendingRemoval {
                    viewModel.removeSource(sourcePendingRemoval)
                }
                sourcePendingRemoval = nil
                dismiss()
            }
            Button("lc.common.cancel".loc, role: .cancel) {
                sourcePendingRemoval = nil
            }
        } message: {
            if let name = sourcePendingRemoval?.displayName {
                Text("lc.sources.removeConfirmation.message %@".localizeWithFormat(name))
            } else {
                Text("")
            }
        }
    }
}

private struct ManageSourcesSheet: View {
    @ObservedObject var viewModel: AltStoreSourcesViewModel
    @Binding var isPresented: Bool
    let onAdd: (String) async -> Bool
    
    @State private var manualSourceValue = ""
    @State private var isAddingManual = false
    @State private var sourcePendingRemoval: AltStoreSourcesViewModel.SourceItem?
    @FocusState private var isManualFieldFocused: Bool
    @AppStorage("LCSourcesInstalledAppAction", store: LCUtils.appGroupUserDefault) private var installedAppAction: String = "install"
    
    var body: some View {
        NavigationView {
            List {
                Section {
                    if viewModel.sources.isEmpty {
                        Text("lc.sources.empty".loc)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(viewModel.sources, id: \.id) { item in
                            HStack(alignment: .top, spacing: 12) {
                                SourceIconView(url: resolvedIconURL(for: item))
                                    .frame(width: 36, height: 36)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.displayName)
                                        .bold()
                                    Text(item.url.absoluteString)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    sourcePendingRemoval = item
                                } label: {
                                    Label("lc.sources.removeSource".loc, systemImage: "trash")
                                }
                            }
                        }
                    }
                } header: {
                    Text("lc.sources.manage.current".loc)
                }
                
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        TextField("https://example.com/source.json", text: $manualSourceValue)
                            .textContentType(.URL)
                            .keyboardType(.URL)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                            .focused($isManualFieldFocused)
                        
                        Button {
                            attemptManualAdd()
                        } label: {
                            if isAddingManual {
                                ProgressView()
                                    .frame(maxWidth: .infinity)
                            } else {
                                Text("lc.sources.addSource".loc)
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(manualSourceValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isAddingManual)
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("lc.sources.manage.manual".loc)
                }
                
                Section {
                    Picker(selection: $installedAppAction) {
                        Text("lc.common.run".loc).tag("run")
                        Text("lc.common.install".loc).tag("install")
                        Text("lc.common.update".loc).tag("update")
                    } label: {
                        Text("lc.sources.manage.installedAppAction".loc)
                    }
                } header: {
                    Text("lc.sources.manage.installedAppAction".loc)
                } footer: {
                    Text("lc.sources.manage.installedAppAction.footer".loc)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("lc.sources.addSource".loc)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("lc.common.close".loc) {
                        isPresented = false
                    }
                }
            }
        }
        .alert(
            "lc.sources.removeConfirmation.title".loc,
            isPresented: Binding<Bool>(
                get: { sourcePendingRemoval != nil },
                set: { if !$0 { sourcePendingRemoval = nil } }
            ),
            presenting: sourcePendingRemoval
        ) { item in
            Button("lc.common.remove".loc, role: .destructive) {
                viewModel.removeSource(item)
                sourcePendingRemoval = nil
            }
            Button("lc.common.cancel".loc, role: .cancel) {
                sourcePendingRemoval = nil
            }
        } message: { item in
            Text("lc.sources.removeConfirmation.message %@".localizeWithFormat(item.displayName))
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }
    
    private func resolvedIconURL(for item: AltStoreSourcesViewModel.SourceItem) -> URL? {
        if let icon = item.primaryIconURL {
            return icon
        }
        if let existing = viewModel.sources.first(where: { $0.url == item.url }) {
            if let icon = existing.primaryIconURL {
                return icon
            }
        }
        return nil
    }
    
    private func attemptManualAdd() {
        let trimmed = manualSourceValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isAddingManual else { return }
        isAddingManual = true
        Task {
            let success = await onAdd(trimmed)
            if success {
                manualSourceValue = ""
                isManualFieldFocused = false
            }
            isAddingManual = false
        }
    }
}

private struct LCSourceAppBanner: View {
    let app: AltStoreSourceApp
    let source: AltStoreSource
    let installAction: (AltStoreSourceApp) -> Void
    var installedApp: LCAppModel? = nil
    var installedAppAction: String = "install"
    var runAction: ((LCAppModel) -> Void)? = nil
    
    @AppStorage("dynamicColors") private var dynamicColors = true
    @Environment(\.colorScheme) var colorScheme
    
    private var updateIsAvailable: Bool {
        guard let installedApp, let latest = app.latestVersion else { return false }
        let installedVersion = installedApp.appInfo.version() ?? ""
        return installedVersion != latest.version
    }
    
    private var buttonTitleKey: String {
        guard installedApp != nil else {
            return "lc.common.install".loc
        }
        switch installedAppAction {
        case "run":
            return "lc.common.run".loc
        case "update":
            return updateIsAvailable ? "lc.common.update".loc : "lc.common.open".loc
        default:
            return "lc.common.install".loc
        }
    }
    
    private var primaryColor: Color {
        guard dynamicColors else { return Color("FontColor") }
        return app.tintColor ?? source.tintColor ?? Color("FontColor")
    }
    
    private var textColor: Color {
        _ = colorScheme == .dark // trigger refresh
        let color = dynamicColors ? primaryColor : Color("FontColor")
        return color.readableTextColor()
    }
    
    private var backgroundColor: Color {
        dynamicColors ? primaryColor.opacity(0.5) : Color("AppBannerBG")
    }
    
    private var metadataText: String {
        guard let latest = app.latestVersion else {
            return app.bundleIdentifier
        }
        if let build = latest.buildVersion, !build.isEmpty {
            return "\(latest.version) (\(build)) • \(app.bundleIdentifier)"
        }
        return "\(latest.version) • \(app.bundleIdentifier)"
    }
    
    private var subtitleText: String {
        if let subtitle = app.subtitle, !subtitle.isEmpty {
            return subtitle
        }
        if let developer = app.developerName, !developer.isEmpty {
            return developer
        }
        return ""
    }
    
    var body: some View {
        HStack {
            HStack(alignment: .center, spacing: 12) {
                SourceIconView(url: app.iconURL)
                    .frame(width: 60, height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(app.name)
                            .font(.system(size: 16)).bold()
                        if app.isBeta {
                            Text("lc.sources.badge.beta".loc.uppercased())
                                .font(.system(size: 9, weight: .heavy))
                                .foregroundColor(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(Color.orange))
                        }
                    }
                    Text(metadataText)
                        .font(.system(size: 12))
                        .foregroundColor(textColor)
                        .lineLimit(1)
                    if !subtitleText.isEmpty {
                        Text(subtitleText)
                            .font(.system(size: 11))
                            .foregroundColor(textColor)
                            .lineLimit(1)
                    }
                }
            }
            .allowsHitTesting(false)
            Spacer()
            Button {
                if installedAppAction == "run", let installedApp {
                    runAction?(installedApp)
                } else {
                    installAction(app)
                }
            } label: {
                Text(buttonTitleKey)
                    .bold()
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .frame(height: 32)
                    .minimumScaleFactor(0.1)
            }
            .buttonStyle(BasicButtonStyle())
            .padding()
            .frame(idealWidth: 70)
            .frame(height: 32)
            .fixedSize()
            .background(
                Capsule().fill(dynamicColors ? primaryColor : Color("FontColor"))
            )
            .clipShape(Capsule())
        }
        .padding()
        .frame(height: 88)
        .background {
            RoundedRectangle(cornerSize: CGSize(width: 22, height: 22))
                .fill(backgroundColor)
        }
    }
}

private struct SourceIconView: View {
    let url: URL?
    
    var body: some View {
        if let url {
            AsyncImage(url: url) { phase in
                switch phase {
                case .empty:
                    placeholder
                case .success(let image):
                    image.resizable().scaledToFill()
                case .failure:
                    placeholder
                @unknown default:
                    placeholder
                }
            }
        } else {
            placeholder
        }
    }
    
    private var placeholder: some View {
        Image("DefaultIcon")
            .resizable()
            .scaledToFill()
    }
}
