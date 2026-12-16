//
//  MessageBubbleView+SpeechPlayback.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 08/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Modifications copyright © 2026 Joe Stump.
//

import SwiftUI

extension MessageBubbleView {
    // One control walks the reading through its phases: listen, then a spinner that cancels while audio is prepared,
    // pause while playing, and play to resume. Status stays out of the footer so the metadata row never wraps.
    var speakButton: some View {
        let actionLabel = switch speechPlayback {
        case .idle: String(localized: "Listen")
        case .preparing: String(localized: "Stop")
        case .playing: String(localized: "Pause")
        case .paused: String(localized: "Resume")
        }
        let status: String? = switch speechPlayback {
        case .idle: nil
        case .preparing: String(localized: "Preparing audio...")
        case .playing: String(localized: "Playing audio")
        case .paused: String(localized: "Audio paused")
        }

        return Button(action: speechControlTapped) {
            speechControlIcon
                .font(.caption)
                .foregroundStyle(speechPlayback == .idle ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.appAccent))
                .messageFooterControlFrame()
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(actionLabel)
        .accessibilityValue(status ?? "")
        .help(actionLabel)
    }

    @ViewBuilder
    private var speechControlIcon: some View {
        switch speechPlayback {
        case .preparing:
            ProgressView()
                .controlSize(.mini)
        case .idle, .playing, .paused:
            Image(systemName: speechControlSymbol)
                .contentTransition(.symbolEffect(.replace))
        }
    }

    private var speechControlSymbol: String {
        switch speechPlayback {
        case .idle, .preparing: "speaker.wave.2"
        case .playing: "pause.fill"
        case .paused: "play.fill"
        }
    }

    private func speechControlTapped() {
        switch speechPlayback {
        case .idle: onSpeakTapped?()
        case .preparing: onStopSpeakingTapped?()
        case .playing: onPauseSpeakingTapped?()
        case .paused: onResumeSpeakingTapped?()
        }
    }
}
