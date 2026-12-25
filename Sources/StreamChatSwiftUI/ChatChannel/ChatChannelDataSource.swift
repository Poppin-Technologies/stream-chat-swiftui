//
// Copyright © 2024 Stream.io Inc. All rights reserved.
//

import StreamChat

/// Data source providing the chat messages.
protocol MessagesDataSource: AnyObject {

    /// Called when the messages are updated.
    ///
    /// - Parameters:
    ///  - channelDataSource, the channel's data source.
    ///  - messages, the collection of updated messages.
    func dataSource(
        channelDataSource: ChannelDataSource,
        didUpdateMessages messages: LazyCachedMapCollection<ChatMessage>,
        changes: [ListChange<ChatMessage>]
    )

    /// Called when the channel is updated.
    /// - Parameters:
    ///  - channelDataSource: the channel's data source.
    ///  - channel: the updated channel.
    ///  - channelController: the channel's controller.
    func dataSource(
        channelDataSource: ChannelDataSource,
        didUpdateChannel channel: EntityChange<ChatChannel>,
        channelController: ChatChannelController
    )
}

/// The data source for the channel.
protocol ChannelDataSource: AnyObject {

    /// Delegate implementing the `MessagesDataSource`.
    var delegate: MessagesDataSource? { get set }

    /// List of the messages.
    var messages: LazyCachedMapCollection<ChatMessage> { get }
    
    /// Determines whether all new messages have been fetched.
    var hasLoadedAllNextMessages: Bool { get }
    
    /// Returns the first unread message id.
    var firstUnreadMessageId: String? { get }

    /// Loads the previous messages.
    /// - Parameters:
    ///  - messageId: the id of the last received message.
    ///  - limit: the max number of messages to be retrieved.
    ///  - completion: called when the messages are loaded.
    func loadPreviousMessages(
        before messageId: MessageId?,
        limit: Int,
        completion: ((Error?) -> Void)?
    )
    
    /// Loads newer messages.
    /// - Parameters:
    ///  - limit: the max number of messages to be retrieved.
    ///  - completion: called when the messages are loaded.
    func loadNextMessages(
        limit: Int,
        completion: ((Error?) -> Void)?
    )
    
    /// Loads a page around the provided message id.
    /// - Parameters:
    ///  - messageId: the id of the message.
    ///  - completion: called when the messages are loaded.
    func loadPageAroundMessageId(
        _ messageId: MessageId,
        completion: ((Error?) -> Void)?
    )
    
    /// Loads the first page of the channel.
    ///  - Parameter completion: called when the initial page is loaded.
    func loadFirstPage(_ completion: ((_ error: Error?) -> Void)?)
}

/// Implementation of `ChannelDataSource`. Loads the messages of the channel.
class ChatChannelDataSource: ChannelDataSource, ChatChannelControllerDelegate {

    let controller: ChatChannelController
    weak var delegate: MessagesDataSource?
    
    var messages: LazyCachedMapCollection<ChatMessage> {
        controller.messages.hidingDeletedAccounts.hidingFoldedRows
    }
    
    var hasLoadedAllNextMessages: Bool {
        controller.hasLoadedAllNextMessages
    }
    
    var firstUnreadMessageId: String? {
        controller.firstUnreadMessageId
    }

    init(controller: ChatChannelController) {
        self.controller = controller
        self.controller.delegate = self
    }

    public func channelController(
        _ channelController: ChatChannelController,
        didUpdateMessages changes: [ListChange<ChatMessage>]
    ) {
        delegate?.dataSource(
            channelDataSource: self,
            didUpdateMessages: channelController.messages.hidingDeletedAccounts.hidingFoldedRows,
            changes: changes
        )
    }

    func channelController(
        _ channelController: ChatChannelController,
        didUpdateChannel channel: EntityChange<ChatChannel>
    ) {
        delegate?.dataSource(
            channelDataSource: self,
            didUpdateChannel: channel,
            channelController: channelController
        )
    }

    func loadPreviousMessages(
        before messageId: MessageId?,
        limit: Int,
        completion: ((Error?) -> Void)?
    ) {
        controller.loadPreviousMessages(
            before: messageId,
            limit: limit,
            completion: completion
        )
    }
    
    func loadNextMessages(limit: Int, completion: ((Error?) -> Void)?) {
        controller.loadNextMessages(limit: limit, completion: completion)
    }
    
    func loadPageAroundMessageId(
        _ messageId: MessageId,
        completion: ((Error?) -> Void)?
    ) {
        controller.loadPageAroundMessageId(messageId, completion: completion)
    }
    
    func loadFirstPage(_ completion: ((_ error: Error?) -> Void)?) {
        controller.loadFirstPage(completion)
    }
}

/// Implementation of the `ChannelDataSource`. Loads the messages in a reply thread.
class MessageThreadDataSource: ChannelDataSource, ChatMessageControllerDelegate {

    let channelController: ChatChannelController
    let messageController: ChatMessageController
    
    weak var delegate: MessagesDataSource?
    
    var messages: LazyCachedMapCollection<ChatMessage> {
        messageController.replies.hidingDeletedAccounts
    }
    
    var hasLoadedAllNextMessages: Bool {
        messageController.hasLoadedAllNextReplies
    }
    
    var firstUnreadMessageId: String? {
        channelController.firstUnreadMessageId
    }

    init(
        channelController: ChatChannelController,
        messageController: ChatMessageController
    ) {
        self.channelController = channelController
        self.messageController = messageController
        self.messageController.delegate = self
        self.messageController.loadPreviousReplies { [weak self] _ in
            guard let self = self else { return }
            self.delegate?.dataSource(
                channelDataSource: self,
                didUpdateMessages: self.messages,
                changes: []
            )
        }
    }

    func messageController(
        _ controller: ChatMessageController,
        didChangeReplies changes: [ListChange<ChatMessage>]
    ) {
        delegate?.dataSource(
            channelDataSource: self,
            didUpdateMessages: controller.replies.hidingDeletedAccounts,
            changes: changes
        )
    }

    func messageController(
        _ controller: ChatMessageController,
        didChangeMessage change: EntityChange<ChatMessage>
    ) {
        delegate?.dataSource(
            channelDataSource: self,
            didUpdateMessages: controller.replies.hidingDeletedAccounts,
            changes: []
        )
    }

    func loadPreviousMessages(
        before messageId: MessageId?,
        limit: Int,
        completion: ((Error?) -> Void)?
    ) {
        messageController.loadPreviousReplies(
            before: messageId,
            limit: limit,
            completion: completion
        )
    }
    
    func loadNextMessages(limit: Int, completion: ((Error?) -> Void)?) {
        messageController.loadNextReplies(limit: limit, completion: completion)
    }
    
    func loadPageAroundMessageId(
        _ messageId: MessageId,
        completion: ((Error?) -> Void)?
    ) {
        messageController.loadPageAroundReplyId(messageId, completion: completion)
    }
    
    func loadFirstPage(_ completion: ((_ error: Error?) -> Void)?) {
        messageController.loadFirstPage(completion)
    }
}

public extension LazyCachedMapCollection where Element == ChatMessage {
    /// The list without a deleted account's lines (`ChatMessage.isFromDeletedAccount`): the one
    /// gate for the channel list, reply threads and the app's own readers of
    /// `ChatChannelController.messages` (the event thread) alike.
    var hidingDeletedAccounts: LazyCachedMapCollection<ChatMessage> {
        LazyCachedMapCollection(elements: filter { !$0.isFromDeletedAccount })
    }
}

/// Poppin (2026-12-25): rows the app folds away. A trip nine people joined drew nine slim lines
/// under its card; the app keeps the newest and says which of the others draw no row. The gate
/// stands in the data, beside the deleted accounts' one, so the list works out every run, name,
/// face and date without them. A row drawn with no height would still count in a run: the room
/// for a sender's name and the seat of a face are worked out from the rows the list holds.
public enum ChatRowFolds {
    /// Asked with the channel's messages, newest first: the ids that draw no row. The app sets
    /// it once; it is called on the main thread. Nil, or an empty answer, changes nothing.
    public static var folded: ((LazyCachedMapCollection<ChatMessage>) -> Set<String>)?
}

extension LazyCachedMapCollection where Element == ChatMessage {
    /// The channel's list without the rows the app folds away (`ChatRowFolds`). The channel's
    /// own list only: a reply thread and the app's other readers of the messages fold nothing.
    var hidingFoldedRows: LazyCachedMapCollection<ChatMessage> {
        guard let folded = ChatRowFolds.folded?(self), !folded.isEmpty else { return self }
        return LazyCachedMapCollection(elements: filter { !folded.contains($0.id) })
    }
}
