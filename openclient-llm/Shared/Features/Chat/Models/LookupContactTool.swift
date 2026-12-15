//
//  LookupContactTool.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Contacts
import Foundation

// MARK: - ContactRecord

struct ContactRecord: Sendable, Equatable {
    let name: String
    let phoneNumbers: [String]
    let emailAddresses: [String]
}

// MARK: - ContactSearching

nonisolated protocol ContactSearching: Sendable {
    func searchContacts(matching name: String, limit: Int) async throws -> [ContactRecord]
}

// MARK: - LookupContactTool

struct LookupContactTool: ChatToolProtocol {
    // MARK: - Properties

    static let maximumMatches = 5
    nonisolated static let maximumNameLength = 100
    nonisolated static let maximumDetailCount = 3
    nonisolated static let maximumDetailLength = 120
    static let maximumResultLength = 4_000

    private let contactSearcher: any ContactSearching
    private let isAuthorized: @MainActor @Sendable () -> Bool

    var definition: ToolDefinition {
        ToolDefinition(
            type: "function",
            function: ToolFunctionDefinition(
                name: BuiltInTool.lookupContact.rawValue,
                description: "Searches the user's contacts by name and returns each match with its phone " +
                    "numbers and email addresses. Use this when the user asks how to reach, call, or " +
                    "email someone. Results are limited, so ask for a fuller name when nothing matches.",
                parameters: ToolParameters(
                    type: "object",
                    properties: [
                        "name": ToolParameterProperty(
                            type: "string",
                            description: "The contact's name or part of it, as the user wrote it."
                        )
                    ],
                    required: ["name"]
                )
            )
        )
    }

    var isAvailableForAdvertisement: Bool { isAuthorized() }

    // MARK: - Init

    init(
        contactSearcher: any ContactSearching = AppleContactSearcher(),
        isAuthorized: @escaping @MainActor @Sendable () -> Bool = { Self.isContactsAvailable }
    ) {
        self.contactSearcher = contactSearcher
        self.isAuthorized = isAuthorized
    }

    // MARK: - Execute

    func execute(arguments: String) async throws -> ToolExecutionResult {
        try Task.checkCancellation()
        let name = try Self.validatedName(from: arguments)
        let matches = try await contactSearcher.searchContacts(matching: name, limit: Self.maximumMatches)
        try Task.checkCancellation()
        return ToolExecutionResult(
            text: Self.resultText(for: matches, query: name),
            isEphemeral: true
        )
    }

    // MARK: - Helpers

    /// Advertised whenever Contacts can answer a search: denied or restricted access hides the tool,
    /// while an undecided prompt stays visible so the first call can present it.
    static var isContactsAvailable: Bool {
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized, .limited, .notDetermined:
            return true
        case .restricted, .denied:
            return false
        @unknown default:
            return false
        }
    }

    static func validatedName(from arguments: String) throws -> String {
        guard let data = arguments.data(using: .utf8),
              let json = try? JSONDecoder().decode(Arguments.self, from: data) else {
            throw LookupContactError.invalidArguments
        }
        let name = singleLine(json.name ?? "")
        guard !name.isEmpty else { throw LookupContactError.missingName }
        guard name.count <= maximumNameLength else { throw LookupContactError.nameTooLong }
        return name
    }

    static func resultText(for matches: [ContactRecord], query: String) -> String {
        guard !matches.isEmpty else {
            return String(localized: "No contacts match \"\(query)\".")
        }
        var lines = [String(localized: "Contacts matching \"\(query)\":")]
        if matches.count >= maximumMatches {
            lines.append(String(localized: """
                At most \(maximumMatches) contacts are returned. Ask for a fuller name if the right one is missing.
                """))
        }
        for (index, match) in matches.enumerated() {
            // Contact fields are user data that anyone sharing a card can write, so each one is folded onto a
            // single line before it reaches the model and cannot forge extra entries in the list.
            let phoneNumbers = match.phoneNumbers.map(singleLine).filter { !$0.isEmpty }
            let emailAddresses = match.emailAddresses.map(singleLine).filter { !$0.isEmpty }
            var details = ["\(index + 1). \(singleLine(match.name))"]
            if phoneNumbers.isEmpty && emailAddresses.isEmpty {
                details.append(String(localized: "No phone number or email address."))
            }
            if !phoneNumbers.isEmpty {
                details.append(String(localized: "Phone: \(phoneNumbers.joined(separator: ", "))"))
            }
            if !emailAddresses.isEmpty {
                details.append(String(localized: "Email: \(emailAddresses.joined(separator: ", "))"))
            }
            lines.append(details.joined(separator: "\n"))
        }
        return String(lines.joined(separator: "\n").prefix(maximumResultLength))
    }

    /// Turns control characters and line breaks into spaces and collapses whitespace, so a value cannot inject
    /// extra lines and the words on either side of a break stay apart.
    private static func singleLine(_ value: String) -> String {
        value.unicodeScalars
            .map { scalar in
                CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar)
                    ? " "
                    : String(scalar)
            }
            .joined()
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }
}

// MARK: - Arguments

private struct Arguments: Decodable {
    let name: String?
}

// MARK: - AppleContactSearcher

nonisolated struct AppleContactSearcher: ContactSearching {
    @concurrent
    func searchContacts(matching name: String, limit: Int) async throws -> [ContactRecord] {
        // Created here and never shared, so the store crosses no isolation boundary.
        let store = CNContactStore()
        if CNContactStore.authorizationStatus(for: .contacts) == .notDetermined {
            _ = try await store.requestAccess(for: .contacts)
        }
        guard Self.isGranted(CNContactStore.authorizationStatus(for: .contacts)) else {
            throw LookupContactError.notAuthorized
        }
        try Task.checkCancellation()
        let predicate = CNContact.predicateForContacts(matchingName: name)
        let keysToFetch = [
            CNContactIdentifierKey,
            CNContactGivenNameKey,
            CNContactFamilyNameKey,
            CNContactOrganizationNameKey,
            CNContactPhoneNumbersKey,
            CNContactEmailAddressesKey
        ] as [CNKeyDescriptor]
        let contacts = try store.unifiedContacts(matching: predicate, keysToFetch: keysToFetch)
        return contacts.prefix(limit).compactMap(Self.record)
    }

    private static func isGranted(_ status: CNAuthorizationStatus) -> Bool {
        switch status {
        case .authorized, .limited:
            return true
        case .restricted, .denied, .notDetermined:
            return false
        @unknown default:
            return false
        }
    }

    private static func record(for contact: CNContact) -> ContactRecord? {
        let name = [contact.givenName, contact.familyName]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let resolvedName = name.isEmpty ? contact.organizationName : name
        guard !resolvedName.isEmpty else { return nil }
        return ContactRecord(
            name: resolvedName,
            phoneNumbers: contact.phoneNumbers
                .prefix(LookupContactTool.maximumDetailCount)
                .map { String($0.value.stringValue.prefix(LookupContactTool.maximumDetailLength)) },
            emailAddresses: contact.emailAddresses
                .prefix(LookupContactTool.maximumDetailCount)
                .map { String(($0.value as String).prefix(LookupContactTool.maximumDetailLength)) }
        )
    }
}

// MARK: - LookupContactError

nonisolated enum LookupContactError: LocalizedError {
    case invalidArguments
    case missingName
    case nameTooLong
    case notAuthorized

    var errorDescription: String? {
        switch self {
        case .invalidArguments:
            String(localized: "lookup_contact needs a JSON object with a name string.")
        case .missingName:
            String(localized: "lookup_contact needs a name that is not blank.")
        case .nameTooLong:
            String(localized: "The name is too long. Keep it under \(LookupContactTool.maximumNameLength) characters.")
        case .notAuthorized:
            String(localized: "Contacts permission was not granted.")
        }
    }
}
