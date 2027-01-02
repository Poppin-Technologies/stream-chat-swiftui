//
//  ReplyThreads.swift
//  Poppin: which loaded messages answer which (Apple Messages' reply threads).
//

import StreamChat
import SwiftUI

/// The reply threads among the messages a conversation has loaded. A reply quotes one message;
/// a thread is the message that chain of quotes leads back to (its root) and every loaded
/// message whose chain reaches it, so a reply to a reply stays in the thread of the first one.
/// Replies that stand right under their root, or right under another reply of their thread,
/// form a run: the list joins a run with one line and shows the root once, above its first
/// reply. A run is about one thing: replies to different tasks of a checklist stand in runs
/// of their own, each under an outline that names its task.
/// Built once per change of the list (`ChatChannelViewModel.messages`); the rows, the
/// "N Replies" line and the reply view all read this one index.
///
/// A thread that starts above the loaded messages (2026-12-31): the chain of a loaded reply
/// then ends on a message the list does not hold, which is not always the thread's first one,
/// and older replies are missing from the count. `cut` names those messages, the model asks
/// the server about them (`ChatChannelViewModel.askAboutCutReplyThreads`) and hands the
/// answer back as `told`: the thread's real first message and its exact number of replies.
///
/// A chat that stands open further up (2027-01-01): while the loaded messages do not reach
/// the chat's newest one, newer replies of a loaded thread may lie under them. `below` names
/// the loaded first messages of such threads, the model asks about them in the same request,
/// and their count is the server's until the list reaches the newest message again.
///
/// The whole thread in the reply view (2027-01-02): the reply view reads the replies the list
/// does not hold from the server, a page at a time (`ChatChannelViewModel.loadOlderReplies`),
/// and hands them back as `fetched`. They join the thread's replies, each at its time, and
/// know their thread. They are the server's rows as they were read: the list does not hold
/// them (`loaded` has none), so nothing that happens to one later reaches it here.
public struct ReplyThreads {

    /// The replies the server listed for one thread (`ChatChannelController.loadReplyThreadReplies`).
    public struct Fetched {
        /// The server's replies, in any order.
        public var replies: [ChatMessage]
        /// False while older replies are left on the server. The thread's replies then start
        /// at the oldest one listed: a loaded reply older than that waits for its page, so the
        /// replies never stand with a hole between them.
        public var reachesFirstReply: Bool

        public init(replies: [ChatMessage], reachesFirstReply: Bool) {
            self.replies = replies
            self.reachesFirstReply = reachesFirstReply
        }
    }

    /// The loaded messages by id.
    public private(set) var loaded: [MessageId: ChatMessage] = [:]
    /// The short preview a reply carries of a message the list has not loaded.
    private var previews: [MessageId: ChatMessage] = [:]
    private var rootOf: [MessageId: MessageId] = [:]
    private var repliesOf: [MessageId: [ChatMessage]] = [:]
    /// The row right above (older) and right under (newer) a row, when the two are joined.
    private var aboveOf: [MessageId: MessageId] = [:]
    private var belowOf: [MessageId: MessageId] = [:]
    /// The row right under (newer than) a row, joined or not.
    private var newerOf: [MessageId: MessageId] = [:]
    /// The messages the list does not hold on which a loaded reply's chain of quotes ends,
    /// each with how many loaded replies end there: what the server is asked about. The
    /// number is the ask's signature, it changes when a reply of that thread comes or goes.
    public private(set) var cut: [MessageId: Int] = [:]
    /// The loaded first messages that have loaded replies, each with how many, while the
    /// loaded messages do not reach the chat's newest one: newer replies may lie under them,
    /// so the server is asked about these too. Empty once the list reaches the newest message.
    public private(set) var below: [MessageId: Int] = [:]
    /// The server's count of a thread's replies, by the thread's first message.
    private var toldCount: [MessageId: Int] = [:]

    public init() {}

    /// - Parameters:
    ///   - messages: the conversation's loaded messages, newest first (as the list holds them).
    ///   - told: what the server said of threads that start above the loaded messages, by the
    ///     message that was asked about (a key of an earlier index's `cut` or `below`).
    ///   - reachesNewest: false while the loaded messages end above the chat's newest one (the
    ///     chat stands at a first unread message further up, or around a message jumped to).
    ///   - fetched: the replies the server listed for a thread, by the thread's first message
    ///     (what `rootId(of:)` answers for its replies).
    public init(
        messages: [ChatMessage],
        told: [MessageId: ChatReplyThread] = [:],
        reachesNewest: Bool = true,
        fetched: [MessageId: Fetched] = [:]
    ) {
        var quotedIdOf = [MessageId: MessageId]()
        for message in messages {
            loaded[message.id] = message
            // A deleted reply still joins its neighbours: the chain runs through it, it is
            // only left out of the thread's replies below.
            if message.type != .system, let quotedId = message.quotedMessage?.id {
                quotedIdOf[message.id] = quotedId
            }
        }
        var taskOf = [MessageId: String]()
        var older: ChatMessage?
        for message in messages.reversed() {
            if let older {
                newerOf[older.id] = message.id
            }
            defer { older = message }
            if message.type != .system,
               let quoted = message.quotedMessage,
               loaded[quoted.id] == nil,
               previews[quoted.id] == nil {
                previews[quoted.id] = quoted
            }
            guard Self.isReply(message) else { continue }
            // Up the chain of quotes; a chain longer than any real one ends the walk (a loop
            // cannot be built through the app, the cap only keeps a bad payload from hanging).
            var root = message.id
            // What the server said of one message of the chain holds for the whole chain: a
            // message that ended the chain when it was asked about may be loaded by now (a
            // page of older messages came), and the chain then ends on an older one.
            var known = told[root]
            var steps = 0
            while let next = quotedIdOf[root], steps < 64 {
                root = next
                steps += 1
                if known == nil {
                    known = told[root]
                }
            }
            // The chain left the loaded messages: the thread starts there or above. What the
            // server said names the thread's real first message and its count.
            if loaded[root] == nil {
                cut[root, default: 0] += 1
                if let thread = known {
                    root = thread.rootId
                    if loaded[root] == nil, let first = thread.root {
                        previews[root] = first
                    }
                    toldCount[root] = max(toldCount[root] ?? 0, thread.replyCount)
                }
            } else if !reachesNewest {
                // The thread's first message is loaded, the chat's newest ones are not: the
                // server's word on this thread counts the replies under the loaded messages too.
                below[root, default: 0] += 1
                if let thread = told[root] ?? known, thread.rootId == root {
                    toldCount[root] = max(toldCount[root] ?? 0, thread.replyCount)
                }
            }
            rootOf[message.id] = root
            repliesOf[root, default: []].append(message)
            // The task of a checklist this reply is about ("Reply to Item", 2026-11-22): the
            // one its own quote names, and for a reply to a reply the task of the one it answers.
            let task = message.quotedMessage.flatMap { $0.quotedChecklistTask?.id ?? taskOf[$0.id] }
            if let task {
                taskOf[message.id] = task
            }
            // Joined to the row above: the root itself, or an earlier reply of the thread. A
            // reply about one task of a checklist joins only a reply about that same task, and
            // never the list itself: the outline over a run is where its task is named, so a
            // run ends where the task changes.
            if let older {
                let joins = older.id == root
                    ? task == nil
                    : Self.isReply(older) && rootOf[older.id] == root && taskOf[older.id] == task
                if joins {
                    aboveOf[message.id] = older.id
                    belowOf[older.id] = message.id
                }
            }
        }
        for (root, thread) in fetched {
            join(thread, toRoot: root)
        }
    }

    /// Puts the server's replies of one thread among the loaded ones, each at its time. The
    /// rows of the list are not touched: only the thread's replies and whose thread a reply is in.
    private mutating func join(_ thread: Fetched, toRoot root: MessageId) {
        var seen = Set<MessageId>()
        let extra = thread.replies
            .filter { loaded[$0.id] == nil && !$0.isDeleted && $0.type != .system && seen.insert($0.id).inserted }
            .sorted { $0.createdAt < $1.createdAt }
        guard !extra.isEmpty else { return }
        var held = repliesOf[root] ?? []
        if !thread.reachesFirstReply, let oldest = thread.replies.map(\.createdAt).min() {
            // Between a loaded reply older than every reply listed and the listed ones lie
            // replies no page has brought yet.
            held.removeAll { $0.createdAt < oldest }
        }
        for reply in extra {
            rootOf[reply.id] = root
        }
        // Both runs are in the order of time: merged, neither changes its own order.
        var merged = [ChatMessage]()
        merged.reserveCapacity(held.count + extra.count)
        var next = extra.startIndex
        for reply in held {
            while next < extra.endIndex, extra[next].createdAt < reply.createdAt {
                merged.append(extra[next])
                next += 1
            }
            merged.append(reply)
        }
        merged.append(contentsOf: extra[next...])
        repliesOf[root] = merged
    }

    /// A message that draws as a reply: it quotes another one and is still there.
    public static func isReply(_ message: ChatMessage) -> Bool {
        message.quotedMessage != nil && !message.isDeleted && message.type != .system
    }

    /// The root of the thread a message belongs to; its own id when it answers nothing.
    public func rootId(of messageId: MessageId) -> MessageId {
        rootOf[messageId] ?? messageId
    }

    /// A message by id: the loaded one, or the short preview a reply carries of it.
    public func message(_ messageId: MessageId) -> ChatMessage? {
        loaded[messageId] ?? previews[messageId]
    }

    /// The replies of the thread a message roots, oldest first: the loaded ones, and the ones
    /// the server listed for the reply view (`fetched`), which `loaded` does not hold.
    public func replies(toRoot rootId: MessageId) -> [ChatMessage] {
        repliesOf[rootId] ?? []
    }

    /// How many replies lead back to this message; 0 for a message that is itself a reply.
    /// The loaded ones, and for a thread that starts above the loaded messages, or whose newer
    /// replies lie under them, the server's own count once it answered (never fewer than the
    /// thread's replies in hand).
    public func replyCount(of messageId: MessageId) -> Int {
        max(repliesOf[messageId]?.count ?? 0, toldCount[messageId] ?? 0)
    }

    /// The row right above that this reply is joined to: its root, or an earlier reply of its
    /// thread. Nil for a reply that opens a run away from its root.
    public func joinedAbove(_ messageId: MessageId) -> MessageId? {
        aboveOf[messageId]
    }

    /// The reply right under this row that is joined to it.
    public func joinedBelow(_ messageId: MessageId) -> MessageId? {
        belowOf[messageId]
    }

    /// The row right under (newer than) this one.
    public func newer(than messageId: MessageId) -> MessageId? {
        newerOf[messageId]
    }
}
