//
//  GetLocationTool.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import CoreLocation
import Foundation
import MapKit

// MARK: - DeviceLocationSnapshot

struct DeviceLocationSnapshot: Sendable {
    let latitude: Double
    let longitude: Double
    let horizontalAccuracy: Double
    let placeName: String?
}

// MARK: - DeviceLocationProviding

protocol DeviceLocationProviding: Sendable {
    @MainActor
    func requestCurrentLocation() async throws -> DeviceLocationSnapshot
}

// MARK: - GetLocationTool

struct GetLocationTool: ChatToolProtocol {
    // MARK: - Properties

    private let locationProvider: any DeviceLocationProviding
    private let isAuthorized: @MainActor @Sendable () -> Bool

    var definition: ToolDefinition {
        ToolDefinition(
            type: "function",
            function: ToolFunctionDefinition(
                name: "get_location",
                description: "Returns the user's current location from their device: coordinates with " +
                    "accuracy plus a reverse-geocoded place name. Use this when the user asks where they " +
                    "are, or when an answer depends on the user's current location.",
                parameters: ToolParameters(
                    type: "object",
                    properties: [:],
                    required: []
                )
            )
        )
    }

    var isAvailableForAdvertisement: Bool { isAuthorized() }

    // MARK: - Init

    init(
        locationProvider: any DeviceLocationProviding = AppleDeviceLocationProvider(),
        isAuthorized: @escaping @MainActor @Sendable () -> Bool = { Self.isLocationAvailable }
    ) {
        self.locationProvider = locationProvider
        self.isAuthorized = isAuthorized
    }

    // MARK: - Execute

    func execute(arguments: String) async throws -> ToolExecutionResult {
        try Task.checkCancellation()
        let snapshot = try await locationProvider.requestCurrentLocation()
        try Task.checkCancellation()
        return ToolExecutionResult(text: Self.resultText(for: snapshot), isEphemeral: true)
    }

    // MARK: - Helpers

    /// Advertised whenever Core Location can serve a fix: denied or restricted access and
    /// disabled location services hide the tool, while an undecided prompt stays visible so
    /// the first call can present it.
    static var isLocationAvailable: Bool {
        guard CLLocationManager.locationServicesEnabled() else { return false }
        let manager = CLLocationManager()
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways, .notDetermined:
            return true
        case .restricted, .denied:
            return false
        @unknown default:
            return false
        }
    }

    static func resultText(for snapshot: DeviceLocationSnapshot) -> String {
        var text = "\(String(localized: "Current location")): "
        text += String(format: "%.6f, %.6f", snapshot.latitude, snapshot.longitude)
        if snapshot.horizontalAccuracy >= 0 {
            text += String(format: " (±%.0f m)", snapshot.horizontalAccuracy)
        }
        if let placeName = snapshot.placeName {
            text += "\n\(String(localized: "Place")): \(placeName)"
        }
        return text
    }
}

// MARK: - AppleDeviceLocationProvider

@MainActor
final class AppleDeviceLocationProvider: DeviceLocationProviding {
    func requestCurrentLocation() async throws -> DeviceLocationSnapshot {
        let manager = CLLocationManager()
        manager.desiredAccuracy = kCLLocationAccuracyBest
        let delegate = DeviceLocationDelegate()
        manager.delegate = delegate
        defer {
            withExtendedLifetime(manager) {}
            withExtendedLifetime(delegate) {}
        }

        var status = manager.authorizationStatus
        if status == .notDetermined {
            let requestedStatus: CLAuthorizationStatus = await withCheckedContinuation { continuation in
                delegate.authorizationContinuation = continuation
                manager.requestWhenInUseAuthorization()
            }
            status = requestedStatus
        }
#if os(iOS)
        // iOS distinguishes when-in-use access; macOS only grants always access.
        guard status == .authorizedWhenInUse || status == .authorizedAlways else {
            throw DeviceLocationError.notAuthorized
        }
#else
        guard status == .authorizedAlways else {
            throw DeviceLocationError.notAuthorized
        }
#endif
        try Task.checkCancellation()
        let location: CLLocation = try await withCheckedThrowingContinuation { continuation in
            delegate.locationContinuation = continuation
            manager.requestLocation()
        }
        return DeviceLocationSnapshot(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            horizontalAccuracy: location.horizontalAccuracy,
            placeName: await Self.reverseGeocodedPlaceName(for: location)
        )
    }

    static func reverseGeocodedPlaceName(for location: CLLocation) async -> String? {
        guard let request = MKReverseGeocodingRequest(location: location),
              let mapItem = try? await request.mapItems.first,
              let placeName = mapItem.addressRepresentations?
                  .fullAddress(includingRegion: true, singleLine: true) else { return nil }
        return placeName.isEmpty ? nil : placeName
    }
}

// MARK: - DeviceLocationDelegate

// Safety: Created and drained inside serialized MainActor request methods.
private final class DeviceLocationDelegate: NSObject, CLLocationManagerDelegate, @unchecked Sendable {
    var authorizationContinuation: CheckedContinuation<CLAuthorizationStatus, Never>?
    var locationContinuation: CheckedContinuation<CLLocation, any Error>?

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        // A freshly configured manager reports its current status first; only the answer to
        // requestWhenInUseAuthorization moves the status past notDetermined.
        guard status != .notDetermined, let continuation = authorizationContinuation else { return }
        authorizationContinuation = nil
        continuation.resume(returning: status)
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let continuation = locationContinuation else { return }
        locationContinuation = nil
        continuation.resume(returning: locations.last ?? CLLocation())
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        guard let continuation = locationContinuation else { return }
        locationContinuation = nil
        continuation.resume(throwing: error)
    }
}

// MARK: - DeviceLocationError

enum DeviceLocationError: LocalizedError, Sendable {
    case notAuthorized

    var errorDescription: String? {
        String(localized: "Location permission was not granted.")
    }
}
