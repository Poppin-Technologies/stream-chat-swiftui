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
public struct MessageReadersPlace {
    /// When the next newer bubble of the list was sent; nil under the newest bubble.
    public let newerBubbleAt: Date?
    /// When each sender's newest bubble of the loaded list was sent.
    public let newestBubbleAt: [UserId: Date]

    public init(newerBubbleAt: Date?, newestBubbleAt: [UserId: Date]) {
        self.newerBubbleAt = newerBubbleAt
        self.newestBubbleAt = newestBubbleAt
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
