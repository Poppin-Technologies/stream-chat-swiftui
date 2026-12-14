//
// Copyright © 2024 Stream.io Inc. All rights reserved.
//

import Foundation
import StreamChat

/// Typealias for closure taking `ChatChannel` and `UserId` which returns
/// the current name of the channel. Use this type when you create closure for naming a channel.
/// For example usage, see `DefaultChatChannelNamer`
public typealias ChatChannelNamer =
    (_ channel: ChatChannel, _ currentUserId: UserId?) -> String?

/// Generates a name for the given channel, given the current user's id.
///
/// The priority order is:
/// - Assigned name of the channel, if not empty
/// - If the channel is direct message (implicit cid):
///   - Name generated from cached members of the channel
/// - Channel's id
///
/// Examples:
/// - If channel has some name, ie. `Channel 1`, this returns `Channel 1`
/// - If channel has no name and is not direct message, this returns channel ID of the channel
/// - If channel is direct message, has no name and has members where there just 2,
/// returns name of the members in alphabetic order: `Leia, Luke`
/// - If channel is direct message, has no name and has members where there are more than 2,
/// returns name of the members in alphabetic order with how many members left: `Leia, Luke and 5 others`
///  - If channel is direct message, has no name and no members, this returns `nil`
///  - If channel is direct message, has no name and only one member, shows the one member name
///
/// - Parameters:
///   - maxMemberNames: Maximum number of visible members in Channel defaults to `2`
///   - separator: Separator of the members, defaults to `y`
/// - Returns: A closure with 2 parameters carrying `channel` used for name generation and `currentUserId` to decide
/// which members' names are going to be displayed
public func DefaultChatChannelNamer(
    maxMemberNames: Int = 2,
    separator: String = ","
) -> ChatChannelNamer {
    { channel, currentUserId in
        if let channelName = channel.name, !channelName.isEmpty {
            // If there's an assigned name and it's not empty, we use it
            return channelName
        } else if channel.isDirectMessageChannel {
            // If this is a channel generated as DM
            // we generate the name from users
          let memberNames = channel.lastActiveMembers.filter { $0.id != currentUserId }.compactMap({ $0.extraData["displayName"]?.stringValue ?? $0.name }).sorted()
            let prefixedMemberNames = memberNames.prefix(maxMemberNames)
            let channelName: String
            if prefixedMemberNames.isEmpty {
                // This channel only has current user as member
                if let currentUser = channel.lastActiveMembers.first(where: { $0.id == currentUserId }) {
                    let displayName = currentUser.extraData["displayName"]?.stringValue
                    channelName = nameOrId(displayName ?? currentUser.name, currentUser.id)
                } else {
                    return nil
                }
            } else {
                // This channel has exactly 2 members
                // Name it as "Darth Maul and Darth Vader
                if memberNames.count == 2 {
                    channelName = "\(prefixedMemberNames.first!) \(L10n.Channel.Name.and) \(prefixedMemberNames.last!)"
                    // This channel has more than 2 members
                    // Name it as "Darth Maul, Darth Vader and <n> more"
                } else {
                    channelName = prefixedMemberNames
                        .joined(separator: "\(separator) ")
                        + (
                            memberNames.count > maxMemberNames
                                ? " \(L10n.Channel.Name.andXMore(memberNames.count - maxMemberNames))"
                                : ""
                        )
                }
            }
            return channelName
        } else if channel.cid.type == .messaging {
            // Poppin (2026-11-14): a group people made and never named had no title at all.
            // It takes the names of its other members, the way Messages names one.
            return unnamedGroupName(channel, currentUserId: currentUserId, maxMemberNames: maxMemberNames, separator: separator)
        } else {
            // We don't have a valid name assigned, and this is not a DM channel
            // makes sense to return `nil` because `channelId` could be confusing for our users.
            return nil
        }
    }
}

/// The title of a group with no name: "Leia", "Leia and Luke", "Leia, Luke and 3 more".
/// `nil` when the channel carries no other member's name (nobody else is left in it, or the
/// row is a stub that has no members yet).
///
/// The channel carries a preview of its members, not all of them, so the number behind
/// "more" comes from `memberCount`.
private func unnamedGroupName(
    _ channel: ChatChannel,
    currentUserId: UserId?,
    maxMemberNames: Int,
    separator: String
) -> String? {
    unnamedGroupTitle(
        names: channel.lastActiveMembers
            .filter { $0.id != currentUserId }
            .compactMap { $0.extraData["displayName"]?.stringValue ?? $0.name },
        others: channel.memberCount - 1,
        maxMemberNames: maxMemberNames,
        separator: separator
    )
}

/// The wording of a nameless group's title, from the names in hand and how many other people
/// the group holds: "Leia", "Leia and Luke", "Leia, Luke and 3 more". `nil` without a name.
///
/// One wording for a chat (`DefaultChatChannelNamer`) and for a group the viewer is not in yet
/// (Poppin 2026-12-14: a group link's join sheet and card), which has the few names its link
/// carries and the group's count.
///
/// - Parameters:
///   - names: The other people's names in hand, in any order. Empty ones are left out.
///   - others: How many other people the group holds. With fewer names than that the rest
///     reads "and N more".
///   - maxMemberNames: How many names are written out, `DefaultChatChannelNamer`'s default.
///   - separator: What stands between two names, `DefaultChatChannelNamer`'s default.
public func unnamedGroupTitle(
    names: [String],
    others: Int,
    maxMemberNames: Int = 2,
    separator: String = ","
) -> String? {
    let names = names.filter { !$0.isEmpty }.sorted()
    guard !names.isEmpty else { return nil }
    let others = max(names.count, others)
    if others == 1 {
        return names[0]
    }
    if others == 2, names.count == 2 {
        return "\(names[0]) \(L10n.Channel.Name.and) \(names[1])"
    }
    let shown = names.prefix(max(1, maxMemberNames))
    let hidden = others - shown.count
    let list = shown.joined(separator: "\(separator) ")
    return hidden > 0 ? "\(list) \(L10n.Channel.Name.andXMore(hidden))" : list
}

/// Entities such as `User`, `Member` and `Channel` have both `name` and `id`, and `name` is preferred for display.
/// However, `name` and exists but can be empty, in that case we display `id`.
/// This helper encapsulates choosing logic between `name` and `id`
/// - Parameters:
///   - name: name of the entity.
///   - id: id of the entity
/// - Returns: `name` if it exists and not empty, otherwise `id`
private func nameOrId(_ name: String?, _ id: String) -> String {
    if let name = name, !name.isEmpty {
        return name
    } else {
        return id
    }
}
