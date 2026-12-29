//
// Poppin (2026-12-29): how a message the viewer just sent comes into the chat.
//

import StreamChat
import SwiftUI
import UIKit

/// Poppin (2026-12-29): a message the viewer just sent rides into the chat with the conversation.
///
/// Jackie, 2026-12-28, of a film of Messages: "can you make sending a picture or message more
/// smooth like this". Read frame by frame, Messages moves the whole conversation up in ONE motion
/// of about 320 ms that slows into its place, and the new bubble fades in as it rises with it.
/// Poppin's list stood the new bubble at its place at once and slid the rows above it over that
/// place, on a curve that eased in and out.
///
/// The pass that shows the viewer's own new message carries `motion`, and that one row comes in
/// from the side of the text box (`entrance`): it starts its own height lower, so it and every row
/// above it travel the same way on the same curve. Nothing else changes: a message that arrives
/// from somebody, a page of older messages and an edit keep the pass they had.
enum ArrivalRide {

    static let seconds: TimeInterval = 0.32

    /// Fast at first, slow into its place.
    static let motion = Animation.timingCurve(0.215, 0.61, 0.355, 1, duration: seconds)

    /// How the riding row comes in. The list is drawn upside down, so the top edge of a row's room
    /// is the side of the text box.
    static let entrance = AnyTransition.asymmetric(
        insertion: AnyTransition.move(edge: .top).combined(with: .opacity),
        removal: .opacity
    )

    /// The row that rides in, when these changes are the viewer's own new message and nothing
    /// else that moves a row: ONE row put in as the newest, written by the viewer a moment ago,
    /// into a list that stands at its newest row. Nil keeps the pass as it was, also with Reduce
    /// Motion on.
    static func arrival(in changes: [ListChange<ChatMessage>], listStandsAtNewest: Bool) -> MessageId? {
        guard listStandsAtNewest, !UIAccessibility.isReduceMotionEnabled else { return nil }
        var arrived: ChatMessage?
        for change in changes {
            switch change {
            case let .insert(message, index: index):
                guard arrived == nil, index.row == 0 else { return nil }
                arrived = message
            case let .move(_, fromIndex: from, toIndex: to):
                // The engine names every row the new one pushes along as moved by one place.
                guard to.row == from.row + 1 else { return nil }
            case .remove:
                return nil
            case .update:
                break
            }
        }
        guard let arrived, arrived.isSentByCurrentUser, abs(arrived.createdAt.timeIntervalSinceNow) < 5 else {
            return nil
        }
        return arrived.id
    }
}
