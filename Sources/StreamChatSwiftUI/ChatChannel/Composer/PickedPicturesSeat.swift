//
// Poppin (2026-12-29): how a picked picture comes into the text box and leaves it.
//

import SwiftUI

/// Poppin (2026-12-29): the motions of the picked pictures in the text box.
///
/// Jackie, 2026-12-28, of a film of Messages: "can you make sending a picture or message more
/// smooth like this". Read frame by frame, a picked picture's thumbnail stands at the top edge
/// of the text box at once, at its full size, and the box grows over it from that edge down in
/// about 350 ms, slowing to a stop, while the whole conversation rides up with the box. The
/// words' row does not move. At the tap on Send the thumbnail blurs away in four frames, and
/// the picture's bubble comes into the chat.
/// Until then Poppin's thumbnails scaled in and out on an animation of their own, apart from
/// the box, and at the send they stayed sharp until the bubble stood.
enum PickedPicturesMotion {

    /// At the send the box folds in the pass a sent message rides in on (`ArrivalRide`): the
    /// fold and the bubble's ride are one motion, so the conversation never drops first.
    static let foldSeconds = ArrivalRide.seconds

    /// The thumbnails' way out at the tap on Send: four frames of the film.
    static let leave = Animation.easeOut(duration: 0.07)
    static let leaveBlur: CGFloat = 12

    /// With Reduce Motion the thumbnails neither travel nor blur: they fade.
    static let fade = Animation.easeInOut(duration: 0.2)

    /// The room between the thumbnails and the row under them.
    static let rowGap: CGFloat = 8
}

/// Poppin (2026-12-29): the seat of the picked pictures, at the top of the text box.
///
/// It is always there and as tall as what it holds: nothing while the draft has no picture.
/// It adds no animation to its height. The box's outline and the conversation move in the pass
/// that changed the draft (the tray's pick, the send's ride), and the seat moves in that same
/// pass: one curve carries all three, so nothing is out of step and no new pass is opened over
/// the list.
///
/// What SwiftUI does not give: a view put into a frame that is growing is placed at once where
/// it stands at the END, and the frame uncovers it from its lower edge up (filmed 2026-12-29,
/// also with the height as an `Animatable` modifier's own number). So the thumbnails come in on
/// a transition that starts them one seat lower, in the same pass: they ride at the box's top
/// edge and the seat cuts them where it ends, at the words' row, as in the film.
struct PickedPicturesSeat: View {

    var images: [AddedAsset]
    /// The tap on Send took these pictures and their bubble is not in the chat yet
    /// (`MessageComposerViewModel.photosLeaving`).
    var leaving: Bool
    /// The room over the thumbnails, and the room under them down to the next row.
    var topRoom: CGFloat
    var gap: CGFloat
    /// Poppin (2027-01-02): how far inside the seat the first thumbnail rests, and the last one
    /// from the other side: the words' inset. The seat is as wide as the box, so a thumbnail
    /// that scrolls out leaves under the box's outline, the same on both sides (Jackie,
    /// 2027-01-01: "the cut on the right and left is not even"). Until then the seat stood
    /// inside the box's side room: its row ended at the words' inset on the left and at the
    /// send arrow's seat on the right.
    var sideRoom: CGFloat
    var onDiscardAttachment: (String) -> Void

    /// The pictures last held: the seat draws them while it folds.
    @State private var kept = [AddedAsset]()
    /// Counts the times the draft's pictures changed, so the end of a fold leaves a later
    /// draft's pictures alone.
    @State private var turns = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let open = !images.isEmpty
        let shown = open ? images : kept
        // Out of sight: on their way into the chat, or out of the draft.
        let gone = leaving || !open
        // The seat's height while it holds pictures: as far as the box's top edge travels.
        let room = topRoom + AddedImageAttachmentsView.side + gap
        ZStack(alignment: .top) {
            if !shown.isEmpty {
                AddedImageAttachmentsView(
                    images: shown,
                    onDiscardAttachment: onDiscardAttachment,
                    sideRoom: sideRoom
                )
                    .blur(radius: gone && !reduceMotion ? PickedPicturesMotion.leaveBlur : 0)
                    .opacity(gone ? 0 : 1)
                    // They leave on their own short curve, and stand again at once when a send
                    // that failed gives the draft back.
                    // list-motion: the thumbnails' own strip (a plain HStack), keyed to the tap on Send
                    .animation(
                        reduceMotion ? PickedPicturesMotion.fade : (gone ? PickedPicturesMotion.leave : nil),
                        value: gone
                    )
                    // What is out of sight takes no touch: its room reaches over the words' row
                    // while the seat is shorter than it (a clip cuts the picture only).
                    .allowsHitTesting(!gone)
                    .accessibilityHidden(gone)
                    .padding(.top, topRoom)
                    // The way in rides the pass that opened the seat, whatever its curve, and
                    // stands at once where there is none. They are taken out unseen, after a fold.
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .asymmetric(insertion: .offset(y: room), removal: .identity)
                    )
            }
        }
        // As wide as the box also while it holds nothing: only its height ever changes.
        .frame(maxWidth: .infinity, alignment: .top)
        .frame(height: open ? room : 0, alignment: .top)
        .clipped()
        .onAppear {
            if open {
                kept = images
            }
        }
        .onChange(of: images) { now in
            turns += 1
            guard now.isEmpty else {
                kept = now
                return
            }
            let turn = turns
            DispatchQueue.main.asyncAfter(deadline: .now() + PickedPicturesMotion.foldSeconds + 0.1) {
                if turns == turn {
                    kept = []
                }
            }
        }
    }
}
