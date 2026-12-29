//
// Copyright © 2024 Stream.io Inc. All rights reserved.
//

import AVKit
import StreamChat
import SwiftUI
import ShinySwiftUI

public struct MessageContainerView<Factory: ViewFactory>: View {

  
    @EnvironmentObject var viewmodel: ChatChannelViewModel
    @Injected(\.fonts) private var fonts
    @Injected(\.colors) private var colors
    @Injected(\.images) private var images
    @Injected(\.chatClient) private var chatClient
    @Injected(\.utils) private var utils
    @Environment(\.isNewestMessageRow) private var isNewestMessageRow
    /// Poppin: the bubble's place for its readers view; nil where none is drawn.
    @Environment(\.messageReadersPlace) private var readersPlace
    @Environment(\.replyRowInfo) private var replyRowInfo
    @Environment(\.replyViewCoversList) private var replyViewCoversList

    var factory: Factory
    let channel: ChatChannel
    let message: ChatMessage
    var width: CGFloat?
    var showsAllInfo: Bool
    var isInThread: Bool
    var isLast: Bool
    var isLastGroup: Bool
    @Binding var scrolledId: String?
    @Binding var quotedMessage: ChatMessage?
    @Binding var optionalOffset: CGFloat
    var onLongPress: (MessageDisplayInfo) -> Void
    var bypassGrouping: Bool = false
    @State private var frame: CGRect = .zero
    @State private var computeFrame = false
    @State private var offsetX: CGFloat = 0
    @State private var offsetYAvatar: CGFloat = 0
    /// Poppin (2026-12-14): true from the first time this row's time has shown (`offsetDateView`).
    @State private var timeLabelMounted = false

    private let replyThreshold: CGFloat = 60
    private let paddingValue: CGFloat = 8
    // Poppin: the room under a bubble is Messages' (read off Jackie's screenshots, IMG_2035
    // and IMG_2037): 9pt under the last bubble of a run, 1pt between one sender's back to
    // back bubbles. The app's date line and reply numbers are tuned on top of these two.
    private let runBottomGap: CGFloat = 9
    private let bubbleBottomGap: CGFloat = 1

    public init(
        factory: Factory,
        channel: ChatChannel,
        message: ChatMessage,
        width: CGFloat? = nil,
        showsAllInfo: Bool,
        isInThread: Bool,
        isLast: Bool,
        isLastGroup: Bool = false,
        bypassGrouping: Bool = false,
        scrolledId: Binding<String?>,
        quotedMessage: Binding<ChatMessage?>,
        onLongPress: @escaping (MessageDisplayInfo) -> Void,
        optionalOffset: Binding<CGFloat>? = nil
    ) {
        self.factory = factory
        self.channel = channel
        self.message = message
        self.bypassGrouping = bypassGrouping
        self.width = width
        self.showsAllInfo = showsAllInfo
        self.isInThread = isInThread
        self.isLast = isLast
        self.onLongPress = onLongPress
        self.isLastGroup = isLastGroup
        _scrolledId = scrolledId
        _quotedMessage = quotedMessage
        if let optionalOffset {
          self._optionalOffset = optionalOffset
        } else {
          self._optionalOffset = .constant(.zero)
        }
    }
  
    /// Poppin (2026-12-04): the message's time as Messages shows it while the list is slid aside
    /// (`TimeSlideDrag`): level with the bubble, its right edge `TimeSlide.margin` inside the
    /// screen's. It comes in from beyond the edge with the slide and is not drawn at rest. The
    /// bubble it hangs on may itself be moving (the viewer's own, or a swipe to reply), so its
    /// place is worked out from the screen's edge, not from the bubble.
    ///
    /// Poppin (2026-12-14): the time is made when the list is first slid aside under this row, and
    /// kept from then on, so it leaves and comes back with the slide as before. Until that day every
    /// row carried it from the moment it was made (a text, a date formatter and a reader of the
    /// row's place on the screen) and drew it unseen, beyond the screen's edge: part of what a row
    /// costs as it scrolls in, for a slide most scrolls never make.
    @ViewBuilder
    var offsetDateView: some View {
      if optionalOffset < 0 || timeLabelMounted {
        GeometryReader { proxy in
          let f = proxy.frame(in: .global)
          let slid = max(min(optionalOffset, 0), -TimeSlide.reach)
          let centerX = UIScreen.main.bounds.maxX - TimeSlide.margin - TimeSlide.labelWidth / 2 + TimeSlide.reach + slid
          MessageDateView(message: message)
            .frame(width: TimeSlide.labelWidth, alignment: .trailing)
            .opacity(slid < 0 ? 1 : 0)
            .position(x: centerX - f.minX, y: f.midY - f.minY)
        }
        .allowsHitTesting(false)
        .onAppear { timeLabelMounted = true }
      }
    }

    /// Poppin (2026-12-04): how far the list's slide that shows the times moves this row. The
    /// viewer's own bubbles go aside to make room for their times; everyone else's bubbles and the
    /// chat's own lines stay where they are (Messages).
    private var timeSlideShift: CGFloat {
        guard !message.drawsAsChatLine, message.isRightAligned || factory.isSentByCurrentUser(message: message) else {
            return 0
        }
        return max(min(optionalOffset, 0), -TimeSlide.reach)
    }
  
    public var body: some View {
        // Poppin (2026-12-08): the row is cut into islands (`StackIsland`; the law "A long static screen
        // is cut into islands" in the app's rule file). Read inline, the bubble stood in its column, the
        // column in the row's stack and the stack in this body, and a Debug build keeps each level's
        // whole tree by value: ONE row took about 515 KB of the main thread's 1 MB, in every open chat.
        // An island's body runs after its parent's has returned, so the row costs its largest part. A
        // new part of the row goes into the island it belongs to or gets its own, never inline here.
        // In a Release build `StackIsland` hands its part back as it is: that build has no stack to save,
        // so it mounts the views it mounted before the cut (why, and the numbers: StackIsland.swift).
        //
        // Poppin: the readers view stands between the bubble's row and the row's bottom gap, so
        // the faces belong to the bubble above them and the next row keeps its distance.
        VStack(spacing: 0) {
            StackIsland { bubbleRow }
            if let readersPlace = readersPlace {
                factory.makeMessageReadersView(channel: channel, message: message, place: readersPlace)
            }
        }
        // Poppin (2026-12-10): under the reply view the conversation is blurred into soft shapes
        // (`ReplyBackdropModifier`), a blur measured for bubbles of the normal size. A bubble whose
        // words are sized bigger is larger than that blur and stood behind the thread as a blank
        // panel across the screen, so it leaves with the cover and comes back with it. The thread's
        // own rows are not under the cover and stay.
        .opacity(replyViewCoversList && message.textSizePercent != nil ? 0 : 1)
        // Poppin (2026-12-04): the list's slide that shows the times moves the viewer's own row
        // aside (the bubble, what hangs under it and the faces). The row's backdrop stays.
        .offset(x: timeSlideShift)
        .padding(.bottom, rowBottomPadding)
        .padding(.top, isLast ? paddingValue : 0)
        .background(
          Group {
            if message.isPinned {
              Color.black.opacity(0.3)
            }
          }
        )
        .padding(.bottom, isMessagePinned ? paddingValue / 2 : 0)
        .transition(
            factory.isSentByCurrentUser(message: message) ?
                messageListConfig.messageDisplayOptions.currentUserMessageTransition :
                messageListConfig.messageDisplayOptions.otherUserMessageTransition
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("MessageContainerView")
    }

    /// The row's stack: the chat's own line, or the face, the bubble's column and the room beside it.
    /// An island of `body`.
    private var bubbleRow: some View {
        HStack(alignment: .bottom) {
            if message.drawsAsChatLine {
                factory.makeSystemMessageView(message: message)
                  .overlay(
                    offsetDateView
                  )
            } else {
                if message.isRightAligned || factory.isSentByCurrentUser(message: message) {
                    MessageSpacer(spacerWidth: spacerWidth)
                } else {
                    if messageListConfig.messageDisplayOptions.showAvatars(for: channel) || bypassGrouping {
                        factory.makeMessageAvatarView(
                            for: utils.messageCachingUtils.authorInfo(from: message)
                        )
                        .opacity(showsAllInfo || factory.isFirst(message: message) ? 1 : 0)
                        .offset(y: bottomReactionsShown ? offsetYAvatar : 0)
                        .animation(nil)
                        // Poppin: a face that is laid out but not shown does not stop the thread line.
                        // In a row that draws no line no place is told at all (`replyAnchor`).
                        .replyAnchor(drawsThreadLine && (showsAllInfo || factory.isFirst(message: message)) ? .replyFace : nil)
                    }
                }

                StackIsland { bubbleColumn }
                .overlay(
                  Group {
                    if #available(iOS 13.0, *) {
                      offsetX > 0 ?
                      // Poppin: the reply sign stands at the middle of the bubble's height, at its leading
                      // edge, not at its top (Jackie, 2026-12-29: "the icon should be center not top left").
                      // The overlay centers this row. It was a `TopLeftView`.
                      HStack(spacing: 0) {
                        Image(systemName: "arrowshape.turn.up.left.fill")
                          .resizable()
                          .scaledToFit()
                          .frame(width: 12, height: 12)
                          .rotationEffect(.degrees(-44 + offsetX))
                          .padding(8)
                          .background(Color(colors.textLowEmphasis))
                          .clipShape(Circle())
                        Spacer(minLength: 0)
                      }
                      .offset(x: max(-58, -1 * offsetX))
                      .animation(.spring(response: 0.3, dampingFraction: 1.2), value: offsetX)
                      : nil
                    }
                  }
                )

                if !(message.isRightAligned || factory.isSentByCurrentUser(message: message)) {
                    MessageSpacer(spacerWidth: spacerWidth)
                }
            }
        }
        .padding(
            .top,
            topReactionsShown && !isMessagePinned ? messageListConfig.messageDisplayOptions.reactionsTopPadding(message) : 0
        )
        .padding(.horizontal, messageListConfig.messagePaddings.horizontal)
    }

    /// The bubble's column: the pin line, the bubble with its reply count, and what hangs under it.
    /// An island of `bubbleRow`; the bubble and what hangs under it are islands of their own.
    private var bubbleColumn: some View {
        VStack(alignment: message.isRightAligned || factory.isSentByCurrentUser(message: message)  ? .trailing : .leading) {
            if isMessagePinned {
                MessagePinDetailsView(
                    message: message,
                    reactionsShown: topReactionsShown,
                    channel: channel
                )
            }

            VStack(alignment: message.isRightAligned || factory.isSentByCurrentUser(message: message) ? .trailing : .leading, spacing: 0) {
                StackIsland { bubble }
            }
            // Poppin: with its replies right under it, "N Replies" sits beside the line and
            // takes no room (the first reply is placed by `rowBottomPadding`). On the
            // bubble's column, not on the bubble: a tap or a swipe on the label is not
            // the bubble's.
            .modifier(seatedReplyCount)

            replyCountLine

            StackIsland { underBubble }
        }
    }

    /// The bubble with its touches: double tap, long press, swipe to reply. An island of `bubbleColumn`.
    private var bubble: some View {
        messageViewWithOverlays
        .onTapGesture(count: 2) {
          if messageListConfig.doubleTapOverlayEnabled, takesHold {
            handleGestureForMessage(showsMessageActions: true)
          }
        }
        // Poppin (2026-12-09): the list's own hold (`ChatHoldGesture`), not SwiftUI's: that one
        // rang only when the finger lifted on a pushed screen, which the chat is.
        .chatHold {
          if takesHold {
            handleGestureForMessage(showsMessageActions: true)
          }
        }
        .offset(x: min(self.offsetX, maximumHorizontalSwipeDisplacement))
        .environment(\.photoViewerReply, photoViewerReply)
        .environment(\.photoViewerReacts, photoViewerReacts)
        // Poppin: the swipe-to-reply drag lives in its own modifier, so a touch-move on this
        // bubble no longer re-runs the whole row's body (see `ReplySwipeDrag`).
        .modifier(ReplySwipeDrag(
          minimumDistance: minimumSwipeDistance,
          isEnabled: !message.isDeleted && channel.config.repliesEnabled && channel.viewerCanReply
        ) { translation in
          if !channel.config.quotesEnabled {
            return
          }

          if translation == .zero {
            // gesture ended or cancelled
            setOffsetX(value: 0)
          } else {
            dragChanged(to: translation.width)
          }
        })
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("MessageView")
    }

    /// What hangs under the bubble: the thread's replies, the reply shown in the chat, the reactions and
    /// the read mark. An island of `bubbleColumn`: each of them is still a child of the column, with the
    /// column's spacing, as it was inline.
    @ViewBuilder
    private var underBubble: some View {
        if message.replyCount > 0 && !isInThread {
            factory.makeMessageRepliesView(
                channel: channel,
                message: message,
                replyCount: message.replyCount
            )
            .accessibilityElement(children: .contain)
            .accessibility(identifier: "MessageRepliesView")
        }
        if message.showReplyInChannel, !isInThread, let quotedMessage = threadRootContainingReply {
            MessageThreadReplyView(factory: factory, channel: channel, message: message, repliedMessage: quotedMessage)
        }

        if bottomReactionsShown {
            factory.makeBottomReactionsView(message: message, showsAllInfo: showsAllInfo) {
                handleGestureForMessage(
                    showsMessageActions: false,
                    showsBottomContainer: false
                )
            } onLongPress: {
                handleGestureForMessage(showsMessageActions: false)
            }
            .background(
                GeometryReader { proxy in
                    let frame = proxy.frame(in: .local)
                    let height = frame.height
                    Color.clear.preference(key: HeightPreferenceKey.self, value: height)
                }
            )
            .onPreferenceChange(HeightPreferenceKey.self) { value in
                if value != 0 {
                    self.offsetYAvatar = -(value ?? 0)
                }
            }
        }

        // Poppin: only under the conversation's newest message, the way Messages shows
        // "Delivered" (a tick row under every run pushed the next date line ~30pt down).
        //
        // Poppin (2026-12-09): an edited message says "Edited" under its bubble, whoever sent it and
        // wherever it stands in the chat (Jackie's picture of Messages: "Delivered · Edited", the
        // word in the chat's colour). Under the viewer's newest message it stands in the read mark's
        // row, after the mark.
        if showsReadMark || showsEditedMark {
            HStack(spacing: 4) {
                if showsReadMark {
                    factory.makeMessageReadIndicatorView(
                        channel: channel,
                        message: message
                    )
                    // Poppin (2026-12-04): the check sits close under its bubble (Jackie: "keep the
                    // checkmark closer to the messages"). The stack above gives 8 pt; this takes it
                    // down to `gapUnderBubble`. On the mark itself, so a row that draws no mark
                    // keeps its height.
                    .padding(.top, MessageReadIndicatorView.gapUnderBubble - 8)
                }
                if showsEditedMark {
                    MessageEditedMark()
                        .padding(.top, MessageReadIndicatorView.gapUnderBubble - 8)
                }
            }
        }
    }

    /// The read mark stands only under the conversation's newest message, when it is the viewer's.
    private var showsReadMark: Bool {
        showsAllInfo && !message.isDeleted && isNewestMessageRow
            && factory.isSentByCurrentUser(message: message) && channel.config.readEventsEnabled
    }

    /// Poppin (2026-12-09): the row says "Edited" when its message's words were changed after it
    /// was sent (`textUpdatedAt`, the server's `editedAt`). A message that is gone says nothing.
    private var showsEditedMark: Bool {
        messageListConfig.isMessageEditedLabelEnabled && message.textUpdatedAt != nil && !message.isDeleted
    }

    // Extracted from `body`'s `.overlay(...)` chain: the compiler couldn't type-check the
    // two stacked ternaries (each returning `nil` on one branch) inline within a reasonable
    // time. Splitting into its own `@ViewBuilder` property is functionally identical, just
    // faster for the type-checker to resolve.
    @ViewBuilder
    private var reactionAndFailureOverlay: some View {
        ZStack {
            if topReactionsShown {
                factory.makeMessageReactionView(
                    message: message,
                    onTapGesture: {
                        handleGestureForMessage(showsMessageActions: false)
                    },
                    onLongPressGesture: {
                        handleGestureForMessage(showsMessageActions: false)
                    }
                )
            }

            if message.localState == .sendingFailed || message.isBounced {
                SendFailureIndicator()
            }
        }
    }

    // Same extraction as `reactionAndFailureOverlay` above: the type-checker timed out on this
    // `.background(GeometryReader { ... })` once it followed the preceding overlay chain inline.
    //
    // Poppin (2026-12-14): the bubble's place on the screen is read when a touch asks for it
    // (`handleGestureForMessage` sets `computeFrame` and reads `frame` a tenth of a second later),
    // not kept by every row: the reader is there only for that tenth of a second and tells the
    // place as it comes in. Until that day every bubble carried the reader all the time.
    @ViewBuilder
    private var frameTrackingBackground: some View {
        if computeFrame {
            GeometryReader { proxy in
                Color.clear
                    .onAppear {
                        frame = proxy.frame(in: .global)
                    }
            }
        }
    }

    // Further extraction: even with the two properties above, the type-checker still timed out
    // trying to resolve the *rest* of the chain (gesture modifiers, onChange) as one expression
    // continuing straight off `MessageView(...)`. Isolating "MessageView + its overlays/background"
    // into its own property lets the remaining gesture-modifier chain in `body` type-check as a
    // separate, much shorter expression.
    private var messageViewWithOverlays: some View {
        MessageView(
            factory: factory,
            message: message,
            contentWidth: contentWidth,
            isFirst: showsAllInfo,
            scrolledId: $scrolledId
        )
        .overlay(offsetDateView)
        .overlay(reactionAndFailureOverlay)
        .background(frameTrackingBackground)
        .background(replySwipeRegion)
        // Poppin: the thread line starts, stops or turns at this bubble (ReplyThreadLine).
        .replyAnchor(drawsThreadLine ? .bubble : nil)
    }

    /// Poppin (2026-12-14): the list draws a thread line over this row (`ReplyRowLineModifier` gets
    /// the same `ReplyRowInfo.line`). Only then do the bubble and the face tell their places.
    private var drawsThreadLine: Bool {
        replyRowInfo.line != nil
    }

    // Poppin: the bubble owns a right swipe that starts on it (swipe to reply, below); see
    // `MessageListConfig.replySwipeRegion`.
    @ViewBuilder
    private var replySwipeRegion: some View {
        // Not under the reply view: a bubble nobody can see must not decide what a swipe does.
        if let region = messageListConfig.replySwipeRegion,
           !replyViewCoversList,
           channel.config.quotesEnabled,
           channel.viewerCanReply,
           !message.isDeleted {
            region()
        }
    }

    // Poppin: "1 Reply" under a message that loaded messages answer (Messages); a tap opens
    // the thread in the reply view. The count comes from the list (`ReplyRowInfo`). Its own
    // properties for the type checker, like the ones above.
    private var replyCountLabel: some View {
        factory.makeReplyCountView(for: message, count: replyRowInfo.replyCount)
            .onTapGesture {
                withAnimation {
                    quotedMessage = message
                }
            }
    }

    private var seatedReplyCount: some ViewModifier {
        ReplyCountSeat(
            isShown: showsReplyCount && seatsReplyCount,
            isTrailing: replyRowInfo.line?.bubble == .trailing,
            spacing: messageListConfig.replyStyle.countSpacing,
            shift: replyCountShift,
            label: replyCountLabel
        )
    }

    // In the row's column, under the bubble: every case but the seated one.
    @ViewBuilder
    private var replyCountLine: some View {
        if showsReplyCount, !seatsReplyCount {
            replyCountLabel
                .padding(.leading, replyCountShift)
        }
    }

    // With its replies right under it an original says how many only when there are more
    // than the one the eye already sees.
    private var showsReplyCount: Bool {
        replyRowInfo.opensRun ? replyRowInfo.replyCount > 1 : replyRowInfo.replyCount > 0
    }

    // Seated (out of the layout) when the first reply stands right under the bubble; a date
    // line between the two keeps the label in the column and its own distances.
    private var seatsReplyCount: Bool {
        replyRowInfo.opensRun && !replyRowInfo.dateLineFollows
    }

    // Without faces the thread line runs down from the bubble's leading edge, right where
    // the label stands: the label moves in beside it.
    private var replyCountShift: CGFloat {
        guard replyRowInfo.opensRun,
              replyRowInfo.line?.bubble == .leading,
              !(messageListConfig.messageDisplayOptions.showAvatars(for: channel) || bypassGrouping) else {
            return 0
        }
        return messageListConfig.replyStyle.countShiftBesideLine
    }

    // Poppin: under the bubble. Its replies right under it: Messages' distance to the first.
    // The last reply of a run keeps Messages' distance to the message after it. And Messages
    // lets a date line that follows close up to "1 Reply": the row gives the room back (the
    // label itself cannot shrink below nothing).
    private var rowBottomPadding: CGFloat {
        let padding = showsAllInfo || isMessagePinned ? runBottomGap : bubbleBottomGap
        let style = messageListConfig.replyStyle
        if let line = replyRowInfo.line, !replyRowInfo.dateLineFollows {
            if replyRowInfo.opensRun {
                return style.gap(
                    quoteIsTrailing: line.bubble == .trailing,
                    replyIsTrailing: line.nextIsTrailing,
                    rowOpensWithName: replyRowInfo.nextOpensWithName,
                    counted: showsReplyCount
                )
            }
            if replyRowInfo.endsRun, replyRowInfo.messageFollows {
                return max(padding, style.runEndGap)
            }
        }
        guard showsReplyCount, replyRowInfo.dateLineFollows else { return padding }
        return padding - style.countTuckBeforeDate
    }

    // Extracted for the same type-checker-timeout reason as the properties above: a nested
    // `.first(where:) { if ... { .contains { ... } } else { false } }` closure inline in `body`.
    // Finds the thread-root message (if any) whose replies contain this message - used to show
    // a "replied in channel" preview above a top-level copy of a threaded reply.
    private var threadRootContainingReply: ChatMessage? {
        viewmodel.messages.first { candidate in
            guard candidate.isRootOfThread else { return false }
            return candidate.latestReplies.contains { $0.id == message.id }
        }
    }

    private var maximumHorizontalSwipeDisplacement: CGFloat {
        replyThreshold + 30
    }

    private var isMessagePinned: Bool {
        message.pinDetails != nil
    }

    // The avatar-width subtraction must mirror the body's avatar-slot
    // condition (showAvatars(for:) || bypassGrouping, line ~98) — when the
    // slot isn't rendered (e.g. DMs with avatars off), subtracting it anyway
    // would width-cap received bubbles for a slot that doesn't exist.
    private var avatarSlotWidth: CGFloat {
        guard messageListConfig.messageDisplayOptions.showAvatars(for: channel) || bypassGrouping else {
            return 0
        }
        return CGSize.messageAvatarSize.width + messageListConfig.messagePaddings.horizontal
    }

    private var contentWidth: CGFloat {
        let padding: CGFloat = messageListConfig.messagePaddings.horizontal
        let minimumWidth: CGFloat = 240
        let available = max(minimumWidth, (width ?? 0) - spacerWidth) - 2 * padding
        let totalWidth = (message.isRightAligned || factory.isSentByCurrentUser(message: message)) ? available : available - avatarSlotWidth
        return totalWidth
    }

    private var longPressContentWidth: CGFloat {
        let padding: CGFloat = messageListConfig.messagePaddings.horizontal
        let minimumWidth: CGFloat = 240
        let available = max(minimumWidth, (width ?? 0) - (spacerWidth * (4/6))) - 2 * padding
        let totalWidth = (message.isRightAligned || factory.isSentByCurrentUser(message: message)) ? available : available - avatarSlotWidth
        return totalWidth
    }


    private var spacerWidth: CGFloat {
        messageListConfig.messageDisplayOptions.spacerWidth(width ?? 0)
    }

    private var topReactionsShown: Bool {
        if messageListConfig.messageDisplayOptions.reactionsPlacement == .bottom {
            return false
        }
        return reactionsShown
    }
    
    private var bottomReactionsShown: Bool {
        if messageListConfig.messageDisplayOptions.reactionsPlacement == .top {
            return false
        }
        return reactionsShown
    }
    
    private var reactionsShown: Bool {
        !message.reactionScores.isEmpty
            && !message.isDeleted
            && channel.config.reactionsEnabled
    }

    private var messageListConfig: MessageListConfig {
        utils.messageListConfig
    }

    /// Poppin (2026-12-17): the photo viewer offers the reactions wherever a hold on this message does.
    private var photoViewerReacts: Bool {
        channel.config.reactionsEnabled && !message.isDeleted && !message.isBounced && message.localState == nil
    }

    /// Poppin (2026-11-21): Reply in the photo viewer does what a swipe to reply does on this row,
    /// and is nil wherever that swipe does nothing.
    private var photoViewerReply: (() -> Void)? {
        if isInThread, messageListConfig.replyThreadEnabled {
            return nil
        }
        guard channel.config.repliesEnabled, channel.config.quotesEnabled, channel.viewerCanReply, !message.isDeleted, !replyViewCoversList else {
            return nil
        }
        return {
            withAnimation {
                quotedMessage = message
            }
        }
    }

    private func dragChanged(to value: CGFloat) {
        // Poppin: inside the reply view a right swipe does nothing, as in Messages: the row
        // is the thread's already, there is nothing to reply into.
        if isInThread, messageListConfig.replyThreadEnabled {
            return
        }

        let horizontalTranslation = value

        if horizontalTranslation < 0 {
            // prevent swiping to right.
            return
        }

        if horizontalTranslation >= minimumSwipeDistance {
            offsetX = horizontalTranslation
        } else {
            offsetX = 0
        }

        if offsetX > replyThreshold && quotedMessage != message {
            triggerHapticFeedback(style: .medium)
            withAnimation {
                quotedMessage = message
            }
        }
    }

    private var minimumSwipeDistance: CGFloat {
        utils.messageListConfig.messageDisplayOptions.minimumSwipeGestureDistance
    }

    private func setOffsetX(value: CGFloat) {
        withAnimation(.interpolatingSpring(stiffness: 170, damping: 20)) {
            self.offsetX = value
        }
    }

    /// Whether a hold or a double tap opens this message's menu. A deleted message has none.
    /// One exception (2026-12-29): the line "Opened" of a View Once photo or video the app
    /// still holds something for (`openedLineTakesHold`). Read at the touch, never by `body`.
    /// Until then a double tap opened a menu on every deleted line, the hold on none.
    private var takesHold: Bool {
        !message.isDeleted || message.openedLineTakesHold
    }

    private func handleGestureForMessage(
        showsMessageActions: Bool,
        showsBottomContainer: Bool = true
    ) {
        computeFrame = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            computeFrame = false
            triggerHapticFeedback(style: .medium)
            onLongPress(
                MessageDisplayInfo(
                    message: message,
                    frame: frame,
                    contentWidth: longPressContentWidth,
                    isFirst: showsAllInfo,
                    showsMessageActions: showsMessageActions,
                    showsBottomContainer: showsBottomContainer
                )
            )
        }
    }
}

struct SendFailureIndicator: View {

    @Injected(\.colors) private var colors
    @Injected(\.images) private var images

    var body: some View {
        BottomRightView {
            Image(uiImage: images.messageListErrorIndicator)
                .customizable()
                .frame(width: 16, height: 16)
                .foregroundColor(Color(colors.alert))
                .offset(y: 4)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("SendFailureIndicator")
    }
}

public struct MessageDisplayInfo {
    public let message: ChatMessage
    public let frame: CGRect
    public let contentWidth: CGFloat
    public let isFirst: Bool
    public var showsMessageActions: Bool = true
    public var showsBottomContainer: Bool = true
    public var keyboardWasShown: Bool = false

    public init(
        message: ChatMessage,
        frame: CGRect,
        contentWidth: CGFloat,
        isFirst: Bool,
        showsMessageActions: Bool = true,
        showsBottomContainer: Bool = true,
        keyboardWasShown: Bool = false
    ) {
        self.message = message
        self.frame = frame
        self.contentWidth = contentWidth
        self.isFirst = isFirst
        self.showsMessageActions = showsMessageActions
        self.keyboardWasShown = keyboardWasShown
        self.showsBottomContainer = showsBottomContainer
    }
}


extension View {
    func delaysTouches(for duration: TimeInterval = 0.25, onTap action: @escaping () -> Void = {}) -> some View {
        modifier(DelaysTouches(duration: duration, action: action))
    }
}

fileprivate struct DelaysTouches: ViewModifier {
    @State private var disabled = false
    @State private var touchDownDate: Date? = nil
    
    var duration: TimeInterval
    var action: () -> Void
    
    func body(content: Content) -> some View {
        Button(action: action) {
            content
        }
        .buttonStyle(DelaysTouchesButtonStyle(disabled: $disabled, duration: duration, touchDownDate: $touchDownDate))
        .disabled(disabled)
    }
}

fileprivate struct DelaysTouchesButtonStyle: ButtonStyle {
    @Binding var disabled: Bool
    var duration: TimeInterval
    @Binding var touchDownDate: Date?
    
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .onChange(of: configuration.isPressed, perform: handleIsPressed)
    }
    
    private func handleIsPressed(isPressed: Bool) {
        if isPressed {
            let date = Date()
            touchDownDate = date
            
            DispatchQueue.main.asyncAfter(deadline: .now() + max(duration, 0)) {
                if date == touchDownDate {
                    disabled = true
                    
                    DispatchQueue.main.async {
                        disabled = false
                    }
                }
            }
        } else {
            touchDownDate = nil
            disabled = false
        }
    }
}

/// Poppin (2026-11-20): a bubble's swipe-to-reply drag, kept apart from the row. Its live value was a
/// `@GestureState` of `MessageContainerView`, read in that view's body, so every touch-move that began on a
/// bubble re-ran the whole row's body, on a plain vertical scroll too (same disease as the list's
/// `TimeSlideDrag` in MessageListView.swift). Here the live value belongs to this modifier, whose body is
/// the gesture alone; the row hears each change through `onChange` and decides what to do, as before.
///
/// One direction per touch (2026-12-04, Jackie: "i cannot scroll up or down and swipe right at same
/// time"): the drag's first report says whether the touch goes sideways or up and down (`DragAxis`),
/// and that holds until the finger lifts. Only a sideways touch reaches the row, so a scroll that
/// drifts to the right no longer pulls the bubble along, and the list holds still under a sideways
/// touch (`TimeSlideDrag`, which reads the same report).
private struct ReplySwipeDrag: ViewModifier {
    let minimumDistance: CGFloat
    let isEnabled: Bool
    let onChange: (CGSize) -> Void
    @GestureState private var drag = Drag()

    private struct Drag: Equatable {
        var axis: DragAxis?
        var translation: CGSize = .zero
    }

    init(minimumDistance: CGFloat, isEnabled: Bool, onChange: @escaping (CGSize) -> Void) {
        self.minimumDistance = minimumDistance
        self.isEnabled = isEnabled
        self.onChange = onChange
    }

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(
                // Poppin (2026-11-21): in the global space, so its start point can be asked of the
                // photo stacks on screen (`PhotoStackArea`). The row only uses differences.
                DragGesture(minimumDistance: minimumDistance, coordinateSpace: .global)
                    .updating($drag) { value, state, _ in
                        if !isEnabled {
                            return
                        }
                        // A touch that began on a photo stack turns the stack.
                        if PhotoStackArea.contains(value.startLocation) {
                            return
                        }
                        if state.axis == nil {
                            state.axis = DragAxis.of(value.translation)
                        }
                        guard state.axis == .sideways else {
                            return
                        }
                        // Using updating since onEnded is not called if the gesture is canceled.
                        let diff = CGSize(
                            width: value.location.x - value.startLocation.x,
                            height: value.location.y - value.startLocation.y
                        )
                        state.translation = diff == .zero ? .zero : value.translation
                    }
            )
            .onChange(of: drag.translation, perform: { translation in
                onChange(translation)
            })
    }
}
