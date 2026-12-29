//
// Copyright © 2024 Stream.io Inc. All rights reserved.
//

import StreamChat
import SwiftUI

public struct ImageAttachmentContainer<Factory: ViewFactory>: View {
    @Injected(\.colors) private var colors
    @Injected(\.fonts) private var fonts
    @Injected(\.utils) private var utils
    @Injected(\.chatClient) private var chatClient

    /// Poppin: what Reply in the photo viewer does; nil where a reply cannot start.
    @Environment(\.photoViewerReply) private var photoViewerReply
    @Environment(\.photoViewerReacts) private var photoViewerReacts

    var factory: Factory
    let message: ChatMessage
    let width: CGFloat
    let isFirst: Bool
    @Binding var scrolledId: String?

    /// The open viewer: which photo it starts on, and whether it starts as the grid.
    @State private var viewer: PhotoViewerStart?

    /// Poppin (2026-12-22): open to the app, whose factory builds this view itself to stand its
    /// side buttons (save, share) beside a friend's picture. The same members, in the same order,
    /// as the factory's default passes them.
    public init(
        factory: Factory,
        message: ChatMessage,
        width: CGFloat,
        isFirst: Bool,
        scrolledId: Binding<String?>
    ) {
        self.factory = factory
        self.message = message
        self.width = width
        self.isFirst = isFirst
        _scrolledId = scrolledId
    }

    /// Poppin (2026-11-06): a live dm/group photo on the vanishing lifecycle carries
    /// `extraData["expiresAt"]`. The other person sees it sealed behind "Tap to view", and the
    /// view itself is what makes it disappear: closing the gallery reports `viewed`, the server
    /// tombstones the line and the `message.deleted` frame removes the row on both phones.
    private var isVanishing: Bool { message.extraData["expiresAt"] != nil }
    /// Opens once: the card, the one view, the report on closing.
    private var isSealed: Bool { message.mediaOpensOnce }
    /// Poppin (2026-11-21): a photo its sender marked No Screenshots shows to the other person
    /// only inside the covered viewer, so the list draws the card for it too. Without View Once
    /// it stays, and opens as often as they like.
    private var isCovered: Bool { message.mediaIsCovered }
    private var showsCard: Bool { message.mediaIsSealed }

    /// Poppin (2026-11-21): two or more photos draw as a stack with no bubble, like Messages.
    private var showsStack: Bool {
        guard #available(iOS 17.0, *) else { return false }
        return !showsCard && message.imageAttachments.count > 1
    }

    private var edge: HorizontalAlignment {
        message.isSentByCurrentUser ? .trailing : .leading
    }

    public var body: some View {
        // Poppin (2026-11-21): the sender's "Disappears" line stands under the bubble, not inside
        // its colour.
        VStack(alignment: edge, spacing: 0) {
            if showsStack {
                stackBody
            } else {
                bubbleBody
            }
            if message.isSentByCurrentUser, isVanishing || message.blocksScreenshots {
                VanishingMediaCaption(opensOnce: isVanishing, noScreenshots: message.blocksScreenshots)
            }
        }
        .opensViewer(on: $viewer, onClosed: {
            if isSealed, let cid = message.cid {
                chatClient.reportMediaViewed(channelId: cid.id, messageId: message.id)
            }
        }) { start, exit in
            GalleryView(
                imageAttachments: message.imageAttachments,
                author: message.author,
                isShown: exit.isShown,
                selected: start.index,
                startsInGrid: start.grid,
                isOneTimeView: isSealed,
                isProtected: isCovered,
                reactsTo: photoViewerReacts && !isSealed ? message : nil,
                onReply: photoViewerReply.map { reply in { exit.close(then: reply) } }
            )
            .mediaCover(isCovered) { exit.close() }
        }
        .accessibilityIdentifier("ImageAttachmentContainer")
    }

    private func open(_ index: Int, grid: Bool = false) {
        guard message.localState == nil else { return }
        viewer = PhotoViewerStart(index: index, grid: grid)
    }

    /// The original this photo's bubble draws inside itself: only where the message has no words.
    /// With words it goes into their bubble (`MediaWords`).
    private var quoteInBubble: ChatMessage? {
        message.text.isEmpty ? utils.messageCachingUtils.quotedMessage(for: message) : nil
    }

    /// Whether this view draws the message's words, under the photo in a bubble of their own.
    /// With a video in the same message they stand once, under the video.
    private var drawsWords: Bool {
        !message.text.isEmpty && message.videoAttachments.isEmpty
    }

    /// Poppin (2026-12-29): the bubble holds the photo alone. Its words stand under it in a
    /// bubble of their own, as a stack's do (Jackie, of a photo sent with words: "not embeeded
    /// into the image it should be seperate").
    private var bubbleBody: some View {
        VStack(alignment: edge, spacing: MediaWordsLayout.gap) {
            VStack(
                alignment: message.alignmentInBubble,
                spacing: 0
            ) {
                if let quotedMessage = quoteInBubble {
                    factory.makeQuotedMessageView(
                        quotedMessage: quotedMessage,
                        fillAvailableSpace: !message.attachmentCounts.isEmpty,
                        isInComposer: false,
                        scrolledId: $scrolledId
                    )
                }

                if showsCard {
                    VanishingMediaCard(kind: .photo, width: width, opensOnce: isSealed) {
                        open(0)
                    }
                } else if message.mediaIsUnderInk {
                    // Poppin (2026-11-22): under Invisible Ink until its reader taps it; the
                    // next tap opens the photo as on any other.
                    InkMediaGate(message: message) { covered, uncover in
                        photoTile.inkCover(covered, uncover: uncover)
                    }
                } else {
                    photoTile
                }
            }
            .modifier(
                factory.makeMessageViewModifier(
                    for: MessageModifierInfo(
                        message: message,
                        // The tail is the last bubble's: the words', where they stand under it.
                        isFirst: isFirst && message.videoAttachments.isEmpty && !drawsWords
                    )
                )
            )

            if drawsWords {
                if let room = wordsRoom {
                    words.frame(maxWidth: room, alignment: Alignment(horizontal: edge, vertical: .center))
                } else {
                    words
                }
            }
        }
    }

    private var words: some View {
        MediaWords(factory: factory, message: message, isFirst: isFirst, width: width, scrolledId: $scrolledId)
    }

    /// The most room the words under ONE photo take: the photo's own width. The row is then as
    /// wide as its photo, so a reaction and the side buttons stand on the photo and not beside
    /// longer words (seen 2026-12-29: a heart stood 98 pt off a tall photo). nil where the words
    /// take the row's room: under a photo narrower than six tenths of the row, whose words would
    /// stand in a thin column, and where the bubble is as wide as the row anyway.
    private var wordsRoom: CGFloat? {
        guard !showsCard, quoteInBubble == nil, message.imageAttachments.count == 1,
              let fitted = ImageAttachmentView.fittedSize(of: message, in: width),
              fitted.width >= (width * 0.6).rounded() else { return nil }
        return fitted.width
    }

    /// The photo, or the grid of several, as the bubble holds it.
    private var photoTile: some View {
        ImageAttachmentView(
            message: message,
            width: width,
            hugsShape: quoteInBubble == nil
        ) { index in
            open(index)
        }
        .transaction { transaction in
          transaction.disablesAnimations = true
          transaction.animation = nil
        }
    }

    /// The stack has no bubble. A quote keeps its place above it, and the words get a bubble of
    /// their own under it (`MediaWords`), which then holds the quote too.
    @ViewBuilder
    private var stackBody: some View {
        if #available(iOS 17.0, *) {
            VStack(alignment: edge, spacing: MediaWordsLayout.stackGap) {
                if let quotedMessage = quoteInBubble {
                    factory.makeQuotedMessageView(
                        quotedMessage: quotedMessage,
                        fillAvailableSpace: false,
                        isInComposer: false,
                        scrolledId: $scrolledId
                    )
                    .modifier(
                        factory.makeMessageViewModifier(
                            for: MessageModifierInfo(message: message, isFirst: false)
                        )
                    )
                }

                if message.mediaIsUnderInk {
                    // Poppin (2026-11-22): under Invisible Ink the stack stands blurred and
                    // still; a tap on it uncovers every photo of the message.
                    InkMediaGate(message: message) { covered, uncover in
                        PhotoStackView(
                            message: message,
                            width: width,
                            covered: covered,
                            photoTapped: { index in
                                if covered { uncover() } else { open(index) }
                            },
                            gridTapped: {
                                if covered { uncover() } else { open(0, grid: true) }
                            }
                        )
                    }
                } else {
                    PhotoStackView(
                        message: message,
                        width: width,
                        photoTapped: { index in open(index) },
                        gridTapped: { open(0, grid: true) }
                    )
                }

                if drawsWords {
                    MediaWords(factory: factory, message: message, isFirst: isFirst, width: width, scrolledId: $scrolledId)
                }
            }
            .frame(maxWidth: width, alignment: Alignment(horizontal: edge, vertical: .center))
        }
    }
}

/// What the photo viewer opens on.
struct PhotoViewerStart: Equatable {
    let index: Int
    let grid: Bool
}

/// Poppin (2026-12-29): the room between a picture or a video and the words under it.
enum MediaWordsLayout {
    /// Under ONE photo or a video: the room between two back to back bubbles of one sender (the
    /// row's `bubbleBottomGap` in `MessageContainerView`, read off Messages), so the two stand as
    /// Messages draws a photo and the words sent with it. With more room the words stood nearer
    /// to the next message than to their own picture (seen 2026-12-29 at 6 pt).
    static let gap: CGFloat = 1
    /// Under a stack of photos, which keeps the room its words always had.
    static let stackGap: CGFloat = 6
}

/// Poppin (2026-12-29): the words sent with a picture or a video stand under it in a bubble of
/// their own, drawn exactly as the same words are as a message of their own (Jackie, with a film
/// of Messages: "not embeeded into the image it should be seperate"). ONE make of it, for a
/// photo, a stack of photos and a video.
struct MediaWords<Factory: ViewFactory>: View {
    let factory: Factory
    let message: ChatMessage
    /// Whether these words are the last bubble of their sender's run: they carry the tail then.
    let isFirst: Bool
    let width: CGFloat
    @Binding var scrolledId: String?

    var body: some View {
        if message.shouldRenderAsJumbomoji {
            factory.makeEmojiTextView(message: message, scrolledId: $scrolledId, isFirst: isFirst)
        } else {
            factory.makeMessageTextView(for: message, isFirst: isFirst, availableWidth: width, scrolledId: $scrolledId)
        }
    }
}

public struct AttachmentTextView<Factory: ViewFactory>: View {

    @Injected(\.colors) private var colors
    @Injected(\.fonts) private var fonts

    var message: ChatMessage
    var factory: Factory

    public init(message: ChatMessage, factory: Factory) {
        self.message = message
        self.factory = factory
    }

    public var body: some View {
        HStack {
          factory.makeMessageText(message: message)
                .font(fonts.body)
                .standardPadding()
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .background(Color(backgroundColor))
        .accessibilityIdentifier("AttachmentTextView")
    }

    private var backgroundColor: UIColor {
        var colors = colors
        if message.isSentByCurrentUser {
            if message.type == .ephemeral {
                return colors.background8
            } else {
                return colors.messageCurrentUserBackground[0]
            }
        } else {
            return colors.messageOtherUserBackground[0]
        }
    }
}

struct ImageAttachmentView: View {
    @Injected(\.colors) private var colors
    @Injected(\.fonts) private var fonts
    @Injected(\.utils) private var utils

    let message: ChatMessage
    let width: CGFloat
    /// Poppin (2026-11-21): one photo draws in its own shape (every photo was cut to 4:3), capped so a
    /// tall screenshot does not fill the screen. `false` keeps the bubble's full width: with a caption
    /// or a quote in the same bubble a narrower photo would leave the bubble's colour beside it.
    var hugsShape = false
    var imageTapped: ((Int) -> Void)? = nil

    private let spacing: CGFloat = 2
    private let maxDisplayedImages = 4

    /// A single photo's own shape in a tile `width` wide. nil while its shape is not known.
    static func fittedSize(of message: ChatMessage, in width: CGFloat) -> CGSize? {
        message.imageAttachments.first.flatMap { PhotoShape.ratio(of: $0) }.map {
            PhotoShape.size(ratio: $0, in: CGSize(width: width, height: (width * 1.25).rounded()))
        }
    }

    private var singleSize: CGSize {
        guard let fitted = Self.fittedSize(of: message, in: width) else {
            return CGSize(width: width, height: fullHeight)
        }
        return hugsShape ? fitted : CGSize(width: width, height: fitted.height)
    }

    private var imageCDN: ImageCDN {
        utils.imageCDN
    }

    private var sources: [URL] {
        message.imageAttachments.map { attachment in
            if let state = attachment.uploadingState {
                return state.localFileURL
            } else {
                return attachment.imageURL
            }
        }
    }

    var body: some View {
        Group {
            if sources.count == 1 {
                SingleImageView(
                    source: sources[0],
                    width: singleSize.width,
                    height: singleSize.height,
                    imageTapped: imageTapped,
                    index: 0
                )
                .withUploadingStateIndicator(for: uploadState(for: 0), url: sources[0])
            } else if sources.count == 2 {
                HStack(spacing: spacing) {
                    MultiImageView(
                        source: sources[0],
                        width: width / 2,
                        height: fullHeight,
                        imageTapped: imageTapped,
                        index: 0
                    )
                    .withUploadingStateIndicator(for: uploadState(for: 0), url: sources[0])

                    MultiImageView(
                        source: sources[1],
                        width: width / 2,
                        height: fullHeight,
                        imageTapped: imageTapped,
                        index: 1
                    )
                    .withUploadingStateIndicator(for: uploadState(for: 1), url: sources[1])
                }
            } else if sources.count == 3 {
                HStack(spacing: spacing) {
                    MultiImageView(
                        source: sources[0],
                        width: width / 2,
                        height: fullHeight,
                        imageTapped: imageTapped,
                        index: 0
                    )
                    .withUploadingStateIndicator(for: uploadState(for: 0), url: sources[0])

                    VStack(spacing: spacing) {
                        MultiImageView(
                            source: sources[1],
                            width: width / 2,
                            height: fullHeight / 2,
                            imageTapped: imageTapped,
                            index: 1
                        )
                        .withUploadingStateIndicator(for: uploadState(for: 1), url: sources[1])

                        MultiImageView(
                            source: sources[2],
                            width: width / 2,
                            height: fullHeight / 2,
                            imageTapped: imageTapped,
                            index: 2
                        )
                        .withUploadingStateIndicator(for: uploadState(for: 2), url: sources[2])
                    }
                }
            } else if sources.count > 3 {
                HStack(spacing: spacing) {
                    VStack(spacing: spacing) {
                        MultiImageView(
                            source: sources[0],
                            width: width / 2,
                            height: fullHeight / 2,
                            imageTapped: imageTapped,
                            index: 0
                        )
                        .withUploadingStateIndicator(for: uploadState(for: 0), url: sources[0])

                        MultiImageView(
                            source: sources[2],
                            width: width / 2,
                            height: fullHeight / 2,
                            imageTapped: imageTapped,
                            index: 2
                        )
                        .withUploadingStateIndicator(for: uploadState(for: 2), url: sources[2])
                    }

                    VStack(spacing: spacing) {
                        MultiImageView(
                            source: sources[1],
                            width: width / 2,
                            height: fullHeight / 2,
                            imageTapped: imageTapped,
                            index: 1
                        )
                        .withUploadingStateIndicator(for: uploadState(for: 1), url: sources[1])

                        ZStack {
                            MultiImageView(
                                source: sources[3],
                                width: width / 2,
                                height: fullHeight / 2,
                                imageTapped: imageTapped,
                                index: 3
                            )
                            .withUploadingStateIndicator(for: uploadState(for: 3), url: sources[3])

                            if notDisplayedImages > 0 {
                                Color.black.opacity(0.4)
                                    .allowsHitTesting(false)

                                Text("+\(notDisplayedImages)")
                                    .foregroundColor(Color(colors.staticColorText))
                                    .font(fonts.title)
                                    .allowsHitTesting(false)
                            }
                        }
                        .frame(width: width / 2, height: fullHeight / 2)
                    }
                }
            }
        }
        .frame(
            width: sources.count == 1 ? singleSize.width : width,
            height: sources.count == 1 ? singleSize.height : fullHeight
        )
    }

    private var fullHeight: CGFloat {
        3 * width / 4
    }

    private var notDisplayedImages: Int {
        sources.count > maxDisplayedImages ? sources.count - maxDisplayedImages : 0
    }

    private func uploadState(for index: Int) -> AttachmentUploadingState? {
        message.imageAttachments[index].uploadingState
    }
}

struct SingleImageView: View {
    let source: URL
    let width: CGFloat
    let height: CGFloat
    var imageTapped: ((Int) -> Void)? = nil
    var index: Int?

    var body: some View {
        LazyLoadingImage(
            source: source,
            width: width,
            height: height,
            imageTapped: imageTapped,
            index: index
        )
        .frame(width: width, height: height)
        .accessibilityIdentifier("SingleImageView")
    }
}

struct MultiImageView: View {
    let source: URL
    let width: CGFloat
    let height: CGFloat
    var imageTapped: ((Int) -> Void)? = nil
    var index: Int?

    var body: some View {
        LazyLoadingImage(
            source: source,
            width: width,
            height: height,
            imageTapped: imageTapped,
            index: index
        )
        .frame(width: width, height: height)
        .accessibilityIdentifier("MultiImageView")
    }
}

struct LazyLoadingImage: View {
    @Injected(\.utils) private var utils

    @State private var image: UIImage?
    @State private var error: Error?

    let source: URL
    let width: CGFloat
    let height: CGFloat
    var resize: Bool = true
    var shouldSetFrame: Bool = true
    var imageTapped: ((Int) -> Void)? = nil
    var index: Int?
    var onImageLoaded: (UIImage) -> Void = { _ in /* Default implementation. */ }
    /// Poppin (2026-12-29): the tile opens in the viewer although something else takes its tap (a
    /// photo of the stack), so the viewer finds it too.
    var opensInViewer = false

    var body: some View {
        // Poppin (2026-12-29): a picture the viewer just sent is drawn in the tile's first frame,
        // from the shelf, whatever address its message names for it by now (`SentPictures`).
        let shown = image ?? SentPictures.shared.picture(at: source)
        ZStack {
            if let image = shown {
                imageView(for: image)
                if let imageTapped = imageTapped {
                    // NOTE: needed because of bug with SwiftUI.
                    // The click area expands outside the image view (although not visible).
                    // A clear colour with a content shape, never a nearly invisible rectangle: a shape at
                    // opacity 0.0001 or less takes no tap on iOS 26.4 and later (measured 2026-11-22,
                    // scripts/ui-proof/tap-opacity-lab: a single photo did not open, 3 taps of 3).
                    Color.clear
                        .frame(width: width, height: height)
                        .contentShape(Rectangle())
                        .highPriorityGesture(
                            TapGesture()
                                .onEnded { _ in
                                    imageTapped(index ?? 0)
                                }
                        )
                }
            } else if error != nil {
                Color(.secondarySystemBackground)
            } else {
                ZStack {
                    Color(.secondarySystemBackground)
                    ProgressView()
                }
            }
        }
        // Poppin (2026-12-29): where the viewer's picture comes from and goes back to. Behind the
        // tile, so it changes nothing of its room.
        .background(
            Group {
                if imageTapped != nil || opensInViewer {
                    ViewerAnchor(address: source, picture: shown)
                }
            }
        )
        .onAppear {
            if image != nil {
                return
            }
            // Poppin (2026-12-29): the shelf's picture is this tile's own from here on. Nothing
            // is loaded, so no second picture takes its place.
            if let sent = SentPictures.shared.picture(at: source) {
                image = sent
                onImageLoaded(sent)
                return
            }

            utils.imageLoader.loadImage(
                url: source,
                imageCDN: utils.imageCDN,
                resize: resize,
                preferredSize: CGSize(width: width, height: height),
                completion: { result in
                    switch result {
                    case let .success(image):
                        self.image = image
                        // Poppin (2026-12-29): a waiting send put back after a restart is drawn
                        // from its file: the same picture stands on once it is uploaded.
                        SentPictures.shared.hold(image, at: source)
                        onImageLoaded(image)
                    case let .failure(error):
                        self.error = error
                    }
                }
            )
        }
    }

    func imageView(for image: UIImage) -> some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFill()
            .aspectRatio(contentMode: .fill)
            .frame(width: shouldSetFrame ? width : nil, height: shouldSetFrame ? height : nil)
            .allowsHitTesting(false)
            .scaleEffect(1.0001) // Needed because of SwiftUI sometimes incorrectly displaying landscape images.
            .clipped()
    }
}

extension ChatMessage {

    var alignmentInBubble: HorizontalAlignment {
        .leading
    }
}
