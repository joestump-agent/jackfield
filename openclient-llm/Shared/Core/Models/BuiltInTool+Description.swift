//
//  BuiltInTool+Description.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

extension BuiltInTool {
    var description: String {
        switch self {
        case .currentDatetime:
            String(localized: "Reads the current date, time, and time zone from your device.")
        case .location:
            String(localized: """
                Reads your device's current location with precise accuracy and adds a reverse-geocoded \
                place name. Requires location permission.
                """)
        case .lookupContact:
            String(localized: """
                Searches your contacts by name and returns phone numbers and email addresses. \
                Requires contacts permission.
                """)
        case .saveMemory:
            String(localized: "Saves facts and preferences for future conversations. Unavailable in Private Chat.")
        case .deleteMemory:
            String(localized: "Removes saved memories when you ask to forget them. Unavailable in Private Chat.")
        case .webSearch:
            String(localized: """
                Searches the web for current information. Requires a configured search service \
                and web search enabled in the chat.
                """)
        case .analyzeImages:
            String(localized: """
                Asks your selected vision model to analyze attached images when the chat model cannot see them.
                """)
        case .listImageAttachments:
            String(localized: """
                Finds references to conversation images for available image analysis or editing tools.
                """)
        case .generateImage:
            String(localized: """
                Uses your selected image generation model to create an image \
                when the chat model cannot generate one itself.
                """)
        case .editImage:
            String(localized: """
                Edits one conversation image with your selected image generation model. Requires a dedicated \
                image model with vision and a chat model without native image generation.
                """)
        case .listConversations:
            String(localized: """
                Lists your saved chats so the assistant can find an earlier one. Unavailable in Private Chat.
                """)
        case .searchConversations:
            String(localized: "Searches your saved chats by title and content. Unavailable in Private Chat.")
        case .getConversation:
            String(localized: "Reads the messages of one saved chat. Unavailable in Private Chat.")
        case .askUser:
            String(localized: """
                Lets the assistant ask you a clarifying question in the chat when a request is ambiguous.
                """)
        case .todos:
            String(localized: """
                Keeps a checklist of the steps for multi-step work and shows progress in the chat.
                """)
        case .setReminder:
            String(localized: """
                Schedules a local notification on this device after a delay or at a time you name. \
                Requires notification permission.
                """)
        case .getReminders:
            String(localized: """
                Reads your incomplete reminders from the Reminders app, optionally filtered by list. \
                Requires Reminders permission.
                """)
        case .cronCreate:
            String(localized: """
                Schedules a prompt for the assistant to run later, once or on a recurring schedule. \
                Runs only while the app is open.
                """)
        case .cronList:
            String(localized: "Lists scheduled tasks with their next run times.")
        case .cronDelete:
            String(localized: "Removes a scheduled task.")
        case .bash:
            String(localized: """
                Runs a shell command on this Mac with your account's access. Only in the direct-download Mac app, \
                and only while a folder is attached to the chat.
                """)
        case .readFile:
            String(localized: """
                Reads a text file from the folder attached to the chat. Only in the direct-download Mac app, and \
                only while a folder is attached.
                """)
        case .writeFile:
            String(localized: """
                Creates or replaces a file in the folder attached to the chat. Only in the direct-download Mac app, \
                and only while a folder is attached.
                """)
        case .editFile:
            String(localized: """
                Replaces exact text in a file in the folder attached to the chat. Only in the direct-download Mac app, \
                and only while a folder is attached.
                """)
        case .listDirectory:
            String(localized: """
                Lists the files and folders in a folder of the coding folder. Only in the direct-download Mac app, \
                and only while a coding folder is chosen.
                """)
        case .glob:
            String(localized: """
                Finds files and folders in the coding folder that match a glob pattern. Only in the \
                direct-download Mac app, and only while a coding folder is chosen.
                """)
        case .grep:
            String(localized: """
                Searches files in the coding folder for a regular expression. Only in the direct-download Mac app, \
                and only while a coding folder is chosen.
                """)
        case .readSkill:
            String(localized: """
                Reads an installed skill when a task needs it: a skill from your server or, in the \
                direct-download Mac app and only in a chat with a folder attached, one from your own or the \
                folder's skill folders.
                """)
        }
    }
}
