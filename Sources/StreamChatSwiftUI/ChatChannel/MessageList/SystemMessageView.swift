//
// Copyright © 2024 Stream.io Inc. All rights reserved.
//

import SwiftUI

/// View displaying system messages.
public struct SystemMessageView: View {
    @Injected(\.fonts) private var fonts
    @Injected(\.colors) private var colors

    var message: String

    public init(message: String) {
        self.message = message
    }

    public var body: some View {
        Text(message)
            .font(fonts.caption1)
            .bold()
            .foregroundColor(Color(colors.textLowEmphasis))
            .standardPadding()
            .accessibilityIdentifier("SystemMessageView")
    }
}

/// Poppin: the words of the line a message leaves when its own sender unsent it, the same in a
/// chat and in a list of chats: "You unsent a message" for the sender, "Alex unsent a message"
/// for everyone else. `who` and `rest` are apart so a view can set the name in a heavier weight.
public enum UnsentMessageLine {
    public static let rest = " unsent a message"

    public static func who(isMine: Bool, name: String?) -> String {
        if isMine { return "You" }
        let name = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "Someone" : name
    }

    public static func words(isMine: Bool, name: String?) -> String {
        who(isMine: isMine, name: name) + rest
    }
}
