//
// Copyright © 2024 Stream.io Inc. All rights reserved.
//

import StreamChat
import SwiftUI

/// View that displays the message author and the date of sending.
public struct MessageAuthorAndDateView: View {
    
    @Injected(\.utils) private var utils
    
    var message: ChatMessage
    
    public init(message: ChatMessage) {
        self.message = message
    }
    
    public var body: some View {
        HStack {
            MessageAuthorView(message: message)
                .accessibilityIdentifier("MessageAuthorView")
            if utils.messageListConfig.messageDisplayOptions.showMessageDate {
                MessageDateView(message: message)
                    .accessibilityIdentifier("MessageDateView")
            }
            Spacer()
        }
        .offset(x: 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("MessageAuthorAndDateView")
    }
}

/// View that displays the message author.
public struct MessageAuthorView: View {
  
  @Injected(\.utils) private var utils
  @Injected(\.fonts) private var fonts
  @Injected(\.colors) private var colors
  
  var message: ChatMessage
  
  public init(message: ChatMessage) {
    self.message = message
  }
  
  public var body: some View {
    Text(utils.messageCachingUtils.authorName(for: message))
      .lineLimit(1)
      .font(fonts.footnote)
      .foregroundColor(Color(colors.textLowEmphasis))
  }
}

/// View that displays the sending date of a message.
struct MessageDateView: View {
  @Injected(\.utils) private var utils
  @Injected(\.fonts) private var fonts
  @Injected(\.colors) private var colors
  
  private var dateFormatter: DateFormatter {
    utils.dateFormatter
  }
  
  var message: ChatMessage
  
  
  var body: some View {
    Text(formatChatMessageDate(date: message.createdAt))
      // Poppin (2026-12-04): Messages' size for the times at the list's right edge (11 pt, measured
      // on Jackie's picture: "5:31 PM" is 42 pt wide there; 10 pt before).
      .font(.system(size: 11))
      .foregroundColor(Color(colors.textLowEmphasis))
      .animation(nil)
      .accessibilityIdentifier("MessageDateView")
  }
  
  func formatChatMessageDate(date: Date) -> String {
      let calendar = Calendar.current
      let components = calendar.dateComponents([.day, .month, .hour, .minute], from: date)
      
      let day = components.day ?? 1
      let month = components.month ?? 1
      let hour = components.hour ?? 0
      let minute = components.minute ?? 0
      
      let dateFormatter = DateFormatter()
      
      let currentDate = Date()
      dateFormatter.dateFormat = "h:mm a"
      return dateFormatter.string(from: date)
  }
}

/// View that displays the read indicator for a message.
public struct MessageReadIndicatorView: View {
    /// Poppin (2026-12-04): how far the check sits under its bubble in the message list (Jackie:
    /// "keep the checkmark closer to the messages"; it hung 8 pt under). `MessageContainerView`
    /// places the check by it, and the app's readers' faces, which take the check's place, read it
    /// too, so the row does not move when one gives way to the other.
    public static let gapUnderBubble: CGFloat = 2

    @Injected(\.images) private var images
    @Injected(\.fonts) private var fonts
    @Injected(\.colors) private var colors
    
    var readUsers: [ChatUser]
    var showReadCount: Bool
    var localState: LocalMessageState?
    
    public init(readUsers: [ChatUser], showReadCount: Bool, localState: LocalMessageState? = nil) {
        self.readUsers = readUsers
        self.showReadCount = showReadCount
        self.localState = localState
    }
    
    public var body: some View {
        HStack(spacing: 2) {
            if showReadCount && !readUsers.isEmpty {
                Text("\(readUsers.count)")
                    .font(fonts.footnoteBold)
                    .foregroundColor(colors.tintColor)
                    .accessibilityIdentifier("readIndicatorCount")
            }
            Image(
                uiImage: image
            )
            .customizable()
            .foregroundColor(!readUsers.isEmpty ? colors.tintColor : Color(colors.textLowEmphasis))
            .frame(height: 16)
            .accessibilityIdentifier("readIndicatorCheckmark")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("MessageReadIndicatorView")
        .padding(.vertical, 3)
        .padding(.horizontal, 5)
        .background(
          Color.black.opacity(0.3)
        )
        .clipShape(Capsule())
    }
    
    private var image: UIImage {
        !readUsers.isEmpty ? images.readByAll : (localState == .pendingSend ? images.messageReceiptSending : images.messageSent)
    }
}

/// Poppin (2026-12-09): the word under the bubble of a message whose words were changed after it
/// was sent, in the chat's colour (Jackie's picture of Messages: "Delivered · Edited", the word in
/// blue). `MessageContainerView` places it, beside the read mark where there is one. It opens
/// nothing: the history of an edit was not asked for.
public struct MessageEditedMark: View {
    @Injected(\.fonts) private var fonts
    @Injected(\.colors) private var colors

    public init() { /* Public init. */ }

    public var body: some View {
        Text(L10n.Message.Cell.edited)
            .font(fonts.footnoteBold)
            .foregroundColor(colors.tintColor)
            .accessibilityIdentifier("MessageEditedMark")
    }
}

/// Message spacer view, used for adding space depending on who sent the message..
struct MessageSpacer: View {
    var spacerWidth: CGFloat?
    
    var body: some View {
        Spacer()
            .frame(minWidth: spacerWidth)
            .layoutPriority(-1)
    }
}

/// View that's displayed when a message is pinned.
public struct MessagePinDetailsView: View {
    
    @Injected(\.colors) private var colors
    @Injected(\.images) private var images
    @Injected(\.fonts) private var fonts
    @Injected(\.chatClient) private var chatClient

    var message: ChatMessage
    var reactionsShown: Bool
    /// Poppin (2026-12-04): the chat the bubble is in, to find the pinner's name in.
    var channel: ChatChannel?

    public init(message: ChatMessage, reactionsShown: Bool, channel: ChatChannel? = nil) {
        self.message = message
        self.reactionsShown = reactionsShown
        self.channel = channel
    }
    
    public var body: some View {
        HStack {
            Image(uiImage: images.pin)
                .customizable()
                .frame(maxHeight: 12)
            Text(Self.line(for: message, in: channel, viewer: chatClient.currentUserId))
                .font(fonts.footnote)
        }
        .foregroundColor(colors.tintColor)
        .frame(height: 16)
        .padding(.bottom, reactionsShown ? 16 : 0)
        .padding(.top, 4)
        .accessibilityIdentifier("MessagePinDetailsView")
    }

    /// Poppin (2026-12-04): who pinned it. The server names the pinner by id alone, so every pin read
    /// "Pinned by unknown" (Jackie: "why when i pinned my own messages it said pinned by unknown").
    /// "Pinned by you" for the viewer's own pin; a name when the phone holds one (the pin's own, the
    /// chat's members, the chat's readers); plain "Pinned" when it holds none.
    static func line(for message: ChatMessage, in channel: ChatChannel?, viewer: UserId?) -> String {
        guard let pinner = message.pinDetails?.pinnedBy else { return "Pinned" }
        if let viewer, pinner.id == viewer {
            return "\(L10n.Message.Cell.pinnedBy) you"
        }
        let names: [String?] = [
            pinner.name,
            channel?.lastActiveMembers.first(where: { $0.id == pinner.id })?.name,
            channel?.reads.first(where: { $0.user.id == pinner.id })?.user.name
        ]
        if let name = names.compactMap({ $0 }).first(where: { !$0.isEmpty }) {
            return "\(L10n.Message.Cell.pinnedBy) \(name)"
        }
        return "Pinned"
    }
}

public struct TopLeftView<Content: View>: View {
    
    var content: () -> Content
    
    public init(content: @escaping () -> Content) {
        self.content = content
    }
    
    public var body: some View {
        VStack {
            HStack {
                content()
                Spacer()
            }
            Spacer()
        }
    }
}

extension View {
    
    public func textColor(for message: ChatMessage) -> Color {
        @Injected(\.colors) var colors
        
        if message.isSentByCurrentUser {
            return Color(colors.messageCurrentUserTextColor)
        } else {
            return Color(colors.messageOtherUserTextColor)
        }
    }
}
