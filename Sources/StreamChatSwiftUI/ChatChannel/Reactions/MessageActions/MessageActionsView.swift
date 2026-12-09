//
// Copyright © 2024 Stream.io Inc. All rights reserved.
//

import SwiftUI

/// Poppin (2026-12-09): the hold menu's list as it is drawn, in ONE place. The overlay that
/// places the list under a held message reads its height here, so the two cannot drift apart
/// (the overlay used to reckon 42 pt a row by itself).
public enum MessageActionsLayout {
    /// The list's width: the system menu's.
    public static let width: CGFloat = 250
    public static let rowHeight: CGFloat = 44
    /// The band between two groups of rows.
    public static let groupGap: CGFloat = 8
    public static let cornerRadius: CGFloat = 14

    static var hairline: CGFloat {
        1 / UIScreen.main.scale
    }

    private static let respondIds: Set<String> = [
        MessageActionId.reply, MessageActionId.threadReply, MessageActionId.pin,
        MessageActionId.unpin, MessageActionId.markUnread
    ]

    private static let cautionIds: Set<String> = [
        MessageActionId.flag, MessageActionId.mute, MessageActionId.unmute
    ]

    /// The rows in their groups, set apart as Apple Messages sets its own: what answers the
    /// message, what is done with its words, and last what cannot be taken back or acts
    /// against its sender. Inside a group the rows keep the order they came in. A message
    /// that was not sent keeps its short list whole (its first row can be a title).
    public static func groups(of actions: [MessageAction]) -> [[MessageAction]] {
        if actions.isEmpty {
            return []
        }
        if actions.contains(where: { $0.id == MessageActionId.resend }) {
            return [actions]
        }
        var respond = [MessageAction]()
        var content = [MessageAction]()
        var caution = [MessageAction]()
        for action in actions {
            if action.isDestructive || cautionIds.contains(action.id) {
                caution.append(action)
            } else if respondIds.contains(action.id) {
                respond.append(action)
            } else {
                content.append(action)
            }
        }
        return [respond, content, caution].filter { !$0.isEmpty }
    }

    /// The list's height for these rows.
    public static func height(of actions: [MessageAction]) -> CGFloat {
        let groups = groups(of: actions)
        let rows = groups.reduce(0) { $0 + $1.count }
        let hairlines = groups.reduce(0) { $0 + max($1.count - 1, 0) }
        return CGFloat(rows) * rowHeight
            + CGFloat(hairlines) * hairline
            + CGFloat(max(groups.count - 1, 0)) * groupGap
    }
}

/// View for the message actions.
///
/// Poppin (2026-12-09): drawn as Apple Messages draws its own (Jackie: "i want the design to
/// be like apple aswell the reply etc keep same features but change UI/UX"): ONE rounded list
/// as wide as the system's menu, a row's words at its leading edge and its symbol at the
/// trailing one, a hairline between two rows and a band between two groups, and the row under
/// a finger lit. The rows and what they do are the ones the factory hands in.
@available(iOS 15.0, *)
public struct MessageActionsView: View {
    @Injected(\.colors) private var colors
    @Environment(\.colorScheme) private var colorScheme

    @State var presenting: Bool = false
    @StateObject var viewModel: MessageActionsViewModel

    public init(messageActions: [MessageAction]) {
        _viewModel = StateObject(
            wrappedValue: ViewModelsFactory
                .makeMessageActionsViewModel(messageActions: messageActions)
        )
    }

    public var body: some View {
        let groups = MessageActionsLayout.groups(of: viewModel.messageActions)
        VStack(spacing: 0) {
            ForEach(Array(groups.enumerated()), id: \.offset) { group in
                if group.offset > 0 {
                    groupBand
                }
                ForEach(Array(group.element.enumerated()), id: \.element.id) { row in
                    VStack(spacing: 0) {
                        if row.offset > 0 {
                            hairline
                        }
                        button(for: row.element)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("messageAction-\(row.element.id)")
                }
            }
        }
        // The rows are 44 pt whatever the text size: the overlay places the list by that.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .background(Material.ultraThickMaterial)
        .clipShape(RoundedRectangle(cornerRadius: MessageActionsLayout.cornerRadius, style: .continuous))
        .alert(isPresented: $viewModel.alertShown) {
            let title = viewModel.alertAction?.confirmationPopup?.title ?? ""
            let message = viewModel.alertAction?.confirmationPopup?.message ?? ""
            let buttonTitle = viewModel.alertAction?.confirmationPopup?.buttonTitle ?? ""

            return Alert(
                title: Text(title),
                message: Text(message),
                primaryButton: .destructive(Text(buttonTitle)) {
                    viewModel.alertAction?.action()
                },
                secondaryButton: .cancel()
            )
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("MessageActionsView")
    }

    @ViewBuilder
    private func button(for action: MessageAction) -> some View {
        if let destination = action.navigationDestination {
            Button {
                presenting = true
            } label: {
                MessageActionRow(action: action, tint: tint(of: action))
            }
            .buttonStyle(MessageActionRowStyle())
            .background {
                NavigationLink("", isActive: $presenting) {
                    destination
                }
            }
        } else {
            Button {
                if action.confirmationPopup != nil {
                    viewModel.alertAction = action
                } else {
                    action.action()
                }
            } label: {
                MessageActionRow(action: action, tint: tint(of: action))
            }
            .buttonStyle(MessageActionRowStyle())
        }
    }

    private func tint(of action: MessageAction) -> Color {
        action.isDestructive ? Color(colors.alert) : Color(colors.text)
    }

    private var hairline: some View {
        Color(UIColor.separator)
            .frame(height: MessageActionsLayout.hairline)
    }

    /// Darker than the rows, as the system menu's band between its groups.
    private var groupBand: some View {
        Color.black.opacity(colorScheme == .dark ? 0.32 : 0.08)
            .frame(height: MessageActionsLayout.groupGap)
    }
}

/// One row of the hold menu: its words at the leading edge, its symbol at the trailing one.
@available(iOS 15.0, *)
private struct MessageActionRow: View {
    @Injected(\.images) private var images

    let action: MessageAction
    let tint: Color

    var body: some View {
        HStack(spacing: 12) {
            Text(action.title)
                .font(.body)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            symbol
                .frame(width: 24, height: 24)
        }
        .foregroundColor(tint)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .frame(height: MessageActionsLayout.rowHeight)
        .contentShape(Rectangle())
    }

    /// A system symbol is drawn as a letter of the row's own size, so every row's symbol has
    /// one weight. A picture of the app's or the kit's (the resend arrow) is fitted to that.
    @ViewBuilder
    private var symbol: some View {
        if UIImage(systemName: action.iconName) != nil {
            Image(systemName: action.iconName)
                .font(.body)
        } else {
            Image(uiImage: picture)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: 20, height: 20)
        }
    }

    private var picture: UIImage {
        if let image = UIImage(named: action.iconName) {
            return image
        }
        if let image = UIImage(named: action.iconName, in: .streamChatUI) {
            return image
        }
        return images.photoDefault
    }
}

/// The row under a finger is lit, as a system menu's row is. No fade: a press answers at once.
@available(iOS 15.0, *)
private struct MessageActionRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.primary.opacity(configuration.isPressed ? 0.12 : 0))
    }
}
