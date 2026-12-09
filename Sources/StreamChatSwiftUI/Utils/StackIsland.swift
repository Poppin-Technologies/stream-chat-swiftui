//
// Poppin: not part of Stream's sources.
//

import SwiftUI

#if DEBUG

/// A part of a view, evaluated in a body of its own. In a Debug build only: see the Release twin below.
///
/// LAW (2026-12-07, "A long static screen is cut into islands" in the app's rule file; the app's twin is
/// `poppin-ios/Components/General/StackIsland.swift`): a part read inline is built inside its parent's call
/// frames, and a Debug (-Onone) build keeps the whole tree there by value, copied once per nesting level, so a
/// view costs the SUM of its nested parts against the 1 MB of stack a phone's main thread has. A child view's
/// body runs after its parent's has returned, so the cost is the LARGEST part.
///
///     StackIsland { bubbleColumn }
///
/// It holds one closure, so the parent's tree stays small however big the part is. Layout, identity and state
/// are what they are inline: a part of several views still gives the parent several children.
///
/// What the closure reads of its view (`@State`, the environment) is the copy the parent's body took. The
/// parent's body runs again on every change and hands a new closure, so an island is never behind its parent.
/// A simulator cannot show the crash this prevents (its main thread has 8 MB).
struct StackIsland<Content: View>: View {
    private let content: () -> Content

    init(@ViewBuilder _ content: @escaping () -> Content) {
        self.content = content
    }

    var body: Content {
        content()
    }
}

#else

/// The Release twin of the island: the part itself, read where it stands. A Release build does not keep a
/// level's tree by value, so it has no stack to save, and there an island would be one more view for SwiftUI
/// to keep, four per message row. So TestFlight and App Store builds mount the views they mounted before the
/// cut (Jackie, 2026-12-08: "Islands in Debug builds only"): a part of one view has the type it had inline,
/// and a part of several views is their tuple, which its parent reads as the same children.
///
/// What an island per row costs a Release scroll was not told apart from the check's own spread. Measured
/// 2026-12-08 on one road through a chat of 300 media messages, main thread: 4% more on the tour and 14% more
/// over 24 chained flings with islands in every build; then 3% less on the tour and 8% more over the same
/// flings between the old row and this twin, which mount the same views.
///
/// It is a function with a type's name so that a call reads the same in both builds; a part added to the row
/// is tried in both.
@inline(__always)
func StackIsland<Content: View>(@ViewBuilder _ content: () -> Content) -> Content {
    content()
}

#endif
