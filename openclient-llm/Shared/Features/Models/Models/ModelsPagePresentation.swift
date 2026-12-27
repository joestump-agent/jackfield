//
//  ModelsPagePresentation.swift
//  openclient-llm
//
//  Created by Joe Stump on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//
import Observation

/// Transient presentation state of the Settings > Models pages: the model detail sheet and the
/// custom voice drafts. Settings owns it, so the pages share it and a catalog refresh keeps an
/// open detail sheet open.
@Observable
@MainActor
final class ModelsPagePresentation {
    // MARK: - Properties

    var modelForDetail: ModelDetailSelection?
    var ttsCustomVoiceTexts: [String: String] = [:]
    var ttsCustomModeActive: Set<String> = []

    // MARK: - Input functions

    func reset() {
        modelForDetail = nil
        ttsCustomVoiceTexts.removeAll()
        ttsCustomModeActive.removeAll()
    }
}
