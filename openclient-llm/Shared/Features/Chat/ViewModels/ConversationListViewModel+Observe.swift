//
//  ConversationListViewModel+Observe.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 17/07/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

extension ConversationListViewModel {
    func observeAppDataReset() {
        appDataResetObservationTask = Task { [weak self] in
            let notifications = NotificationCenter.default
                .notifications(named: .appDataDidReset)
            for await _ in notifications {
                guard let self else { return }
                await MainActor.run {
                    self.hasStartedInitialLoad = false
                    self.loadData()
                }
            }
        }
    }

    func observeConversationUpdated() {
        conversationUpdateObservationTask = Task { [weak self] in
            let notifications = NotificationCenter.default
                .notifications(named: .conversationDidUpdate)
            for await notification in notifications {
                guard let self else { return }
                if let sender = notification.object as AnyObject?, sender === self { continue }
                // Not awaited, so that a burst is taken in while the first reload still runs.
                self.requestReload(of: NotificationCenter.updatedConversationID(in: notification))
            }
        }
    }

}
