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
    @AppStorage("LCAppListInterfaceStyle", store: LCUtils.appGroupUserDefault) var style: LCAppListInterfaceStyle = .list
    var body: some View {
        Button {
            style = style == .grid ? .list : .grid
        } label: {
            Image(systemName: style == .grid ? "list.bullet" : "square.grid.2x2")
        }
    }
}

/// At most two cards per row on iPad (they stretch to fill), one on iPhone.
let lcTwoColumnGrid: [GridItem] = Array(
    repeating: GridItem(.flexible(), spacing: 12, alignment: .top),
    count: UIDevice.current.userInterfaceIdiom == .pad ? 2 : 1)
