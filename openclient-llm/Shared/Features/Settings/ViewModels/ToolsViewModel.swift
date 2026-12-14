//
//  ToolsViewModel.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 11/09/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Contacts
import CoreLocation
import Foundation

@Observable
@MainActor
final class ToolsViewModel {
    enum Event {
        case viewAppeared
        case toolToggled(BuiltInTool, enabled: Bool)
        case toolPermissionChanged(BuiltInTool, permission: MCPToolPermission)
    }

    enum State: Equatable {
        case loading
        case loaded(LoadedState)
    }

    struct LoadedState: Equatable {
        var enabledTools: Set<BuiltInTool>
        var toolPermissions: [BuiltInTool: MCPToolPermission] = [:]
    }

    private(set) var state: State = .loading
    private let settingsManager: SettingsManagerProtocol
    private let locationManager = CLLocationManager()
    private let contactStore = CNContactStore()

    init(settingsManager: SettingsManagerProtocol = SettingsManager()) {
        self.settingsManager = settingsManager
    }

    func send(_ event: Event) {
        switch event {
        case .viewAppeared:
            loadSettings()
        case .toolToggled(let tool, let enabled):
            settingsManager.setIsBuiltInToolEnabled(enabled, for: tool)
            loadSettings()
        case .toolPermissionChanged(let tool, let permission):
            settingsManager.setBuiltInToolPermission(permission, for: tool)
            loadSettings()
        }
    }

    private func loadSettings() {
        state = .loaded(LoadedState(enabledTools: Set(
            BuiltInTool.allCases.filter { settingsManager.getIsBuiltInToolEnabled($0) }
        ), toolPermissions: Dictionary(uniqueKeysWithValues: BuiltInTool.allCases.map {
            ($0, settingsManager.getBuiltInToolPermission(for: $0))
        })))
        requestLocationPermissionIfNeeded()
        requestContactsPermissionIfNeeded()
    }

    /// Surfaces the system location prompt where the tool is managed, so an undecided
    /// permission can be granted before the assistant first needs it.
    private func requestLocationPermissionIfNeeded() {
        guard settingsManager.getIsBuiltInToolEnabled(.location) else { return }
        guard locationManager.authorizationStatus == .notDetermined else { return }
        locationManager.requestWhenInUseAuthorization()
    }

    /// Surfaces the system Contacts prompt where the tool is managed, so an undecided permission can be
    /// granted before the assistant first needs it.
    private func requestContactsPermissionIfNeeded() {
        guard settingsManager.getIsBuiltInToolEnabled(.lookupContact) else { return }
        guard CNContactStore.authorizationStatus(for: .contacts) == .notDetermined else { return }
        // Fire-and-forget: the answer only changes whether the tool is advertised next time settings load.
        Task {
            _ = try? await contactStore.requestAccess(for: .contacts)
        }
    }
}
