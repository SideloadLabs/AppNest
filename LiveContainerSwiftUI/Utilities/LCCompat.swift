//
//  LCCompat.swift
//  LiveContainer
//
//  Compatibility shims so code ported from newer-iOS-only sources keeps working on older iOS.
//  Everything here degrades gracefully: modern SwiftUI APIs are used when available,
//  an older equivalent is used otherwise.
//

import SwiftUI
import UIKit

// MARK: - Navigation

/// `NavigationStack` on iOS 16+, stack-style `NavigationView` before that.
struct LCNavStack<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        if #available(iOS 16.0, *) {
            NavigationStack { content }
        } else {
            NavigationView { content }
                .navigationViewStyle(.stack)
        }
    }
}

extension View {
    /// `navigationDestination(item:)` on iOS 17+, hidden `NavigationLink` before that.
    @ViewBuilder
    func lcNavigationDestination<Item: Identifiable & Hashable, Destination: View>(
        item: Binding<Item?>,
        @ViewBuilder destination: @escaping (Item) -> Destination
    ) -> some View {
        if #available(iOS 17.0, *) {
            self.navigationDestination(item: item, destination: destination)
        } else {
            self.background(
                NavigationLink(
                    isActive: Binding(
                        get: { item.wrappedValue != nil },
                        set: { if !$0 { item.wrappedValue = nil } }
                    ),
                    destination: {
                        if let value = item.wrappedValue {
                            destination(value)
                        }
                    },
                    label: { EmptyView() }
                )
                .hidden()
            )
        }
    }
}

// MARK: - Liquid Glass (iOS 26+), material fallback before that

struct LCGlassContainer<Content: View>: View {
    private let spacing: CGFloat?
    private let content: Content

    init(spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

extension View {
    @ViewBuilder
    func lcGlassButtonStyle() -> some View {
        if #available(iOS 26.0, *) {
            self.buttonStyle(.glass)
        } else {
            self.buttonStyle(.bordered)
        }
    }

    @ViewBuilder
    func lcGlassEffect<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
        }
    }

    @ViewBuilder
    func lcGlassEffectID<ID: Hashable & Sendable>(_ id: ID, in namespace: Namespace.ID) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffectID(id, in: namespace)
        } else {
            self
        }
    }
}

// MARK: - UIKit helpers

extension UIWindowScene {
    /// `effectiveGeometry.interfaceOrientation` on iOS 16+, `interfaceOrientation` before.
    var lcInterfaceOrientation: UIInterfaceOrientation {
        if #available(iOS 16.0, *) {
            return effectiveGeometry.interfaceOrientation
        }
        return interfaceOrientation
    }
}

// MARK: - Locks (OSAllocatedUnfairLock is iOS 16+)

final class OSAllocatedUnfairLock<State>: @unchecked Sendable {
    private var state: State
    private let lock = NSLock()

    init(initialState: State) {
        self.state = initialState
    }

    func withLock<R>(_ body: (inout State) throws -> R) rethrows -> R {
        lock.lock()
        defer { lock.unlock() }
        return try body(&state)
    }
}

// MARK: - LabeledContent (iOS 16+)

struct LabeledContent<Label: View, Content: View>: View {
    private let label: Label
    private let content: Content

    init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        self.content = content()
        self.label = label()
    }

    var body: some View {
        HStack {
            label
            Spacer(minLength: 8)
            content
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }
}

extension LabeledContent where Label == Text {
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(content: content, label: { Text(title) })
    }

    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.init(content: content, label: { Text(title) })
    }
}

extension LabeledContent where Label == Text, Content == Text {
    init(_ title: String, value: String) {
        self.init(content: { Text(value) }, label: { Text(title) })
    }

    init(_ title: LocalizedStringKey, value: String) {
        self.init(content: { Text(value) }, label: { Text(title) })
    }
}

// MARK: - ContentUnavailableView (iOS 17+)

struct ContentUnavailableView<Label: View, Description: View, Actions: View>: View {
    private let label: Label
    private let description: Description
    private let actions: Actions

    init(
        @ViewBuilder label: () -> Label,
        @ViewBuilder description: () -> Description,
        @ViewBuilder actions: () -> Actions
    ) {
        self.label = label()
        self.description = description()
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: 10) {
            label
                .font(.title2.weight(.semibold))
                .foregroundStyle(.secondary)
            description
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            actions
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension ContentUnavailableView where Label == SwiftUI.Label<Text, Image>, Description == Text?, Actions == EmptyView {
    init(_ title: String, systemImage name: String, description: Text? = nil) {
        self.init(
            label: { SwiftUI.Label(title, systemImage: name) },
            description: { description },
            actions: { EmptyView() }
        )
    }

    init(_ title: LocalizedStringKey, systemImage name: String, description: Text? = nil) {
        self.init(
            label: { SwiftUI.Label(title, systemImage: name) },
            description: { description },
            actions: { EmptyView() }
        )
    }
}

extension ContentUnavailableView where Actions == EmptyView {
    init(@ViewBuilder label: () -> Label, @ViewBuilder description: () -> Description) {
        self.init(label: label, description: description, actions: { EmptyView() })
    }
}

extension ContentUnavailableView where Label == SwiftUI.Label<Text, Image>, Description == Text, Actions == EmptyView {
    static func search(text: String) -> ContentUnavailableView {
        ContentUnavailableView(
            label: { SwiftUI.Label("No Results", systemImage: "magnifyingglass") },
            description: { Text("No results for \u{201C}\(text)\u{201D}.") },
            actions: { EmptyView() }
        )
    }

    static var search: ContentUnavailableView {
        ContentUnavailableView(
            label: { SwiftUI.Label("No Results", systemImage: "magnifyingglass") },
            description: { Text("Check the spelling or try a new search.") },
            actions: { EmptyView() }
        )
    }
}
