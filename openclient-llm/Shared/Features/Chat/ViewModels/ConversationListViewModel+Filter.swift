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

    /// Narrows the scoped chats by the tag filter and then by the search: its `#tag` terms match a
    /// chat's tags, and its other text matches the title or the text of any of its messages.
    func applySearchFilter(_ loadedState: inout LoadedState) {
        let query = ConversationSearchQuery(loadedState.searchQuery)
        var base = loadedState.scopedConversations
        if let tag = loadedState.activeTagFilter {
            if base.contains(where: { $0.tags.contains { $0.name == tag } }) {
                base = base.filter { $0.tags.contains { $0.name == tag } }
            } else {
                loadedState.activeTagFilter = nil
            }
        }
        if !query.tagNames.isEmpty {
            base = base.filter { conversation in
                query.tagNames.allSatisfy { name in
                    conversation.tags.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame }
                }
            }
        }
        if !query.text.isEmpty {
            base = base.filter { conversation in
                conversation.title.lowercased().contains(query.text)
                    || conversation.messages.contains { $0.content.lowercased().contains(query.text) }
            }
        }
        loadedState.filteredConversations = base
        if moveSelection != nil {
            moveSelection?.formIntersection(base.map(\.id))
        }
    }
}

/// What the drawer's search asks for. A word that starts with `#` names a tag: `#work`, or
/// `#"Interface review"` for a name with spaces. The rest is text matched against a chat's title
/// and messages. A chat matches when it carries every tag named.
struct ConversationSearchQuery: Equatable {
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

    /// The search for one tag: what tapping a tag on a row puts in the search field.
    static func forTag(named name: String) -> String {
        name.contains(where: \.isWhitespace) ? "#\"\(name)\"" : "#\(name)"
    }
}

extension ConversationListViewModel.LoadedState {
    var groupedConversations: [ConversationSection] { ConversationSection.group(filteredConversations) }
    var allTags: [ConversationTag] { tags(in: conversations) }
    var scopedTags: [ConversationTag] { tags(in: scopedConversations) }

    private func tags(in conversations: [Conversation]) -> [ConversationTag] {
        let tags = Dictionary(conversations.flatMap(\.tags).map { ($0.name, $0) },
                              uniquingKeysWith: { first, _ in first }).values
        return tags.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }
}
