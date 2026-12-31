//
//  BuiltInTool+RunningStatus.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

extension BuiltInTool {
    /// Composer status shown while a call to this tool is running.
    func runningStatus(modelName: String?) -> String {
        switch self {
        case .currentDatetime, .location, .lookupContact, .saveMemory, .deleteMemory, .webSearch,
             .listImageAttachments, .askUser, .todos, .setReminder, .getReminders:
            deviceRunningStatus
        case .analyzeImages, .generateImage, .editImage:
            imageRunningStatus(modelName: modelName)
        case .listConversations, .searchConversations, .getConversation, .cronCreate, .cronList, .cronDelete,
             .readSkill:
            storedDataRunningStatus
        case .bash: String(localized: "Running a command...")
        case .readFile: String(localized: "Reading a file...")
        case .writeFile: String(localized: "Writing a file...")
        case .editFile: String(localized: "Editing a file...")
        case .listDirectory: String(localized: "Listing a folder...")
        case .glob: String(localized: "Finding files...")
        case .grep: String(localized: "Searching files...")
        }
    }

    private var deviceRunningStatus: String {
        switch self {
        case .currentDatetime:
            String(localized: "Getting the current date and time...")
        case .location:
            String(localized: "Getting your location...")
        case .lookupContact:
            String(localized: "Searching contacts...")
        case .saveMemory:
            String(localized: "Saving a memory...")
        case .deleteMemory:
            String(localized: "Deleting a memory...")
        case .webSearch:
            String(localized: "Searching the web...")
        case .listImageAttachments:
            String(localized: "Finding image attachments...")
        case .askUser:
            String(localized: "Waiting for your answer...")
        case .todos:
            String(localized: "Updating the task list...")
        case .setReminder:
            String(localized: "Setting a reminder...")
        case .getReminders:
            String(localized: "Reading your reminders...")
        default:
            String(localized: "Working...")
        }
    }

    private func imageRunningStatus(modelName: String?) -> String {
        switch self {
        case .analyzeImages:
            modelName.map { String(localized: "Analyzing images with \($0)...") }
                ?? String(localized: "Analyzing images...")
        case .generateImage:
            modelName.map { String(localized: "Generating an image with \($0)...") }
                ?? String(localized: "Generating an image...")
        default:
            modelName.map { String(localized: "Editing an image with \($0)...") }
                ?? String(localized: "Editing an image...")
        }
    }

    private var storedDataRunningStatus: String {
        switch self {
        case .listConversations:
            String(localized: "Listing conversations...")
        case .searchConversations:
            String(localized: "Searching conversations...")
        case .getConversation:
            String(localized: "Reading a conversation...")
        case .cronCreate:
            String(localized: "Scheduling a task...")
        case .cronList:
            String(localized: "Listing scheduled tasks...")
        case .readSkill:
            String(localized: "Reading a skill...")
        default:
            String(localized: "Deleting a scheduled task...")
        }
    }

}
