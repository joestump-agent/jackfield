//
//  ChatView+Attachments.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 10/04/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

// MARK: - Error Banner & Attachment Preview

@ViewBuilder
func errorBanner(_ errorMessage: String?) -> some View {
    if let errorMessage {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            Text(errorMessage)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(.subheadline)
        .padding(12)
        .background(.background.secondary, in: .rect(cornerRadius: 16))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }
}

@ViewBuilder
func attachmentPreview(
    _ attachments: [ChatMessage.Attachment],
    send: @escaping (ChatViewModel.Event) -> Void
) -> some View {
    if !attachments.isEmpty {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(attachments) { attachment in
                    attachmentThumbnail(attachment, onRemove: { send(.attachmentRemoved(attachment.id)) })
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }
}

func attachmentThumbnail(_ attachment: ChatMessage.Attachment, onRemove: @escaping () -> Void) -> some View {
    HStack(spacing: 6) {
        if attachment.type == .image {
            AttachmentImageView(attachment: attachment, thumbnailSize: 64)
        } else {
            Image(systemName: "doc.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        Text(attachment.fileName)
            .font(.caption)
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(maxWidth: 180)
            .foregroundStyle(.primary)

        Button {
            onRemove()
        } label: {
            Image(systemName: "xmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
#if os(iOS)
                .frame(width: 44, height: 44)
#else
                .frame(width: 28, height: 28)
#endif
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Remove attachment \(attachment.fileName)"))
    }
    .composerChip()
}

/// The folder a chat attached for coding tools: its name, its full path as help, a mark when the
/// folder's project instructions are sent to the model, and a warning when the folder has gone missing.
/// Before the chat's first message the chip can be removed; after that it is read-only.
func attachedWorkspaceChip(
    path: String,
    isLocked: Bool,
    isMissing: Bool,
    hasInstructions: Bool,
    onRemove: @escaping () -> Void
) -> some View {
    let name = URL(fileURLWithPath: path, isDirectory: true).lastPathComponent
    return HStack(spacing: 6) {
        Image(systemName: isMissing ? "exclamationmark.triangle.fill" : "folder.fill")
            .font(.caption)
            .foregroundStyle(isMissing ? .orange : .secondary)
            .accessibilityHidden(true)

        Text(name)
            .font(.caption)
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(maxWidth: 180)
            .foregroundStyle(.primary)

        if hasInstructions {
            Image(systemName: "doc.text")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityLabel(String(localized: "Project instructions included"))
        }

        if !isLocked {
            Button {
                onRemove()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
#if os(iOS)
                    .frame(width: 44, height: 44)
#else
                    .frame(width: 28, height: 28)
#endif
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Remove folder \(name)"))
        }
    }
    .composerChip()
    .help(isMissing ? String(localized: "The folder \(path) can no longer be found on this Mac.") : path)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(String(localized: "Folder \(name)"))
}

/// The small glass pill shared by the pending-attachment chips and the attached-workspace chip, so
/// everything that floats above the composer reads as one family.
extension View {
    func composerChip() -> some View {
        padding(.horizontal, 10)
            .padding(.vertical, 6)
            .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }
}

#Preview("Pending Images") {
    attachmentPreview([
        ChatMessage.Attachment(
            type: .image, fileName: "Photo 1.gif", mimeType: "image/gif", fileRelativePath: "",
            transientData: Data(base64Encoded: "R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7")
        ),
        ChatMessage.Attachment(
            type: .image, fileName: "Photo 2.jpg", mimeType: "image/jpeg", fileRelativePath: ""
        )
    ], send: { _ in })
    .frame(width: 360)
}
