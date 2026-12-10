//
// Copyright © 2024 Stream.io Inc. All rights reserved.
//

import Foundation
import StreamChat

public extension ChatMessage {
    /// A boolean value that checks if actions are available on the message (e.g. `edit`, `delete`, `resend`, etc.).
    var isInteractionEnabled: Bool {
        guard
            type != .ephemeral, type != .system,
            isDeleted == false
        else { return false }

        return localState == nil || isLastActionFailed
    }

    /// A boolean value that checks if the last action (`send`, `edit` or `delete`) on the message failed.
    var isLastActionFailed: Bool {
        guard isDeleted == false else { return false }

        switch localState {
        case .sendingFailed, .syncingFailed, .deletingFailed:
            return true
        default:
            return false
        }
    }

    /// A boolean value that checks if the message is the root of a thread.
    var isRootOfThread: Bool {
        replyCount > 0
    }

    /// A boolean value that checks if the message is part of a thread.
    var isPartOfThread: Bool {
        parentMessageId != nil
    }

    /// The text which should be shown in a text view inside the message bubble.
    var textContent: String? {
        guard type != .ephemeral else {
            return nil
        }

        return isDeleted ? L10n.Message.deletedMessagePlaceholder : adjustedText
    }

    /// A boolean value that checks if the message is visible for current user only.
    var isOnlyVisibleForCurrentUser: Bool {
        guard isSentByCurrentUser else {
            return false
        }

        return isDeleted || type == .ephemeral
    }

    /// Returns last active thread participant.
    var lastActiveThreadParticipant: ChatUser? {
        func sortingCriteriaDate(_ user: ChatUser) -> Date {
            user.lastActiveAt ?? user.userUpdatedAt
        }

        return threadParticipants
            .sorted(by: { sortingCriteriaDate($0) > sortingCriteriaDate($1) })
            .first
    }

    /// A boolean value that says if the message is deleted.
    var isDeleted: Bool {
        deletedAt != nil
    }

    /// Sent by an account that no longer exists: the backend rewrites a deleted account's id to
    /// `deleted_<uuid>` and names it "Deleted Account", which is itself the tell (a banned
    /// user's tombstones keep their real name). Jackie 11-03: nobody learns from the app that a
    /// friend deleted their account, so these lines leave the message list and the previews,
    /// and a quote of one reads "Message unavailable" with no name.
    var isFromDeletedAccount: Bool {
        author.id.hasPrefix("deleted_")
    }

    /// A boolean value that determines whether the text message should be rendered as large emojis
    ///
    /// By default, any string which comprises of ONLY emojis of length 3 or less is displayed as large emoji
    ///
    /// Note that for messages sent with attachments, large emojis aren's rendered
    var shouldRenderAsJumbomoji: Bool {
        guard let textContent = textContent, !textContent.isEmpty else { return false }
        return textContent.count <= 3 && textContent.containsOnlyEmoji
    }

    var adjustedText: String {
        InjectedValues[\.utils].composerConfig.adjustMessageOnRead(text)
    }
    
    var isRightAligned: Bool {
        let config = InjectedValues[\.utils].messageListConfig
        let messageListAlignment = config.messageListAlignment
        if messageListAlignment == .leftAligned {
            return false
        }
        return isSentByCurrentUser
    }
}

extension ChatMessage {
    /// Poppin: a row that draws as the chat's own centred line and not as a bubble: a server
    /// notice, an error that did not bounce, and the line a message leaves when its own sender
    /// unsent it (`isUnsent`). Every rule that tells a line from a bubble asks here.
    var drawsAsChatLine: Bool {
        type == .system || (type == .error && isBounced == false) || isUnsent
    }
}
