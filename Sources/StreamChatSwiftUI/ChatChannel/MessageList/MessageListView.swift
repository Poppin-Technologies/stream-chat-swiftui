//
// Copyright © 2024 Stream.io Inc. All rights reserved.
//

import StreamChat
import SwiftUI
import ShinySwiftUI

public struct MessageListView<Factory: ViewFactory>: View, KeyboardReadable {

    @EnvironmentObject var viewModel: ChatChannelViewModel
    @Injected(\.utils) private var utils
    @Injected(\.chatClient) private var chatClient
    @Injected(\.colors) private var colors
    @Environment(\.messageListTopInset) private var messageListTopInset

    /// Poppin: see `MessageListConfig.composerOverlaysList`.
    private var composerOverlaysList: Bool {
        utils.messageListConfig.composerOverlaysList
    }
    /// Poppin: how far the reserved room under the newest row stops short of the bar (see `body`).
    /// Nothing since 2026-12-10 (6 until then).
    private let composerEdgeTuck: CGFloat = 0

    var factory: Factory
    var channel: ChatChannel
    var messages: LazyCachedMapCollection<ChatMessage>
    var messagesGroupingInfo: [String: [String]]
    @Binding var scrolledId: String?
    @Binding var showScrollToLatestButton: Bool
    @Binding var quotedMessage: ChatMessage?
    @Binding var scrollPosition: String?
    var loadingNextMessages: Bool
    var currentDateString: String?
    var listId: String
    var isMessageThread: Bool
    var shouldShowTypingIndicator: Bool
    
    var onMessageAppear: (Int, ScrollDirection) -> Void
    var onScrollToBottom: () -> Void
    var onLongPress: (MessageDisplayInfo) -> Void
    var onJumpToMessage: ((String) -> Bool)?
    
    @State private var keyboardShown = false
    @State private var pendingKeyboardUpdate: Bool?
    /// Poppin (2026-12-15): how often the list was scrolled toward older messages while the keyboard stood.
    @State private var keyboardScroll = KeyboardScrollAllowance()
    @State private var scrollDirection = ScrollDirection.up
    @State private var newMessagesStartId: String?
    @State private var offsetX: CGFloat = 0.0
    /// Poppin: which call's beat sends the list to the row a chat opens at (`openAtUnread`).
    @State private var unreadOpeningBeat = UnreadOpeningBeat()
    /// Poppin: whether the typing view is mounted as the newest row (see `syncTypingRow`).
    @State private var typingRowShown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var messageRenderingUtil = MessageRenderingUtil.shared
    private var skipRenderingMessageIds = [String]()

    private var dateFormatter: DateFormatter {
        utils.dateFormatter
    }

    private var messageListConfig: MessageListConfig {
        utils.messageListConfig
    }

    private var messageListDateUtils: MessageListDateUtils {
        utils.messageListDateUtils
    }

    private var lastInGroupHeaderSize: CGFloat {
        messageListConfig.messageDisplayOptions.lastInGroupHeaderSize
    }
    
    private var newMessagesSeparatorSize: CGFloat {
        messageListConfig.messageDisplayOptions.newMessagesSeparatorSize
    }

    private let scrollAreaId = "scrollArea"

    public init(
        factory: Factory,
        channel: ChatChannel,
        messages: LazyCachedMapCollection<ChatMessage>,
        messagesGroupingInfo: [String: [String]],
        scrolledId: Binding<String?>,
        showScrollToLatestButton: Binding<Bool>,
        quotedMessage: Binding<ChatMessage?>,
        currentDateString: String? = nil,
        listId: String,
        isMessageThread: Bool = false,
        shouldShowTypingIndicator: Bool = false,
        scrollPosition: Binding<String?> = .constant(nil),
        loadingNextMessages: Bool = false,
        onMessageAppear: @escaping (Int, ScrollDirection) -> Void,
        onScrollToBottom: @escaping () -> Void,
        onLongPress: @escaping (MessageDisplayInfo) -> Void,
        onJumpToMessage: ((String) -> Bool)? = nil
    ) {
        self.factory = factory
        self.channel = channel
        self.messages = messages
        self.messagesGroupingInfo = messagesGroupingInfo
        self.currentDateString = currentDateString
        self.listId = listId
        self.isMessageThread = isMessageThread
        self.onMessageAppear = onMessageAppear
        self.onScrollToBottom = onScrollToBottom
        self.onLongPress = onLongPress
        self.onJumpToMessage = onJumpToMessage
        self.shouldShowTypingIndicator = shouldShowTypingIndicator
        self.loadingNextMessages = loadingNextMessages
        _scrolledId = scrolledId
        _showScrollToLatestButton = showScrollToLatestButton
        _quotedMessage = quotedMessage
        _scrollPosition = scrollPosition
        // Parenthesized: `?:` binds looser than `||`, so the unparenthesized original parsed as
        // `(A||B||C||D) ? unwrap : false` — force-unwrapping `messages.first` whenever ANY of the
        // first three conditions held, including with an empty list.
        if !messageRenderingUtil.hasPreviousMessageSet
            || self.showScrollToLatestButton == false
            || self.scrolledId != nil
            || (messages.first.map { factory.isSentByCurrentUser(message: $0) } ?? false) {
            messageRenderingUtil.update(previousTopMessage: messages.first)
        }
        skipRenderingMessageIds = messageRenderingUtil.messagesToSkipRendering(newMessages: messages)
        if !skipRenderingMessageIds.isEmpty {
            self.messages = LazyCachedMapCollection(
                source: messages.filter { !skipRenderingMessageIds.contains($0.id) },
                map: { $0 }
            )
        }
        if messageListConfig.showNewMessagesSeparator && channel.unreadCount.messages > 0 {
            let index = channel.unreadCount.messages - 1
            if index < messages.count {
                _newMessagesStartId = .init(wrappedValue: messages[index].id)
            }
        } else {
            _newMessagesStartId = .init(wrappedValue: nil)
        }
    }

    public var body: some View {
        ZStack {
          // Poppin: when the composer overlays the list (composerOverlaysList) it arrives as a
          // bottom safe-area inset (the bar, plus the keyboard strip while the keyboard is up).
          // This list is flipped, so the scroll view must ignore that inset itself (SwiftUI
          // would inset the LAYOUT bottom, which renders at the visual top) and reserve the
          // same room at its layout top = visual bottom.
          GeometryReader { geo in
            // Poppin: 14pt stand between the newest bubble (or its read mark) and the field, as
            // in Messages on Jackie's two pictures of 2026-12-10 (8pt until then: "Increase the
            // gap between the last message bubble and the text box ... without moving the text
            // box down"). A row brings 9 under itself (`MessageContainerView.runBottomGap`) and
            // the bar's edge stands 5 over the field (2 in the app's bar modifier, 3 in the
            // composer row): the row's own empty room ends at the bar's edge, none of it under it.
            let bottomInset: CGFloat = composerOverlaysList ? max(0, geo.safeAreaInsets.bottom - composerEdgeTuck) : 0
            let positionAnchor = UnitPoint(x: 0.5, y: bottomInset / max(1, geo.size.height + bottomInset))
            // Poppin: the band of the scroll area in which a row can be seen (`RowVisibility`).
            // It is made of sizes only. This body reads no position: it used to read the list's
            // global frame, so a list that moved on the screen (a chat in a dragged sheet) was
            // drawn again on every frame of the move.
            let sight = rowSight(height: geo.size.height, runsUnder: composerOverlaysList ? geo.safeAreaInsets.bottom : 0)
            ScrollViewReader { scrollView in
                ScrollView {
                    // Poppin (2026-12-31): a lazy stack holds rows only (the app's law of that name,
                    // bug #216's family: SwiftUI's lazy stack can spin the main thread for good in its
                    // own placement over items of very uneven height). The room under the newest row
                    // (it grows by the keyboard's height while the keyboard rises), the Send Later
                    // rows, the typing row and the header's room were lazy items beside the messages
                    // until now. They stand in a plain stack round a lazy stack of the messages.
                    VStack(spacing: 0) {
                      if bottomInset > 0 {
                        // Visual bottom of the flipped list: room for the composer bar overlaying it.
                        Color.clear
                          .frame(height: bottomInset)
                          .id(messageListBottomInsetId)
                      }
                      // Poppin: what the app keeps after the newest message (the viewer's own
                      // messages that wait for their time, Send Later). It comes first in this
                      // flipped stack, so it is the conversation's end and scrolls with it.
                      if !isMessageThread {
                        factory.makeConversationEndView(channel: channel)
                          .flippedUpsideDown()
                      }
                      // Poppin: the typing view as the newest row, right under the newest
                      // message (`TypingIndicatorPlacement.newestRow`).
                      if typingRowShown {
                        factory.makeTypingIndicatorBottomView(
                          channel: channel,
                          currentUserId: chatClient.currentUserId
                        )
                        .flippedUpsideDown()
                      }
                      // Poppin: the newest row that draws as a bubble (one of the chat's own
                      // lines carries no read indicator, so it must not take it from the bubble
                      // above).
                      let newestBubbleId = viewModel.messages.first { !$0.drawsAsChatLine }?.id
                      // Poppin: each bubble's place among the loaded bubbles, for the readers
                      // view under it.
                      let readersPlaces = Self.readersPlaces(in: viewModel.messages)
                      // The messages and nothing else. The scroll targets are these rows: the
                      // list is held by one of them (`ScrollPositionModifier`).
                      LazyVStack(spacing: 0) {
                      ForEach(viewModel.messages, id: \.messageId) { message in
                            var index: Int? = messageListDateUtils.indexForMessageDate(message: message, in: messages)
                            let messageDate: Date? = messageListDateUtils.showMessageDate(for: index, in: messages)
                            let showUnreadSeparator = message.id == newMessagesStartId
                            let showsLastInGroupInfo = showsLastInGroupInfo(for: message, channel: channel)
                            // Poppin: what this row shows of the reply threads (worked out once).
                            let rowInfo = replyRowInfo(for: message)
                          VStack(spacing: 4) {
                            if !isMessageThread && message == messages.last {
                              factory.makeChannelIntroView(channel: channel)
                            }
                            if let m = viewModel.messageWithDates[message.id] {
                              factory.makeMessageTimestampView(date: m)
                            }
                            factory.makeMessageContainerView(
                              channel: channel,
                              message: message,
                              // Poppin (2026-12-15): known on the first pass. It used to come back from a
                              // probe behind the rows, so every row was laid out twice: first as if the
                              // list had no width, then again.
                              width: geo.size.width,
                              showsAllInfo: showsAllData(for: message),
                              isInThread: isMessageThread,
                              scrolledId: $scrolledId,
                              quotedMessage: $quotedMessage,
                              onLongPress: handleLongPress(messageDisplayInfo:),
                              // Poppin: the top-most row's extra top padding only when no date line
                              // sits above it (it pushed that bubble 8pt further off its date
                              // line than every other bubble in the conversation).
                              isLast: !showsLastInGroupInfo && message == messages.last && viewModel.messageWithDates[message.id] == nil,
                              isLastGroup: showsFirstData(for: message),
                              optionalOffset: $offsetX
                            )
                            // Poppin: the read indicator draws only under the newest bubble.
                            .environment(\.isNewestMessageRow, message.id == newestBubbleId)
                            .environment(\.messageReadersPlace, readersPlaces[message.id])
                            .environment(\.replyRowInfo, rowInfo)
                            .onAppear {
                              if index == nil {
                                index = messageListDateUtils.index(for: message, in: viewModel.messages)
                              }
                              if let index = index {
                                onMessageAppear(index, scrollDirection)
                              }
                              // Same law as `isAnonModeOn` below: the shared `utils` outlives every chat screen, so
                              // these hold the factory weakly. As method references (`factory.isFirst`) each kept
                              // the factory, and through it the last chat's screen, until another chat opened.
                              utils.isSentByCurrentUser = { [weak factory] message in
                                factory?.isSentByCurrentUser(message: message) ?? message.isSentByCurrentUser
                              }
                              utils.isAnon = { [weak factory] message in
                                factory?.isFirst(message: message) ?? false
                              }
                            }
                            .onAppear() {
                              // The shared `utils` outlives every chat screen: this closure holds the factory
                              // weakly and nothing else. With a strong capture the whole list view came along,
                              // and the last chat's screen, its view models and its channel controller lived
                              // until another chat opened (measured 2026-11-22, a memory graph).
                              utils.isAnonModeOn = { [weak factory] c in
                                factory?.isAnonModeOn(channel: c) ?? false
                              }
                            }
                            // Poppin: the rows in the viewer's sight, for the count on the down arrow.
                            .modifier(RowVisibility(sight: sight, space: scrollAreaId) { visible in
                              viewModel.handleMessageVisibility(message, visible: visible)
                            })
                            .padding(
                              .top,
                              messageDate != nil ?
                              offsetForDateIndicator(
                                showsLastInGroupInfo: showsLastInGroupInfo,
                                showUnreadSeparator: showUnreadSeparator
                              ) :
                                additionalTopPadding(
                                  showsLastInGroupInfo: showsLastInGroupInfo,
                                  showUnreadSeparator: showUnreadSeparator
                                )
                            )
                            .overlay(
                              (messageDate != nil || showsLastInGroupInfo || showUnreadSeparator) ?
                              VStack(spacing: 0) {
                                messageDate != nil ?
                                factory.makeMessageListDateIndicator(date: messageDate!)
                                  .frame(maxHeight: messageListConfig.messageDisplayOptions.dateLabelSize)
                                : nil
                                
                                showUnreadSeparator ?
                                factory.makeNewMessagesIndicatorView(
                                  newMessagesStartId: $newMessagesStartId,
                                  count: newMessagesCount(for: index, message: message)
                                )
                                : nil
                                
                                showsLastInGroupInfo ?
                                factory.makeLastInGroupHeaderView(for: message)
                                  .frame(maxHeight: lastInGroupHeaderSize)
                                : nil
                                
                                Spacer()
                              }
                              : nil
                            )
                            // Poppin: an original with replies stands apart from the message
                            // before it (Messages): over the sender's name, which the overlay
                            // above pins to this row's top.
                            .padding(
                              .top,
                              rowInfo.replyCount > 0 && rowInfo.followsMessage ? messageListConfig.replyStyle.quoteTopInset : 0
                            )
                            // Poppin: the first reply of a run draws its original above this row
                            // (Messages' reply).
                            .modifier(ReplyContextModifier(
                              factory: factory,
                              channel: channel,
                              message: message,
                              rowOpensWithName: showsLastInGroupInfo,
                              info: rowInfo
                            ))
                            // Poppin (2026-12-04): the drag that shows the times no longer moves the
                            // whole row. Each row moves its own bubble (`MessageContainerView`,
                            // `timeSlideShift`): the viewer's bubbles go aside and everyone else's
                            // stay, as in Messages.
                            .animation(nil, value: messageDate != nil)
                          }
                          // Poppin: the thread line runs over the whole row, its date line included.
                          // It keeps its place while the viewer's bubbles slide aside to show the times.
                          .modifier(ReplyRowLineModifier(channel: channel, info: rowInfo.line))
                          // Poppin: the row a chat opens at tells its height and how far its top
                          // stands from its place, so the list can place it to the point and the
                          // opening ends when it stands there (`openAtUnread`,
                          // `ChatChannelViewModel.unreadOpeningRowMeasured`). Once the opening
                          // has ended the row goes on telling until the viewer takes the list
                          // (`unreadOpeningRestRow`): a bar that comes in over the list then
                          // takes the row down with it.
                          .background(
                            message.id == viewModel.unreadOpeningTarget || message.id == viewModel.unreadOpeningRestRow ?
                            GeometryReader { proxy in
                              Color.clear.preference(
                                key: UnreadOpeningRowPlaceKey.self,
                                value: unreadOpeningRowPlace(
                                  of: message,
                                  height: proxy.size.height,
                                  frame: proxy.frame(in: .named(scrollAreaId)),
                                  sight: sight,
                                  topPadding: messageDate != nil ?
                                    offsetForDateIndicator(showsLastInGroupInfo: showsLastInGroupInfo, showUnreadSeparator: showUnreadSeparator) :
                                    additionalTopPadding(showsLastInGroupInfo: showsLastInGroupInfo, showUnreadSeparator: showUnreadSeparator)
                                )
                              )
                            }
                            : nil
                          )
                          // Poppin (2026-12-12): on iOS 17 the whole row tells its edges, for
                          // the hold by a row (`ChatChannelViewModel.holdPlaceByHand`).
                          .modifier(RowPlace(sight: sight, space: scrollAreaId, moved: rowMoved(message)))
                          .flippedUpsideDown()
                          // Poppin (2026-12-29): the viewer's own new message comes in from the side
                          // of the text box, with the conversation (`ArrivalRide`). Every other row
                          // keeps the fade a row always had.
                          .transition(message.id == viewModel.arrivingRowId ? ArrivalRide.entrance : .opacity)
                          // Poppin (2026-12-29): a row whose message has an end is drawn over the rows round it,
                          // the sooner its end the higher. This list is upside down, so an older row is drawn
                          // over a newer one, and the flame of a message that burns away (the app's
                          // `ChatBurnAway`) went behind the bubble above it.
                          .zIndex(message.expiresAt.map { 10_000_000_000.0 - $0.timeIntervalSinceReferenceDate } ?? 0.0)

                        }
                        .id(listId)
                      }
                      .modifier(ScrollTargetLayoutModifier(enabled: viewModel.keepsPlaceWhilePaging))
                      // Visual top of the flipped list: room for the floating header.
                      Spacer()
                        .frame(height: messageListTopInset)
                    }
                    .modifier(factory.makeMessageListModifier())
                    // Poppin: finds the scroll view that draws these rows, so rows that join
                    // under the screen can wait until the list rests (`ChatChannelViewModel.listMotion`).
                    .background(ScrollMotionProbe(motion: viewModel.listMotion).frame(width: 0, height: 0).allowsHitTesting(false))
                    // Poppin: the scroll offset probe rides BEHIND the rows. As a child of the
                    // scroll view it was a row of its own: 10pt (a GeometryReader's size when nothing
                    // proposes one) plus the stack's 8pt spacing, so every chat kept 18pt of empty room
                    // between its newest message and the bar (Jackie 2026-11-20, "a big gap between the
                    // keyboard and the messages at the bottom"). Same frame, same value.
                    .background(
                        GeometryReader { proxy in
                            let frame = proxy.frame(in: .named(scrollAreaId))
                            let offset = frame.minY
                            Color.clear.preference(key: ScrollViewOffsetPreferenceKey.self, value: offset)
                        }
                    )
                }
                .if(true) { view in
                  Group {
                    if #available(iOS 16.0, *) {
                      view
                        // Poppin (2026-12-15): a first scroll leaves the keyboard up (the rule is below).
                        .scrollDismissesKeyboard(.never)
                    } else {
                      view
                    }
                  }
                }
                // Poppin: bound all the while the list keeps its place under joining pages
                // (`ChatChannelViewModel.keepsPlaceWhilePaging`). To a row id that only the
                // position's modifier watches: the scroll view's own word on its row redraws
                // nothing else, and SwiftUI sees it change (`ChatChannelViewModel.HeldRow`).
                .modifier(ScrollPositionModifier(heldRow: viewModel.heldRow, keepsPlace: viewModel.keepsPlaceWhilePaging, anchor: positionAnchor))
                .coordinateSpace(name: scrollAreaId)
                .onPreferenceChange(ScrollViewOffsetPreferenceKey.self) { value in
                    DispatchQueue.main.async {
                        let offsetValue = value ?? 0
                        let diff = offsetValue - utils.messageCachingUtils.scrollOffset
                        if abs(diff) > 15 {
                            if diff > 0 {
                                if scrollDirection == .up {
                                    scrollDirection = .down
                                }
                            } else if diff < 0 && scrollDirection == .down {
                                scrollDirection = .up
                            }
                        }
                        utils.messageCachingUtils.scrollOffset = offsetValue
                        let scrollButtonShown = offsetValue < -20
                        if scrollButtonShown != showScrollToLatestButton {
                            showScrollToLatestButton = scrollButtonShown
                        }
                        // Poppin (2026-12-15): the keyboard stays through a tap and a first scroll,
                        // and steps down at the third scroll toward older messages (Jackie:
                        // "after few scroll not immediate").
                        if keyboardShown {
                            if keyboardScroll.wentFar(by: diff, at: offsetValue) {
                                keyboardShown = false
                                resignFirstResponder()
                            }
                        } else {
                            keyboardScroll.forget()
                        }
                        if offsetValue > 5 {
                            onMessageAppear(0, .down)
                        }
                    }
                }
                // Poppin: the sideways drag that slides the rows to show their times lives in its own
                // modifier, so a touch-move no longer re-runs this whole body (see `TimeSlideDrag`).
                .modifier(TimeSlideDrag(
                    offsetX: $offsetX,
                    minimumDistance: messageListConfig.messageDisplayOptions.minimumSwipeGestureDistance
                ))
                // Poppin (2026-12-15): the rows move with the composer's card as it unfolds and folds.
                .modifier(RowsFollowComposerCard())
                .flippedUpsideDown()
                .frame(maxWidth: .infinity)
                .clipped()
                // Poppin: a chat with many unread messages takes its first position unseen
                // (`ChatChannelViewModel.unreadOpeningHoldsRows`), then its rows fade in.
                .opacity(viewModel.unreadOpeningHoldsRows ? 0 : 1)
                .animation(.easeOut(duration: 0.12), value: viewModel.unreadOpeningHoldsRows)
                .onAppear {
                    openAtUnread(viewModel.unreadOpeningTarget, in: scrollView, viewHeight: geo.size.height + bottomInset)
                }
                .onChange(of: viewModel.unreadOpeningTarget) { target in
                    openAtUnread(target, in: scrollView, viewHeight: geo.size.height + bottomInset)
                }
                .onPreferenceChange(UnreadOpeningRowPlaceKey.self) { place in
                    guard place.height > 0 else { return }
                    viewModel.unreadOpeningRowMeasured(place.height, off: place.off, foot: place.foot, peek: place.peek)
                    // Again after every report: until the row stands at its place the opening
                    // goes on, and the list is sent there again.
                    openAtUnread(viewModel.unreadOpeningTarget, in: scrollView, viewHeight: geo.size.height + bottomInset)
                }
                .onChange(of: scrolledId) { scrolledId in
                    if let scrolledId = scrolledId {
                        let shouldJump = onJumpToMessage?(scrolledId) ?? false
                        if !shouldJump {
                            return
                        }
                        // Poppin: a newest page that has just taken the list's place is stood on, not
                        // moved to (`ChatChannelViewModel.takeStandOnNewestPage`): at once, and once more
                        // when its rows are laid out. The view model says whether this row is the newest
                        // (2026-12-07): this closure is the one SwiftUI kept from before the change, and
                        // its `messages` are the rows the newest page has just replaced. Compared with
                        // them the stand was never taken, and the move below ended up to 38 points
                        // beside the newest message (seen with some 100 rows loaded under the screen),
                        // which left it under the field with the arrow still up.
                        if viewModel.takeStandOnNewestPage(at: scrolledId) {
                            standOnNewest(scrollView, bottomInset: bottomInset)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                                standOnNewest(scrollView, bottomInset: bottomInset)
                            }
                            return
                        }
                        let anchor = jumpAnchor(viewHeight: geo.size.height + bottomInset)
                        withAnimation {
                            if bottomInset > 0, scrolledId == messages.first?.messageId {
                                // Newest message = the rest position, keeping the room under the bar.
                                scrollView.scrollTo(messageListBottomInsetId, anchor: .top)
                            } else {
                                scrollView.scrollTo(scrolledId, anchor: anchor)
                            }
                        }
                        if scrolledId != messages.first?.messageId {
                            goAgain(to: scrolledId, in: scrollView, anchor: anchor, passes: 2)
                        }
                    }
                }
                .accessibilityIdentifier("MessageListScrollView")
                .if(composerOverlaysList) { view in
                    // Both regions, not just .container: `bottomInset` above is
                    // `geo.safeAreaInsets.bottom`, the union of the composer strip (.container)
                    // and the keyboard strip (.keyboard) while it is up. The reserved row already
                    // holds room for both, so the scroll view must run under both. Ignoring only
                    // .container left SwiftUI keyboard-avoiding this frame as well, so the
                    // keyboard was reserved twice: the newest bubble sat one keyboard height
                    // above the bar (Jackie 09-06, image 3).
                    view.ignoresSafeArea([.container, .keyboard], edges: .bottom)
                }
            }
          }

            if !atNewestMessage {
                // Poppin: the arrow counts the unread messages still under what the viewer has
                // been shown, and reads that from an object of its own (`ScrollToLatestArrow`).
                // It stays up wherever the list rests while the loaded messages end under
                // the chat's newest one (`atNewestMessage`). While the rows wait unseen for
                // the chat's first position it is unseen too, and it fades in with them.
                ScrollToLatestArrow(
                    factory: factory,
                    count: viewModel.unreadArrowCount,
                    onScrollToBottom: onScrollToBottom
                )
                .opacity(viewModel.unreadOpeningHoldsRows ? 0 : 1)
                .animation(.easeOut(duration: 0.12), value: viewModel.unreadOpeningHoldsRows)
                .allowsHitTesting(!viewModel.unreadOpeningHoldsRows)
            }

            if shouldShowTypingIndicator && !typingIsNewestRow {
                factory.makeTypingIndicatorBottomView(
                    channel: channel,
                    currentUserId: chatClient.currentUserId
                )
            }
        }
        .onAppear {
            syncTypingRow(typing: shouldShowTypingIndicator, atNewest: atNewestMessage, animated: false)
        }
        .onChange(of: shouldShowTypingIndicator) { typing in
            syncTypingRow(typing: typing, atNewest: atNewestMessage, animated: true)
        }
        .onChange(of: atNewestMessage) { atNewest in
            syncTypingRow(typing: shouldShowTypingIndicator, atNewest: atNewest, animated: true)
        }
        .onChange(of: messages.count) { m in
          print(messages.first?.text)
        }

        // Poppin: the keyboard comes up, so the viewer writes: the opening lets go of the row
        // it kept in place, before the keyboard moves the rows (`unreadOpeningRestRow`).
        .onReceive(keyboardWillChangePublisher) { visible in
            if visible {
                viewModel.letGoOfUnreadOpeningRow()
            }
        }
        .onReceive(keyboardDidChangePublisher) { visible in
            if currentDateString != nil {
                pendingKeyboardUpdate = visible
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    keyboardShown = visible
                }
            }
        }
        .onChange(of: currentDateString, perform: { dateString in
            if dateString == nil, let keyboardUpdate = pendingKeyboardUpdate {
                keyboardShown = keyboardUpdate
                pendingKeyboardUpdate = nil
            }
        })
        .modifier(factory.makeMessageListContainerModifier())
        // Poppin (2026-12-15): a tap on the list leaves the keyboard up, as in Messages.
        .simultaneousGesture(TapGesture().onEnded({ _ in
          NotificationCenter.default.post(Notification(name: .init(rawValue: Constants.photoPickerDropDown)))
        }))
        .onDisappear {
            messageRenderingUtil.update(previousTopMessage: nil)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("MessageListView")
    }

    /// Poppin: the band in which a row can be seen, in the scroll area's own space
    /// (`scrollAreaId`). The list is flipped, so y = 0 is the list's bottom edge on screen and
    /// y grows upwards. The list runs on under the message field by `runsUnder` points (the
    /// field's top edge is the reader's bottom, `height` over the reader's top) and its
    /// topmost `messageListTopInset` points lie under the chat's floating header: a row can
    /// be seen between the two.
    private func rowSight(height: CGFloat, runsUnder: CGFloat) -> ClosedRange<CGFloat> {
        let top = height + runsUnder - messageListTopInset
        return runsUnder...max(runsUnder, top)
    }

    /// Poppin: sends the list to the chat's first unread message as it opens
    /// (`ChatChannelViewModel.unreadOpeningTarget`), with no animation. The row's top comes to
    /// rest where the chat's first row rests, `messageListTopInset` under the screen's top. The
    /// scroll view is flipped, so its own bottom edge is the screen's top, and `scrollTo` lays
    /// one point of the row on the same point of the screen: the row's top stands at the inset
    /// when that point is 1 - inset / (the screen's height - the row's height). The row tells
    /// its height once it is laid out (`UnreadOpeningRowHeightKey`, kept by the view model);
    /// until then the list goes near. A chat whose unread messages all fit on the screen does
    /// not move. A row that opens with less than a time header and its sender's name has its
    /// place lower by what is missing (`unreadOpeningRowPlace`).
    private func openAtUnread(_ target: MessageId?, in scrollView: ScrollViewProxy, viewHeight: CGFloat) {
        guard let target, let row = viewModel.messages.first(where: { $0.id == target }) else { return }
        let rowId = row.messageId
        let topInset = messageListTopInset
        let viewModel = self.viewModel
        // One beat at a time: a later call has newer numbers and takes over.
        let beat = unreadOpeningBeat
        beat.turn += 1
        let turn = beat.turn
        func go() {
            // Only while the chat still opens: afterwards the list is the viewer's.
            guard viewModel.unreadOpeningTarget == target, beat.turn == turn else { return }
            // The row's own word, told with its height: both change when an older page joins.
            let inset = topInset + viewModel.unreadOpeningRowPeek
            let room = max(1, viewHeight - viewModel.unreadOpeningRowHeight)
            scrollView.scrollTo(rowId, anchor: UnitPoint(x: 0.5, y: 1 - min(0.5, inset / room)))
            // Again on a steady beat until the opening ends (the row stands at its place, or
            // the limit passes): a row that is not laid out yet has no exact place to go to,
            // and a list that is still coming up may not have moved at all. Until 2026-12-05
            // the list was sent five times in the first 0.3 seconds and never again: on a
            // cold start with 37 unread messages none of the five brought the row onto the
            // screen, the opening ended at its limit, and the chat came to rest 7 messages
            // past its first unread one.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: go)
        }
        go()
    }

    /// Poppin (2026-12-06): a jump goes to its message twice more, once the rows on the way
    /// have their real heights. The list is a lazy stack: a move across rows that are not
    /// laid out yet goes by guessed heights and ends beside the message (the first jump
    /// after the app starts: a pinned message stood one row beside its line, and 0 of 5
    /// first searches showed the found message). Only while the list is still asked for that
    /// row (the view model takes `scrolledId` back two seconds after a jump, and a later jump
    /// changes it) and only while the viewer leaves the list alone: a finger on it ends this.
    private func goAgain(to rowId: String, in scrollView: ScrollViewProxy, anchor: UnitPoint, passes: Int) {
        guard passes > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            guard scrolledId == rowId, viewModel.listMotion.isMoving?() != true else { return }
            // The list is sent again: the scroll view follows no row of its own after it.
            viewModel.heldRow.namedByList = false
            withAnimation {
                scrollView.scrollTo(rowId, anchor: anchor)
            }
            goAgain(to: rowId, in: scrollView, anchor: anchor, passes: passes - 1)
        }
    }

    /// Poppin (2026-12-19): where a jump lays its message. The list is flipped and its topmost
    /// `messageListTopInset` points lie under the chat's floating header, so the plain anchor (the row's
    /// top on the screen's top edge) put a jumped-to message under the header: on a tall phone a GIF or
    /// a one line message could not be seen at all (seen from the page of what a chat holds; the pin bar
    /// and the search inside a chat jump this way too). `scrollTo` lays one point of the row on the same
    /// point of the screen, so a row's top stands under the header's edge less its own share of the
    /// screen. With a line's room over it (40 points) a short row stands that far under the header, a row
    /// of a third of the screen stands at its edge, and a taller one keeps most of itself in sight
    /// (measured on an iPhone SE: a link with its card at 57 with 8 points of room, where the header ends
    /// near 66). A place exact for every height needs the row's height, as the opening at the first
    /// unread message has it (`openAtUnread`).
    private func jumpAnchor(viewHeight: CGFloat) -> UnitPoint {
        let plain = messageListConfig.scrollingAnchor
        guard messageListTopInset > 0, viewHeight > 0, plain == .bottom else { return plain }
        return UnitPoint(x: 0.5, y: 1 - min(0.5, (messageListTopInset + 40) / viewHeight))
    }

    /// Poppin (2026-12-05): the viewer is at the chat's newest message. The list rests on its
    /// newest row AND that row is the chat's newest message: a chat opened at a first unread
    /// message deep down, or around a message that was jumped to, holds messages that end
    /// further up (`ChatChannelViewModel.loadedReachesNewest`). There the arrow stays up
    /// wherever the list rests, and a typing row is no row of the list.
    private var atNewestMessage: Bool {
        !showScrollToLatestButton && viewModel.loadedReachesNewest
    }

    /// Poppin: the list's rest position, taken without a move. The newest row is the view
    /// model's: where this is called from, `messages` may still be the rows before a change.
    private func standOnNewest(_ scrollView: ScrollViewProxy, bottomInset: CGFloat) {
        if bottomInset > 0 {
            scrollView.scrollTo(messageListBottomInsetId, anchor: .top)
        } else if let newest = viewModel.messages.first?.messageId {
            scrollView.scrollTo(newest, anchor: messageListConfig.scrollingAnchor)
        }
    }

    /// Poppin (2026-12-12): on iOS 17 a row tells the view model its edges each time they
    /// change (`RowPlace`), so that the list can be held by a row when rows join
    /// (`ChatChannelViewModel.holdPlaceByHand`). Nothing from iOS 18 on.
    private func rowMoved(_ message: ChatMessage) -> ((ClosedRange<CGFloat>?) -> Void)? {
        guard ChatChannelViewModel.holdsPlaceByHand else { return nil }
        let model = self.viewModel
        return { edges in
            model.rowMoved(message, edges: edges)
        }
    }

    /// Poppin: a message that draws as a bubble. One of the chat's own lines is none.
    private static func isBubble(_ message: ChatMessage) -> Bool {
        !message.drawsAsChatLine
    }

    /// Poppin: each bubble's place among the loaded bubbles, for the readers view under it
    /// (`MessageReadersPlace`). The list is newest first. A system or plain error line has no
    /// entry, so nobody stands under it.
    private static func readersPlaces(in messages: LazyCachedMapCollection<ChatMessage>) -> [MessageId: MessageReadersPlace] {
        var newestBubbleAt = [UserId: Date]()
        var newestBubbleSeq = [UserId: Int64]()
        for message in messages where isBubble(message) && newestBubbleAt[message.author.id] == nil {
            newestBubbleAt[message.author.id] = message.createdAt
            newestBubbleSeq[message.author.id] = message.seq
        }
        var places = [MessageId: MessageReadersPlace]()
        var newerBubble: ChatMessage?
        for message in messages where isBubble(message) {
            places[message.id] = MessageReadersPlace(
                newerBubbleAt: newerBubble?.createdAt,
                newestBubbleAt: newestBubbleAt,
                newerBubbleSeq: newerBubble?.seq ?? 0,
                newestBubbleSeq: newestBubbleSeq
            )
            newerBubble = message
        }
        return places
    }

    /// Poppin: the typing view is a row of the list, not a layer over it.
    private var typingIsNewestRow: Bool {
        messageListConfig.typingIndicatorPlacement == .newestRow
    }

    /// Poppin: mounts or unmounts the typing row. People start and stop typing far more often
    /// than a message arrives, and a row that comes or goes under the newest message moves
    /// every row above it. So the row changes only while the list rests at its newest message:
    /// someone reading older messages keeps the list as it stands and gets the change on the
    /// way back down. The view the factory returns therefore has to keep its height when it is
    /// asked to draw with nobody typing.
    private func syncTypingRow(typing: Bool, atNewest: Bool, animated: Bool) {
        let wanted = typing && typingIsNewestRow
        guard wanted != typingRowShown, atNewest else { return }
        guard animated else {
            typingRowShown = wanted
            return
        }
        // In with a soft spring, out faster; Reduce Motion gets a short ease both ways.
        let animation: Animation = reduceMotion || !wanted
            ? .easeOut(duration: 0.18)
            : .spring(response: 0.32, dampingFraction: 0.84)
        withAnimation(animation) {
            typingRowShown = wanted
        }
    }

    private func additionalTopPadding(showsLastInGroupInfo: Bool, showUnreadSeparator: Bool) -> CGFloat {
        var padding = showsLastInGroupInfo ? lastInGroupHeaderSize : 0
        if showUnreadSeparator {
            padding += newMessagesSeparatorSize
        }
        return padding
    }

    private func offsetForDateIndicator(showsLastInGroupInfo: Bool, showUnreadSeparator: Bool) -> CGFloat {
        var offset = messageListConfig.messageDisplayOptions.dateLabelSize
        offset += additionalTopPadding(showsLastInGroupInfo: showsLastInGroupInfo, showUnreadSeparator: showUnreadSeparator)
        return offset
    }
    
    private func newMessagesCount(for index: Int?, message: ChatMessage) -> Int {
        if let index = index {
            return index + 1
        } else if let index = messageListDateUtils.index(for: message, in: messages) {
            return index + 1
        } else {
            return channel.unreadCount.messages
        }
    }

    private func showsAllData(for message: ChatMessage) -> Bool {
        if !messageListConfig.groupMessages {
            return true
        }
        let groupInfo = messagesGroupingInfo[message.id] ?? []
        return groupInfo.contains(firstMessageKey) == true
    }
  
    private func showsFirstData(for message: ChatMessage) -> Bool {
        if !messageListConfig.groupMessages {
            return true
        }
        let groupInfo = messagesGroupingInfo[message.id] ?? []
        return groupInfo.contains(lastMessageKey) == true || factory.isFirst(message: message)
    }

    private func showsLastInGroupInfo(
        for message: ChatMessage,
        channel: ChatChannel
    ) -> Bool {
        guard takesSenderName(message, channel: channel) else {
            return false
        }
        let groupInfo = messagesGroupingInfo[message.id] ?? []
        return groupInfo.contains(lastMessageKey) == true
    }

    /// Poppin (2026-12-13): a sender's name stands over this message when it is the first of
    /// a run (`showsLastInGroupInfo`): in a chat of more than two, over someone else's bubble.
    private func takesSenderName(_ message: ChatMessage, channel: ChatChannel) -> Bool {
        // Poppin: the line an unsent message leaves is nobody's bubble. It names its sender
        // itself, so no name stands over it and no room is kept for one.
        channel.memberCount > 2
            && !message.isSentByCurrentUser
            && !message.isUnsent
            && (lastInGroupHeaderSize > 0)
    }

    /// Poppin (2026-12-13): the room a time header takes over a row, with its gap: a row of
    /// 94 points stood 62 high without it at the standard text size.
    private var timeHeaderRoom: CGFloat { 32 }

    /// Poppin (2026-12-13): what the row a chat opens at tells of itself (`openAtUnread`,
    /// `ChatChannelViewModel.unreadOpeningRowMeasured`).
    ///
    /// Its place: the row's bubble rests at one height under the list's top edge, the room of
    /// a time header and, where the chat names its senders, of a sender's name. A row that
    /// opens with less has its place lower by what is missing (`peek`), and the end of what
    /// the viewer has read shows there.
    ///
    /// Why: the page that brings a chat's first unread message begins at that message, so the
    /// row is the oldest loaded one. It carries the time header every oldest row has
    /// (`ChatChannelViewModel.setupDateMessages`) and its sender's name. The page before it
    /// is asked for as the row is laid out. Mostly it lands after the opening has ended: the
    /// header leaves, and the name with it when the message before is the same sender's, the
    /// row's top sinks by their room and the last read message shows there (7 of 11 cold
    /// opens filmed 2026-12-12). When that page landed first (1 of 11) the row was placed as
    /// it then was, its top at the list's edge: the first unread message stood 32 points
    /// higher, its sender's name right under the bar over the list, and 50 where it had no
    /// name left.
    private func unreadOpeningRowPlace(
        of message: ChatMessage,
        height: CGFloat,
        frame: CGRect,
        sight: ClosedRange<CGFloat>,
        topPadding: CGFloat
    ) -> UnreadOpeningRowPlace {
        let whole = timeHeaderRoom + (takesSenderName(message, channel: channel) ? lastInGroupHeaderSize : 0)
        let opensWith = (viewModel.messageWithDates[message.id] != nil ? timeHeaderRoom : 0) + topPadding
        let peek = max(0, whole - opensWith)
        return UnreadOpeningRowPlace(
            height: height,
            off: (frame.maxY - sight.upperBound + peek).rounded(),
            peek: peek,
            foot: frame.minY.rounded()
        )
    }

    /// Poppin: what a row shows of the reply threads: "N Replies" under it, the thread line
    /// through it, the original above the first reply of a run. A row outside any thread
    /// costs two dictionary reads.
    private func replyRowInfo(for message: ChatMessage) -> ReplyRowInfo {
        guard messageListConfig.replyThreadEnabled, !isMessageThread else { return ReplyRowInfo() }
        let threads = viewModel.replyThreads
        let count = threads.replyCount(of: message.id)
        let isReply = ReplyThreads.isReply(message)
        guard count > 0 || isReply else { return ReplyRowInfo() }

        var info = ReplyRowInfo(replyCount: count)
        let newer = threads.newer(than: message.id).flatMap { threads.loaded[$0] }
        info.dateLineFollows = newer.map { viewModel.messageWithDates[$0.id] != nil } ?? false
        // The first block of a thread (an original with replies, or the outlined original a
        // run away from it brings) keeps its own distance from this row.
        let newerOpensThread = newer.map {
            ReplyThreads.isReply($0) ? threads.joinedAbove($0.id) == nil : threads.replyCount(of: $0.id) > 0
        } ?? false
        info.messageFollows = newer != nil && !info.dateLineFollows && !newerOpensThread
        let followsMessage = viewModel.messageWithDates[message.id] == nil && message != messages.last
        // The reply right under this row that the line goes on to.
        let next = threads.joinedBelow(message.id).flatMap { threads.loaded[$0] }
        let nextIsTrailing = next.map { replySide(of: $0) == .trailing } ?? false
        if isReply {
            let isJoined = threads.joinedAbove(message.id) != nil
            let rootId = threads.rootId(of: message.id)
            // A run away from its original shows it above its first reply.
            let original = isJoined ? nil : threads.message(rootId)
            info.line = ReplyLineInfo(
                entersFromAbove: isJoined,
                leavesBelow: next != nil,
                bubble: replySide(of: message),
                quote: original.map { replySide(of: $0) },
                isReply: true,
                nextIsTrailing: nextIsTrailing
            )
            if original != nil {
                info.quoteId = rootId
                info.quoteReplyCount = threads.replyCount(of: rootId)
                info.followsMessage = followsMessage
            }
        } else {
            info.followsMessage = followsMessage
        }
        if !isReply, let next {
            info.line = ReplyLineInfo(
                entersFromAbove: false,
                leavesBelow: true,
                bubble: replySide(of: message),
                isReply: false,
                nextIsTrailing: nextIsTrailing
            )
            info.nextOpensWithName = showsLastInGroupInfo(for: next, channel: channel)
        }
        return info
    }

    /// Poppin: the side a message stands on. A reply's short preview of its original does not
    /// say whose it is, so the sender's id decides as well.
    private func replySide(of message: ChatMessage) -> ReplyLineInfo.Side {
        let isOwn = message.isRightAligned
            || factory.isSentByCurrentUser(message: message)
            || message.author.id == chatClient.currentUserId
        return isOwn ? .trailing : .leading
    }

    private func handleLongPress(messageDisplayInfo: MessageDisplayInfo) {
        if keyboardShown {
            resignFirstResponder()
            let updatedFrame = CGRect(
                x: messageDisplayInfo.frame.origin.x,
                y: messageDisplayInfo.frame.origin.y,
                width: messageDisplayInfo.frame.width,
                height: messageDisplayInfo.frame.height
            )

            let updatedDisplayInfo = MessageDisplayInfo(
                message: messageDisplayInfo.message,
                frame: updatedFrame,
                contentWidth: messageDisplayInfo.contentWidth,
                isFirst: messageDisplayInfo.isFirst,
                keyboardWasShown: true
            )

            onLongPress(updatedDisplayInfo)
        } else {
            onLongPress(messageDisplayInfo)
        }
    }
  
    func formatDate(date: Date) -> Text {
        let dateFormatter: DateFormatter = {
            let formatter = DateFormatter()
            formatter.dateFormat = "EEEE"
            return formatter
        }()
        
        let timeFormatter: DateFormatter = {
            let formatter = DateFormatter()
            formatter.dateFormat = "h:mm a"
            return formatter
        }()
        let now = Date()
        
        if Calendar.current.isDateInToday(date) {
            return Text("**Today** \(timeFormatter.string(from: date))")
        } else if Calendar.current.isDateInYesterday(date) {
            return Text("**Yesterday** \(timeFormatter.string(from: date))")
        } else if Calendar.current.isDate(date, equalTo: now, toGranularity: .weekOfYear) {
            return Text("**\(dateFormatter.string(from: date))** \(timeFormatter.string(from: date))")
        } else {
          let formatter = DateFormatter()
          formatter.dateFormat = "E, MMM d"
          return Text("**\(formatter.string(from: date))**, \(timeFormatter.string(from: date))")
        }
    }
}

/// Poppin: id of the room MessageListView reserves under an overlaying composer.
let messageListBottomInsetId = "poppin.messageList.bottomInset"

/// Poppin (2026-12-09): the list's position, from iOS 17 on since 2026-12-12 (until then
/// from iOS 18 on). The row the list holds is watched here and nowhere else, so that
/// SwiftUI sees the scroll view's own word on it (`ChatChannelViewModel.HeldRow` says why
/// it must) and nothing but this modifier is drawn again by it. On iOS 17 a row that is
/// named to hold the list through a join comes with its own point (`HeldRow.sendAnchor`).
@available(iOS 17, *)
struct WatchedScrollPosition: ViewModifier {
    @ObservedObject var heldRow: ChatChannelViewModel.HeldRow
    var keepsPlace: Bool
    var anchor: UnitPoint

    func body(content: Content) -> some View {
        content
            .scrollPosition(id: keepsPlace ? $heldRow.id : .constant(nil), anchor: heldRow.sendAnchor ?? anchor)
    }
}

struct ScrollPositionModifier: ViewModifier {
    /// The row the list holds (`ChatChannelViewModel.HeldRow`). It is not watched here:
    /// `WatchedScrollPosition` watches it.
    let heldRow: ChatChannelViewModel.HeldRow
    /// The position is bound only while the list keeps its place under joining pages
    /// (`ChatChannelViewModel.keepsPlaceWhilePaging`).
    var keepsPlace: Bool
    /// Poppin: where the anchored row lands — `.top` unless the composer overlays the list,
    /// in which case the row must sit just above the bar, not at the hidden frame edge.
    var anchor: UnitPoint = .top

    func body(content: Content) -> some View {
        if #available(iOS 17, *) {
            content
                .modifier(WatchedScrollPosition(heldRow: heldRow, keepsPlace: keepsPlace, anchor: anchor))
        } else {
            content
        }
    }
}

/// Poppin (2026-12-12), iOS 17 only (`moved` is nil from iOS 18 on, and nothing is
/// measured): a whole row tells its two edges in the scroll area's space each time they
/// change, in whole points, and nil once it stands outside the list's sight. The scroll
/// view places the WHOLE row when a row is named to it, so the hold by a row needs these
/// edges and not those of the message inside the row, which `RowVisibility` measures:
/// named by the inner edges, the row came to stand 2 to 30 points beside its place (42
/// of 42 joins on a logged walk, iOS 17.5), named by these, 0 to 6 points (18 of 18
/// joins, 2026-12-13).
private struct RowPlace: ViewModifier {
    let sight: ClosedRange<CGFloat>
    let space: String
    let moved: ((ClosedRange<CGFloat>?) -> Void)?

    func body(content: Content) -> some View {
        if #available(iOS 16.0, *), let moved {
            content
                .onGeometryChange(for: ClosedRange<CGFloat>?.self) { proxy in
                    let frame = proxy.frame(in: .named(space))
                    guard frame.maxY > sight.lowerBound, frame.minY < sight.upperBound else { return nil }
                    return frame.minY.rounded()...max(frame.minY.rounded(), frame.maxY.rounded())
                } action: { edges in
                    moved(edges)
                }
        } else {
            content
        }
    }
}

/// Poppin (2026-12-05): tells `ChatChannelViewModel.ListMotion` whether the list is being
/// moved. A view of no size among the rows: the first scroll view above it is the one that
/// draws them, and its own words tell (a finger on it, moving or not, and the run after a
/// finger has let go).
struct ScrollMotionProbe: UIViewRepresentable {
    let motion: ChatChannelViewModel.ListMotion

    func makeUIView(context: Context) -> ProbeView {
        ProbeView(motion: motion)
    }

    func updateUIView(_ view: ProbeView, context: Context) {}

    final class ProbeView: UIView {
        private let motion: ChatChannelViewModel.ListMotion

        init(motion: ChatChannelViewModel.ListMotion) {
            self.motion = motion
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) is not used")
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            var above = superview
            while let view = above, !(view is UIScrollView) {
                above = view.superview
            }
            guard let scrollView = above as? UIScrollView else { return }
            motion.isMoving = { [weak scrollView] in
                guard let scrollView else { return false }
                return scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating
            }
            // Poppin (2026-12-12): iOS 17 holds the list by a row when rows join
            // (`ChatChannelViewModel.holdPlaceByHand`). It asks here where the list's
            // area lies in the scroll view's own space, and moves the offset through this.
            if ChatChannelViewModel.holdsPlaceByHand {
                motion.area = { [weak scrollView] in
                    guard let scrollView else { return nil }
                    let inset = scrollView.adjustedContentInset
                    let end = scrollView.bounds.height - inset.bottom
                    return end > inset.top ? inset.top...end : nil
                }
                motion.shift = { [weak scrollView] points in
                    scrollView?.contentOffset.y += points
                }
            }
        }
    }
}

/// Poppin (2026-12-05): the rows are scroll targets while `enabled`, so the scroll view can
/// name the row at its edge and hold it (`ScrollPositionModifier`). One view type whatever
/// `enabled` says: the list is never built anew when it turns. The paging behaviour that came
/// with it is gone: with the rows as targets all the while a chat stands away from its newest
/// message, it would snap every scroll there to whole screens.
struct ScrollTargetLayoutModifier: ViewModifier {

    var enabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 17, *) {
            content.scrollTargetLayout(isEnabled: enabled)
        } else {
            content
        }
    }
}

public enum ScrollDirection {
    case up
    case down
}

public struct NewMessagesIndicator: View {
            
    @Injected(\.colors) var colors
    
    @Binding var newMessagesStartId: String?
    var count: Int
    
    public init(newMessagesStartId: Binding<String?>, count: Int) {
        _newMessagesStartId = newMessagesStartId
        self.count = count
    }
    
    public var body: some View {
        HStack {
            Text("\(L10n.MessageList.newMessages(count))")
                .foregroundColor(Color(colors.textLowEmphasis))
                .font(.system(size: 12))
                .padding(.all)
        }
        .background(
          ZStack {
            Color(colors.background8).opacity(0.33)
            VisualEffectView()
          }
        )
        .clipShape(Capsule())
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
        .onDisappear {
            newMessagesStartId = nil
        }
    }
}

/// Poppin: the newest call of `MessageListView.openAtUnread`. A reference: taking a turn draws
/// nothing again.
private final class UnreadOpeningBeat {
    var turn = 0
}

/// Poppin: what the row a chat opens at tells of itself (`MessageListView.openAtUnread`).
private struct UnreadOpeningRowPlace: Equatable {
    var height: CGFloat = 0
    /// How far the row's top stands over (+) or under (-) its place, in whole points. Its
    /// place is the lower edge of the chat's header, the top of `MessageListView.rowSight`,
    /// or under it by `peek`.
    var off: CGFloat = 0
    /// How far under that edge the row's place is (`MessageListView.unreadOpeningRowPlace`).
    var peek: CGFloat = 0
    /// Where the row's lower edge lies in the list's own space, in whole points. It moves
    /// only when the list is moved (`ChatChannelViewModel.followUnreadOpeningRow`).
    var foot: CGFloat = 0
}

private struct UnreadOpeningRowPlaceKey: PreferenceKey {
    static var defaultValue = UnreadOpeningRowPlace()

    static func reduce(value: inout UnreadOpeningRowPlace, nextValue: () -> UnreadOpeningRowPlace) {
        let next = nextValue()
        if next.height > value.height {
            value = next
        }
    }
}

/// Poppin: tells when a row comes into the viewer's sight and when it leaves. A lazy stack lays
/// out rows around the screen and keeps them, so a row's appearance only says that it exists.
/// And the list runs on under the chat's header and under the message field, so a row inside
/// the scroll view is not yet a row one can see: iOS 18's `onScrollVisibilityChange` counted
/// the rows under the field, and the arrow's count ran up to two ahead (2026-12-05).
/// In sight means that at least half of the row stands in `sight`, the band between the header
/// and the field in the scroll area's own space (`space`, `MessageListView.rowSight`). The row
/// measures its own place there, its flip included, so the list's body reads no position.
/// A row the stack drops in a jump (the chat's opening, the arrow's tap) is gone before its
/// geometry tells that it left, so its disappearance tells it too.
///
/// The measure tells the row's two edges and nothing else. SwiftUI runs it again when the row
/// moves, not when the band changes, so the band is held against the edges outside it: when
/// the row moves, whenever the band changes (the list's size, the message field's height) and
/// when the row appears again. On 2026-12-05, with the band read inside the measure, the first
/// opening after an install of a chat whose 3 unread messages all fit told no row in sight and
/// the chat was not marked read. Which of the three it was is not known (a band that changed,
/// a row that appeared again, or an old row that left after the new one had told, see
/// `ChatChannelViewModel.handleMessageVisibility`): each is closed here or there.
private struct RowVisibility: ViewModifier {
    let sight: ClosedRange<CGFloat>
    let space: String
    let action: (Bool) -> Void
    @State private var told: RowSightTold

    init(sight: ClosedRange<CGFloat>, space: String, action: @escaping (Bool) -> Void) {
        self.sight = sight
        self.space = space
        self.action = action
        _told = State(initialValue: RowSightTold(sight: sight))
    }

    func body(content: Content) -> some View {
        if #available(iOS 16.0, *) {
            content
                .onGeometryChange(for: ClosedRange<CGFloat>.self) { proxy in
                    let frame = proxy.frame(in: .named(space))
                    return frame.minY.rounded()...max(frame.minY.rounded(), frame.maxY.rounded())
                } action: { edges in
                    told.edges = edges
                    told.tell(action)
                }
                .onChange(of: sight) { sight in
                    told.sight = sight
                    told.tell(action)
                }
                .onAppear { told.tell(action) }
                .onDisappear { told.leave(action) }
        } else {
            content
                .onAppear { action(true) }
                .onDisappear { action(false) }
        }
    }
}

/// Poppin: what a row last measured and told (`RowVisibility`). A reference, so that keeping a
/// measure draws nothing again.
private final class RowSightTold {
    /// The band the row is held against: always the list's newest.
    var sight: ClosedRange<CGFloat>
    /// The row's lower and upper edge in the scroll area's space, in whole points.
    var edges: ClosedRange<CGFloat>?
    private var inSight = false

    init(sight: ClosedRange<CGFloat>) {
        self.sight = sight
    }

    /// Tells `action` when the row came into the band or left it.
    func tell(_ action: (Bool) -> Void) {
        var now = false
        if let edges, edges.upperBound > edges.lowerBound {
            let seen = min(edges.upperBound, sight.upperBound) - max(edges.lowerBound, sight.lowerBound)
            now = seen >= (edges.upperBound - edges.lowerBound) / 2
        }
        guard now != inSight else { return }
        inSight = now
        action(now)
    }

    /// The row is gone: the stack dropped it, or its screen left.
    func leave(_ action: (Bool) -> Void) {
        guard inSight else { return }
        inSight = false
        action(false)
    }
}

/// Poppin: the down arrow with its count. It watches the count itself, so the list around it is
/// not drawn again each time a row scrolls past.
struct ScrollToLatestArrow<Factory: ViewFactory>: View {
    var factory: Factory
    @ObservedObject var count: UnreadArrowCount
    var onScrollToBottom: () -> Void

    var body: some View {
        factory.makeScrollToBottomButton(unreadCount: count.count, onScrollToBottom: onScrollToBottom)
            // The chat's newest page is on its way (a tap from a place deep in the chat): the
            // arrow says so. It keeps its touch, so a tap never falls through to the row under
            // it, and the view model asks nothing for it.
            .opacity(count.waits ? 0.45 : 1)
            .animation(.easeOut(duration: 0.15), value: count.waits)
    }
}

public struct ScrollToBottomButton: View {
    @Injected(\.images) private var images
    @Injected(\.colors) private var colors

    private let buttonSize: CGFloat = 40

    var unreadCount: Int
    var onScrollToBottom: () -> Void

    public var body: some View {
        BottomRightView {
            Button {
                onScrollToBottom()
            } label: {
                Image(systemName: "chevron.down")
                    .renderingMode(.template)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: buttonSize, height: buttonSize)
                    .modifier(ShadowViewModifier(cornerRadius: buttonSize / 2))
                    .foregroundColor(colors.tintColor)
            }
            .padding()
            .overlay(
                unreadCount > 0 ?
                    UnreadButtonIndicator(unreadCount: unreadCount) : nil
            )
        }
        .accessibilityIdentifier("ScrollToBottomButton")
    }
}

struct UnreadButtonIndicator: View {
    @Injected(\.colors) private var colors
    @Injected(\.fonts) private var fonts

    private let size: CGFloat = 16

    var unreadCount: Int

    var body: some View {
        Text("\(unreadCount)")
            .lineLimit(1)
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .font(fonts.footnoteBold)
            .frame(width: unreadCount < 10 ? size : nil, height: size)
            .padding(.horizontal, unreadCount < 10 ? 2 : 6)
            .background(Color(colors.highlightedAccentBackground))
            .cornerRadius(9)
            .foregroundColor(Color(colors.staticColorText))
            .offset(y: -size)
    }
}

public struct DateIndicatorView: View {
    @Injected(\.colors) private var colors
    @Injected(\.fonts) private var fonts

    var dateString: String

    public init(date: Date) {
        dateString = DateFormatter.messageListDateOverlay.string(from: date)
    }

    public init(dateString: String) {
        self.dateString = dateString
    }

    public var body: some View {
        VStack {
            Text(dateString)
                .font(fonts.footnote)
                .padding(.vertical, 4)
                .padding(.horizontal, 8)
                .foregroundColor(.white)
                .background(Color(colors.textLowEmphasis))
                .cornerRadius(16)
                .padding(.all, 8)
            Spacer()
        }
    }
}

struct TypingIndicatorBottomView: View {
    @Injected(\.colors) private var colors
    @Injected(\.fonts) private var fonts

    var typingIndicatorString: String

    var body: some View {
        VStack {
            Spacer()
            HStack {
                TypingIndicatorView()
                Text(typingIndicatorString)
                    .font(.footnote)
                    .foregroundColor(Color(colors.textLowEmphasis))
                Spacer()
            }
            .standardPadding()
            .background(
                // `as Color` pins Color.opacity over View.opacity — the bare chain went
                // ambiguous once the module graph changed under the engine swap.
                Color(colors.background)
                    .opacity(0.3) as Color
            )
            .transition(.swipeUp.animation(.slickEaseIn(duration: 0.3)))
            .accessibilityIdentifier("TypingIndicatorBottomView")
        }
        .accessibilityElement(children: .contain)
    }
}

private class MessageRenderingUtil {

    private var previousTopMessage: ChatMessage?

    static let shared = MessageRenderingUtil()

    var hasPreviousMessageSet: Bool {
        previousTopMessage != nil
    }

    func update(previousTopMessage: ChatMessage?) {
        self.previousTopMessage = previousTopMessage
    }

    func messagesToSkipRendering(newMessages: LazyCachedMapCollection<ChatMessage>) -> [String] {
        let newTopMessage = newMessages.first
        if newTopMessage?.id == previousTopMessage?.id {
            return []
        }

        if newTopMessage?.cid != previousTopMessage?.cid {
            previousTopMessage = newTopMessage
            return []
        }

        var skipRendering = [String]()
        for message in newMessages {
            if previousTopMessage?.id == message.id {
                break
            } else {
                skipRendering.append(message.id)
            }
        }

        return skipRendering
    }
}

/// Poppin (2026-11-20): the list's sideways drag (it slides the viewer's bubbles left to show the
/// times), kept apart from the list. Its live value was a `@GestureState` of `MessageListView`, read in
/// that view's body, so EVERY touch-move of a plain vertical scroll re-ran the whole body: every
/// message's id was built again and every row on screen re-ran its own body. Measured on a chat of 300
/// messages, build 6200: one slow drag with the finger down and almost no new row kept the main thread
/// 42 % busy. Here the live value belongs to this modifier, whose body is the gesture alone, and the
/// list hears of the drag only when the slide itself changes.
///
/// One direction per touch (2026-12-04, Jackie: "when i scroll down I would accidentally swipe left and
/// it show the timestamp", "i cannot scroll up or down and swipe right at same time screen stay put"):
/// the drag's first report says whether the touch goes sideways or up and down (`DragAxis`), and that
/// holds until the finger lifts. A sideways touch slides the times in once it is 10 pt to the left,
/// and the list does not scroll under it (`ScrollHold`). A touch that began up or down scrolls the
/// list and never shows the times, however far it drifts. Until then any 10 pt to the left slid the
/// rows while the list scrolled.
private struct TimeSlideDrag: ViewModifier {
    @Binding var offsetX: CGFloat
    /// The same distance a bubble's swipe to reply waits for (`ReplySwipeDrag`), so both read the
    /// touch's direction from the same report and never disagree.
    let minimumDistance: CGFloat
    @GestureState private var drag = Drag()

    private struct Drag: Equatable {
        var axis: DragAxis?
        var width: CGFloat = 0
    }

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(
                DragGesture(minimumDistance: minimumDistance, coordinateSpace: .global)
                    // `updating`, since `onEnded` is not called when the gesture is cancelled: the
                    // state falls back to its start by itself when the finger lifts.
                    .updating($drag) { value, state, _ in
                        // Poppin (2026-11-21): a touch that began on a photo stack turns the stack.
                        if PhotoStackArea.contains(value.startLocation) {
                            return
                        }
                        if state.axis == nil {
                            state.axis = DragAxis.of(value.translation)
                        }
                        if state.axis == .sideways {
                            state.width = value.translation.width
                        }
                    }
            )
            .onChange(of: drag, perform: { now in
                let slide: CGFloat = now.width <= -10 ? now.width : 0
                guard slide != offsetX else { return }
                withAnimation(.interpolatingSpring(stiffness: 170, damping: 20)) {
                    offsetX = slide
                }
            })
            .modifier(ScrollHold(isOn: drag.axis == .sideways))
    }
}

/// Poppin (2026-12-04): the direction of a touch on the message list, read once from a drag's first
/// report and kept until the finger lifts. Sideways means at least twice as far sideways as up or
/// down (within about 27 degrees of level): a scroll that drifts is not a swipe.
enum DragAxis: Equatable {
    case sideways
    case upDown

    static func of(_ translation: CGSize) -> DragAxis {
        abs(translation.width) >= 2 * abs(translation.height) ? .sideways : .upDown
    }
}

/// Poppin (2026-12-04): the numbers of the slide that shows the times, after Messages (Jackie's
/// picture of 2026-12-04: a grey time at the right edge beside every bubble, the viewer's bubbles
/// moved aside to make room, everyone else's not moved).
enum TimeSlide {
    /// How far the viewer's bubbles go aside.
    static let reach: CGFloat = 64
    /// From the screen's edge to the time's right edge.
    static let margin: CGFloat = 20
    /// Room for the widest time ("12:59 PM" at 11 pt is 49 pt), set against its right edge.
    static let labelWidth: CGFloat = 56
}

/// Poppin (2026-12-04): holds the list still while a sideways drag is on. Before iOS 16 a list has no
/// such switch and scrolls as it did.
private struct ScrollHold: ViewModifier {
    let isOn: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 16.0, *) {
            content.scrollDisabled(isOn)
        } else {
            content
        }
    }
}
