//
// Poppin (2026-12-29, Jackie: "can you make open image or video etc open and close smooth in chat
// aswell, swipe down to close chat and when open show just image and tap on image to show top and
// bottom navbar", with his film of Messages): a picture opens out of its bubble and goes back into it.
//
// His film, read frame by frame (60 a second): on a tap the picture grows from its bubble to the
// screen in 270 ms while the chat fades to black behind it, and no bar stands on it. A pull down moves
// the picture under the finger and lets the chat show again. When the finger lifts, the picture goes
// back into its bubble in 280 ms and fades into it over the last part of the way.
//
// How: the viewer's cover comes and goes with no slide and with nothing painted behind it
// (`ViewerSeat`), the black behind the picture is one layer of its own (`ViewerBackdrop`), and the
// page on screen moves itself (`ViewerPage`: the zoomable page's own scroll view). The pager is never
// moved or scaled as a whole.
//

import SwiftUI
import UIKit

// MARK: - Where a picture stands in the chat

/// A tile of the chat lays one under itself, and the viewer finds it by the address of its file: where
/// to come from, where to go back to, and what to show until its own picture stands.
final class ViewerAnchorView: UIView {
    /// The file this tile shows now. A tile can be given another one.
    var address: URL?
    /// The picture as the tile draws it.
    var picture: UIImage? {
        get {
            if let drawn = asks?() { kept = drawn }
            return kept
        }
        set { kept = newValue }
    }

    /// Poppin (2026-12-29): a tile outside a chat is asked for its picture when the viewer wants it
    /// (`pictureViewerTile`). Such a tile is laid before its picture is read, and nothing draws it
    /// again when the picture comes.
    var asks: (() -> UIImage?)?
    /// The picture last set or answered. A tile's answer can be gone while the viewer stands (an
    /// app's picture memory is emptied in the background), and the way back needs its shape.
    private var kept: UIImage?
    /// Width and height of what the tile shows, when no picture says it.
    var shape: CGSize?
    /// Poppin (2026-12-29): the tile shows its picture whole, inside a room of another shape (a
    /// flyer in its card). A chat's tile shows the picture's middle and is all picture.
    var fits = false

    /// The tile's place on the screen while it is on it: with `fits`, the part its picture takes.
    var place: CGRect? {
        guard let window, bounds.width > 1, bounds.height > 1 else { return nil }
        let room = fits ? ViewerFlightPath.fitted(pictureShape, in: bounds) : bounds
        let place = convert(room, to: nil)
        return place.intersects(window.bounds) ? place : nil
    }

    /// Width and height of the whole picture: the tile may show only its middle.
    var pictureShape: CGSize {
        if let size = picture?.size, size.width > 0, size.height > 0 { return size }
        if let shape, shape.width > 0, shape.height > 0 { return shape }
        return bounds.size
    }
}

/// The tiles on screen, by the address of their file. Read and written on the main thread only.
enum ViewerAnchors {
    private struct Seat {
        weak var view: ViewerAnchorView?
    }

    /// Every tile that shows a file, the one laid last at the end. A file can stand in two rows, and
    /// a bubble that is held is drawn a second time over the chat: with one seat a file the copy
    /// took it and left it empty when it went.
    private static var seats = [URL: [Seat]]()

    static func seat(_ view: ViewerAnchorView, for address: URL) {
        if seats.count > 64 {
            seats = seats.compactMapValues { row in
                let live = row.filter { $0.view != nil }
                return live.isEmpty ? nil : live
            }
        }
        view.address = address
        var row = (seats[address] ?? []).filter { $0.view != nil && $0.view !== view }
        row.append(Seat(view: view))
        seats[address] = row
    }

    /// The tile of that file, while one is in a window: of several the one laid last.
    static func anchor(for address: URL?) -> ViewerAnchorView? {
        guard let address else { return nil }
        return seats[address]?.last { $0.view?.window != nil && $0.view?.address == address }?.view
    }

    /// Where every tile stands on the screen right now, by its file.
    static func places() -> [URL: CGRect] {
        var places = [URL: CGRect]()
        for address in seats.keys {
            if let place = anchor(for: address)?.place {
                places[address] = place
            }
        }
        return places
    }
}

/// Lies under a tile that opens in the viewer. It draws nothing and takes no touch.
struct ViewerAnchor: UIViewRepresentable {
    let address: URL
    var picture: UIImage?
    var shape: CGSize?
    /// Poppin (2026-12-29): for a tile outside a chat (`pictureViewerTile`), in `picture`'s place.
    var asks: (() -> UIImage?)?
    var fits = false

    func makeUIView(context: Context) -> ViewerAnchorView {
        let view = ViewerAnchorView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: ViewerAnchorView, context: Context) {
        // Another file: what the tile answered for the last one goes.
        if view.address != address { view.picture = nil }
        view.asks = asks
        if asks == nil { view.picture = picture }
        view.shape = shape
        view.fits = fits
        ViewerAnchors.seat(view, for: address)
    }
}

// MARK: - The way in and out

/// The page of the viewer that can fly: it knows its file and moves its own picture.
protocol ViewerPage: AnyObject {
    /// Goes back to its tile (none on screen: it shrinks away where it is), then says so.
    func flyOut(then done: @escaping () -> Void)
}

/// How black the screen behind the picture is. It has an object of its own, so a finger's pull
/// draws the black again and nothing else.
final class ViewerShade: ObservableObject {
    /// 0 shows the chat, 1 is the viewer's black.
    @Published fileprivate(set) var dim: CGFloat = 0
    /// How `dim` gets to its next value: at once under a finger, eased when the viewer moves itself.
    fileprivate(set) var ease: Animation?
}

/// One opened viewer's way in and out. The seat makes it, the cover's stage draws by it and the page
/// on screen moves by it.
final class ViewerFlight: ObservableObject {
    /// A see-through cover is safe from iOS 18.3 on (the app's law of 2026-11-13: on iOS 17 a cover with
    /// a presentation background and a sheet of its own never finishes opening). Before it the system's
    /// slide and its black stand in, as they did.
    static var isOffered: Bool {
        if #available(iOS 18.3, *) { return true }
        return false
    }

    /// How long the picture is on its way, and the black with it.
    static let seconds: TimeInterval = 0.34

    let shade = ViewerShade()
    /// The viewer is in sight. False until the cover stands, and again while a viewer with no page
    /// to fly (the grid, a card over a covered photo) fades away.
    @Published private(set) var isInSight = false
    /// The picture is on its way back: the bars keep away.
    @Published private(set) var isLeaving = false

    /// Where the tiles stood when the viewer was asked for. The picture comes out of that place:
    /// the keyboard goes down as the viewer opens, and the chat moves with it.
    var placesAtOpen = [URL: CGRect]()

    /// The page on screen. It writes itself in.
    weak var page: ViewerPage?
    /// Takes the cover away, at once. The seat writes it.
    var shut: () -> Void = {}

    /// A page has come in, or the time for it is over: a page made later stands at once.
    private(set) var hasLanded = false

    /// The cover stands: the black comes.
    func open() {
        guard !isLeaving, !isInSight else { return }
        shade.ease = .easeOut(duration: Self.seconds * 0.8)
        shade.dim = 1
        isInSight = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.hasLanded = true }
    }

    /// A page has started on its way in.
    func landed() {
        hasLanded = true
    }

    /// A finger pulls the picture down: `part` of the way to letting go.
    func pull(_ part: CGFloat) {
        guard !isLeaving else { return }
        shade.ease = nil
        shade.dim = 1 - 0.85 * min(max(part, 0), 1)
    }

    /// The finger let go too early: the black comes back.
    func stay() {
        guard !isLeaving else { return }
        shade.ease = .easeOut(duration: 0.22)
        shade.dim = 1
    }

    /// Done, Reply, a pull that lets go: the picture goes back to its tile, then the cover goes.
    func leave() {
        guard !isLeaving else { return }
        isLeaving = true
        shade.ease = .easeOut(duration: Self.seconds * 0.8)
        shade.dim = 0
        var isShut = false
        let gone = { [weak self] in
            guard !isShut else { return }
            isShut = true
            self?.shut()
        }
        if let page {
            page.flyOut(then: gone)
        } else {
            // The grid, a card over a covered photo: no page flies, what stands there fades.
            isInSight = false
        }
        // Also the net under a flight whose end is never told.
        DispatchQueue.main.asyncAfter(deadline: .now() + (page == nil ? 0.2 : Self.seconds + 0.25), execute: gone)
    }
}

/// The black behind the picture: one leaf.
private struct ViewerBackdrop: View {
    @ObservedObject var shade: ViewerShade

    var body: some View {
        Color.black
            .opacity(Double(shade.dim))
            .ignoresSafeArea()
            .animation(shade.ease, value: shade.dim)
    }
}

/// What the cover holds: the black, and the viewer over it.
struct ViewerStage: View {
    let viewer: AnyView
    @ObservedObject var flight: ViewerFlight

    var body: some View {
        ZStack {
            ViewerBackdrop(shade: flight.shade)
            viewer
                .environment(\.viewerFlight, flight)
                .opacity(flight.isInSight ? 1 : 0)
                .animation(.easeOut(duration: 0.18), value: flight.isInSight)
        }
        .clearCover()
        .onAppear(perform: flight.open)
    }
}

/// Over the viewer's bars: they fade as the picture starts back.
struct FadesAsViewerLeaves: ViewModifier {
    let flight: ViewerFlight?

    func body(content: Content) -> some View {
        if let flight {
            Watching(flight: flight, content: content)
        } else {
            content
        }
    }

    private struct Watching: View {
        @ObservedObject var flight: ViewerFlight
        let content: Content

        var body: some View {
            content
                .opacity(flight.isLeaving ? 0 : 1)
                .animation(.easeOut(duration: 0.15), value: flight.isLeaving)
        }
    }
}

private extension View {
    /// Nothing behind the cover's content, so the chat shows while the picture is on its way.
    @ViewBuilder
    func clearCover() -> some View {
        if #available(iOS 18.3, *) {
            presentationBackground(.clear) // presentation-background: allowed — iOS 18.3 and later only, as the app's house modifier does
        } else {
            self
        }
    }
}

private struct ViewerFlightKey: EnvironmentKey {
    static let defaultValue: ViewerFlight? = nil
}

extension EnvironmentValues {
    /// The flight of the viewer this view stands in. Nil where a viewer opens under the system's slide.
    var viewerFlight: ViewerFlight? {
        get { self[ViewerFlightKey.self] }
        set { self[ViewerFlightKey.self] = newValue }
    }
}

// MARK: - The geometry of a flight

enum ViewerFlightPath {
    /// The room a picture of `shape` takes inside `room` when it is fitted into it.
    static func fitted(_ shape: CGSize, in room: CGRect) -> CGRect {
        guard shape.width > 0, shape.height > 0, room.width > 0, room.height > 0 else { return room }
        let scale = min(room.width / shape.width, room.height / shape.height)
        let size = CGSize(width: shape.width * scale, height: shape.height * scale)
        return CGRect(
            x: room.midX - size.width / 2,
            y: room.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    /// What moves a view, turned about `centre`, so that its picture at `picture` covers `tile` with
    /// the two middles on each other. The tile shows the picture's middle, so the picture meets it there.
    static func move(from picture: CGRect, onto tile: CGRect, about centre: CGPoint) -> CGAffineTransform {
        guard picture.width > 0, picture.height > 0 else { return .identity }
        let scale = max(tile.width / picture.width, tile.height / picture.height)
        let shift = CGPoint(
            x: tile.midX - centre.x - scale * (picture.midX - centre.x),
            y: tile.midY - centre.y - scale * (picture.midY - centre.y)
        )
        return CGAffineTransform(translationX: shift.x, y: shift.y).scaledBy(x: scale, y: scale)
    }

    /// The same for a finger's pull: the view shrinks about the point that was taken hold of, so that
    /// point stays under the finger.
    static func pulled(by move: CGPoint, scale: CGFloat, heldAt hold: CGPoint, about centre: CGPoint) -> CGAffineTransform {
        let shift = CGPoint(
            x: move.x + (hold.x - centre.x) * (1 - scale),
            y: move.y + (hold.y - centre.y) * (1 - scale)
        )
        return CGAffineTransform(translationX: shift.x, y: shift.y).scaledBy(x: scale, y: scale)
    }
}
