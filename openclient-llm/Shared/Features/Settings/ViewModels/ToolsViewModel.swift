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
        case codingFolderSelected(URL?)
    }

    enum State: Equatable {
        case loading
        case loaded(LoadedState)
    }

    struct LoadedState: Equatable {
        var enabledTools: Set<BuiltInTool>
        var toolPermissions: [BuiltInTool: MCPToolPermission] = [:]
        var codingWorkspacePath: String?
        var isCodingToolsSupported: Bool = DesktopCodingTools.isSupported
    }

    private(set) var state: State = .loading
    private let settingsManager: SettingsManagerProtocol
    private let locationManager = CLLocationManager()
    private let contactStore = CNContactStore()
    private let reminderScheduler: any ReminderScheduling
    private let remindersProvider: any RemindersProviding
    private(set) var notificationPermissionTask: Task<Void, Never>?
    private(set) var remindersPermissionTask: Task<Void, Never>?

    init(
        settingsManager: SettingsManagerProtocol = SettingsManager(),
        reminderScheduler: any ReminderScheduling = AppleReminderScheduler(),
        remindersProvider: any RemindersProviding = AppleRemindersProvider()
    ) {
        self.settingsManager = settingsManager
        self.reminderScheduler = reminderScheduler
        self.remindersProvider = remindersProvider
    }

    isolated deinit {
        notificationPermissionTask?.cancel()
        remindersPermissionTask?.cancel()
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
        case .codingFolderSelected(let url):
            settingsManager.setDesktopCodingWorkspacePath(url?.path)
            loadSettings()
        }
    }

    private func loadSettings() {
        state = .loaded(LoadedState(
            enabledTools: Set(BuiltInTool.supportedCases.filter { settingsManager.getIsBuiltInToolEnabled($0) }),
            toolPermissions: Dictionary(uniqueKeysWithValues: BuiltInTool.supportedCases.map {
                ($0, settingsManager.getBuiltInToolPermission(for: $0))
            }),
            codingWorkspacePath: settingsManager.getDesktopCodingWorkspacePath()
        ))
        requestLocationPermissionIfNeeded()
        requestContactsPermissionIfNeeded()
        requestNotificationPermissionIfNeeded()
        requestRemindersPermissionIfNeeded()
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

    /// Surfaces the system notification prompt where the reminder tool is managed, so an undecided
    /// permission can be granted before the assistant first needs it. The system shows the prompt once.
    private func requestNotificationPermissionIfNeeded() {
        guard settingsManager.getIsBuiltInToolEnabled(.setReminder), notificationPermissionTask == nil else { return }
        notificationPermissionTask = Task {
            defer { notificationPermissionTask = nil }
            let status = await reminderScheduler.authorizationStatus()
            guard status == .undecided else {
                ReminderAuthorizationCache.update(status)
                return
            }
            let granted = await reminderScheduler.requestAuthorization()
            ReminderAuthorizationCache.update(granted ? .granted : .denied)
        }
    }

    /// Surfaces the system Reminders prompt where the tool is managed, so an undecided
    /// permission can be granted before the assistant first needs it. The system shows the prompt once.
    private func requestRemindersPermissionIfNeeded() {
        guard settingsManager.getIsBuiltInToolEnabled(.getReminders), remindersPermissionTask == nil else { return }
        remindersPermissionTask = Task {
            defer { remindersPermissionTask = nil }
            let status = await remindersProvider.authorizationStatus()
            guard status == .undecided else { return }
            _ = await remindersProvider.requestAuthorization()
        }
    }
}
