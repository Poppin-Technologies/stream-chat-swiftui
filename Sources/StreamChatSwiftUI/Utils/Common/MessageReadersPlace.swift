//
// MessageReadersPlace.swift
// StreamChatSwiftUI (Poppin fork)
//

import Foundation
import StreamChat
import SwiftUI

/// Where a bubble stands among the loaded bubbles of its list, for the view that shows who has
/// read up to it (`ViewFactory.makeMessageReadersView`). `MessageListView` works it out once
/// for the list and hands it to every bubble row; `MessageContainerView` reads it and draws the
/// readers view between the bubble's row and the row's bottom gap. A system or plain error
/// line, and a container built outside a list, have no place and draw no readers.
///
/// A bubble is told by its number beside its time (2027-01-02): the wire tells its times in whole
/// seconds, so two bubbles of one second, or a read and the bubble after it, are told apart by
/// the number alone (`ChatLineStamp`, `ChatChannelRead.reaches`).
public struct MessageReadersPlace {
    /// When the next newer bubble of the list was sent; nil under the newest bubble.
    public let newerBubbleAt: Date?
    /// When each sender's newest bubble of the loaded list was sent.
    public let newestBubbleAt: [UserId: Date]
    /// The next newer bubble's number in the chat (`ChatMessage.seq`); 0 while it has none, and
    /// under the newest bubble.
    public let newerBubbleSeq: Int64
    /// The number of each sender's newest bubble of the loaded list; 0 while it has none.
    public let newestBubbleSeq: [UserId: Int64]

    public init(
        newerBubbleAt: Date?,
        newestBubbleAt: [UserId: Date],
        newerBubbleSeq: Int64 = 0,
        newestBubbleSeq: [UserId: Int64] = [:]
    ) {
        self.newerBubbleAt = newerBubbleAt
        self.newestBubbleAt = newestBubbleAt
        self.newerBubbleSeq = newerBubbleSeq
        self.newestBubbleSeq = newestBubbleSeq
    }

    /// Where the next newer bubble stands in the chat; nil under the newest bubble.
    public var newerBubble: ChatLineStamp? {
        newerBubbleAt.map { ChatLineStamp(seq: newerBubbleSeq, sentAt: $0) }
    }

    /// Where the newest bubble `sender` wrote stands in the chat; nil when the loaded list holds
    /// none of theirs.
    public func newestBubble(of sender: UserId) -> ChatLineStamp? {
        newestBubbleAt[sender].map { ChatLineStamp(seq: newestBubbleSeq[sender] ?? 0, sentAt: $0) }
    }
}

private struct MessageReadersPlaceKey: EnvironmentKey {
    static let defaultValue: MessageReadersPlace? = nil
}

public extension EnvironmentValues {
    var messageReadersPlace: MessageReadersPlace? {
        get { self[MessageReadersPlaceKey.self] }
        set { self[MessageReadersPlaceKey.self] = newValue }
    }
}
