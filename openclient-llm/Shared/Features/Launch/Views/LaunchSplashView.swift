//
//  LaunchSplashView.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 12/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Modifications copyright © 2026 Joe Stump.
//

import SwiftUI

struct LaunchSplashView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasAppeared = false
    @State private var showsProgress = false

    let isLaunching: Bool

    private var isRevealed: Bool {
        reduceMotion || hasAppeared || !isLaunching
    }

    var body: some View {
        VStack(spacing: -6) {
            AppLogoImage()
                .frame(width: 200, height: 200)
                .scaleEffect(isRevealed ? 1 : 0.9)
                .opacity(isRevealed ? 1 : 0)
                .background { aurora }

            Text("Jackfield")
                .font(.poppins(.semiBold, size: 26, relativeTo: .title))
                .tracking(-0.5)
                .foregroundStyle(Color.launchTitle)
                .opacity(isRevealed ? 1 : 0)
                .offset(y: isRevealed ? 0 : 5)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.3).delay(0.25), value: isRevealed)
                .overlay(alignment: .bottom) {
                    if isLaunching && showsProgress {
                        ProgressView()
                            .controlSize(.small)
                            .offset(y: 32)
                            .transition(.identity)
                    }
                }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.5), value: isRevealed)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Jackfield")
        .accessibilityValue("Loading", isEnabled: isLaunching)
        .task {
            hasAppeared = true
            guard isLaunching else { return }
            do {
                try await Task.sleep(for: .milliseconds(1500))
                showsProgress = true
            } catch {
                return
            }
        }
    }

    private var aurora: some View {
        ZStack {
            glow(.launchBlueGlow, radius: 292)
                .offset(x: -71, y: 56)
            glow(.launchCyanGlow, radius: 257)
                .offset(x: 54, y: -63)
            glow(.launchCenterGlow, radius: 146)
        }
        .scaleEffect(isRevealed ? 1 : 0.72)
        .opacity(isRevealed ? 1 : 0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.62).delay(0.1), value: isRevealed)
        .allowsHitTesting(false)
    }

    private func glow(_ color: Color, radius: CGFloat) -> some View {
        RadialGradient(colors: [color, color.opacity(0)], center: .center, startRadius: 0, endRadius: radius)
            .frame(width: radius * 2, height: radius * 2)
    }
}

#Preview {
    LaunchSplashView(isLaunching: true)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.launchBackground, ignoresSafeAreaEdges: .all)
}

#Preview("Dark") {
    LaunchSplashView(isLaunching: true)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.launchBackground, ignoresSafeAreaEdges: .all)
        .preferredColorScheme(.dark)
}
