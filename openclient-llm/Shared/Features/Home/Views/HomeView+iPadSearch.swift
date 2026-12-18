//
//  HomeView+iPadSearch.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/09/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

#if os(iOS)
extension HomeView {
    enum AppTab: Hashable {
        case chats
        case models
        case settings
        case agents
    }

    var tabSelection: Binding<AppTab> {
        Binding(
            get: { selectedTab },
            set: { tab in
                // Switching to results can write the Chats selection back before its view appears.
                guard !isSidebarSearchFocusRequested || tab != .chats else { return }
                dismissSearch()
                selectedTab = tab
            }
        )
    }

    var iPadSidebarSearch: some View {
        SidebarSearchField(
            text: $searchText,
            isFocused: $isSidebarSearchFocused,
            focusRequested: $isSidebarSearchFocusRequested,
            onActivated: activateSearch
        )
        .padding(.horizontal, -16)
        .padding(.vertical, 8)
    }

    /// Shows the Search screen in the Chats tab. The sidebar's field takes the focus when the
    /// sidebar is visible; otherwise the Search screen presents and focuses its own.
    func activateSearch() {
        guard !isSearchActive else {
            isSidebarSearchFocused = true
            return
        }
        // Only a tab switch, or the sidebar's field, has a selection to protect or a focus to move.
        isSidebarSearchFocusRequested = isSidebarSearchVisible || selectedTab != .chats
        selectedTab = .chats
        isSearchActive = true
        isSidebarSearchFocused = true
    }

    func updateSidebarPlacement(_ placement: TabBarPlacement) {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return }
        let showsSidebar = placement == .sidebar
        guard showsSidebar != isSidebarSearchVisible else { return }
        isSidebarSearchVisible = showsSidebar
        if showsSidebar {
            showsFolderDrawer = false
            // An open search keeps its query; the sidebar's field replaces the Search screen's own.
            if isSearchActive {
                isSidebarSearchFocusRequested = true
                isSidebarSearchFocused = true
            }
        } else {
            // An open search stays open; the Search screen shows and focuses its own field again.
            isSidebarSearchFocusRequested = false
            isSidebarSearchFocused = false
        }
    }

    func openSearchResult(_ conversation: Conversation) {
        dismissSearch()
        isPrivateChatActive = false
        openConversation(conversation)
        selectedTab = .chats
    }

    func dismissSearch() {
        isSidebarSearchFocusRequested = false
        isSearchActive = false
        isSidebarSearchFocused = false
    }
}
#endif
