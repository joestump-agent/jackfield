//
//  AppSplashView.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/07/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

struct AppSplashView: View {
    // MARK: - Properties

    let showsLoadingIndicator: Bool
    let backgroundMaterial: Material

    // MARK: - Init

    init(showsLoadingIndicator: Bool = false, backgroundMaterial: Material = .ultraThinMaterial) {
        self.showsLoadingIndicator = showsLoadingIndicator
        self.backgroundMaterial = backgroundMaterial
    }

    // MARK: - View

    var body: some View {
        ZStack {
            Rectangle()
                .fill(backgroundMaterial)
                .ignoresSafeArea()

            VStack(spacing: 4) {
                AppLogoImage()
                    .frame(maxWidth: 144, maxHeight: 144)

                VStack(spacing: 5) {
                    Text(String(localized: "Jackfield"))
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.primary)

                    Text(String(localized: "Patch through to the model you want."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                if showsLoadingIndicator {
                    ProgressView()
                        .accessibilityLabel(String(localized: "Loading"))
                        .tint(.secondary)
                        .controlSize(.small)
                        .padding(.top, 5)
                }
            }
        }
        .transition(.opacity)
    }
}

#Preview {
    AppSplashView()
}
