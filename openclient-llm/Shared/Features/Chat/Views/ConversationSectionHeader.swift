//
//  ConversationSectionHeader.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 31/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI
#if os(iOS)
import UIKit
#endif

/// The header of a section in the chat list: the drawer's Pinned section, its day groups, and
/// an agent's chats.
struct ConversationSectionHeader: View {
    let title: Text
    let symbol: String?

    init(period: ConversationSection.Period) {
        title = Text(period.localizedTitle)
        symbol = period == .pinned ? "pin.fill" : nil
    }

    /// A header with a title of its own, such as the Results header over a filtered chat list.
    init(_ title: LocalizedStringKey) {
        self.title = Text(title)
        symbol = nil
    }

    var body: some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.caption2)
            }
            title
                .font(.poppins(.semiBold, size: 11, relativeTo: .caption2))
        }
        .foregroundStyle(.secondary)
        .textCase(nil)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .listRowInsets(EdgeInsets())
        .accessibilityAddTraits(.isHeader)
        #if os(iOS)
        .background(
            UIDevice.current.userInterfaceIdiom == .pad ? AnyShapeStyle(Color.clear) : AnyShapeStyle(.bar)
        )
        #else
        .background(.bar)
        #endif
    }
}
