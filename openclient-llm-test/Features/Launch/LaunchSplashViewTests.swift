//
//  LaunchSplashViewTests.swift
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 12/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import UIKit
import XCTest
@testable import openclient_llm

@MainActor
final class LaunchSplashViewTests: XCTestCase {
    func test_appMark_bothAppearances_loadFromAppBundle() {
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            let image = UIImage(named: "AppMark", in: .main, compatibleWith: traits)
            XCTAssertNotNil(image, "Missing app mark for interface style \(style.rawValue)")
        }
    }
}
