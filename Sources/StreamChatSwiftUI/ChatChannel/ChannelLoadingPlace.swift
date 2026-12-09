//
// Poppin: where the chat's loading view stands.
//

import SwiftUI

/// Poppin (2026-12-08): the chat's loading view (`ViewFactory.makeChannelLoadingView`) stands
/// in the message list's own place, under the chat's header and over its composer, which are
/// already up. False where it stands for the whole chat, one the phone does not know yet. A
/// placeholder that keeps room for a composer reads it and keeps none here.
private struct ChannelLoadingStandsInListKey: EnvironmentKey {
    static let defaultValue = false
}

public extension EnvironmentValues {
    var channelLoadingStandsInList: Bool {
        get { self[ChannelLoadingStandsInListKey.self] }
        set { self[ChannelLoadingStandsInListKey.self] = newValue }
    }
}
