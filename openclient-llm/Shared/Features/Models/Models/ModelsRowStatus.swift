//
//  ModelsRowStatus.swift
//  openclient-llm
//
//  Created by Joe Stump on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//
import Foundation

/// The one-line current choice beside a row of the Settings > Models page, from state that is
/// already loaded.
enum ModelsRowStatus {
    // MARK: - Row status

    static func chat(loadedState: ModelsViewModel.LoadedState) -> String? {
        guard let selectedModelId = loadedState.selectedModelId else { return nil }
        return displayName(selectedModelId, in: loadedState)
    }

    /// The generation model, then the vision model, or None when neither is selected.
    static func images(loadedState: ModelsViewModel.LoadedState) -> String {
        let names = [
            loadedState.selectedImageGenerationModelId,
            loadedState.selectedVisionModelId
        ].compactMap { displayName($0, in: loadedState) }
        return names.isEmpty ? String(localized: "None") : names.joined(separator: ", ")
    }

    /// The customization model, or None when customization is off.
    static func customization(loadedState: ModelsViewModel.LoadedState) -> String {
        guard let selectedCustomizationModelId = loadedState.selectedCustomizationModelId else {
            return String(localized: "None")
        }
        return displayName(selectedCustomizationModelId, in: loadedState) ?? String(localized: "None")
    }

    private static func displayName(_ modelId: String?, in loadedState: ModelsViewModel.LoadedState) -> String? {
        guard let modelId else { return nil }
        return loadedState.models.first { $0.id == modelId }?.displayName ?? LLMModel.serverWireID(for: modelId)
    }
}
