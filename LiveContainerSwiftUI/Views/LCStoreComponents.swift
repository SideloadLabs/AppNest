import Foundation
import SwiftUI
import UIKit

/// Grid tile matching the Apps tab grid (icon, optional label, tap action).
struct LCStoreGridTile<Icon: View>: View {
    let title: String
    let showLabels: Bool
    var badge: String? = nil
    let action: () -> Void
    @ViewBuilder let icon: () -> Icon
    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                icon()
                    .frame(width: showLabels ? 72 : 84, height: showLabels ? 72 : 84)
                    .clipShape(RoundedRectangle(cornerRadius: (showLabels ? 72 : 84) * 0.2667))
                    .overlay(alignment: .topTrailing) {
                        if let badge {
                            Text(badge).font(.system(size: 10, weight: .bold)).foregroundColor(.white)
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background(Capsule().fill(Color.accentColor)).offset(x: 6, y: -6)
                        }
                    }
                if showLabels {
                    Text(title).font(.system(size: 13)).lineLimit(2).multilineTextAlignment(.center)
                        .foregroundColor(.primary).frame(width: 90, height: 34, alignment: .top)
                }
            }
            .frame(width: showLabels ? 90 : 92, height: showLabels ? 112 : 92, alignment: .top)
        }
        .buttonStyle(.plain)
    }
}

/// Toolbar button toggling the shared Apps list/grid style.
struct LCInterfaceStyleToggle: View {
    @AppStorage("LCAppListLayout", store: LCUtils.appGroupUserDefault) var style: LCAppListInterfaceStyle = .grid
    var body: some View {
        Button {
            style = style == .grid ? .list : .grid
        } label: {
            Image(systemName: style == .grid ? "list.bullet" : "square.grid.2x2")
        }
    }
}

/// A card row matching the Apps tab list (LCAppListCell).
struct LCStoreRow<Icon: View, Details: View, Trailing: View>: View {
    // the card's tint, or nil for the plain card used when dynamic colours are off
    let tint: Color?
    @ViewBuilder let icon: () -> Icon
    @ViewBuilder let details: () -> Details
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 12) {
            icon()
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 56 * 0.2667, style: .continuous))
            VStack(alignment: .leading, spacing: 1, content: details)
                .lineLimit(1)
            Spacer(minLength: 0)
            trailing()
        }
        .padding(10)
        .background(tint?.opacity(0.16) ?? Color(UIColor.secondarySystemBackground),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// The tinted capsule used by the Run button of the Apps tab list.
struct LCStoreCapsuleButton: View {
    let title: String
    let accent: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline)
                .lineLimit(1)
                .foregroundColor(accent)
                .padding(.horizontal, 15)
                .padding(.vertical, 7)
                .background(accent.opacity(0.15), in: Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
    }
}

/// At most two cards per row on iPad (they stretch to fill), one on iPhone. Used by the sources list.
let lcTwoColumnGrid: [GridItem] = Array(
    repeating: GridItem(.flexible(), spacing: 12, alignment: .top),
    count: UIDevice.current.userInterfaceIdiom == .pad ? 2 : 1)
