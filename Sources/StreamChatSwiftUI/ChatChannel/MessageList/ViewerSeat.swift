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
        /// Poppin (2026-12-29): the way the viewer comes out of its tile and goes back into it. Nil
        /// where a cover cannot be see-through: there the system's slide stands in.
        let flight: ViewerFlight?
    }

    @Published var opened: Opened?
    private var owed: [() -> Void] = []
    /// What a screen outside a chat asks for, as of its last update (`PictureViewerOpener`).
    fileprivate var asked: (pictures: [URL], selected: Int, crop: CGFloat?, onPage: ((Int) -> Void)?) = ([], 0, nil, nil)

    fileprivate func open(_ viewer: AnyView, onClosed: @escaping () -> Void) {
        owed = [onClosed]
        guard ViewerFlight.isOffered else {
            opened = Opened(viewer: viewer, flight: nil)
            return
        }
        let flight = ViewerFlight()
        // Where the tiles stand now, before the keyboard goes and the chat moves with it.
        flight.placesAtOpen = ViewerAnchors.places()
        let opening = Opened(viewer: viewer, flight: flight)
        // The id alone: with the whole of `opening` in it the flight held itself, and with it the
        // viewer and all the viewer holds.
        flight.shut = { [weak self, id = opening.id] in self?.shut(id) }
        // The keyboard goes down by itself, with its own motion. Left up, a cover that comes with
        // no slide took it away in one frame and put it back in one frame (filmed 2026-12-29).
        resignFirstResponder()
        // No slide: the picture itself comes out of its tile.
        Self.atOnce { opened = opening }
    }

    fileprivate func close(then next: (() -> Void)?) {
        if let next { owed.append(next) }
        guard let flight = opened?.flight else {
            opened = nil
            return
        }
        // The picture goes back first, then the flight shuts the cover.
        flight.leave()
    }

    private func shut(_ id: UUID) {
        guard opened?.id == id else { return }
        Self.atOnce { opened = nil }
    }

    /// A cover that comes or goes with a flight does it with no slide of the system's, and what a
    /// screen moves under the viewer to follow its page (`onPage`) moves with no motion either.
    fileprivate static func atOnce(_ change: () -> Void) {
        var quiet = Transaction()
        quiet.disablesAnimations = true
        withTransaction(quiet, change)
    }

    fileprivate func closed() {
        let due = owed
        owed = []
        due.forEach { $0() }
    }
}

private extension ViewerSeat.Opened {
    /// What the cover holds: the viewer over the black of its flight, or the viewer alone.
    @ViewBuilder
    var stage: some View {
        if let flight {
            ViewerStage(viewer: viewer, flight: flight)
        } else {
            viewer
        }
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

public extension View {
    /// Poppin (2026-12-29, Jackie's tick "Other viewers": "They get the bare open and the pull down
    /// too, so it is uniform"): the chat's viewer for pictures that stand outside a chat, by their
    /// addresses: an event's photos, a flyer. It opens on the picture alone, a tap shows its bars and
    /// a pull down closes it, as a chat's photo does. `isShown` stays set while the viewer stands,
    /// and a screen that takes it back closes the viewer.
    ///
    /// Poppin (2026-12-29, his tick "Venue photos too": "It moves to the chat's viewer and keeps its
    /// cropped pages"): `crop` is the frame a place gave its pictures, by its height over its width
    /// (a venue's 15 / 16, an organization's 1). Every page then fills that frame, fitted into the
    /// screen, and a zoom stays inside it. Nil shows each picture whole.
    ///
    /// Poppin (2026-12-30, his tick "Swiped photo flies back": "After a swipe to another photo inside
    /// the viewer the event page follows, so that photo flies back into its own tile"): `onPage` hears
    /// the page the viewer has gone to, counted in `pictures`, by a swipe or a pick in its grid. A
    /// screen that lays one picture's tile at a time (a pager) goes to that picture's tile then, so
    /// the tile lies there when the picture flies back. What it writes is written with no motion:
    /// nothing moves in sight under the viewer. The door must stand on a view that stays while the
    /// screen follows, never on the page that goes: the viewer would go with it.
    func opensPictureViewer(
        isShown: Binding<Bool>,
        pictures: [URL],
        selected: Int = 0,
        crop: CGFloat? = nil,
        onPage: ((Int) -> Void)? = nil
    ) -> some View {
        modifier(PictureViewerOpener(
            isShown: isShown,
            pictures: pictures,
            selected: selected,
            crop: crop,
            onPage: onPage
        ))
    }

    /// Poppin (2026-12-29, Jackie's tick "Fly out of the tile": "it flies out of its tile and back
    /// into it, as in a chat"): the tile of a picture that `opensPictureViewer` shows. It lays the
    /// chat's own anchor behind the tile (`ViewerAnchor`), so the viewer's picture comes out of the
    /// tile and, on Done or a pull down, goes back into it. A tile that has left the screen by then
    /// is not flown to: the picture shrinks away where it is, as in a chat.
    ///
    /// `address` is the file the VIEWER reads, as the door's `pictures` name it. `picture` is what
    /// the tile draws, which may be a smaller file: it is asked when the viewer opens and stands on
    /// the viewer's page until the viewer's own picture is read, so no loading wheel flies. `fits`:
    /// the tile shows the picture whole inside its room, where a chat's tile shows its middle.
    func pictureViewerTile(_ address: URL?, fits: Bool = false, picture: @escaping () -> UIImage?) -> some View {
        background(
            Group {
                if let address {
                    ViewerAnchor(address: address, asks: picture, fits: fits)
                }
            }
        )
    }
}

/// The door of a screen that is no chat. No row is built anew under its viewer, so the seat is its own.
private struct PictureViewerOpener: ViewModifier {
    @StateObject private var seat = ViewerSeat()
    @Binding var isShown: Bool
    let pictures: [URL]
    let selected: Int
    let crop: CGFloat?
    let onPage: ((Int) -> Void)?

    func body(content: Content) -> some View {
        // Kept as of this update: `onChange` below runs the closure of the update BEFORE the change,
        // which holds that update's pictures. A screen that names its picture in the same step as it
        // raises the flag opened on none (a scraped event's flyer, seen 2026-12-29).
        seat.asked = (pictures, selected, crop, onPage)
        return content
            .fullScreenCover(item: $seat.opened, onDismiss: seat.closed) { $0.stage }
            .onChange(of: isShown) { asked in
                guard asked else {
                    // The screen took its flag back while the viewer stood.
                    if seat.opened != nil { seat.close(then: nil) }
                    return
                }
                guard seat.opened == nil else { return }
                let (pictures, selected, crop, _) = seat.asked
                guard !pictures.isEmpty else {
                    // Nothing to show: the flag does not stay up over no viewer.
                    isShown = false
                    return
                }
                let exit = ViewerExit(seat: seat)
                seat.open(
                    AnyView(GalleryView(
                        pictures: pictures,
                        isShown: exit.isShown,
                        selected: selected,
                        crop: crop,
                        // The screen's own closure as of its last update, read from the seat as the
                        // pictures are. What it moves under the viewer moves at once.
                        onPage: { [weak seat] page in
                            ViewerSeat.atOnce { seat?.asked.onPage?(page) }
                        }
                    )),
                    onClosed: { isShown = false }
                )
            }
    }
}

private struct ViewerHome: ViewModifier {
    @StateObject private var seat = ViewerSeat()

    func body(content: Content) -> some View {
        content
            .environment(\.viewerSeat, seat)
            .fullScreenCover(item: $seat.opened, onDismiss: seat.closed) { $0.stage }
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
            .fullScreenCover(item: $own.opened, onDismiss: own.closed) { $0.stage }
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
