//
// Copyright © 2024 Stream.io Inc. All rights reserved.
//

import SwiftUI

/// Defines the placement of the typing indicator.
public enum TypingIndicatorPlacement {
    /// Typing indicator is shown in the navigation bar.
    case navigationBar
    /// Typing indicator is shown at the bottom of the message list.
    case bottomOverlay
    /// Poppin: the typing indicator is the newest row of the message list, where the typed
    /// message will land, and scrolls with the messages.
    case newestRow
}
