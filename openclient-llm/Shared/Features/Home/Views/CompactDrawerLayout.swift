//
//  CompactDrawerLayout.swift
//  openclient-llm
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

#if os(iOS)
import SwiftUI

/// The chat, with the drawer over its leading edge when it is open.
///
/// This view, not `HomeView`, reads whether the drawer is open. The chat and the drawer are handed
/// over already built, so moving the drawer runs this body alone and never makes either again.
struct CompactDrawerLayout<Chat: View, Drawer: View>: View {
    // MARK: - Properties

    @Binding var isOpen: Bool
    let chat: Chat
    let drawer: Drawer

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The drawer's width where the screen has it, before it is narrowed to the screen.
    @ScaledMetric(relativeTo: .body) private var preferredWidth: CGFloat = 360

    // MARK: - View

    var body: some View {
        GeometryReader { geometry in
            let drawerWidth = ChatDrawerView.compactWidth(preferredWidth, in: geometry.size.width)
            ZStack(alignment: .leading) {
                chat
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .disabled(isOpen)
                    .accessibilityHidden(isOpen)
                    .simultaneousGesture(edgeSwipe)
                if isOpen {
                    Color.black.opacity(0.32)
                        .ignoresSafeArea()
                        .onTapGesture(perform: close)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                }
                drawer
                    .frame(width: drawerWidth)
                    .frame(maxHeight: .infinity)
                    .background(.background, ignoresSafeAreaEdges: [.vertical, .leading])
                    .offset(x: isOpen ? 0 : -drawerWidth)
                    .allowsHitTesting(isOpen)
                    .accessibilityHidden(!isOpen)
                    .accessibilityAddTraits(isOpen ? [.isModal] : [])
                    .accessibilityAction(.escape) { if isOpen { close() } }
                    .zIndex(1)
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: isOpen)
        }
    }

    // MARK: - Private

    /// A swipe from the leading edge opens the drawer, as the edge gesture a navigation stack has.
    private var edgeSwipe: some Gesture {
        DragGesture(minimumDistance: 24, coordinateSpace: .local)
            .onEnded { value in
                guard !isOpen, value.startLocation.x < 40,
                      value.translation.width > 80,
                      abs(value.translation.height) < abs(value.translation.width) else { return }
                isOpen = true
            }
    }

    private func close() {
        isOpen = false
    }
}

#Preview("Drawer open") {
    @Previewable @State var isOpen = true
    CompactDrawerLayout(
        isOpen: $isOpen,
        chat: Button("Show Chats") { isOpen = true }.frame(maxWidth: .infinity, maxHeight: .infinity),
        drawer: Text("Chats").frame(maxWidth: .infinity, maxHeight: .infinity)
    )
}
#endif
