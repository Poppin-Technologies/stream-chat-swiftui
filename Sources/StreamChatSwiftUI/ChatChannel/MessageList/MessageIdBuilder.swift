//
// Copyright © 2024 Stream.io Inc. All rights reserved.
//

import StreamChat
import SwiftUI

public protocol MessageIdBuilder {

    /// Creates a message id for the provided message.
    func makeMessageId(for message: ChatMessage) -> String
}

public class DefaultMessageIdBuilder: MessageIdBuilder {

    public init() { /* Public init. */ }

    public func makeMessageId(for message: ChatMessage) -> String {
        var statesId = "empty"
        if message.localState != nil {
            statesId = message.uploadingStatesId
        }
        if message.textUpdatedAt != nil {
            statesId = "edited"
        }
        return message.baseId + statesId + message.reactionScoresId
            + message.repliesCountId + Self.stamp(of: message.updatedAt) + message.pinStateId
    }

    /// Poppin (2026-12-14): the moment of the message's last change, as its whole second. The id
    /// held `"\(message.updatedAt)"` until now: the second too, written through a date formatter
    /// (which rounds to the thousandth first, so an instant in the last half thousandth of a second
    /// counted as the next one; 201 of 200,080 pairs of instants tried fall apart on that alone).
    /// A lazy list asks every row it lays out for its id on every pass of a scroll, so that
    /// formatter ran some thousand times a second: 2.6 % of the main thread's work during flings
    /// on a chat of 360 messages (the whole id 5.9 %; samples of 2026-12-14). A change inside the
    /// same second makes no new id, as before.
    static func stamp(of date: Date) -> String {
        let seconds = date.timeIntervalSinceReferenceDate.rounded(.down)
        // A date no chat holds (not a number, or beyond what a whole number takes) is written as it is.
        guard seconds.magnitude < 9_000_000_000_000_000 else { return "\(seconds)" }
        return String(Int64(seconds))
    }
}
