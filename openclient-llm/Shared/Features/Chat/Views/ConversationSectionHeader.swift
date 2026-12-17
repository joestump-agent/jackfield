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

/// The header of a day section in a chat list: the Chats history and an agent's chats.
struct ConversationSectionHeader: View {
    let period: ConversationSection.Period

    var body: some View {
        HStack(spacing: 4) {
            if period == .pinned {
                Image(systemName: "pin.fill")
                    .font(.caption2)
            }
            Text(period.localizedTitle)
                .font(.poppins(.semiBold, size: 11, relativeTo: .caption2))
        }
        .foregroundStyle(.secondary)
        .textCase(nil)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .listRowInsets(EdgeInsets())
        #if os(iOS)
        .background(
            UIDevice.current.userInterfaceIdiom == .pad ? AnyShapeStyle(Color.clear) : AnyShapeStyle(.bar)
        )
        #else
        .background(.bar)
        #endif
    }
}
