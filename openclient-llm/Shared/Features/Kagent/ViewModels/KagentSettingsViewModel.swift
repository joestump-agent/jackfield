//
//  KagentSettingsViewModel.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// Owns the kagent section of Settings: the server configuration, sign-in, and sign-out.
@Observable
@MainActor
final class KagentSettingsViewModel {
    // MARK: - Types

    enum Event {
        case serverURLChanged(String)
        case issuerURLChanged(String)
        case clientIDChanged(String)
        case signInTapped
        case signOutTapped
    }

    // MARK: - Properties

    private(set) var serverURL: String = ""
    private(set) var issuerURL: String = ""
    private(set) var clientID: String = ""
    private(set) var isWorking = false
    private(set) var errorMessage: String?

    private let settingsManager: SettingsManagerProtocol
    private let authManager: KagentAuthManager
    private var signInTask: Task<Void, Never>?
    private var configurationTask: Task<Void, Never>?

    var isSignedIn: Bool {
        authManager.isSignedIn
    }

    var principalLabel: String {
        authManager.principal?.label ?? ""
    }

    /// The value snapshot the kagent section renders.
    var state: KagentSettingsContent.State {
        KagentSettingsContent.State(
            serverURL: serverURL,
            issuerURL: issuerURL,
            clientID: clientID,
            isSignedIn: isSignedIn,
            principalLabel: principalLabel,
            isWorking: isWorking,
            errorMessage: errorMessage
        )
    }

    // MARK: - Init

    init(
        settingsManager: SettingsManagerProtocol = SettingsManager(),
        authManager: KagentAuthManager = .shared
    ) {
        self.settingsManager = settingsManager
        self.authManager = authManager
        loadConfiguration()
    }

    isolated deinit {
        signInTask?.cancel()
        configurationTask?.cancel()
    }

    // MARK: - Input functions

    func send(_ event: Event) {
        switch event {
        case .serverURLChanged(let value):
            serverURL = value
            saveConfiguration()
        case .issuerURLChanged(let value):
            issuerURL = value
            saveConfiguration()
        case .clientIDChanged(let value):
            clientID = value
            saveConfiguration()
        case .signInTapped:
            signIn()
        case .signOutTapped:
            signOut()
        }
    }
}

// MARK: - Private

private extension KagentSettingsViewModel {
    func loadConfiguration() {
        let configuration = settingsManager.getKagentServerConfiguration()
        serverURL = configuration.serverURL
        issuerURL = configuration.issuerURL
        clientID = configuration.clientID
        errorMessage = nil
    }

    func saveConfiguration() {
        settingsManager.setKagentServerConfiguration(KagentServerConfiguration(
            serverURL: serverURL,
            issuerURL: issuerURL,
            clientID: clientID
        ))
        // Tokens belong to the origin they were issued for; a different server means sign-out.
        configurationTask?.cancel()
        configurationTask = Task { await authManager.serverConfigurationDidChange() }
    }

    func signIn() {
        guard !isWorking else { return }
        isWorking = true
        errorMessage = nil
        signInTask = Task { [authManager] in
            defer { isWorking = false }
            do {
                try await authManager.signIn()
            } catch KagentAuthError.signInCancelled {
                // The user closed the sign-in window; nothing to report.
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func signOut() {
        guard !isWorking else { return }
        isWorking = true
        errorMessage = nil
        signInTask = Task { [authManager] in
            await authManager.signOut()
            isWorking = false
        }
    }
}
