//
// Copyright © 2024 Stream.io Inc. All rights reserved.
//

import Combine
import StreamChat
import SwiftUI

/// View model for the `ChatChannelView`.
open class ChatChannelViewModel: ObservableObject, MessagesDataSource {
    
    @Injected(\.chatClient) private var chatClient
    @Injected(\.utils) private var utils
    @Injected(\.images) private var images
    
    private var channelDataSource: ChannelDataSource
    private var cancellables = Set<AnyCancellable>()
    private var lastRefreshThreshold = 200
    private let refreshThreshold = 200
    private static let newerMessagesLimit: Int = {
        if #available(iOS 17, *) {
            // On iOS 17 we can maintain the scroll position.
            return 25
        } else {
            return 5
        }
    }()
    
    private var timer: Timer?
    private var currentDate: Date? {
        didSet {
            handleDateChange()
        }
    }

    private var isActive = true
    /// Poppin (2026-12-10): the engine told something while this screen was not the active
    /// one, so it was not shown: `onViewAppear` then shows the engine's messages anew. An
    /// appearance that missed nothing sets nothing. The first one found the messages of the
    /// making set again, and every row was built a second time while the chat slid in.
    private var missedWhileAway = false
    private var readsString = ""
    private var canMarkRead = true
    
    private let messageListDateOverlay: DateFormatter = DateFormatter.messageListDateOverlay
    
    private lazy var messagesDateFormatter = utils.dateFormatter
    private lazy var messageCachingUtils = utils.messageCachingUtils
    
    private var loadingPreviousMessages: Bool = false
    private var loadingMessagesAround: Bool = false
    private var lastMessageRead: String?
    private var disableDateIndicator = false
    private var channelName = ""
    private var onlineIndicatorShown = false
    private var lastReadMessageId: String?
    private let throttler = Throttler(interval: 3, broadcastLatestEvent: true)

    // Poppin (2026-12-05): a chat keeps the viewer's place. The server is told how far they
    // have read while they scroll through unread messages, not only at the newest one
    // (`tellSeenIfNeeded`).
    /// What the server is told next about how far the viewer has read.
    private enum ReadWord: Equatable {
        /// The newest message is in sight: the whole chat is read.
        case whole
        /// The newest message the viewer has been shown, short of the chat's newest one.
        case upTo(MessageId)
    }
    /// The word that waits in the throttler. Leaving the chat sends it at once
    /// (`sendOwedReadNow`).
    private var owedRead: ReadWord?
    /// The last message told as seen, so a row is told once.
    private var lastSeenTold: MessageId?

    // Poppin (2026-12-05): a chat with unread messages opens at the first of them
    // (`beginUnreadOpening`), and the down arrow counts what is still under the screen.
    private enum UnreadOpening {
        /// Nothing to place: the chat had nothing unread, or its first position is taken.
        case none
        /// The first unread message is not known yet: the first page, or the page that holds
        /// it, is on its way.
        case waiting
        /// The list has been told where to go (`unreadOpeningTarget`).
        case placed
    }
    private var unreadOpening = UnreadOpening.none
    private var askedForFirstUnread = false
    private var loadingFirstUnread = false
    private var unreadOpeningDeadlineArmed = false
    /// The chat's own load has answered (`syncChannelController`): from here on, a chat for
    /// which the engine names no first unread message has none among its messages.
    private var firstLoadAnswered = false
    /// The list is on screen, so it can be sent to a row.
    private var listIsUp = false
    /// Rows that show have waited `unreadOpeningLateAfter` without a first position: from here
    /// on the viewer may have scrolled, and a list they moved is not moved under them. Never
    /// set while the rows wait unseen.
    private var unreadOpeningIsLate = false
    /// The height of the row the chat opens at, once the list has laid it out (0 before): with
    /// it the list places the row to the point (`MessageListView.openAtUnread`).
    public private(set) var unreadOpeningRowHeight: CGFloat = 0
    private var unreadOpeningRowStands = false
    /// How far the row's top stood from its place when it last told (`unreadOpeningRowMeasured`),
    /// and how near counts as there: far less than a row, more than the list's rounding.
    private var unreadOpeningRowOff: CGFloat = .greatestFiniteMagnitude
    private static let unreadOpeningStandsWithin: CGFloat = 8
    /// Poppin (2026-12-13): how far under the list's top edge the row's place is, as the row
    /// last told it with its height (`MessageListView.unreadOpeningRowPlace`): the room of
    /// what does not open the row, where the end of what the viewer has read shows.
    public private(set) var unreadOpeningRowPeek: CGFloat = 0
    /// Where the row's lower edge stood when it last told, in the list's own space.
    private var unreadOpeningRowFoot: CGFloat = 0
    /// The row a chat has opened at, kept once the opening has ended until the viewer takes
    /// the list (a finger on it, a jump to another message, the keyboard), with the lower
    /// edge it stands on
    /// (`followUnreadOpeningRow`). The list reads it: that row goes on telling its place.
    public private(set) var unreadOpeningRestRow: MessageId?
    private var unreadOpeningRestFoot: CGFloat = 0
    /// How far the row's lower edge may lie from where it stood and still count as there:
    /// the list's rounding, far less than any scroll.
    private static let unreadOpeningRestsWithin: CGFloat = 2
    /// How often that row has told its place since the opening ended, and whether a look at
    /// where it comes to rest is due (`takeListBackOnceRowRests`). A row that has told
    /// nothing for `unreadOpeningRestsAfter` rests: on its way through a joining page's
    /// animated change a row stood still for 0.32 seconds at most (walks of 2026-12-13).
    private var unreadOpeningRestTold = 0
    private var unreadOpeningRestWatched = false
    private static let unreadOpeningRestsAfter: TimeInterval = 0.5
    /// How many times the list has been taken to the row again after the opening had ended
    /// (`followUnreadOpeningRow`): a limit armed in an earlier round ends nothing.
    private var unreadOpeningRound = 0
    /// From this many unread messages on, the rows wait unseen for their first position: that
    /// many seldom fit on one screen, so the list would show its newest messages and jump.
    private static let unreadOpeningHidesRowsFrom = 8
    /// How long rows that show (fewer unread messages than that) wait for the page that names
    /// the first unread message before the list counts as the viewer's (`unreadOpeningIsLate`).
    private static let unreadOpeningLateAfter: TimeInterval = 1.2
    /// The longest a chat on screen looks for its first position, and the longest its list is
    /// given to stand there once it has been told the row (`armUnreadOpeningLimit`): a second
    /// with rows that show, longer with rows that wait unseen, where nothing can be seen
    /// jumping and a far row takes the list several passes.
    private static let unreadOpeningWaitLimit: TimeInterval = 4
    private static let unreadOpeningPlaceLimit: TimeInterval = 1
    private static let unreadOpeningHeldPlaceLimit: TimeInterval = 3
    /// How long rows whose place is known at once wait unseen before the loading view comes
    /// over them (`showLoadingOverHeldRows`): the list usually stands before that.
    private static let unreadOpeningLoadingDelay: TimeInterval = 0.6
    /// The rows the list holds on screen now, and the newest message it has shown since the
    /// chat opened: the count on the down arrow is what stands under that message.
    private var rowsOnScreen = Set<MessageId>()
    /// How many rows of a message tell that they are in sight (`handleMessageVisibility`).
    private var rowSightings = [MessageId: Int]()
    private var newestShown: ChatMessage?
    /// The number on the down arrow (`UnreadArrowCount`).
    public let unreadArrowCount = UnreadArrowCount()
    /// True while the list's rows are laid out unseen, waiting for the chat's first position.
    @Published public private(set) var unreadOpeningHoldsRows = false
    /// True while the loading view stands over the rows that wait unseen
    /// (`showLoadingOverHeldRows`).
    @Published public private(set) var unreadOpeningShowsLoading = false
    /// The loading view has stood in the list's place in this opening (`awaitsFirstMessages`).
    private var loadingViewStood = false
    /// The first unread message the list goes to as the chat opens, without animation.
    @Published public private(set) var unreadOpeningTarget: MessageId?
    
    public var channelController: ChatChannelController
    public var messageController: ChatMessageController?
    
    @Published public var scrolledId: String? {
        didSet {
            // Poppin: the list is sent to this row, so the scroll view follows no row of its
            // own from here on (`HeldRow.namedByList`).
            if scrolledId != nil {
                heldRow.namedByList = false
                // Poppin (2026-12-13): a jump takes the list from the row a chat opened at.
                unreadOpeningRestRow = nil
            }
        }
    }
    @Published public var listId = UUID().uuidString
    @Published public var initialTheme: Appearance? = nil
    @Published public var onPinAction: (MessageActionInfo) -> () = { _ in }

    @Published public var showScrollToLatestButton = false {
        didSet {
            // Poppin: the list is back at the newest message (the arrow leaves).
            if oldValue, !showScrollToLatestButton {
                reachedNewestMessage()
            }
        }
    }

    /// Poppin (2026-12-05, a chat opens at its first unread message at any depth): false while
    /// the loaded messages do not reach the chat's newest one. The chat then stands open
    /// further up, at a first unread message deep in a long chat or around a message that was
    /// jumped to: the list's newest row is NOT the chat's newest message, the arrow stays up
    /// wherever the list rests, a message that arrives does not join the list, and newer
    /// messages are read page by page as the viewer comes down (`checkForNewerMessages`).
    /// `showScrollToLatestButton` keeps its one meaning: the list is scrolled away from its
    /// own newest row.
    @Published public private(set) var loadedReachesNewest = true

    /// The viewer is at the chat's newest message: the list rests on its newest row, and that
    /// row is the chat's newest message.
    private var atNewestMessage: Bool {
        !showScrollToLatestButton && loadedReachesNewest
    }

    /// The arrow was tapped (or a message sent) while the loaded messages stood further up:
    /// the chat's newest page takes their place as one change, with no animation of each row.
    /// The arrow shows the wait (`UnreadArrowCount.waits`).
    private var goingToNewestPage = false {
        didSet {
            if unreadArrowCount.waits != goingToNewestPage {
                unreadArrowCount.waits = goingToNewestPage
            }
        }
    }

    /// Counts the asks for the chat's newest page: only the last one ends the arrow's wait.
    private var newestPageAsks = 0

    /// How long the arrow waits for the chat's newest page before it takes a tap again.
    private static let newestPageWait: TimeInterval = 5

    /// Follows the engine's word on where the loaded messages end. Asked after every change
    /// of the messages and after every page: the last page may lift the edge and bring no row.
    private func refreshReach() {
        let reaches = isMessageThread || channelController.reachesNewestMessage
        if loadedReachesNewest != reaches {
            loadedReachesNewest = reaches
        }
        refreshPlaceKeeping()
    }

    /// The row the scroll view says stands at its bottom edge, written by the scroll view
    /// itself while `keepsPlaceWhilePaging` (`WatchedScrollPosition` binds the list's
    /// position to `id`). It is no published value of this view model on purpose: it changes
    /// with every row that passes the edge, and only that modifier is drawn again by it.
    ///
    /// Poppin (2026-12-09): it is an object SwiftUI can watch, and has to be. The scroll view
    /// keeps a copy of the row it is bound to and acts on the copy: the list is sent to a
    /// copy that is not the scroll view's own row, and it is put back at the copy when rows
    /// join or a row in sight grows. Until now the position was bound through two closures
    /// over a plain value, made anew at every pass of the list's body. SwiftUI sees no change
    /// through such a binding and reads it only when it is handed a new one, so the copy was
    /// as old as the last pass. A pass made inside the scroll's own frame (a row comes into
    /// sight and asks for the next page, which publishes `loadingNextMessages`) read the row
    /// of the frame before, and a hard flick ended there, some two rows before the row that
    /// asks: 13 of 14 flicks on a logged walk (iOS 26.4). ONE such binding kept for good is
    /// never read again: no flick was cut, and each page that joined sent the list back to
    /// the row read last, 41 lines (3 of 3 joins). Watched, the copy is the scroll view's
    /// own row: 0 of 28 flicks cut, 40 lines a flick against 17, and the row in sight
    /// stayed at 71 of 71 joins (the same walk). The scroll position lab shows all three in
    /// half a minute with no chat (`scripts/ui-proof/scroll-position-lab` in the Poppin
    /// folder): run it before any change to this binding. iOS 17 is bound this way too
    /// since 2026-12-12. Until then it kept the binding made at each pass: watched, a round
    /// of hard flicks ran into the end of the loaded rows and stood there (25 lines, 14 of
    /// 14 rounds on iOS 17.5), as long as the next page was asked for only 12 rows ahead
    /// (`newerMessagesLead` says what that waited for).
    public final class HeldRow: ObservableObject {
        @Published public var id: String?
        /// Poppin (2026-12-07): the scroll view has named the row itself since the list was
        /// last sent somewhere (a jump to a message, the opening at the first unread one):
        /// the viewer moved the list. Only then does the scroll view keep that row in place
        /// when rows join (`checkForNewerMessages`).
        public var namedByList = false
        /// Poppin (2026-12-12), iOS 17 only: the point of the list's height at which the
        /// row that is named next stands, so that the scroll view puts it there and
        /// nowhere else (`holdPlaceByHand`). Nil at all other times: the list's own anchor.
        @Published public var sendAnchor: UnitPoint?
    }

    public let heldRow = HeldRow()

    /// This view model is writing `heldRow.id` itself: the word is its own, not the scroll
    /// view's (`listNamedHeldRow`).
    private var namesHeldRow = false

    /// This view model's own word on the row the list holds, where the scroll view's own is
    /// no row to hold (`holdRowInSight`, `checkForNewerMessages`): the list is sent to it.
    /// No row once the place is no longer kept.
    private func nameHeldRow(_ id: String?) {
        namesHeldRow = true
        heldRow.id = id
        namesHeldRow = false
    }

    /// Poppin (2026-12-07): the scroll view's own word on the row at its bottom edge, told
    /// by `heldRow` as it is written (`init`). It comes when the viewer moves the list, never
    /// when the list is sent somewhere. From the first word on, pages of newer messages may
    /// be asked for (`checkForNewerMessages`), and a row near the end that came into sight
    /// before it asks now: it does not appear a second time.
    private func listNamedHeldRow(_ id: String?) {
        guard id != nil, !heldRow.namedByList else { return }
        heldRow.namedByList = true
        DispatchQueue.main.async { [weak self] in
            self?.checkForNewerMessagesAtRest()
        }
    }

    /// Poppin (2026-12-29): the viewer's own message that rides in with the conversation right now
    /// (`ArrivalRide`). Its row reads this once, as it is put into the list. Not published: it is
    /// set in the same pass that shows the message.
    public private(set) var arrivingRowId: MessageId?
    /// A pass with no motion came while that row was on its way and waits for the ride's end.
    private var rideHeldAPass = false

    /// Tells whether the message list is being moved: a finger is on it, or it still runs on
    /// after one (`ScrollMotionProbe` finds the scroll view that draws the list). Nil until
    /// that scroll view was found: rows then join at once.
    public final class ListMotion {
        public var isMoving: (() -> Bool)?
        /// Poppin (2026-12-12): iOS 17 only, nil from iOS 18 on (`holdPlaceByHand`). Where
        /// the list's area lies in the scroll view's own space, and a move of the scroll
        /// view's offset by so many points.
        public var area: (() -> ClosedRange<CGFloat>?)?
        public var shift: ((CGFloat) -> Void)?
    }

    public let listMotion = ListMotion()

    /// A page of newer messages is asked for and has not come back yet.
    private var newerPageInFlight = false

    /// Rows have come while the list was being moved: they wait until it rests
    /// (`holdsRowsBack`).
    private var newerRowsWait = false

    /// The newest message shown when the last page of newer messages was asked for. The next
    /// page is asked for by itself only when that one has brought a newer row: a page that
    /// failed is asked for again by the next row that comes into sight, never in a loop.
    private var newestBeforeNewerPage: MessageId?

    /// Counts the settlings of newer pages: only the last one asked for acts.
    private var newerSettling = 0

    /// How long the screen waits before it asks again for a page of newer messages that
    /// brought none (`checkForNewerMessagesAtRest`).
    private var newerPageRetryPause: TimeInterval = 0

    /// How many rows before the end of the loaded messages the next page is asked for
    /// (2026-12-06, load ahead like Telegram, whose phone stores the next 100 messages before
    /// its list needs them). Rows only join a list that rests (`holdsRowsBack`), so a flick
    /// runs through what was loaded when it began: asked 80 rows ahead, with each page that
    /// joins asking for the next while fewer than 80 are ahead, a list that rests has 80 to
    /// 105 rows under the screen. Until then it was 12 rows ahead, and a hard flick stood at
    /// the end of the loaded rows every 25 messages until the next page had joined. The page
    /// stays at 25 rows: on logged walks a page of 100 that joined lost the list's place
    /// (after a jump on iOS 26.4, and 100 messages ahead on iOS 17.5). iOS 17 asks 80 rows
    /// ahead too since 2026-12-12. Until then it asked 12 rows ahead: a page that joined far
    /// under the screen pushed the list 25 messages ahead there (3 of 9 rounds of hard
    /// flicks, 2026-12-07). The distance was not the cause: the scroll view of iOS 17 holds
    /// no row under such a join in this list, and the list is held by hand there now
    /// (`holdPlaceByHand`).
    private static let newerMessagesLead = 80

    /// While the list goes to a message that was jumped to (`scrolledId` is set for the two
    /// seconds of its scroll and highlight) only a row this near the end asks, as it was
    /// before the load ahead: a page that joined under that scroll could move where it lands.
    private static let newerMessagesLeadWhileJumping = 12

    /// The list keeps its place while pages of newer messages join under it: all the while
    /// the loaded messages end under the chat's newest one, and until the last page has
    /// settled, the scroll view follows the row at its bottom edge by itself and holds that
    /// row where it stands when rows join under it. It holds a list that rests, and no
    /// other: rows that join while the list is moved throw it ahead, so they wait
    /// (`holdsRowsBack`). Until 2026-12-05 the position was bound for the half second of a
    /// load only, and sent to the row that had asked for the page, some seven rows under the
    /// screen, with a snap to whole screens while it loaded. Not while a chat still takes
    /// its first position: that is `MessageListView.openAtUnread`'s.
    @Published public private(set) var keepsPlaceWhilePaging = false

    private func refreshPlaceKeeping() {
        let keeps = (!loadedReachesNewest || loadingNextMessages) && unreadOpening == .none
        guard keepsPlaceWhilePaging != keeps else { return }
        keepsPlaceWhilePaging = keeps
        heldRow.namedByList = false
        if !keeps, heldRow.id != nil {
            nameHeldRow(nil)
        }
    }
    /// Set when the initial channel load failed with nothing to render - drives the error/Retry
    /// state (copy per case) instead of an infinite loading view. Stays nil when the app's
    /// `Utils.channelLoadFailureHandler` took the failure over (toast + pop).
    @Published public var channelLoadFailure: ChannelLoadFailure?
    /// Source-compat spelling of `channelLoadFailure != nil`.
    public var channelLoadFailed: Bool { channelLoadFailure != nil }
    /// Poppin (2026-12-08): the chat is known, the phone holds no loaded messages of it
    /// (none, or only stray ones: `ChatChannelController.holdsLoadedLines`) and the chat's
    /// first load has not answered. The list's place then shows the loading view, never an
    /// empty room or one stray message alone (`ChatChannelView.conversationArea`).
    @Published public private(set) var awaitsFirstMessages = false
    /// Set once the app's handler owned a failure, so a second completion for the same failed
    /// load (a refresh racing the pop) cannot re-toast or re-pop. Reset by Retry.
    private var loadFailureHandled = false
    /// The engine retired the channel while another screen covered this one; offered to the
    /// app on the next appearance, so the pop lands on THIS chat and never on whatever is on top.
    private var retiredWhileInactive = false

    @Published public var currentDateString: String?
    @Published public var messages = LazyCachedMapCollection<ChatMessage>() {
        didSet {
            arrangeMessages()
          self.objectWillChange.send()
        }
    }

    /// Poppin: what the screen draws beside the messages themselves: the reply threads, the
    /// runs and the date lines. Worked out on every change of `messages`, and once in `init`,
    /// where no observer can be counted on (2026-12-08: the engine hands a chat the phone
    /// holds to its controller at the controller's making, so `messages` is full from this
    /// view model's making on and the chat's first frame is drawn from it).
    private func arrangeMessages() {
        // Rebuilt before the grouping, which reads which rows are replies.
        replyThreads = utils.messageListConfig.replyThreadEnabled
            ? ReplyThreads(
                messages: Array(messages),
                told: toldReplyThreads,
                reachesNewest: isMessageThread || channelController.reachesNewestMessage,
                fetched: fetchedReplyThreads.mapValues {
                    ReplyThreads.Fetched(replies: $0.replies, reachesFirstReply: !$0.hasMore)
                }
            )
            : ReplyThreads()
        if utils.messageListConfig.groupMessages {
            groupMessages()
        }
        setupDateMessages()
        if awaitsFirstMessages, channelController.holdsLoadedLines {
            awaitsFirstMessages = false
            loadingViewLeftListPlace()
        }
        askAboutCutReplyThreads()
        readOpenThreadsFirstPage()
    }

    /// Poppin: the reply threads among the loaded messages (`MessageListConfig.replyThreadEnabled`).
    /// Not published on its own: it changes with `messages`, whose observer announces both, and
    /// when the server answers about a thread (`askAboutCutReplyThreads` announces that itself).
    public private(set) var replyThreads = ReplyThreads()

    /// Poppin: what the server said of reply threads that start above the loaded messages, or
    /// whose newer replies lie under them, by the message that was asked about.
    private var toldReplyThreads: [MessageId: ChatReplyThread] = [:]
    /// The messages asked about, each with how many loaded replies led to it at the ask
    /// (`ReplyThreads.cut`). A message is asked about again only when that number changes,
    /// so a failed ask is not repeated.
    private var askedReplyThreads: [MessageId: Int] = [:]
    /// The loaded first messages asked about while the chat stood open further up, each with
    /// how many loaded replies it had at the ask (`ReplyThreads.below`). Forgotten once the
    /// list reaches the chat's newest message, so a later jump asks afresh.
    private var askedBelowReplyThreads: [MessageId: Int] = [:]
    /// The server reads this many messages of one request.
    private static let replyThreadsPerAsk = 10

    /// Poppin: a thread that starts above the loaded messages shows its real first message and
    /// its exact "N Replies" (Jackie, 2026-12-04: "it show the orgiinal and how many
    /// underneanth"; the exact count is his tick of 2026-12-31). The index knows such a thread
    /// by a reply whose chain of quotes leaves the loaded messages. The server is asked once
    /// per such message, in ONE request for all of them, and again only when a reply of that
    /// thread comes or goes. A chat with no such reply, which is nearly every chat, asks
    /// nothing. Until the answer a row shows what it showed before: the message its reply
    /// quotes and the loaded count. A server from before the read answers 404 and the rows
    /// stay that way.
    ///
    /// A chat that stands open further up (his tick of 2027-01-01, "Exact count after a jump"):
    /// while the loaded messages do not reach the chat's newest one, a loaded first message
    /// with loaded replies is asked about in the same request, because newer replies may lie
    /// under the loaded messages. It is asked again when a page changes its loaded replies.
    private func askAboutCutReplyThreads() {
        guard utils.messageListConfig.replyThreadEnabled, !isMessageThread else { return }
        let below = replyThreads.below
        if channelController.reachesNewestMessage, !askedBelowReplyThreads.isEmpty {
            askedBelowReplyThreads.removeAll()
        }
        let cut = replyThreads.cut.filter { askedReplyThreads[$0.key] != $0.value }
        let under = below.filter { askedBelowReplyThreads[$0.key] != $0.value }
        // A thread that starts above comes first: its row names another message until the answer.
        let asking = Array((cut.keys.sorted() + under.keys.sorted()).prefix(Self.replyThreadsPerAsk))
        guard !asking.isEmpty else { return }
        for id in asking {
            if let count = cut[id] {
                askedReplyThreads[id] = count
            } else {
                askedBelowReplyThreads[id] = under[id]
            }
        }
        channelController.loadReplyThreads(of: asking) { [weak self] result in
            guard let self, case let .success(threads) = result, !threads.isEmpty else { return }
            threads.forEach { self.toldReplyThreads[$0.messageId] = $0 }
            // The index, and the runs that read it: two replies whose chains ended on two
            // messages of one thread are one thread now. Announced here, `messages` did not change.
            self.objectWillChange.send()
            self.arrangeMessages()
        }
    }

    /// Poppin: what the reply view has read of one thread's replies from the server.
    private struct FetchedReplies {
        /// The server's replies, newest first, as its pages came.
        var replies: [ChatMessage] = []
        /// Older replies are left on the server.
        var hasMore = true
        var isLoading = false
        /// A page failed: why. Not asked again until the reply view says so
        /// (`retryOlderReplies`) or opens anew.
        var failure: Error?
        /// The server has no such read (one from before it answers 404): nothing is said
        /// and nothing is asked again.
        var serverLacksRead = false
        /// Which open of the reply view this belongs to: an answer for an earlier one is dropped.
        let opening: Int
    }

    /// Poppin: the replies read from the server for the thread the reply view shows, by the
    /// thread's first message. Dropped when the reply view closes, so every open reads afresh.
    private var fetchedReplyThreads: [MessageId: FetchedReplies] = [:]
    /// Counts the reply view's opens (`FetchedReplies.opening`).
    private var replyViewOpenings = 0
    /// One page of a thread's replies: about a page of the chat.
    private static let replyThreadRepliesPerPage = 30

    /// Poppin: the reply view lists a thread whole (Jackie's tick of 2027-01-01, "Whole thread
    /// in reply view"). True while replies of the thread `rootId` starts are left to read: the
    /// server counts more than the list holds and nothing was read yet, or the last page said
    /// that older ones lie under it. False after a failed page
    /// (`replyThreadOlderRepliesFailure` says why), and for a server from before the read
    /// (its 404 fails the first page): the thread then lists what the phone holds.
    public func replyThreadHasOlderReplies(_ rootId: MessageId) -> Bool {
        guard utils.messageListConfig.replyThreadEnabled, !isMessageThread else { return false }
        if let fetched = fetchedReplyThreads[rootId] {
            return fetched.hasMore && fetched.failure == nil && !fetched.serverLacksRead
        }
        return replyThreads.replyCount(of: rootId) > replyThreads.replies(toRoot: rootId).count
    }

    /// Poppin: reads the next page of the replies of the thread `rootId` starts that the list
    /// does not hold, 30 at most, and puts them into `replyThreads` (`ReplyThreads.Fetched`).
    /// One page at a time: a call while a page is out, or with nothing left to read, does
    /// nothing. The first page is read when the reply view opens on such a thread
    /// (`readOpenThreadsFirstPage`); the reply view asks for the next one each time its top
    /// comes into sight.
    ///
    /// Where the first page starts: while the list reaches the chat's newest message every
    /// reply newer than its oldest loaded one is loaded, so the page starts under that one. A
    /// list that stands further up may miss newer replies too, and reads from the thread's
    /// newest reply. Every next page starts under the oldest reply read so far.
    public func loadOlderReplies(ofThread rootId: MessageId) {
        guard replyThreadHasOlderReplies(rootId) else { return }
        var fetched = fetchedReplyThreads[rootId] ?? FetchedReplies(opening: replyViewOpenings)
        guard !fetched.isLoading else { return }
        let cursor: MessageId?
        if let oldestRead = fetched.replies.last {
            cursor = oldestRead.id
        } else if channelController.reachesNewestMessage {
            // A reply that waits to be sent has no line number yet.
            cursor = replyThreads.replies(toRoot: rootId).first { $0.localState == nil }?.id
        } else {
            cursor = nil
        }
        fetched.isLoading = true
        fetchedReplyThreads[rootId] = fetched
        let opening = fetched.opening
        channelController.loadReplyThreadReplies(
            ofRoot: rootId,
            olderThan: cursor,
            limit: Self.replyThreadRepliesPerPage
        ) { [weak self] result in
            // The reply view closed meanwhile: what it read is gone, and so is this answer.
            guard let self, var fetched = self.fetchedReplyThreads[rootId], fetched.opening == opening else { return }
            fetched.isLoading = false
            switch result {
            case let .success(page):
                let read = Set(fetched.replies.map(\.id))
                fetched.replies += page.replies.filter { !read.contains($0.id) }
                fetched.hasMore = page.hasMore && !page.replies.isEmpty
            case let .failure(error):
                if error.chatRejection?.status == 404 {
                    fetched.serverLacksRead = true
                } else {
                    fetched.failure = error
                }
            }
            self.fetchedReplyThreads[rootId] = fetched
            // The index holds the thread's replies. Announced here, `messages` did not change.
            self.objectWillChange.send()
            self.arrangeMessages()
        }
    }

    /// Poppin: why the last page of older replies of the thread `rootId` starts could not be
    /// read (Jackie's tick of 2027-01-02, "A failed read says why"); nil while none failed. A
    /// server from before the read is no failure: nothing is said there.
    public func replyThreadOlderRepliesFailure(_ rootId: MessageId) -> Error? {
        fetchedReplyThreads[rootId]?.failure
    }

    /// Poppin: reads the page of older replies that failed again.
    public func retryOlderReplies(ofThread rootId: MessageId) {
        guard var fetched = fetchedReplyThreads[rootId], fetched.failure != nil, !fetched.isLoading else { return }
        fetched.failure = nil
        fetchedReplyThreads[rootId] = fetched
        loadOlderReplies(ofThread: rootId)
        // The line that said why gives way to the loading bubbles. `messages` did not change.
        objectWillChange.send()
    }

    /// The open's own page: the reply view stands on a thread the list holds only a part of
    /// and nothing was read of it yet. Asked when the reply view opens and whenever the index
    /// is rebuilt, because the server's count of a thread can come after the view opened.
    private func readOpenThreadsFirstPage() {
        guard let target = quotedMessage else { return }
        let rootId = replyThreads.rootId(of: target.id)
        guard fetchedReplyThreads[rootId] == nil else { return }
        loadOlderReplies(ofThread: rootId)
    }

    /// The reply view closed: the replies read for it are dropped, and the index with them.
    private func forgetFetchedReplies() {
        replyViewOpenings += 1
        guard !fetchedReplyThreads.isEmpty else { return }
        fetchedReplyThreads.removeAll()
        arrangeMessages()
    }

    @Published public var redirectingUserId: String?
    @Published public var messagesGroupingInfo = [String: [String]]()
    @Published public var currentSnapshot: UIImage? {
        didSet {
            withAnimation {
                reactionsShown = currentSnapshot != nil
                    && utils.messageListConfig.messagePopoverEnabled
                    && channel?.isFrozen == false
            }
        }
    }

    @Published public var reactionsShown = false {
        didSet {
            // When reactions are shown, the navigation bar is hidden.
            // Check the header type and trigger an update.
            checkHeaderType()
        }
    }

    @Published public var quotedMessage: ChatMessage? {
        didSet {
            if oldValue != nil && quotedMessage == nil {
                disableDateIndicator = true
                // Poppin: the reply view closed. What it read of a thread from the server goes.
                forgetFetchedReplies()
            }
            // Poppin: a reply and an edit never run together. Every way into a reply (the
            // menu, a swipe, a tap on an original or on "1 Reply") ends an edit in progress,
            // so the send cannot be taken for the edit.
            if utils.messageListConfig.replyThreadEnabled, quotedMessage != nil, editedMessage != nil {
                editedMessage = nil
            }
            if quotedMessage != nil {
                readOpenThreadsFirstPage()
            }
        }
    }

    @Published public var editedMessage: ChatMessage?
    @Published public var channelHeaderType: ChannelHeaderType = .regular
    @Published public var threadMessage: ChatMessage?
    @Published public var threadMessageShown = false {
        didSet {
            if threadMessageShown == false {
                threadMessage = nil
            }
            utils.messageCachingUtils.messageThreadShown = threadMessageShown
        }
    }

    @Published public var shouldShowTypingIndicator = false
    /// Poppin: the list no longer reads this since 2026-12-05 (it holds its place by
    /// `heldRow`). Kept for the callers that hand it to `MessageListView`.
    @Published public var scrollPosition: String?
    @Published public private(set) var loadingNextMessages: Bool = false
    @Published public var firstUnreadMessageId: String? {
        didSet {
            if oldValue != nil && firstUnreadMessageId == nil && (channel?.unreadCount.messages ?? 0) > 0 {
                channelController.markRead()
            }
        }
    }
    @Published var messageWithDates: [String: Date] = [:]
    
    public var channel: ChatChannel? {
        channelController.channel
    }
    
    public var isMessageThread: Bool {
        messageController != nil
    }
            
    public init(
        channelController: ChatChannelController,
        messageController: ChatMessageController? = nil,
        scrollToMessage: ChatMessage? = nil
    ) {
        self.channelController = channelController
        if let messageController = messageController {
            self.messageController = messageController
            messageController.synchronize()
            channelDataSource = MessageThreadDataSource(
                channelController: channelController,
                messageController: messageController
            )
        } else {
            channelDataSource = ChatChannelDataSource(controller: channelController)
        }
        channelDataSource.delegate = self
        messages = channelDataSource.messages
        
        self.initialTheme = InjectedValues[\.streamChat].appearance.customized
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            if let scrollToMessage, let parentMessageId = scrollToMessage.parentMessageId, messageController == nil {
                let message = channelController.dataStore.message(id: parentMessageId)
                self?.threadMessage = message
                self?.threadMessageShown = true
                self?.messageCachingUtils.jumpToReplyId = scrollToMessage.messageId
            } else if messageController != nil, let jumpToReplyId = self?.messageCachingUtils.jumpToReplyId {
                self?.scrolledId = jumpToReplyId
                self?.messageCachingUtils.jumpToReplyId = nil
            } else if messageController == nil, self?.scrolledId != scrollToMessage?.messageId {
                // Only a change is published: with no message to open at, this set nil over
                // nil and the whole screen was drawn again half a second into every open.
                self?.scrolledId = scrollToMessage?.messageId
            }
        }

        // Poppin (2026-12-09): the scroll view's own word on the row it holds (`HeldRow`).
        heldRow.$id
            .dropFirst()
            .sink { [weak self] id in
                guard let self, !self.namesHeldRow else { return }
                self.listNamedHeldRow(id)
            }
            .store(in: &cancellables)

        // Poppin: a bubble starts a reply that points at a part of itself (a checklist's task,
        // 2026-11-22). The conversation whose channel the message is in takes it, never the
        // library's own thread screen.
        if messageController == nil {
            NotificationCenter.default.publisher(for: .chatReplyRequested)
                .compactMap { $0.object as? ChatMessage }
                .receive(on: DispatchQueue.main)
                .sink { [weak self] quoted in
                    guard let self, quoted.cid == self.channelController.cid else { return }
                    self.quotedMessage = quoted
                }
                .store(in: &cancellables)

            // Poppin (2026-12-25): the app folded rows away or brought them back with no change
            // of the channel's messages (`ChatRowFolds`).
            NotificationCenter.default.publisher(for: .chatRowFoldsChanged)
                .compactMap { $0.object as? String }
                .receive(on: DispatchQueue.main)
                .sink { [weak self] id in
                    guard let self, id.lowercased() == self.channelController.cid.id.lowercased() else { return }
                    self.showRowsAgain()
                }
                .store(in: &cancellables)
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(didReceiveMemoryWarning),
            name: UIApplication.didReceiveMemoryWarningNotification,
            object: nil
        )
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationWillEnterForeground),
            name: UIApplication.willEnterForegroundNotification,
            object: nil
        )

        // Poppin: going to the home screen is leaving the chat (`sendOwedReadNow`).
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationDidEnterBackground),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )
        
        if messageController == nil {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(selectedMessageThread(notification:)),
                name: NSNotification.Name(MessageRepliesConstants.selectedMessageThread),
                object: nil
            )
        }
                
        channelName = channel?.name ?? ""
        checkHeaderType()
        // Poppin (2026-12-10): this view model has drawn the chat and its messages from the
        // controller, so the engine does not tell them again one turn later (`heldIsDrawn`).
        // That telling set the same messages a second time and sent the list to its newest
        // row while the chat slid in. What it did besides is done here, before the first frame.
        if messageController == nil {
            channelController.heldIsDrawn()
            readsString = channel?.readsString(without: chatClient.currentUserId) ?? ""
            checkTypingIndicator()
            checkOnlineIndicator(atMaking: true)
            refreshMessageListIfNeeded()
        }
        arrangeMessages()
        beginUnreadOpening(opensAtMessage: scrollToMessage != nil)

        // Runs at the END of init (an escaping completion can't capture self any earlier). The
        // engine single-flights concurrent creates, so this plus the view's onAppear synchronize
        // still produce exactly one create POST.
        if InjectedValues[\.utils].shouldSyncChannelControllerOnAppear(channelController)
            && messageController == nil {
            syncChannelController()
        }
    }

    /// Retries the channel load after a failure surfaced via `channelLoadFailure`.
    public func retryChannelLoad() {
        channelLoadFailure = nil
        loadFailureHandled = false
        syncChannelController()
    }

    /// Loads the channel, flagging failure only when there is nothing to show - a failed
    /// refresh of an already-loaded channel must not blank the conversation. Before this,
    /// synchronize errors were swallowed and every failed load was a permanent loading view;
    /// since 2026-09-06 the failure is classified (`ChannelLoadFailure`) and offered to the app
    /// first, so a cooldown on a fresh DM can toast + pop instead of painting a generic error.
    private func syncChannelController() {
        // Placeholder controllers (empty channel id) can never load - the app's embed views mint
        // them purely to satisfy the environment. Skip the guaranteed-400 round trip.
        guard !channelController.cid.id.isEmpty else { return }
        // Only the chat's first load: a later one (a retry that answered, a reload) never
        // puts the loading view back over the chat.
        awaitsFirstMessages = !firstLoadAnswered && !channelController.holdsLoadedLines
        if awaitsFirstMessages {
            loadingViewStood = true
        }
        channelController.synchronize { [weak self] error in
            guard let self else { return }
            // The first load has answered: the wait is over whatever it brought. The engine
            // has told the load's messages before it answers here.
            if self.awaitsFirstMessages {
                self.awaitsFirstMessages = false
                self.loadingViewLeftListPlace()
            }
            // Poppin: the chat's first page has answered. A chat that still looks for its first
            // unread message has it now, or opens as a read chat does (`placeUnreadOpening`).
            self.firstLoadAnswered = true
            self.placeUnreadOpening()
            guard let error, self.channelController.channel == nil else {
                if self.channelLoadFailure != nil {
                    self.channelLoadFailure = nil
                }
                return
            }
            let failure = ChannelLoadFailure.classify(error)
            log.error("channel load failed (cid: \(self.channelController.cid), failure: \(failure)): \(error)")
            if !self.loadFailureHandled,
               self.utils.channelLoadFailureHandler(self.channelController, failure) {
                // The app owns it (toast + pop): keep the loading view up while the pop lands.
                self.loadFailureHandled = true
                self.channelLoadFailure = nil
                return
            }
            self.channelLoadFailure = failure
        }
    }


    /// Conversation-break gap, matching Apple Messages: a time header sits above a message
    /// whenever its older neighbour is at least this far back (or on another calendar day).
    public static let conversationBreakInterval: TimeInterval = 3600

    /// Stamps the messages that carry a time header (`messageWithDates`). The list is
    /// newest-first, so `messages[i + 1]` is the OLDER neighbour. Rebuilt from scratch on every
    /// run (called from `messages.didSet`, so older pages and live frames recompute): the old
    /// add-only loop let a header linger once its real older neighbour paged in, and its
    /// `i >= count - 2` guard skipped the two OLDEST messages, so the first message of every
    /// conversation — and a whole 1–2 message chat — never got a date at all (Jackie 09-05).
    func setupDateMessages() {
        var stamped = [String: Date]()
        let calendar = Calendar.current
        let count = messages.count
        for i in 0..<count {
            let message = messages[i]
            let olderIndex = i + 1
            guard olderIndex < count else {
                // Oldest loaded message: always headed, like the first message in Messages.
                stamped[message.id] = message.createdAt
                break
            }
            let older = messages[olderIndex]
            let gap = message.createdAt.timeIntervalSince(older.createdAt)
            if gap >= Self.conversationBreakInterval
                || !calendar.isDate(message.createdAt, inSameDayAs: older.createdAt) {
                stamped[message.id] = message.createdAt
            }
        }
        messageWithDates = stamped
    }
    
  @objc private func selectedMessageThread(notification: Notification) {
        if let message = notification.userInfo?[MessageRepliesConstants.selectedMessage] as? ChatMessage {
            threadMessage = message
            threadMessageShown = true
        }
    }
    
    @objc
    private func didReceiveMemoryWarning() {
        ImageCache.shared.removeAll()
        messageCachingUtils.clearCache()
    }
    
    @objc
    private func applicationDidEnterBackground() {
        sendOwedReadNow()
    }

    @objc
    private func applicationWillEnterForeground() {
        guard let first = messages.first else { return }
        // Poppin: only at the newest message. Coming back to the app while scrolled up among
        // unread messages is not reading them (the count on the arrow would go with it).
        if canMarkRead && atNewestMessage {
            sendReadEventIfNeeded(for: first)
        }
    }
    
    public func scrollToLastMessage() {
        if channelDataSource.hasLoadedAllNextMessages {
            updateScrolledIdToNewestMessage()
        } else {
            // Poppin: the loaded messages stand further up (or a sync came cut short): the
            // chat's newest page takes their place and the list stands on its newest message.
            // One request per tap: while that page is on its way the arrow is dimmed and a
            // second tap asks nothing. After 5 seconds the wait is given up and the arrow
            // takes a tap again. A page that still lands then is shown, but the list is no
            // longer sent to its newest message for it: the viewer may have gone elsewhere
            // meanwhile (a tap on a pinned message), and that place is theirs.
            guard !goingToNewestPage else { return }
            goingToNewestPage = true
            newestPageAsks += 1
            let ask = newestPageAsks
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.newestPageWait) { [weak self] in
                guard let self, ask == self.newestPageAsks, self.goingToNewestPage else { return }
                self.goingToNewestPage = false
                self.newestPageAsks += 1
            }
            channelDataSource.loadFirstPage { [weak self] error in
                guard let self else { return }
                self.refreshReach()
                guard ask == self.newestPageAsks else { return }
                self.goingToNewestPage = false
                self.standsOnNewestPageUntil = error == nil ? Date().addingTimeInterval(1) : nil
                self.updateScrolledIdToNewestMessage()
            }
        }
    }

    /// Poppin: the chat's newest page has just taken the list's place. For a moment after it
    /// the list is stood on its newest message, not moved there: a move across rows that are
    /// not laid out yet ends beside it (2026-12-05: the arrow's tap in a chat opened 150
    /// unread deep rested one row short, the newest message under the field and the arrow
    /// still up; a second tap, across rows that were laid out, rested on it).
    private var standsOnNewestPageUntil: Date?

    /// True once: asked by the list for the scroll to the newest message that follows such a
    /// change of pages (`MessageListView`, where `scrolledId` is followed). The list names the
    /// row it is sent to, and that row is compared here with the messages as they are now: the
    /// list's own copy of them, where it follows `scrolledId`, is the one from before the change.
    public func takeStandOnNewestPage(at rowId: String) -> Bool {
        guard rowId == messages.first?.messageId else { return false }
        defer { standsOnNewestPageUntil = nil }
        guard let until = standsOnNewestPageUntil else { return false }
        return Date() < until
    }
        
    /// The message whose page a jump has just read, for the two seconds in which the list
    /// asks for its row (`jumpToMessage`).
    private var jumpReadPage: (of: String, until: Date)?

    public func jumpToMessage(messageId: String) -> Bool {
        if messageId == .unknownMessageId {
            if firstUnreadMessageId == nil, let lastReadMessageId {
                channelDataSource.loadPageAroundMessageId(lastReadMessageId) { [weak self] error in
                    if error != nil {
                        log.error("Error loading messages around message \(messageId)")
                        return
                    }
                    if let firstUnread = self?.channelDataSource.firstUnreadMessageId,
                       let message = self?.channelController.dataStore.message(id: firstUnread) {
                        self?.firstUnreadMessageId = message.messageId
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                            self?.scrolledId = message.messageId
                        }
                    }
                }
            }
            return false
        }
        if messageId == messages.first?.messageId {
            scrolledId = nil
            return true
        } else {
            guard let baseId = messageId.components(separatedBy: "$").first else {
                scrolledId = nil
                return true
            }
            if let loaded = messages.first(where: { $0.id == baseId }), baseId != messageId {
                // Poppin (2026-12-06): the list knows a row by the id of its own message. A
                // reply names its original by the id of the short copy it carries (no
                // reactions, another date), which is no row's id, and the list did not
                // move: it is sent to the row itself.
                let rowId = loaded.messageId
                if rowId != messageId {
                    scrolledId = rowId
                    return false
                }
                if scrolledId == nil {
                    scrolledId = messageId
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                    self?.scrolledId = nil
                }
                return true
            } else {
                let message = channelController.dataStore.message(id: baseId)
                if let parentMessageId = message?.parentMessageId, !isMessageThread {
                    let parentMessage = channelController.dataStore.message(id: parentMessageId)
                    threadMessage = parentMessage
                    threadMessageShown = true
                    messageCachingUtils.jumpToReplyId = message?.messageId
                    return false
                }
                
                scrolledId = nil
                if loadingMessagesAround {
                    return false
                }
                // Poppin (2026-12-06): a message that is still no row after its page came
                // (its line is gone, or lies under a cleared chat's start) ends the jump.
                // Until now the list asked again and the page was read again, two requests
                // a round, for as long as the chat stood open.
                if let read = jumpReadPage, read.of == baseId, Date() < read.until {
                    jumpReadPage = nil
                    return false
                }
                loadingMessagesAround = true
                channelDataSource.loadPageAroundMessageId(baseId) { [weak self] error in
                    if error != nil {
                        log.error("Error loading messages around message \(messageId)")
                        // Poppin: a jump that failed is over, the next one may start.
                        self?.loadingMessagesAround = false
                        return
                    }
                    var toJumpId = messageId
                    if toJumpId == baseId, let message = self?.channelController.dataStore.message(id: toJumpId) {
                        toJumpId = message.messageId
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        self?.jumpReadPage = (baseId, Date().addingTimeInterval(2))
                        self?.scrolledId = toJumpId
                        self?.loadingMessagesAround = false
                    }
                }
                return false
            }
        }
    }
    
    open func handleMessageAppear(index: Int, scrollDirection: ScrollDirection) {
        // Bounds-check the SAME array subscripted below: `messages` is this VM's @Published copy
        // and freezes while the VM is inactive, so the live `channelDataSource.messages` can be
        // longer - checking the live count then subscripting the frozen copy trapped
        // out-of-range when re-entering a chat after a background sync burst.
        if index >= messages.count || loadingMessagesAround {
            return
        }
        
        let message = messages[index]
        if scrollDirection == .up {
            checkForOlderMessages(index: index)
            // Poppin: while the loaded messages end under the chat's newest one, a row near
            // their end asks for the next page whatever the list's direction says. The
            // direction only turns on a fast scroll (more than 15 points between two
            // reports), and a chat opened at its first unread message starts as "up": a
            // viewer who reads down slowly would stand at the end of the loaded messages
            // with nothing coming.
            if !loadedReachesNewest {
                checkForNewerMessages(index: index)
            }
        } else {
            checkForNewerMessages(index: index)
        }
        if let firstUnreadMessageId, firstUnreadMessageId.contains(message.id) {
            canMarkRead = true
        }
        if utils.messageListConfig.dateIndicatorPlacement == .overlay {
            save(lastDate: message.createdAt)
        }
        if index == 0 {
            let isActive = UIApplication.shared.applicationState == .active
            // Poppin: only with the newest message in sight. A lazy list lays this row out
            // while the viewer is still some rows up (in a short chat, all the while); the
            // read then goes out when the arrow leaves (`reachedNewestMessage`). Not while a
            // page of newer messages joins either: its rows are laid out under the viewer's
            // place before the list has told that it no longer rests on its newest row.
            if isActive && canMarkRead && atNewestMessage && !loadingNextMessages {
                sendReadEventIfNeeded(for: message)
            }
        }
    }
    
    open func groupMessages() {
        var temp = [String: [String]]()
        for (index, message) in messages.enumerated() {
            let date = message.createdAt
            temp[message.id] = []
            if index == 0 {
                temp[message.id] = [firstMessageKey]
                continue
            } else if index == messages.count - 1 {
                temp[message.id] = [lastMessageKey]
            }
            
            let previous = index - 1
            let previousMessage = messages[previous]
            let currentAuthorId = messageCachingUtils.authorId(for: message)
            let previousAuthorId = messageCachingUtils.authorId(for: previousMessage)

            // Poppin: a reply opens a run of its own (its original, or the thread line from
            // it, stands between it and the bubble before it), so that bubble closes its run
            // like before a change of sender; so does a message with "1 Reply" under it, and
            // the bubble before such a message (Messages keeps a thread apart from the
            // messages around it). Replies of one thread that follow each other stay one run.
            if currentAuthorId != previousAuthorId
                || breaksReplyRun(newer: previousMessage, older: message)
                || replyThreads.replyCount(of: message.id) > 0
                || replyThreads.replyCount(of: previousMessage.id) > 0
                // Poppin: the line an unsent message leaves stands between two runs, like a
                // notice: the bubble under it opens a run and the bubble above it closes one.
                || message.isUnsent || previousMessage.isUnsent {
                temp[message.id]?.append(firstMessageKey)
                var prevInfo = temp[previousMessage.id] ?? []
                prevInfo.append(lastMessageKey)
                temp[previousMessage.id] = prevInfo
            }

            if previousMessage.type == .error
                || previousMessage.type == .ephemeral
                || previousMessage.type == .system {
                temp[message.id] = [firstMessageKey]
                continue
            }

            let delay = previousMessage.createdAt.timeIntervalSince(date)
            let showMessageEditedLabel = utils.messageListConfig.isMessageEditedLabelEnabled
                && message.textUpdatedAt != nil

            if delay > utils.messageListConfig.maxTimeIntervalBetweenMessagesInGroup
                || showMessageEditedLabel {
                temp[message.id]?.append(firstMessageKey)
                var prevInfo = temp[previousMessage.id] ?? []
                prevInfo.append(lastMessageKey)
                temp[previousMessage.id] = prevInfo
            }
            
            if temp[message.id]?.isEmpty == true {
                temp[message.id] = nil
            }
        }
        
        messagesGroupingInfo = temp
    }
    
    /// A reply shares a run only with the reply of its own thread it follows: its original,
    /// the thread line and Messages' distance to a message outside the thread all stand
    /// between two bubbles that would otherwise be one run.
    private func breaksReplyRun(newer: ChatMessage, older: ChatMessage) -> Bool {
        guard utils.messageListConfig.replyThreadEnabled else { return false }
        let newerIsReply = ReplyThreads.isReply(newer)
        let olderIsReply = ReplyThreads.isReply(older)
        guard newerIsReply || olderIsReply else { return false }
        return !(newerIsReply && olderIsReply && replyThreads.joinedAbove(newer.id) == older.id)
    }

    func dataSource(
        channelDataSource: ChannelDataSource,
        didUpdateMessages messages: LazyCachedMapCollection<ChatMessage>,
        changes: [ListChange<ChatMessage>]
    ) {
        if !isActive {
            missedWhileAway = true
            return
        }

        if holdsRowsBack() {
            return
        }
        if loadingNextMessages, messages.count != self.messages.count, !holdPlaceByHand(joining: messages) {
            holdRowInSight()
        }
        show(messages, changes: changes)
    }

    /// Poppin (2026-12-25): the app's folds changed (`ChatRowFolds`): the channel's messages are
    /// the same and its rows are not. Through the same door as a change of the messages, and
    /// with its two waits: a chat that is away reads the folds when it is back, and rows held
    /// back while the list moves are shown once it rests. Both read the folds anew.
    private func showRowsAgain() {
        if !isActive {
            missedWhileAway = true
            return
        }
        if holdsRowsBack() {
            return
        }
        show(channelDataSource.messages, changes: [], animation: .notAnimated)
    }

    /// Poppin: rows that join under the viewer's place while the list is moved throw it ahead
    /// by their height. The scroll view holds a row's place when rows join under it
    /// (`keepsPlaceWhilePaging`), but only while it rests: a finger on the list, and the run
    /// after a finger has let go, write their own position over that. Seen on walks through
    /// 300 unread messages (2026-12-05): in the first four, 7 of 42 pages threw the list
    /// about 25 messages ahead. With rows held back while a finger was down, the 8 pages that
    /// then waited held their place, and the one that still jumped had landed in the moment
    /// after the finger let go. With every showing of rows behind this one door (the page's
    /// own word, its completion, and the read marks' refresh in `checkReadIndicators`), the
    /// fifth walk read all 300 in order. So rows that come while a page of newer messages is
    /// due or settles wait until the list rests: true when they do. Not on the way to the
    /// newest page (the arrow's tap, a send): that page takes the list's place whole and the
    /// list is stood on its newest row.
    private func holdsRowsBack() -> Bool {
        guard loadingNextMessages, !goingToNewestPage, listMotion.isMoving?() == true else { return false }
        if !newerRowsWait {
            newerRowsWait = true
            waitForRest()
        }
        return true
    }

    /// Shows the engine's messages and does what follows every change of them.
    private func show(
        _ messages: LazyCachedMapCollection<ChatMessage>,
        changes: [ListChange<ChatMessage>],
        animation: AnimationChange? = nil
    ) {
        if let message = messageController?.message {
            var array = Array(messages)
            array.append(message)
            self.messages = LazyCachedMapCollection(source: array, map: { $0 })
        } else {
            let animationState = animation ?? shouldAnimate(changes: changes)
            if animationState == .animated {
                // Poppin (2026-12-29): the viewer's own message that just left the text box rides
                // in with the conversation (`ArrivalRide`).
                if let arrival = ArrivalRide.arrival(in: changes, listStandsAtNewest: atNewestMessage) {
                    arrivingRowId = arrival
                    withTransaction(Transaction(animation: ArrivalRide.motion)) {
                        self.messages = messages
                        objectWillChange.send()
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + ArrivalRide.seconds + 0.05) { [weak self] in
                        guard let self, self.arrivingRowId == arrival else { return }
                        self.arrivingRowId = nil
                        if self.rideHeldAPass {
                            self.rideHeldAPass = false
                            self.showRowsAgain()
                        }
                    }
                } else {
                    withAnimation {
                        self.messages = messages
                        objectWillChange.send()
                    }
                }
            } else if animationState == .notAnimated {
                // Poppin (2026-12-29): not while the viewer's own message rides in. The server's
                // answer to a send comes within that third of a second on a good network and gives
                // the row a new identity, which would stand it at its place in one frame. It is
                // shown when the ride ends.
                if arrivingRowId != nil {
                    rideHeldAPass = true
                    return
                }
                self.messages = messages
            }
        }
        
        refreshMessageListIfNeeded()
        
        refreshReach()

        // Poppin: not while a chat with unread messages still looks for its first position,
        // which is its first unread message and not the newest. And only at the chat's
        // newest message: the newest row of messages that end further up is no place to go.
        if atNewestMessage && scrolledId == nil && !loadingNextMessages && unreadOpening == .none {
            updateScrolledIdToNewestMessage()
        }
        
        if lastReadMessageId != nil, firstUnreadMessageId == nil, let firstUnread = channelDataSource.firstUnreadMessageId {
            firstUnreadMessageId = firstUnread
        }

        placeUnreadOpening()
        refreshUnreadArrowCount()
    }
    
    func dataSource(
        channelDataSource: ChannelDataSource,
        didUpdateChannel channel: EntityChange<ChatChannel>,
        channelController: ChatChannelController
    ) {
        if case .remove = channel, !isMessageThread {
            offerRetirement()
            return
        }
        checkReadIndicators(for: channel)
        checkTypingIndicator()
        checkHeaderType()
        checkOnlineIndicator()
        // Poppin: the count on the down arrow follows the chat's own count, and a chat that
        // arrives (or is read elsewhere) while its first position is looked for is placed now.
        placeUnreadOpening()
        refreshUnreadArrowCount()
        // Poppin (2026-11-19): `channel` is read straight off the controller and announces
        // nothing itself, so the screen only redrew for the few things checked above. A mute,
        // an archive, a new name or picture, a lock on the composer or a timer set from
        // elsewhere stayed as first drawn until something else redrew the screen (the menu
        // went on reading "Mute" on a muted chat, and its next tap sent the same mute again).
        // The engine only reports a channel whose content changed (`ChannelContentEquality`),
        // so every report is something a reader of `channel` draws. A screen that is not the
        // active one catches up when it appears (`onViewAppear` publishes `messages`).
        if isActive {
            objectWillChange.send()
        } else {
            missedWhileAway = true
        }
    }

    public func showReactionOverlay(for view: AnyView) {
        currentSnapshot = utils.snapshotCreator.makeSnapshot(for: view)
    }
    
    public func messageActionExecuted(_ messageActionInfo: MessageActionInfo) {
      if messageActionInfo.identifier == "pin" || messageActionInfo.identifier == "unpin" {
        onPinAction(messageActionInfo)
      }
      utils.messageActionsResolver.resolveMessageAction(
          info: messageActionInfo,
          viewModel: self
      )
    }
    
    public func onViewAppear() {
        setActive()
        if missedWhileAway {
            missedWhileAway = false
            messages = channelDataSource.messages
        }
        // Poppin (2026-12-05): the engine now names the chat's first unread message, and this
        // screen takes its first position from it (`placeUnreadOpening`). This property keeps
        // what it did while the engine named none: it is cleared on every appearance, and only
        // Mark as Unread on a message sets it.
        if firstUnreadMessageId != nil {
            firstUnreadMessageId = nil
        }
        listIsUp = true
        placeUnreadOpening()
        armUnreadOpeningLimit()
        // Poppin: a page of newer messages that settled while the screen was away asked for
        // no next one.
        checkForNewerMessagesAtRest()
        refreshUnreadArrowCount()
        checkNameChange()
        if retiredWhileInactive {
            retiredWhileInactive = false
            offerRetirement()
        }
    }

    /// The engine retired the channel under this screen: its own 404 on open (a row tap starts
    /// from the cached channel and the synchronize completion runs before the store clears it,
    /// so syncChannelController saw a channel and stayed quiet) or a channel.deleted frame
    /// while the chat was open. Offer it to the app once as the gone case (pop, no copy);
    /// unhandled, the built-in gone state shows. Only while this screen is the active one: a
    /// chat buried under an event chat waits for its own appearance (review 11-04: the app's
    /// handler pops the top chat, which would have been the wrong screen).
    private func offerRetirement() {
        guard isActive else {
            retiredWhileInactive = true
            return
        }
        guard !loadFailureHandled else { return }
        loadFailureHandled = true
        let failure = ChannelLoadFailure.retired
        channelLoadFailure = utils.channelLoadFailureHandler(channelController, failure) ? nil : failure
    }
    
    public func onViewDissappear() {
        isActive = false
        // Poppin: leaving the chat tells at once how far the viewer has read. The throttler
        // would tell it up to 3 seconds later, or never once this screen is gone.
        sendOwedReadNow()
    }
    
    public func setActive() {
        isActive = true
        // Poppin: what changed while the screen was not active was not followed.
        refreshReach()
    }
    
    // MARK: - private
    
    private func checkForOlderMessages(index: Int) {
        if index < channelDataSource.messages.count - 25 {
            return
        }

        log.debug("Loading previous messages")
        if !loadingPreviousMessages {
            loadingPreviousMessages = true
            channelDataSource.loadPreviousMessages(
                before: nil,
                limit: utils.messageListConfig.pageSize,
                completion: { [weak self] _ in
                    guard let self = self else { return }
                    self.loadingPreviousMessages = false
                }
            )
        }
    }
        
    private func checkForNewerMessages(index: Int) {
        if channelDataSource.hasLoadedAllNextMessages {
            return
        }
        // Poppin (2026-12-07): while the scroll view keeps the list's place it holds a row
        // only after the viewer has moved the list: it then names the row at its edge itself
        // (`HeldRow.namedByList`). After the list was SENT somewhere (a jump to a message, the
        // opening at the first unread one) it follows no row, and a page that joined pushed
        // in under the viewer: 25 messages ahead with no touch, seconds after a pinned
        // message had been jumped to (2 of 5 looks), and one row past the first unread
        // message of a chat that had just opened (a large phone). So nothing is asked for
        // until the viewer's first own move.
        if keepsPlaceWhilePaging, !heldRow.namedByList {
            return
        }
        // Poppin: not while the chat still takes its first position. The rows at the end of
        // the loaded messages are laid out before the list goes to the first unread message,
        // and the anchor of a newer page would pull the list away from it.
        if loadingNextMessages || (index > Self.newerMessagesLead) || unreadOpening != .none {
            return
        }
        if scrolledId != nil, index > Self.newerMessagesLeadWhileJumping {
            return
        }
        loadingNextMessages = true
        // Poppin: the list keeps its place by the row the scroll view itself says stands at
        // its bottom edge (`heldRow`). Only where the position was not bound until now (a
        // thread, a sync that came cut short) is a row named: the newest one in sight, since
        // the row that asked can stand up to `newerMessagesLead` rows ahead of the screen.
        if !keepsPlaceWhilePaging, heldRow.id == nil {
            nameHeldRow(messages[newestRowInSight() ?? index].messageId)
        }
        refreshPlaceKeeping()

        let newestBefore = messages.first?.id
        newestBeforeNewerPage = newestBefore
        newerPageInFlight = true
        channelDataSource.loadNextMessages(limit: Self.newerMessagesLimit) { [weak self] _ in
            guard let self = self else { return }
            self.newerPageInFlight = false
            // Rows that wait are not shown yet: where the loaded messages end is told with
            // them, and their showing settles the page (`waitForRest`). The last page may
            // lift the edge and bring no row, so the list's motion is asked here too.
            if self.newerRowsWait || self.holdsRowsBack() {
                return
            }
            self.refreshReach()
            self.settleNewerPage()
        }
    }

    /// Half a second after a page of newer messages has joined, the list has laid its rows
    /// out: the next page may be asked for, and is when rows near the end are in sight.
    private func settleNewerPage() {
        newerSettling += 1
        let settling = newerSettling
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, settling == self.newerSettling, !self.newerRowsWait, !self.newerPageInFlight else { return }
            self.loadingNextMessages = false
            self.refreshPlaceKeeping()
            self.checkForNewerMessagesAtRest()
        }
    }

    /// Looks ten times a second whether the list has come to rest, and shows the rows that
    /// waited for it. The scroll view tells its gestures to SwiftUI alone, so nothing here
    /// can listen for the end of one.
    private func waitForRest() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self, self.newerRowsWait else { return }
            if self.listMotion.isMoving?() == true {
                self.waitForRest()
                return
            }
            self.newerRowsWait = false
            if self.isActive {
                if !self.holdPlaceByHand(joining: self.channelDataSource.messages) {
                    self.holdRowInSight()
                }
                self.show(self.channelDataSource.messages, changes: [], animation: .notAnimated)
            }
            // A page that is still on its way settles when it lands.
            if !self.newerPageInFlight {
                self.settleNewerPage()
            }
        }
    }

    /// Poppin: a page of newer messages has joined, and the viewer may have come to its end
    /// meanwhile (a row that appears while a page loads asks for nothing). With one of the
    /// last rows in sight the next page is asked for now. A page that brought no newer message
    /// (it failed, the phone was offline) is asked for again while such a row stays in sight:
    /// no row comes into sight there to ask, and the viewer would stand at the end of the
    /// loaded messages with only the arrow left, which skips what lies between. Never in a
    /// loop: after 2 seconds, doubled each time up to 16, and from the start again once a
    /// page has brought a message.
    private func checkForNewerMessagesAtRest() {
        guard isActive, !loadedReachesNewest, let index = lastRowInSight() else { return }
        if messages.first?.id != newestBeforeNewerPage {
            newerPageRetryPause = 0
            checkForNewerMessages(index: index)
            return
        }
        newerPageRetryPause = min(16, max(2, newerPageRetryPause * 2))
        let newest = newestBeforeNewerPage
        DispatchQueue.main.asyncAfter(deadline: .now() + newerPageRetryPause) { [weak self] in
            guard let self, self.isActive, !self.loadedReachesNewest, self.messages.first?.id == newest,
                  let index = self.lastRowInSight() else { return }
            self.checkForNewerMessages(index: index)
        }
    }

    /// The place of a row near the end of the loaded messages that is in sight, if one is.
    private func lastRowInSight() -> Int? {
        (0..<min(Self.newerMessagesLead + 1, messages.count)).first { rowsOnScreen.contains(messages[$0].id) }
    }

    /// The newest shown row that is on screen, anywhere in the list (`lastRowInSight` looks at
    /// the list's newest end only).
    private func newestRowInSight() -> Int? {
        messages.firstIndex { rowsOnScreen.contains($0.id) }
    }

    /// Poppin (2026-12-06): the scroll view keeps `heldRow` in place when rows of a newer page
    /// join, and it names that row itself. At the end of the loaded rows (a hard flick runs
    /// and bounces there) it names the bottom inset's spacer instead. The joined page then
    /// pushed in under the viewer: the list stood a page ahead, where the next page was asked
    /// for, and so on (4 pages in 4 seconds with no touch on a logged walk, 2026-12-06).
    /// Right before such rows are shown, the newest row in sight is named when the held one
    /// is not beside it: on two logged walks all 5 such joins kept their place. Only while
    /// the scroll view follows the viewer (`HeldRow.namedByList`): a row named for a list
    /// that had been sent somewhere came to rest a page beside its place.
    private func holdRowInSight() {
        guard keepsPlaceWhilePaging, heldRow.namedByList, !goingToNewestPage,
              let sight = newestRowInSight() else { return }
        let beside = max(0, sight - 2)...min(messages.count - 1, sight + 2)
        if let id = heldRow.id, beside.contains(where: { messages[$0].messageId == id }) { return }
        nameHeldRow(messages[sight].messageId)
    }

    /// Poppin (2026-12-12): iOS 17 holds the list by hand when rows join; from iOS 18 on the
    /// scroll view does it.
    static let holdsPlaceByHand: Bool = {
        if #available(iOS 18, *) {
            return false
        }
        return true
    }()

    /// iOS 17 only: the edges of the rows that stand in the list's sight, in the scroll
    /// area's space, as each row last told them (`rowMoved`). A row that is taken away
    /// with no last word leaves its edges behind. They are never read: only rows in sight
    /// are (`rowsOnScreen`), and a row that comes back tells its edges anew.
    private var rowEdges: [String: ClosedRange<CGFloat>] = [:]

    /// iOS 17 only: counts the joins the list was held through, so that what a hold leaves
    /// for later does nothing once the next one has begun (`holdPlaceByHand`).
    private var placeHolds = 0

    /// iOS 17 only: a hold by hand is under way (`holdPlaceByHand`). The scroll view lays
    /// the joined rows out once before it goes to the named row, and a row that only
    /// passes the screen in that pass was shown to nobody: nothing counts as shown
    /// meanwhile (`handleMessageVisibility`), and what stands in sight at its end does.
    private var holdingPlace = false

    /// Poppin (2026-12-12): on iOS 17 the scroll view does not keep `heldRow` in place when
    /// rows of a newer page join away from the list's end. Its offset stays as it is and
    /// the list stands a page ahead (logged walks on iOS 17.5, 2026-12-11: the same offset
    /// to the point before and after such a join). A lab with no chat in it (in the Poppin
    /// folder, `scripts/ui-proof/chat-first-unread-walk/out-2026-12-12/lab17x`) shows what
    /// costs it its hold there, each alone and each a part of this list: a row that
    /// watches its own place (`RowVisibility`, 5 of 5 joins pushed), a row that publishes
    /// as it appears (5 of 5), a view before the rows that draws nothing (the
    /// conversation's end view, 16 of 16, in a stack of its own too). What it still does
    /// there is go to a row that is NAMED to it. So on iOS 17 the list is held by a row:
    /// right before rows are shown, a row that stands whole in sight is named, together
    /// with the point of the list's height at which it stands (`HeldRow.sendAnchor`), and
    /// the scroll view puts it back there by itself. It has to be a row the scroll view
    /// does not hold: naming the held one changes nothing and sends the list nowhere.
    /// After 0.12 seconds the row is looked at once more and moved by what it then
    /// stands beside its place. Measured on iOS 17.5: in the lab (2026-12-12), with rows
    /// of uneven height and all three ingredients, the row stood within a point of its
    /// place after 20 of 20 joins, the list's end among them; on a logged walk of the app
    /// (2026-12-13) the row in sight stayed at 18 of 18 joins and stood at most 6 points
    /// beside its place at the second look, against 13 of 25 joins that pushed the list
    /// a page with this hold switched off (a logged walk of 2026-12-12).
    /// What does NOT work there, measured in the same lab with rows of uneven height: an
    /// offset moved by what the content grew by (up to 27 rows beside the place: the
    /// content's size follows guessed heights on both sides of the screen), and a row put
    /// back as soon as it tells its place (9 to 17 rows: its first word comes from a
    /// layout pass before the content has grown).
    /// Only while the scroll view follows the viewer, as `holdRowInSight`, which stays the
    /// way from iOS 18 on and wherever no row can be named here.
    private func holdPlaceByHand(joining joined: LazyCachedMapCollection<ChatMessage>) -> Bool {
        guard Self.holdsPlaceByHand, keepsPlaceWhilePaging, heldRow.namedByList,
              !goingToNewestPage, scrolledId == nil, joined.count != messages.count,
              let area = listMotion.area?(), let sight = newestRowInSight() else { return false }
        let room = area.upperBound - area.lowerBound
        for index in sight..<min(sight + 6, messages.count) {
            let row = messages[index]
            guard row.messageId != heldRow.id, rowsOnScreen.contains(row.id),
                  let edges = rowEdges[row.id], edges.lowerBound >= area.lowerBound,
                  edges.upperBound <= area.upperBound else { continue }
            let free = room - (edges.upperBound - edges.lowerBound)
            guard free > 1 else { continue }
            placeHolds += 1
            let hold = placeHolds
            let id = row.id
            let edge = edges.lowerBound
            holdingPlace = true
            heldRow.sendAnchor = UnitPoint(x: 0.5, y: (edge - area.lowerBound) / free)
            nameHeldRow(row.messageId)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                self?.putBack(id, to: edge, hold: hold)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self, self.placeHolds == hold else { return }
                self.heldRow.sendAnchor = nil
                self.holdingPlace = false
                if self.unreadOpening == .none, let sight = self.newestRowInSight() {
                    self.noteShown(self.messages[sight])
                }
            }
            return true
        }
        return false
    }

    /// iOS 17 only: the row the list was held by is moved to where it stood, when it is
    /// still in sight and the list has not been moved since.
    private func putBack(_ id: String, to edge: CGFloat, hold: Int) {
        guard placeHolds == hold, listMotion.isMoving?() != true, rowsOnScreen.contains(id),
              let now = rowEdges[id]?.lowerBound else { return }
        if abs(now - edge) > 0.5 {
            listMotion.shift?(now - edge)
        }
    }

    /// iOS 17 only: a row's edges in the scroll area's space changed, or the row left the
    /// list's sight (nil) (`MessageListView.rowMoved`, `RowPlace`). Kept whatever
    /// `rowsOnScreen` says at that moment: a row tells its edges and that it is in sight
    /// through two actions, and its edges are told again only when they change. Kept only
    /// for rows already in `rowsOnScreen` and dropped when a row left it, they were missing
    /// for all 6 rows in sight at the second of two joins 0.8 seconds apart (1 of 18 joins
    /// on a logged walk, 2026-12-13, iOS 17.5; kept this way they were there for 6 of 6
    /// at all 18). With no edges no row is named and the join pushes the list a page: a
    /// walk of that text went 75 lines on with no touch (2026-12-12).
    func rowMoved(_ message: ChatMessage, edges: ClosedRange<CGFloat>?) {
        rowEdges[message.id] = edges
    }
    
    private func save(lastDate: Date) {
        if disableDateIndicator {
            enableDateIndicator()
            return
        }
        
        currentDate = lastDate
        timer?.invalidate()
        timer = Timer.scheduledTimer(
            withTimeInterval: 0.5,
            repeats: false,
            block: { [weak self] _ in
                self?.currentDate = nil
            }
        )
    }
    
    private func sendReadEventIfNeeded(for message: ChatMessage) {
        if message.id != lastMessageRead {
            lastMessageRead = message.id
            tellRead(.whole)
        }
    }

    /// Poppin (2026-12-05, a chat keeps the viewer's place): the newest message the viewer has
    /// been shown is told to the server while they scroll through unread ones, so a chat left
    /// halfway keeps only the rest unread and its next opening lands on the first message not
    /// yet seen. At most one request in 3 seconds (the throttler), and the engine sends
    /// nothing for a message at or under the read pointer. The newest message in sight reads
    /// the whole chat, as the list's return to it does (`reachedNewestMessage`), while the
    /// loaded messages reach the chat's newest one. While they end further up, their newest
    /// row is a message like any other: the chat is read up to it.
    private func tellSeenIfNeeded(_ message: ChatMessage) {
        guard canMarkRead, isActive, !isMessageThread, UIApplication.shared.applicationState == .active,
              (channel?.unreadCount.messages ?? 0) > 0
        else { return }
        if message.id == messages.first?.id, loadedReachesNewest {
            sendReadEventIfNeeded(for: message)
        } else if message.id != lastSeenTold {
            lastSeenTold = message.id
            tellRead(.upTo(message.id))
        }
    }

    /// Hands the server's next word to the throttler. A newer word takes the place of one
    /// that still waits: it covers it, the viewer's place only moves on.
    private func tellRead(_ word: ReadWord) {
        owedRead = word
        throttler.throttle { [weak self] in
            DispatchQueue.main.async {
                self?.sendOwedRead()
            }
        }
    }

    private func sendOwedRead() {
        guard let word = owedRead else { return }
        owedRead = nil
        switch word {
        case .whole:
            channelController.markRead()
            firstUnreadMessageId = nil
        case let .upTo(messageId):
            channelController.markRead(upTo: messageId)
        }
    }

    /// The viewer leaves the chat (its screen goes, something covers it, or the app goes to
    /// the home screen): the word that waits in the throttler goes out now.
    private func sendOwedReadNow() {
        guard owedRead != nil else { return }
        throttler.cancel()
        sendOwedRead()
    }
    
    private func refreshMessageListIfNeeded() {
        let count = messages.count
        if count > lastRefreshThreshold {
            lastRefreshThreshold = lastRefreshThreshold + refreshThreshold
            // Poppin (2026-12-06): a new `listId` builds every row again. While the scroll view
            // keeps the viewer's place (`keepsPlaceWhilePaging`) it then has to find the held
            // row among rows it has not measured: on logged walks 7 of 10 such joins lost the
            // place, 50 to 200 messages back. A growth past the mark is let go there: the next
            // mark builds again.
            if keepsPlaceWhilePaging { return }
            listId = UUID().uuidString
        }
    }
    
    private func checkReadIndicators(for channel: EntityChange<ChatChannel>) {
        switch channel {
        case let .update(chatChannel):
            let newReadsString = chatChannel.readsString(without: chatClient.currentUserId)
            if readsString == "" {
                readsString = newReadsString
                return
            }
            if readsString != newReadsString && isActive {
                // Poppin: the read marks are drawn from the messages, so these are shown anew.
                // Not while rows wait until the list rests (`holdsRowsBack`): the viewer's own
                // reads come back every few seconds of a scroll, and this showed the waiting
                // rows under a moving list. They are shown, with the marks, when it rests.
                if !newerRowsWait, !holdsRowsBack() {
                    messages = channelDataSource.messages
                }
                readsString = newReadsString
            }
        default:
            log.debug("skip updating of messages in channel update")
        }
    }
    
    private func checkNameChange() {
        let currentChannelName = channel?.name ?? ""
        var nameChanged = false
        
        if currentChannelName != channelName {
            channelName = currentChannelName
            nameChanged = true
        }
        
        if nameChanged {
            triggerHeaderChange()
        }
    }
    
    private func checkOnlineIndicator(atMaking: Bool = false) {
        guard let channel else { return }
        let updated = !channel.lastActiveMembers.filter { member in
            member.id != chatClient.currentUserId && member.isOnline
        }.isEmpty
        
        if updated != onlineIndicatorShown {
            onlineIndicatorShown = updated
            // At the making no toolbar stands yet: it is drawn with this value.
            if !atMaking {
                triggerHeaderChange()
            }
        }
    }
    
    private func triggerHeaderChange() {
        // Toolbar is not updated unless there's a state change.
        // Therefore, we manually need to update the state for a short period of time.
        let headerType = channelHeaderType
        channelHeaderType = .typingIndicator
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.channelHeaderType = headerType
        }
    }
    
    private func checkHeaderType() {
        guard let channel = channel else {
            return
        }
        
        let type: ChannelHeaderType
        let typingUsers = channel.currentlyTypingUsersFiltered(
            currentUserId: chatClient.currentUserId
        )
        
        if !reactionsShown && isMessageThread {
            type = .messageThread
        } else if !typingUsers.isEmpty && utils.messageListConfig.typingIndicatorPlacement == .navigationBar {
            type = .typingIndicator
        } else {
            type = .regular
        }
        
        if type != channelHeaderType {
            channelHeaderType = type
        } else if type == .typingIndicator {
            // Toolbar is not updated when new user starts typing.
            // Therefore, we shortly update the state to regular to trigger an update.
            channelHeaderType = .regular
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                self?.channelHeaderType = .typingIndicator
            }
        }
    }
    
    // MARK: - Poppin: a chat with unread messages opens at the first of them (2026-12-05)

    /// Telegram's opening (Jackie 2026-12-04): a chat with unread messages opens at the first
    /// of them, with the down arrow and the count of what is still under the screen. Until the
    /// list stands there nothing is marked read, and from `unreadOpeningHidesRowsFrom` unread
    /// messages on its rows are laid out unseen, so the newest messages never show first and
    /// jump away: they stay unseen until the opening ends, under the loading view when that
    /// takes more than a moment. A chat opened at a message of its own (a search result) keeps
    /// that place, and a chat the engine has not loaded yet is placed when it arrives
    /// (`placeUnreadOpening`).
    private func beginUnreadOpening(opensAtMessage: Bool) {
        refreshUnreadArrowCount()
        guard !isMessageThread, !opensAtMessage else { return }
        if let channel, channel.unreadCount.messages == 0 { return }
        canMarkRead = false
        unreadOpening = .waiting
        placeUnreadOpening()
    }

    /// Sends the list to the chat's first unread message as soon as the engine names it. Runs
    /// at the start and after every change of the chat or of its messages while the place is
    /// still looked for.
    private func placeUnreadOpening() {
        guard unreadOpening == .waiting, let channel else { return }
        // The pass that starts to keep the rows unseen ends with the loading view's turn: only
        // then is it known whether this pass named the row (`showLoadingOverHeldRows`).
        let heldBefore = unreadOpeningHoldsRows
        defer {
            if !heldBefore, unreadOpeningHoldsRows {
                showLoadingOverHeldRows()
            }
        }
        let unread = channel.unreadCount.messages
        guard unread > 0 else {
            // Nothing unread after all: the chat arrived read, or was read on another device.
            endUnreadOpening()
            return
        }
        // No rows yet: nothing can be placed and nothing has to be kept unseen.
        guard !messages.isEmpty else { return }
        guard !(unreadOpeningIsLate && showScrollToLatestButton) else {
            // The rows have shown for a while and the viewer has scrolled: the list is theirs,
            // it is not moved under them.
            endUnreadOpening()
            return
        }
        if !unreadOpeningDeadlineArmed {
            unreadOpeningDeadlineArmed = true
            if unread >= Self.unreadOpeningHidesRowsFrom {
                // The rows stay unseen until the opening ends: the list stands at the first
                // unread message, or a limit of the opening passes (`armUnreadOpeningLimit`).
                // Until 2026-12-11 they showed 1.2 seconds after this line whatever happened.
                // The first open of a chat after a launch spends that before its first frame
                // and on the two pages it reads (the newest one, then the one that holds the
                // first unread message), so the rows showed at the newest messages and the
                // list was seen jumping to its place.
                unreadOpeningHoldsRows = true
            } else {
                // Rows that show: after a while the viewer may have scrolled. The list still
                // goes to the first unread message once the page that names it arrives,
                // unless they have by then.
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.unreadOpeningLateAfter) { [weak self] in
                    guard let self, self.unreadOpening == .waiting else { return }
                    self.unreadOpeningIsLate = true
                }
            }
        }
        guard !loadingFirstUnread else { return }
        if channelController.hasOlderUnreadMessages, !askedForFirstUnread {
            // The first unread message is older than the loaded ones: one page brings it.
            askedForFirstUnread = true
            loadingFirstUnread = true
            channelController.loadFirstUnreadMessage { [weak self] _ in
                self?.loadingFirstUnread = false
                self?.refreshReach()
                self?.placeUnreadOpening()
            }
            return
        }
        guard let firstUnread = channelController.firstUnreadMessageId else {
            // The chat's own load has answered and no loaded message is an unread one of
            // someone else's (the count came from replies in a thread, or the load failed):
            // the chat opens as a read one does.
            if firstLoadAnswered {
                endUnreadOpening()
            }
            return
        }
        guard messages.contains(where: { $0.id == firstUnread }) else { return }
        unreadOpening = .placed
        unreadOpeningTarget = firstUnread
        armUnreadOpeningLimit()
    }

    /// The loading view comes over rows that wait unseen, so a chat never opens on an empty
    /// room for longer than a moment. At once while the opening still waits for the page that
    /// names its row (the first open after a launch: the chat's first frame is the loading
    /// view, and its next look is the first unread message), and where the loading view stood
    /// in the list's place until now (`awaitsFirstMessages`). After
    /// `unreadOpeningLoadingDelay` otherwise: a row known at once usually stands before that,
    /// and such an opening shows no loading view at all.
    private func showLoadingOverHeldRows() {
        guard unreadOpeningHoldsRows, !unreadOpeningShowsLoading else { return }
        if unreadOpening == .waiting || loadingViewStood {
            unreadOpeningShowsLoading = true
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.unreadOpeningLoadingDelay) { [weak self] in
            guard let self, self.unreadOpeningHoldsRows, !self.unreadOpeningShowsLoading else { return }
            self.unreadOpeningShowsLoading = true
        }
    }

    /// The loading view left the list's place (`awaitsFirstMessages`) while the rows wait
    /// unseen: it stays up, over them.
    private func loadingViewLeftListPlace() {
        if unreadOpeningHoldsRows, !unreadOpeningShowsLoading {
            unreadOpeningShowsLoading = true
        }
    }

    /// A chat never stays unplaced. Once its list is on screen, the wait for the first unread
    /// message and the list's way to it each have a limit. After it the chat opens as a read
    /// one does, so mark-read and the stick to the newest message work again whatever happened
    /// (no answer from the server, a list that did not go to the row).
    private func armUnreadOpeningLimit() {
        guard listIsUp, unreadOpening != .none else { return }
        let state = unreadOpening
        let round = unreadOpeningRound
        let placeLimit = unreadOpeningHoldsRows ? Self.unreadOpeningHeldPlaceLimit : Self.unreadOpeningPlaceLimit
        let limit = state == .placed ? placeLimit : Self.unreadOpeningWaitLimit
        DispatchQueue.main.asyncAfter(deadline: .now() + limit) { [weak self] in
            guard let self, self.unreadOpening == state, self.unreadOpeningRound == round else { return }
            self.endUnreadOpening()
        }
    }

    /// The list has laid out the row the chat opens at and tells its height: with it the list
    /// places the row to the point (`MessageListView.openAtUnread`), and the chat stands where
    /// it opens. The rows that left on the way are told off in the same passes, so what is on
    /// screen is read a moment later.
    ///
    /// The row stands when its top is at its place (`off`, the row's own measure, is near 0) or
    /// under it. Under it, once the list has been sent to the row with the row's real height
    /// (the beat of `openAtUnread` does that within the 0.15 seconds below), the list rests at
    /// the newest message: every unread message fits on the screen and the list cannot go
    /// further. A row over its place (under the header, or further up) does not stand, and a
    /// row that is not laid out tells nothing: the list is sent to it again until the limit.
    /// Until 2026-12-05 the opening ended 0.15 seconds after the row's first height and
    /// nothing checked where the row stood by then.
    ///
    /// `foot` is where the row's lower edge lies in the list's own space, `peek` how far
    /// under the list's top edge the row's place is. Once the opening has ended the row goes
    /// on telling until the viewer takes the list (`followUnreadOpeningRow`).
    public func unreadOpeningRowMeasured(_ height: CGFloat, off: CGFloat, foot: CGFloat, peek: CGFloat) {
        guard height > 0 else { return }
        guard unreadOpening == .placed else {
            if unreadOpening == .none {
                followUnreadOpeningRow(height, off: off, foot: foot, peek: peek)
            }
            return
        }
        guard unreadOpeningRound == 0 || listMotion.isMoving?() != true else {
            // A finger came onto the list while it was taken to the row again: the list is
            // the viewer's. In the next turn: this is called from the list's own update.
            DispatchQueue.main.async { [weak self] in
                self?.endUnreadOpening()
            }
            return
        }
        unreadOpeningRowHeight = height
        unreadOpeningRowPeek = peek
        unreadOpeningRowOff = off
        unreadOpeningRowFoot = foot
        guard unreadOpeningRowIsAtItsPlace, !unreadOpeningRowStands else { return }
        unreadOpeningRowStands = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, self.unreadOpening == .placed else { return }
            guard self.unreadOpeningRowIsAtItsPlace else {
                // The row moved on in the meantime (the stack laid out more rows): the list
                // is sent to it again, and its next report at its place ends the opening.
                self.unreadOpeningRowStands = false
                return
            }
            self.endUnreadOpening(rowStands: true)
        }
    }

    private var unreadOpeningRowIsAtItsPlace: Bool {
        unreadOpeningRowOff <= Self.unreadOpeningStandsWithin
    }

    /// Poppin (2026-12-13): a chat stands where it opened until the viewer takes its list, and
    /// for that long its row keeps its place: the opening takes the list to the row once more
    /// (its rows show, so with the short limit) when the row tells that it lies over its
    /// place, in two cases. At its place or under it, the row says where it stands.
    /// The viewer takes the list with a finger on it, with a jump or with the keyboard.
    ///
    /// Its place has moved down from under it: the row's lower edge still lies where it stood.
    /// A top bar that comes in after the opening has ended pushes the list's top edge down
    /// over the row. The pinned bar is read from the server once the screen shows, and in 3
    /// of 11 cold opens filmed 2026-12-12 it landed after the row had been placed: the first
    /// unread message stood 47.67 points too high (the bar's 52 less the 4.33 the list keeps
    /// under the header), its sender's name under the bar. Answered at once.
    ///
    /// The row itself has been moved, by no finger: the page before the row joins once the
    /// opening has ended, and the list can come out of that change with the row 9 to 43
    /// points over its place (2 of 6 cold opens of a chat with no pinned bar, 2026-12-13).
    /// The change is animated and the row tells every place it passes through, so only where
    /// it comes to rest counts (`takeListBackOnceRowRests`).
    private func followUnreadOpeningRow(_ height: CGFloat, off: CGFloat, foot: CGFloat, peek: CGFloat) {
        guard let row = unreadOpeningRestRow else { return }
        guard listMotion.isMoving?() != true else {
            // A finger moves the list: it is the viewer's from here.
            unreadOpeningRestRow = nil
            return
        }
        unreadOpeningRowHeight = height
        unreadOpeningRowPeek = peek
        unreadOpeningRowOff = off
        unreadOpeningRowFoot = foot
        unreadOpeningRestTold += 1
        guard !unreadOpeningRowIsAtItsPlace else {
            unreadOpeningRestFoot = foot
            return
        }
        if abs(foot - unreadOpeningRestFoot) <= Self.unreadOpeningRestsWithin {
            // In the next turn: this is called from the list's own update, where nothing may
            // be published.
            DispatchQueue.main.async { [weak self] in
                self?.takeListBack(to: row)
            }
        } else if !unreadOpeningRestWatched {
            unreadOpeningRestWatched = true
            takeListBackOnceRowRests(row)
        }
    }

    /// The row has told that it lies over its place, away from where it stood. When it has
    /// told nothing more for `unreadOpeningRestsAfter` it rests there, and the list is taken
    /// to it. While it still tells it is on its way, mostly back to its place by itself: the
    /// next look comes as much later.
    private func takeListBackOnceRowRests(_ row: MessageId) {
        let told = unreadOpeningRestTold
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.unreadOpeningRestsAfter) { [weak self] in
            guard let self else { return }
            guard self.unreadOpeningRestRow == row, self.unreadOpening == .none,
                  !self.unreadOpeningRowIsAtItsPlace else {
                self.unreadOpeningRestWatched = false
                return
            }
            guard self.unreadOpeningRestTold == told else {
                self.takeListBackOnceRowRests(row)
                return
            }
            self.unreadOpeningRestWatched = false
            self.takeListBack(to: row)
        }
    }

    /// One more round of the opening, for the row the chat opened at.
    private func takeListBack(to row: MessageId) {
        guard unreadOpeningRestRow == row, unreadOpening == .none, listIsUp,
              listMotion.isMoving?() != true, messages.contains(where: { $0.id == row }) else { return }
        unreadOpeningRestRow = nil
        unreadOpeningRound += 1
        unreadOpeningRowStands = false
        unreadOpening = .placed
        refreshPlaceKeeping()
        unreadOpeningTarget = row
        armUnreadOpeningLimit()
    }

    /// The keyboard comes up: the viewer writes, and the list is theirs from here. Its rows
    /// move with the keyboard as before, and the opening does not take them back.
    public func letGoOfUnreadOpeningRow() {
        unreadOpeningRestRow = nil
    }

    /// `rowStands`: the opening ends because its row stands at its place, not because a limit
    /// has passed or nothing is unread after all. Only then is the row followed from here on
    /// (`followUnreadOpeningRow`).
    private func endUnreadOpening(rowStands: Bool = false) {
        // Poppin: from here on the list keeps its place by itself while newer pages join.
        defer { refreshPlaceKeeping() }
        guard unreadOpening != .none else { return }
        unreadOpening = .none
        // Set before the target goes: the list draws again on that change, and the row that
        // is followed from here goes on telling its place.
        unreadOpeningRestRow = rowStands ? unreadOpeningTarget : nil
        unreadOpeningRestFoot = unreadOpeningRowFoot
        if unreadOpeningTarget != nil {
            unreadOpeningTarget = nil
        }
        if unreadOpeningHoldsRows {
            unreadOpeningHoldsRows = false
        }
        if unreadOpeningShowsLoading {
            unreadOpeningShowsLoading = false
        }
        canMarkRead = true
        // What stands on screen now has been shown: the count starts under its newest row.
        if let newest = messages.first(where: { rowsOnScreen.contains($0.id) }) {
            noteShown(newest)
        }
        refreshUnreadArrowCount()
        // The list rests at the newest message (every unread one fits on the screen): that row
        // appeared while nothing could be marked read, and it will not appear again.
        if let first = messages.first, rowsOnScreen.contains(first.id), atNewestMessage,
           UIApplication.shared.applicationState == .active {
            sendReadEventIfNeeded(for: first)
        }
        // Nothing is asked for here (2026-12-06): the list's position is not bound yet, so a
        // page asked for now names a row for it (`checkForNewerMessages`), and the scroll view
        // goes to that row: the chat came to rest 18 messages under its first unread one. The
        // first row that comes into sight under the viewer's finger asks.
    }

    /// A row came into the viewer's sight or left it (`MessageListView`'s `RowVisibility`).
    /// What is in sight counts as shown once the chat has taken its first position. A row's
    /// appearance (`handleMessageAppear`) does not tell this: a lazy list lays out rows around
    /// the screen, and every row of a short chat.
    public func handleMessageVisibility(_ message: ChatMessage, visible: Bool) {
        // A list that builds its rows anew holds a message's old row and its new one for a
        // moment, and the old one may leave after the new one has told: its leaving takes
        // back its own word only.
        let sightings = max(0, (rowSightings[message.id] ?? 0) + (visible ? 1 : -1))
        rowSightings[message.id] = sightings == 0 ? nil : sightings
        guard sightings > 0 else {
            rowsOnScreen.remove(message.id)
            return
        }
        rowsOnScreen.insert(message.id)
        if visible, unreadOpening == .none, !holdingPlace {
            noteShown(message)
        }
    }

    private func noteShown(_ message: ChatMessage) {
        if let newestShown, newestShown.createdAt >= message.createdAt { return }
        newestShown = message
        refreshUnreadArrowCount()
        tellSeenIfNeeded(message)
    }

    /// The list came back to the newest message (the arrow left). That row may have been laid
    /// out all the while, so it tells nothing by appearing: here the newest message counts as
    /// shown and the chat as read.
    private func reachedNewestMessage() {
        guard unreadOpening == .none, !isMessageThread, loadedReachesNewest, let first = messages.first else { return }
        noteShown(first)
        if canMarkRead, UIApplication.shared.applicationState == .active {
            sendReadEventIfNeeded(for: first)
        }
    }

    /// The count on the down arrow: the chat's unread messages still under the newest message
    /// the viewer has been shown, and all of them before anything was shown. The engine counts
    /// them by the line numbers the phone has (`unreadLineCount(afterSeeing:)`), so a chat
    /// with 300 unread messages says 300 here while the lists say 99+ (2026-12-06, the real
    /// count like Telegram's). It is 0 once the newest message has shown, which is also where
    /// the chat is marked read.
    private func refreshUnreadArrowCount() {
        let unread = channel?.unreadCount.messages ?? 0
        let left: Int
        if unread > 0, !isMessageThread {
            left = channelController.unreadLineCount(afterSeeing: newestShown?.id)
        } else {
            left = unread
        }
        if unreadArrowCount.count != left {
            unreadArrowCount.count = left
        }
    }
    
    private func handleDateChange() {
        guard showScrollToLatestButton == true, let currentDate = currentDate else {
            currentDateString = nil
            return
        }
        
        let dateString = messageListDateOverlay.string(from: currentDate)
        if currentDateString != dateString {
            currentDateString = dateString
        }
    }
    
    private func shouldAnimate(changes: [ListChange<ChatMessage>]) -> AnimationChange {
        if !utils.messageListConfig.messageDisplayOptions.animateChanges || loadingNextMessages || goingToNewestPage {
            return .notAnimated
        }
        
        var skipChanges = true
        var animateChanges = false
        for change in changes {
            switch change {
            case .insert(_, index: _),
                 .remove(_, index: _):
                return .animated
            case let .update(message, index: index):
                if index.row < messages.count,
                   message.messageId != messages[index.row].messageId
                   || message.type == .ephemeral
                   || !message.linkAttachments.isEmpty {
                    skipChanges = false
                    if index.row < messages.count
                        && (
                            message.reactionScoresId != messages[index.row].reactionScoresId
                                && utils.messageListConfig.messageDisplayOptions.shouldAnimateReactions
                        ) {
                        animateChanges = message.linkAttachments.isEmpty
                    }
                }
            default:
                skipChanges = false
            }
        }
        
        if skipChanges {
            return .skip
        }
        
        return animateChanges ? .animated : .notAnimated
    }
    
    private func enableDateIndicator() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.disableDateIndicator = false
        }
    }
    
    private func checkTypingIndicator() {
        guard let channel = channel else { return }
        let shouldShow = !channel.currentlyTypingUsersFiltered(currentUserId: chatClient.currentUserId).isEmpty
            && utils.messageListConfig.typingIndicatorPlacement != .navigationBar
            && channel.config.typingEventsEnabled
        if shouldShow != shouldShowTypingIndicator {
            shouldShowTypingIndicator = shouldShow
        }
    }
    
    private func updateScrolledIdToNewestMessage() {
        if scrolledId != nil {
            scrolledId = nil
        }
        scrolledId = messages.first?.messageId
    }
    
    private func cleanupAudioPlayer() {
        guard utils.composerConfig.isVoiceRecordingEnabled else { return }
        utils.audioPlayer.seek(to: 0)
        utils.audioPlayer.updateRate(.normal)
        utils.audioPlayer.stop()
        utils._audioPlayer = nil
    }
    
    deinit {
        messageCachingUtils.clearCache()
        if messageController == nil {
            utils.channelControllerFactory.clearCurrentController()
            cleanupAudioPlayer()
            ImageCache.shared.trim(toCost: utils.messageListConfig.cacheSizeOnChatDismiss)
            if !channelDataSource.hasLoadedAllNextMessages {
                channelDataSource.loadFirstPage { _ in }
            }
        }
//        if InjectedValues[\.streamChat].appearance.customized == initialTheme {
//          InjectedValues[\.streamChat].appearance.customized = nil
//        }
    }
}

extension ChatMessage: Identifiable {
    
    public var scrollMessageId: String {
        messageId
    }
    
    var messageId: String {
        InjectedValues[\.utils].messageIdBuilder.makeMessageId(for: self)
    }
    
    var baseId: String {
        isDeleted ? "\(id)$deleted" : "\(id)$"
    }
    
    var pinStateId: String {
        pinDetails != nil ? "pinned" : "notPinned"
    }
    
    var repliesCountId: String {
        var repliesCountId = ""
        if replyCount > 0 {
            repliesCountId = "\(replyCount)"
        }

        return repliesCountId
    }
    
    var uploadingStatesId: String {
        var states = imageAttachments.compactMap { $0.uploadingState?.state }
        states += giphyAttachments.compactMap { $0.uploadingState?.state }
        states += videoAttachments.compactMap { $0.uploadingState?.state }
        states += fileAttachments.compactMap { $0.uploadingState?.state }
        
        if states.isEmpty {
            if localState == .sendingFailed {
                return "failed"
            } else {
                return localState?.rawValue ?? "empty"
            }
        }
        
        let strings = states.map { "\($0)" }
        let combined = strings.joined(separator: "-")
        return combined
    }
    
    var reactionScoresId: String {
        var output = ""
        if reactionScores.isEmpty {
            return output
        }
        let sorted = reactionScores.keys.sorted { type1, type2 in
            type1.id > type2.id
        }
        for key in sorted {
            let score = reactionScores[key] ?? 0
            output += "\(key.rawValue)\(score)"
        }
        return output
    }
}

extension ChatChannel {
    
    /// The other members' read marks as one string. The viewer's own is left out
    /// (2026-12-10): no row draws it, and it moves at every open and every few seconds of a
    /// scroll, which showed every message anew each time.
    func readsString(without viewer: String?) -> String {
        reads.filter { $0.user.id != viewer }.map { read in
            "\(read.user.id)-\(read.lastReadAt)"
        }
        .sorted()
        .joined(separator: "-")
    }
}

/// Poppin: the number on the chat's down arrow, the unread messages still under what the viewer
/// has been shown (`ChatChannelViewModel.refreshUnreadArrowCount`). An object of its own, so a
/// count that falls with every row scrolled past redraws the arrow and not the whole list.
public final class UnreadArrowCount: ObservableObject {
    @Published public fileprivate(set) var count = 0
    /// The arrow was tapped from a place deep in the chat and the chat's newest page is on
    /// its way: the arrow is dimmed and a second tap asks nothing
    /// (`ChatChannelViewModel.scrollToLastMessage`).
    @Published public fileprivate(set) var waits = false
}

/// The type of header shown in the chat channel screen.
public enum ChannelHeaderType {
    /// The regular header showing the channel name and members.
    case regular
    /// The header shown in message threads.
    case messageThread
    /// The header shown when someone is typing.
    case typingIndicator
}

enum AnimationChange {
    case animated
    case notAnimated
    case skip
}

let firstMessageKey = "firstMessage"
let lastMessageKey = "lastMessage"

public extension Notification.Name {
    /// Poppin: a bubble asks the open conversation to start a reply. The notification's object
    /// is the message to reply to as the quote it shall be: marked with the part of it the
    /// reply points at (`ChatMessage.quotingChecklistTask`, 2026-11-22).
    static let chatReplyRequested = Notification.Name("poppin.chat.replyRequested")
    /// Poppin (2026-12-25): the app posts it when a channel's folds (`ChatRowFolds`) changed with
    /// no change of its messages, with the channel's id (`ChannelId.id`, in any case) as the
    /// object: that channel's model shows its rows again.
    static let chatRowFoldsChanged = Notification.Name("poppin.chat.rowFoldsChanged")
}
