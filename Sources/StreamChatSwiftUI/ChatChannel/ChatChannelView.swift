//
// Copyright © 2024 Stream.io Inc. All rights reserved.
//

import StreamChat
import SwiftUI
import ShinySwiftUI

/// View for the chat channel.
public struct ChatChannelView<Factory: ViewFactory>: View, KeyboardReadable {
    @Injected(\.colors) private var colors
    @Injected(\.utils) private var utils
    @Injected(\.chatClient) private var chatClient

    @StateObject private var viewModel: ChatChannelViewModel

    @Environment(\.presentationMode) var presentationMode
    /// Poppin: the app says a page covers this screen where no disappear says it
    /// (`ChatScreenCovered.swift`).
    @Environment(\.chatScreenIsCovered) private var screenIsCovered
    /// Poppin: what the app says lies under the floating header at the list's top. The list
    /// gets what is left of it under the chat's top bar (`listTopInset`).
    @Environment(\.messageListTopInset) private var messageListTopInset
    @State private var topBarHeight: CGFloat = 0

    @State private var messageDisplayInfo: MessageDisplayInfo?
    @State private var keyboardShown = false
    @State private var tabBarAvailable: Bool = false
    /// Poppin (2026-12-15): the keyboard stands still and whole (not on its way up or down).
    @State private var keyboardStands = false
    /// Poppin (2026-12-15): a message's menu closed and keeps its blurred picture until the
    /// keyboard it took stands again.
    @State private var menuWaitsForKeyboard = false

    private func closeMenuThatWaited() {
        guard menuWaitsForKeyboard else { return }
        menuWaitsForKeyboard = false
        viewModel.reactionsShown = false
        messageDisplayInfo = nil
    }

    private var factory: Factory

    public init(
        viewFactory: Factory = DefaultViewFactory.shared,
        viewModel: ChatChannelViewModel? = nil,
        channelController: ChatChannelController,
        messageController: ChatMessageController? = nil,
        scrollToMessage: ChatMessage? = nil,
        chatTheme: Appearance? = nil
    ) {
        if let chatTheme {
          InjectedValues[\.streamChat].appearance.customized = chatTheme
        }
        _viewModel = StateObject(
            wrappedValue: viewModel ?? ViewModelsFactory.makeChannelViewModel(
                with: channelController,
                messageController: messageController,
                scrollToMessage: scrollToMessage
            )
        )
        factory = viewFactory
    }

    public var body: some View {
        ZStack(alignment: .top) {
            if let channel = viewModel.channel {
                // Poppin (2026-12-08): the header and the chat under it are each read in a body of
                // their own in a Debug build (`StackIsland`, Utils), and so are the conversation and
                // the composer inside `conversationColumn`. Read inline, this body kept the whole
                // screen by value and copied it once per modifier below: 157 KB in this one frame,
                // about 345 KB with its closures, of the main thread's 1 MB. A Release build mounts
                // the views it mounted before. A new part of the screen goes in as an island.
                StackIsland { factory.makeChannelHeader(channel: channel, viewmodel: viewModel) }
                  // Poppin (2026-12-09): the header steps back while a message's menu is up, so the
                  // whole page lies blurred behind the held message, as in Apple Messages (the
                  // menu's backdrop is a picture of the whole window, this header in it). It used
                  // to stay sharp over the blur, and its back button took taps under the menu.
                  // Poppin (2026-12-15): while the menu waits for the keyboard the header is back
                  // already, at once, under the menu's picture: nothing blinks when the picture goes.
                  .opacity(viewModel.reactionsShown && !menuWaitsForKeyboard ? 0 : 1)
                  .allowsHitTesting(!viewModel.reactionsShown)
                  .animation(.easeOut(duration: 0.2), value: viewModel.reactionsShown)
                  .zIndex(99)
                StackIsland { conversationColumn(for: channel) }
            } else if let failure = viewModel.channelLoadFailure {
                // Copy per failure (offline / busy / cooldown / generic); Retry for every case.
                VStack(spacing: 12) {
                    Text(failure.title)
                        .foregroundColor(Color(colors.textLowEmphasis))
                    if let subtitle = failure.subtitle {
                        Text(subtitle)
                            .font(.footnote)
                            .foregroundColor(Color(colors.textLowEmphasis))
                            .multilineTextAlignment(.center)
                    }
                    Button {
                        viewModel.retryChannelLoad()
                    } label: {
                        Text("Retry")
                            .bold()
                            .foregroundColor(colors.tintColor)
                    }
                }
                .padding(.horizontal, 32)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                factory.makeChannelLoadingView()
            }
        }
        .edgesIgnoringSafeArea(.top)
        .navigationBarTitleDisplayMode(factory.navigationBarDisplayMode())
        .onReceive(keyboardWillChangePublisher, perform: { visible in
            keyboardShown = visible
            keyboardStands = false
        })
        .onReceive(keyboardDidChangePublisher, perform: { visible in
            keyboardStands = visible
            if visible {
                closeMenuThatWaited()
            }
        })
        .onAppear {
            viewModel.onViewAppear()
            // Poppin: built under a page (`chatScreenIsCovered`), it rests until uncovered.
            if screenIsCovered {
                viewModel.onViewDissappear()
            }
            if utils.messageListConfig.becomesFirstResponderOnOpen {
                keyboardShown = true
            }
        }
        .onDisappear {
            viewModel.onViewDissappear()
        }
        // Poppin: a chat drawn in the app's root gets no disappear when a page is pushed over
        // it. Covered, it rests as a covered pushed chat does; uncovered, it catches up.
        .onChange(of: screenIsCovered, perform: { covered in
            if covered {
                viewModel.onViewDissappear()
            } else {
                viewModel.onViewAppear()
            }
        })
        .navigationBarHidden(true)
        .onChange(of: presentationMode.wrappedValue, perform: { newValue in
            if newValue.isPresented == false {
                viewModel.onViewDissappear()
            } else {
                viewModel.setActive()
            }
        })
        .background(
            isIphone ?
                Color.clear.background(
                    TabBarAccessor { _ in
                        self.tabBarAvailable = utils.messageListConfig.handleTabBarVisibility
                    }
                )
                .allowsHitTesting(false)
                : nil
        )
        .padding(.bottom, keyboardShown || !tabBarAvailable || generatingSnapshot ? 0 : bottomPadding)
        .ignoresSafeArea(.container, edges: tabBarAvailable ? .bottom : [])
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ChatChannelView")
        .holdsViewers()
        .environmentObject(viewModel)
        // Poppin (2026-11-22): what a tap on a photo under Invisible Ink holds for (`ChatInkReveals`).
        .environment(\.chatInkScreen, viewModel)
    }

    // MARK: - Poppin: conversation + composer pieces

    /// Poppin (2026-12-08): the chat under its header: the top bar, the conversation, the
    /// composer and what the screen lays over them. `body` mounts it as an island.
    private func conversationColumn(for channel: ChatChannel) -> some View {
        VStack(spacing: 0) {
            factory.makeChannelTopBar(channel: channel)
                .background(GeometryReader { bar in
                    Color.clear.preference(key: ChannelTopBarHeightKey.self, value: bar.size.height)
                })
                .onPreferenceChange(ChannelTopBarHeightKey.self) { topBarHeight = $0 }
            // Poppin: with composerOverlaysList the composer is a bottom safe-area inset
            // of the conversation, not a sibling below it — the list extends under the
            // bar (which frosts the bubbles sliding beneath it, like Messages) and
            // MessageListView reserves the bar's live height (keyboard, quoted header,
            // attachment tray) at its visual bottom.
            if overlaysComposer {
                if #available(iOS 15.0, *) {
                    StackIsland { conversationArea(for: channel) }
                        .safeAreaInset(edge: .bottom, spacing: 0) {
                            StackIsland { composerView }
                        }
                } else {
                    StackIsland { conversationArea(for: channel) }
                }
            } else {
                StackIsland { conversationArea(for: channel) }
            }

            Text("")
                .navigationBarTitleDisplayMode(.inline)
                .frame(width: 0, height: 0)
                .fixedSize()
                .navigationBarBackButtonHidden(viewModel.reactionsShown)
                .if(viewModel.reactionsShown, transform: { view in
                    view.navigationBarHidden(true)
                })
                .if(viewModel.reactionsShown, transform: { view in
                    view.navigationBarHidden(true)
                })
                .if(!viewModel.reactionsShown, transform: { view in
                    view.navigationBarHidden(false)
                })
                .if(viewModel.channelHeaderType == .messageThread) { view in
                    view.modifier(factory.makeMessageThreadHeaderViewModifier())
                }
                .animation(nil)

            if !overlaysComposer {
                StackIsland { composerView }
                    .padding(.top, -4)
            }

            NavigationLink(
                isActive: $viewModel.threadMessageShown
            ) {
                if let message = viewModel.threadMessage {
                    let threadDestination = factory.makeMessageThreadDestination()
                    threadDestination(channel, message)
                } else {
                    EmptyView()
                }
            } label: {
                EmptyView()
            }
        }
        .accentColor(colors.tintColor)
        .overlay(
            viewModel.reactionsShown ?
                factory.makeReactionsOverlayView(
                    channel: channel,
                    currentSnapshot: viewModel.currentSnapshot!,
                    messageDisplayInfo: messageDisplayInfo!,
                    onBackgroundTap: {
                        // Poppin (2026-12-15): the keyboard is on its way back (the menu asked for
                        // it as it left). The menu's blurred picture stays until the keyboard
                        // stands, so the page's drop and rise are never seen (Jackie: "keyboard
                        // pop up and down no smooth"). 0.7 s at most, should no keyboard come.
                        if messageDisplayInfo?.keyboardWasShown == true, !keyboardStands {
                            becomeFirstResponder()
                            menuWaitsForKeyboard = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                                closeMenuThatWaited()
                            }
                        } else {
                            viewModel.reactionsShown = false
                            messageDisplayInfo = nil
                        }
                    }, onActionExecuted: { actionInfo in
                        viewModel.messageActionExecuted(actionInfo)
                        messageDisplayInfo = nil
                    }
                )
                .transition(.identity)
                .edgesIgnoringSafeArea(.all)
                : nil
        )
        .background(
            factory.makeMessageListBackground(
                colors: colors,
                isInThread: false
            )
        )
    }

    /// Poppin (2026-12-06): the part of the list's top that lies under the floating header.
    /// A top bar that shows (a pinned message, the search field's seat) stands over the list
    /// in one column and pushes it down by its height, so that much less of the list is
    /// covered: none of it under a pinned bar. Until now the list always kept the whole room,
    /// and a chat with a pinned bar opened with its first unread message two rows low: its
    /// place was counted from the header, 120 points over the list's real top edge.
    private var listTopInset: CGFloat {
        max(0, messageListTopInset - topBarHeight)
    }

    /// True when the composer overlays the list (`safeAreaInset` is iOS 15+).
    private var overlaysComposer: Bool {
        if #available(iOS 15.0, *) {
            return utils.messageListConfig.composerOverlaysList
        }
        return false
    }

    @ViewBuilder
    private func conversationArea(for channel: ChatChannel) -> some View {
        if viewModel.awaitsFirstMessages {
            // Poppin (2026-12-08): the chat is known and its first messages are on their way.
            // The loading view stands in the list's own place: the header and the composer
            // are up from the first frame, and only the list's content changes when the
            // messages come. Before, this was an empty room, or one stray message alone (the
            // one a push or the socket had brought) until the chat's page came.
            factory.makeChannelLoadingView()
                .environment(\.channelLoadingStandsInList, true)
        } else if !viewModel.messages.isEmpty {
            MessageListView(
                factory: factory,
                channel: channel,
                messages: viewModel.messages,
                messagesGroupingInfo: viewModel.messagesGroupingInfo,
                scrolledId: $viewModel.scrolledId,
                showScrollToLatestButton: $viewModel.showScrollToLatestButton,
                quotedMessage: $viewModel.quotedMessage,
                currentDateString: viewModel.currentDateString,
                listId: viewModel.listId,
                isMessageThread: viewModel.isMessageThread,
                shouldShowTypingIndicator: viewModel.shouldShowTypingIndicator,
                scrollPosition: $viewModel.scrollPosition,
                loadingNextMessages: viewModel.loadingNextMessages,
                onMessageAppear: viewModel.handleMessageAppear(index:scrollDirection:),
                onScrollToBottom: viewModel.scrollToLastMessage,
                onLongPress: { displayInfo in
                    messageDisplayInfo = displayInfo
                    withAnimation {
                        viewModel.showReactionOverlay(for: AnyView(self))
                    }
                },
                onJumpToMessage: viewModel.jumpToMessage(messageId:)
            )
            .environment(\.messageListTopInset, listTopInset)
            .modifier(ReplyBackdropModifier(
                enabled: utils.messageListConfig.replyThreadEnabled,
                covered: replyThreadShown,
                radius: utils.messageListConfig.replyStyle.backdropBlurRadius
            ))
            .overlay(
                viewModel.currentDateString != nil ?
                    factory.makeDateIndicatorView(dateString: viewModel.currentDateString!)
                    : nil
            )
            // Poppin (2026-12-11): the reply view lies over the list, so it takes the list's
            // own top inset. It read the screen's whole inset: in a chat with a pinned bar,
            // where the list starts under that bar, it drew the header's glass as an empty
            // band under the bar whenever the thread was taller than the room it counted.
            .overlay(replyThreadOverlay(for: channel).environment(\.messageListTopInset, listTopInset))
            // Poppin (2026-12-11): a chat with many unread messages lays its rows out unseen
            // until the list stands at the first of them. The loading view stands over them
            // meanwhile (`ChatChannelViewModel.unreadOpeningShowsLoading`): the same view the
            // chat shows while its first messages are on their way, in the same place.
            .overlay(
                ZStack {
                    if viewModel.unreadOpeningShowsLoading {
                        factory.makeChannelLoadingView()
                            .environment(\.channelLoadingStandsInList, true)
                            .transition(.asymmetric(insertion: .identity, removal: .opacity))
                    }
                }
                .animation(.easeOut(duration: 0.12), value: viewModel.unreadOpeningShowsLoading)
                .allowsHitTesting(false)
            )
        } else {
            ZStack {
                factory.makeEmptyMessagesView(for: channel, colors: colors)
                if viewModel.shouldShowTypingIndicator {
                    if utils.messageListConfig.typingIndicatorPlacement == .newestRow {
                        // Poppin: no list to be the newest row of yet, so the view rests where
                        // the first message will land.
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            factory.makeTypingIndicatorBottomView(
                                channel: channel,
                                currentUserId: chatClient.currentUserId
                            )
                        }
                    } else {
                        factory.makeTypingIndicatorBottomView(
                            channel: channel,
                            currentUserId: chatClient.currentUserId
                        )
                    }
                }
            }
        }
    }

    /// Poppin: while a reply is being written the conversation gives way to that thread
    /// (Messages). It covers the list only: the composer stays above it, the header over it.
    private var replyThreadShown: Bool {
        utils.messageListConfig.replyThreadEnabled && viewModel.quotedMessage != nil
    }

    @ViewBuilder
    private func replyThreadOverlay(for channel: ChatChannel) -> some View {
        if replyThreadShown {
            factory.makeReplyThreadView(
                channel: channel,
                viewModel: viewModel,
                onLongPress: { displayInfo in
                    // As the list does for its own rows: the keyboard steps down for the menu
                    // and comes back when the menu closes.
                    var displayInfo = displayInfo
                    if keyboardShown {
                        resignFirstResponder()
                        displayInfo.keyboardWasShown = true
                    }
                    messageDisplayInfo = displayInfo
                    withAnimation {
                        viewModel.showReactionOverlay(for: AnyView(self))
                    }
                }
            )
            .transition(.opacity)
        }
    }

    private var composerView: some View {
        factory.makeMessageComposerViewType(
            with: viewModel.channelController,
            messageController: viewModel.messageController,
            quotedMessage: $viewModel.quotedMessage,
            editedMessage: $viewModel.editedMessage,
            onMessageSent: viewModel.scrollToLastMessage
        )
        .opacity((
            utils.messageListConfig.messagePopoverEnabled && messageDisplayInfo != nil && !viewModel
                .reactionsShown && viewModel.channel?.isFrozen == false
        ) ? 0 : 1)
    }

    private var generatingSnapshot: Bool {
        tabBarAvailable && messageDisplayInfo != nil && !viewModel.reactionsShown
    }

    private var bottomPadding: CGFloat {
        let bottomPadding = topVC()?.view.safeAreaInsets.bottom ?? 0
        return bottomPadding
    }
}

/// Poppin: behind the reply view the conversation is a blur of its own bubbles (Messages): a
/// real blur, so a black chat stays black, and its rows are told they are covered. With the
/// reply view off the list is left exactly as it was. `enabled` is a setting that never
/// changes while the app runs, so the branch cannot flip under a live list (a flip would
/// rebuild it); what animates is the radius.
private struct ReplyBackdropModifier: ViewModifier {
    var enabled: Bool
    var covered: Bool
    var radius: CGFloat

    func body(content: Content) -> some View {
        if enabled {
            content
                .blur(radius: covered ? radius : 0)
                .environment(\.replyViewCoversList, covered)
        } else {
            content
        }
    }
}

extension PresentationMode: Equatable {

    public static func == (lhs: PresentationMode, rhs: PresentationMode) -> Bool {
        lhs.isPresented == rhs.isPresented
    }
}

/// Poppin: how tall the chat's top bar stands over the list (`ChatChannelView.listTopInset`).
private struct ChannelTopBarHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
