//
//  ModelsView.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 30/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

/// The model rows and audio sections of the Settings > Models pages. The rows send their events
/// through `sendEvent` and keep transient input in `presentation`, which Settings owns so the
/// pages share both.
struct ModelsPage {
    // MARK: - Properties

    let sendEvent: (ModelsViewModel.Event) -> Void
    let presentation: ModelsPagePresentation
    /// Reads whether the given model's TTS voice preview is playing, shown beside its voice menu.
    let isPlayingVoicePreview: (String) -> Bool

    // MARK: - Rows

    func modelSectionHeader(_ title: String, systemImage: String, count: Int) -> some View {
#if os(iOS)
        Text(title)
#else
        HStack(spacing: 7) {
            Image(systemName: systemImage)
                .foregroundStyle(.secondary)
            Text(title)
            Spacer()
            Text(count, format: .number)
                .monospacedDigit()
                .foregroundStyle(.tertiary)
        }
#endif
    }

    func modelRow(_ model: LLMModel, loadedState: ModelsViewModel.LoadedState) -> some View {
        let isSelected = model.id == loadedState.selectedModelId

        return HStack(spacing: 0) {
            Button {
                sendEvent(.modelTapped(model))
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 12) {
                        ModelProviderLogo(model: model)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.displayName)
                                .font(.body.weight(.medium))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                            if !model.providerName.isEmpty {
                                Text(model.providerName)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                    }
                    capabilityTags(model.capabilities.isEmpty ? [.text] : model.capabilities)
                        .padding(.leading, 44)
                }
#if os(iOS)
                .padding(.vertical, 6)
#else
                .padding(.vertical, 4)
#endif
                .contentShape(Rectangle())
            }
#if os(iOS)
            .buttonStyle(.plain)
#else
            .buttonStyle(.borderless)
#endif
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(isSelected ? .isSelected : [])

            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Color.appAccent)
                    .font(.body.weight(.semibold))
                    .frame(width: 24)
                    .accessibilityHidden(true)
            }

            modelInfoButton(model, serverBaseURL: loadedState.serverBaseURL)
        }
    }

    func modelInfoButton(_ model: LLMModel, serverBaseURL: String) -> some View {
        Button {
            presentation.modelForDetail = .server(model: model, serverBaseURL: serverBaseURL)
        } label: {
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary)
                .font(.body)
#if os(iOS)
                .frame(width: 50, height: 50)
#else
                .frame(width: 30, height: 30)
#endif
                .contentShape(Rectangle())
        }
#if os(iOS)
        .buttonStyle(.plain)
#else
        .buttonStyle(.borderless)
#endif
        .padding(.leading, 4)
        .accessibilityLabel(String(localized: "Model Info"))
    }

    func capabilityTags(_ capabilities: [LLMModel.Capability]) -> some View {
        FlowLayout(spacing: 4) {
            ForEach(capabilities.sorted {
                $0.label.localizedStandardCompare($1.label) == .orderedAscending
            }, id: \.self) { capability in
                HStack(spacing: 4) {
                    Image(systemName: capability.icon)
                        .font(.caption2)
                    Text(capability.label)
                        .font(.caption2)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .foregroundStyle(capability.color)
                .background(capability.color.opacity(0.12), in: .capsule)
            }
        }
    }

    func ttsModelRow(_ model: LLMModel, loadedState: ModelsViewModel.LoadedState) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            audioModelRow(
                model, selectedId: loadedState.selectedTTSModelId, symbol: "waveform.circle.fill", verticalPadding: 0
            ) {
                sendEvent(.ttsModelTapped(model))
            }
            if model.id == loadedState.selectedTTSModelId {
                voicePicker(model: model, loadedState: loadedState)
            }
        }
        .padding(.vertical, 4)
    }

    func audioModelRow(
        _ model: LLMModel,
        selectedId: String?,
        symbol: String,
        verticalPadding: CGFloat = 4,
        onSelect: @escaping () -> Void
    ) -> some View {
        let isSelected = model.id == selectedId

        return Button(action: onSelect) {
            HStack(spacing: 12) {
                ModelProviderLogo(model: model)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.displayName)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                    if !model.providerName.isEmpty {
                        Text(model.providerName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if isSelected {
                    Image(systemName: symbol)
                        .foregroundStyle(Color.appAccent)
                        .font(.body.weight(.semibold))
                        .frame(width: 24)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, verticalPadding)
            .contentShape(Rectangle())
        }
#if os(macOS)
        .buttonStyle(.borderless)
#endif
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    func voicePicker(model: LLMModel, loadedState: ModelsViewModel.LoadedState) -> some View {
        let voicePresets = TTSVoice.presets.map(\.rawValue)
        let currentVoice = loadedState.selectedTTSVoices[model.id] ?? TTSVoice.alloy.rawValue
        let isPresetVoice = voicePresets.contains(currentVoice)
        let showCustomInput = presentation.ttsCustomModeActive.contains(model.id) || !isPresetVoice

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(String(localized: "Voice"))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                if isPlayingVoicePreview(model.id) {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.subheadline)
                        .foregroundStyle(Color.appAccent)
                        .accessibilityLabel(String(localized: "Playing voice preview"))
                }
                voiceMenu(
                    model: model,
                    voicePresets: voicePresets,
                    currentVoice: currentVoice,
                    isPresetVoice: isPresetVoice
                )
            }
            if showCustomInput {
                voiceCustomField(model: model, currentVoice: currentVoice, isPresetVoice: isPresetVoice)
            }
        }
        .padding(.top, 8)
        .padding(.leading, 44)
#if os(macOS)
        .controlSize(.small)
#endif
    }

    func voiceMenu(
        model: LLMModel,
        voicePresets: [String],
        currentVoice: String,
        isPresetVoice: Bool
    ) -> some View {
        Menu {
            ForEach(voicePresets, id: \.self) { preset in
                Button {
                    sendEvent(.voiceSelected(preset, forModelId: model.id))
                    presentation.ttsCustomVoiceTexts.removeValue(forKey: model.id)
                    presentation.ttsCustomModeActive.remove(model.id)
                } label: {
                    if currentVoice == preset {
                        Label(preset.capitalized, systemImage: "checkmark")
                    } else {
                        Text(preset.capitalized)
                    }
                }
                .accessibilityAddTraits(currentVoice == preset ? .isSelected : [])
            }
            Divider()
            Button(String(localized: "Custom...")) {
                presentation.ttsCustomModeActive.insert(model.id)
                if !isPresetVoice {
                    presentation.ttsCustomVoiceTexts[model.id] = currentVoice
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(isPresetVoice && !presentation.ttsCustomModeActive.contains(model.id)
                     ? currentVoice.capitalized
                     : String(localized: "Custom..."))
                .font(.subheadline.weight(.medium))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(Color.appAccent)
#if os(iOS)
            .frame(minHeight: 44)
#endif
        }
    }

    func voiceCustomField(model: LLMModel, currentVoice: String, isPresetVoice: Bool) -> some View {
        let draft = Binding(
            get: { presentation.ttsCustomVoiceTexts[model.id] ?? (isPresetVoice ? "" : currentVoice) },
            set: { presentation.ttsCustomVoiceTexts[model.id] = $0 }
        )
        return TextField(String(localized: "Voice ID"), text: draft)
            .textFieldStyle(.roundedBorder)
            .font(.subheadline)
            .onSubmit {
                sendEvent(.voiceSelected(draft.wrappedValue, forModelId: model.id))
                presentation.ttsCustomVoiceTexts.removeValue(forKey: model.id)
                presentation.ttsCustomModeActive.remove(model.id)
            }
    }
}
