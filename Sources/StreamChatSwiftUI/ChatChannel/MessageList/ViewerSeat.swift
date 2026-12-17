//
// Poppin (2026-12-17): where an opened photo, GIF or video stands.
//
// A row of the chat is built anew whenever its message changes: a reaction, an edit, a reply
// (`MessageIdBuilder`). A viewer the row held closed with it, so anybody's reaction to the photo on
// screen shut it. The chat holds the viewer, and a row hands it over.
//

import SwiftUI

/// The viewer that is open, and what is owed once it is gone.
final class ViewerSeat: ObservableObject {
    struct Opened: Identifiable {
        let id = UUID()
        let viewer: AnyView
    }

    @Published var opened: Opened?
    private var owed: [() -> Void] = []

    fileprivate func open(_ viewer: AnyView, onClosed: @escaping () -> Void) {
        owed = [onClosed]
        opened = Opened(viewer: viewer)
    }

    fileprivate func close(then next: (() -> Void)?) {
        if let next { owed.append(next) }
        opened = nil
    }

    fileprivate func closed() {
        let due = owed
        owed = []
        due.forEach { $0() }
    }
}

/// A viewer's ways out.
struct ViewerExit {
    fileprivate weak var seat: ViewerSeat?

    /// What Done writes to.
    var isShown: Binding<Bool> {
        Binding(get: { seat?.opened != nil }, set: { if !$0 { close() } })
    }

    /// Closes the viewer, then does `next` once it is gone: Reply needs the chat back first.
    func close(then next: (() -> Void)? = nil) {
        seat?.close(then: next)
    }
}

extension View {
    /// The viewers its rows open stand over this view: the chat.
    func holdsViewers() -> some View {
        modifier(ViewerHome())
    }

    /// Opens a viewer over the chat when `item` is set, and takes the item back. `onClosed` runs once
    /// the viewer is gone.
    func opensViewer<Item: Equatable, Viewer: View>(
        on item: Binding<Item?>,
        onClosed: @escaping () -> Void = {},
        @ViewBuilder viewer: @escaping (Item, ViewerExit) -> Viewer
    ) -> some View {
        modifier(ViewerOpener(item: item, rest: nil, onClosed: onClosed) { asked, exit in
            if let asked {
                viewer(asked, exit)
            }
        })
    }

    /// The same for a row with one thing to open.
    func opensViewer<Viewer: View>(
        when isAsked: Binding<Bool>,
        onClosed: @escaping () -> Void = {},
        @ViewBuilder viewer: @escaping (ViewerExit) -> Viewer
    ) -> some View {
        modifier(ViewerOpener(item: isAsked, rest: false, onClosed: onClosed) { _, exit in
            viewer(exit)
        })
    }
}

private struct ViewerHome: ViewModifier {
    @StateObject private var seat = ViewerSeat()

    func body(content: Content) -> some View {
        content
            .environment(\.viewerSeat, seat)
            .fullScreenCover(item: $seat.opened, onDismiss: seat.closed) { $0.viewer }
    }
}

private struct ViewerOpener<Item: Equatable, Viewer: View>: ViewModifier {
    @Environment(\.viewerSeat) private var chat
    /// For a photo or a video that stands outside a chat's list.
    @StateObject private var own = ViewerSeat()
    @Binding var item: Item
    /// What it is while nothing is asked for.
    let rest: Item
    let onClosed: () -> Void
    @ViewBuilder let viewer: (Item, ViewerExit) -> Viewer

    func body(content: Content) -> some View {
        content
            .fullScreenCover(item: $own.opened, onDismiss: own.closed) { $0.viewer }
            .onChange(of: item) { asked in
                guard asked != rest else { return }
                item = rest
                let seat = chat ?? own
                seat.open(AnyView(viewer(asked, ViewerExit(seat: seat))), onClosed: onClosed)
            }
    }
}

private struct ViewerSeatKey: EnvironmentKey {
    static let defaultValue: ViewerSeat? = nil
}

private extension EnvironmentValues {
    var viewerSeat: ViewerSeat? {
        get { self[ViewerSeatKey.self] }
        set { self[ViewerSeatKey.self] = newValue }
    }
}
