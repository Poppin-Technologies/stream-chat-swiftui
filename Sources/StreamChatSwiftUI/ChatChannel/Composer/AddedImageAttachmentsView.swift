//
// Copyright © 2024 Stream.io Inc. All rights reserved.
//

import SwiftUI

/// View for an added image displayed in the composer input.
public struct AddedImageAttachmentsView: View {
    @Injected(\.fonts) private var fonts
    @Injected(\.colors) private var colors
    
    public var images: [AddedAsset]
    public var onDiscardAttachment: (String) -> Void
    
    /// Poppin (2026-12-29): a thumbnail's side, which is this row's height. The text box's seat
    /// for the row reads it (`PickedPicturesSeat`).
    static let side: CGFloat = 100

    /// Poppin (2027-01-02): the room before the first thumbnail and after the last one. The row
    /// is as wide as what holds it, so a thumbnail that scrolls out leaves under that edge, the
    /// same on both sides, and at either end of the row a thumbnail rests this far inside it.
    var sideRoom: CGFloat = 0

    /// The whole row by name: its end is the last thumbnail's end and the side room after it.
    private static let row = "AddedImageAttachmentsView.row"

    private var imageSize: CGFloat = AddedImageAttachmentsView.side

    public init(
        images: [AddedAsset],
        onDiscardAttachment: @escaping (String) -> Void,
        sideRoom: CGFloat = 0
    ) {
        self.images = images
        self.onDiscardAttachment = onDiscardAttachment
        self.sideRoom = sideRoom
    }
    
    public var body: some View {
        ScrollViewReader { reader in
            // Poppin (2027-01-02): no slider under the thumbnails (Jackie, 2027-01-01: "remove
            // the slider at the bottom").
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(images) { attachment in
                        Image(uiImage: attachment.image)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: imageSize, height: imageSize)
                            .clipped()
                            .cornerRadius(12)
                            .id(attachment.id)
                            .overlay(
                                ZStack {
                                    DiscardAttachmentButton(
                                        attachmentIdentifier: attachment.id,
                                        onDiscard: onDiscardAttachment
                                    )
                                    
                                    if attachment.type == .video {
                                        VideoIndicatorView()
                                        
                                        if let duration = attachment.extraData["duration"]?.stringValue {
                                            VideoDurationIndicatorView(duration: duration)
                                        }
                                    }
                                }
                            )
                    }
                }
                .padding(.horizontal, sideRoom)
                .id(Self.row)
            }
            .frame(height: imageSize)
            // Poppin (2027-01-02): the row takes no animation from the pass that changes it. A
            // pick comes in an animated pass (the grid's tap, `withAnimation`), and a row that
            // grows along that curve has no end to scroll to yet. Filmed that day on iOS 18.3
            // at 60 frames a second: the scroll ran after the row's end while it grew, was over
            // first and stood 16 pt short of it, so the newest thumbnail was cut.
            .transaction { $0.animation = nil }
            .onChange(of: images) { [images] newValue in
                if #available(iOS 15, *), newValue.count > images.count {
                    // Poppin (2027-01-02): to the row's end, its side room too, so the newest
                    // thumbnail stands whole. The id asked for was `newValue.last?.id`, an
                    // optional, which is not the id a thumbnail wears: `AnyHashable` of an
                    // optional does not equal `AnyHashable` of what it holds (run that day).
                    // It asks one turn later, of the row as it has grown: inside the pass the
                    // row still has its old width, so the pick that first outgrew the box
                    // did not scroll at all (filmed that day).
                    DispatchQueue.main.async {
                        withAnimation {
                            reader.scrollTo(Self.row, anchor: .trailing)
                        }
                    }
                }
            }
        }
    }
}
