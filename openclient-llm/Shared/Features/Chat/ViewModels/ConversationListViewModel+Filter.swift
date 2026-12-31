//
//  ConversationListViewModel+Filter.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 10/08/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

extension ConversationListViewModel {
    enum FilterEvent {
        case searchChanged(String)
        case tagChanged(String?)
        case scopeChanged(ConversationProjectScope)
    }

    typealias FindMatches = @Sendable (ConversationSearchQuery, [Conversation]) async throws -> Set<UUID>

    /// Takes in what the search field holds. The list follows once the typing pauses; an emptied
    /// field shows every chat again at once.
    func updateSearch(_ text: String) {
        requestedQuery = text
        guard isLoaded else { return }
        runSearch(after: searchDelay)
    }

    /// Looks for the requested search in the chats as they are now, in place of a search still
    /// under way. Until it ends, the list keeps the chats the last one found. All the chats are
    /// searched, not only those in the projects on, so turning a project on needs no new search.
    func runSearch(after delay: Duration = .zero) {
        searchTask?.cancel()
        searchTask = nil
        let text = requestedQuery
        let query = ConversationSearchQuery(text)
        guard !query.isEmpty else {
            showResults(nil, of: text)
            return
        }
        applySearchFilter()
        searchTask = Task { [weak self, conversations, findMatches] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled,
                  let matches = try? await findMatches(query, conversations),
                  // A newer search cancelled this one, however late it ends.
                  !Task.isCancelled else { return }
            self?.showResults(matches, of: text)
        }
    }

    /// - parameter matches: The chats `text` matches, or `nil` when it asks for nothing.
    private func showResults(_ matches: Set<UUID>?, of text: String) {
        searchQuery = text
        searchMatches = matches
        applySearchFilter()
    }

    /// Narrows the scoped chats by the tag filter and then to the chats the search found.
    func applySearchFilter() {
        var base = scopedConversations
        if let tag = activeTagFilter {
            if base.contains(where: { $0.tags.contains { $0.name == tag } }) {
                base = base.filter { $0.tags.contains { $0.name == tag } }
            } else {
                activeTagFilter = nil
            }
        }
        if let searchMatches {
            base = base.filter { searchMatches.contains($0.id) }
        }
        filteredConversations = base
        if moveSelection != nil {
            moveSelection?.formIntersection(base.map(\.id))
        }
    }
}

/// What the drawer's search asks for. A word that starts with `#` names a tag: `#work`, or
/// `#"Interface review"` for a name with spaces. The rest is text matched against a chat's title
/// and messages. A chat matches when it carries every tag named.
nonisolated struct ConversationSearchQuery: Equatable, Sendable {
    let text: String
    let tagNames: [String]

    init(_ query: String) {
        let characters = Array(query)
        var text = ""
        var tagNames: [String] = []
        var index = 0
        while index < characters.count {
            let startsTag = characters[index] == "#" && (index == 0 || characters[index - 1].isWhitespace)
            guard startsTag else {
                text.append(characters[index])
                index += 1
                continue
            }
            index += 1
            let quoted = index < characters.count && characters[index] == "\""
            if quoted { index += 1 }
            var name = ""
            if quoted {
                while index < characters.count, characters[index] != "\"" {
                    name.append(characters[index])
                    index += 1
                }
                if index < characters.count { index += 1 }
            } else {
                while index < characters.count, !characters[index].isWhitespace {
                    name.append(characters[index])
                    index += 1
                }
            }
            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedName.isEmpty { tagNames.append(trimmedName) }
            text.append(" ")
        }
        self.text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
        self.tagNames = tagNames
    }

    init(text: String, tagNames: [String]) {
        self.text = text
        self.tagNames = tagNames
    }

    /// Whether there is nothing to look for, as with an empty field or a lone `#`.
    var isEmpty: Bool { text.isEmpty && tagNames.isEmpty }

    func matches(_ conversation: Conversation) -> Bool {
        let hasEveryTag = tagNames.allSatisfy { name in
            conversation.tags.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        }
        guard hasEveryTag else { return false }
        return text.isEmpty || isIn(conversation.title) || conversation.messages.contains { isIn($0.content) }
    }

    /// The chats that match, found off the caller's actor.
    func matchingIDs(in conversations: [Conversation]) async throws -> Set<UUID> {
        Set(try await ConversationTextSearch.matches(in: conversations) { matches($0) ? $0.id : nil })
    }

    private func isIn(_ content: String) -> Bool {
        content.range(of: text, options: .caseInsensitive) != nil
    }

    /// The search for one tag: what tapping a tag on a row puts in the search field.
    static func forTag(named name: String) -> String {
        name.contains(where: \.isWhitespace) ? "#\"\(name)\"" : "#\(name)"
    }
}

extension ConversationListViewModel {
    var allTags: [ConversationTag] { ConversationTag.distinct(in: conversations) }
    /// The tags the tag filter offers: those of the chats in the projects on.
    var scopedTags: [ConversationTag] { ConversationTag.distinct(in: scopedConversations) }
}

extension ConversationListViewModel.LoadedState {
    var groupedConversations: [ConversationSection] { ConversationSection.group(filteredConversations) }
}

private extension ConversationTag {
    /// One tag per name, in the order a menu lists them.
    static func distinct(in conversations: [Conversation]) -> [ConversationTag] {
        let tags = Dictionary(conversations.flatMap(\.tags).map { ($0.name, $0) },
                              uniquingKeysWith: { first, _ in first }).values
        return tags.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }
}
