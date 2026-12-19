//
//  ModelsCatalogNotice.swift
//  openclient-llm
//
//  Created by Joe Stump on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//
import Foundation

/// Why a Settings > Models page lists no server models, shown as its first section.
enum ModelsCatalogNotice: Equatable {
    case failed(String)
    case serverNotConfigured
    case noModelsReturned

    // MARK: - Properties

    /// The notice for a loaded catalog, or nil while it lists models or is being refreshed.
    static func notice(for loadedState: ModelsViewModel.LoadedState) -> ModelsCatalogNotice? {
        if let errorMessage = loadedState.errorMessage {
            return .failed(errorMessage)
        }
        if !loadedState.isServerConfigured {
            return .serverNotConfigured
        }
        if !loadedState.isRefreshing, !loadedState.models.contains(where: { !$0.isAppleNative }) {
            return .noModelsReturned
        }
        return nil
    }
}
