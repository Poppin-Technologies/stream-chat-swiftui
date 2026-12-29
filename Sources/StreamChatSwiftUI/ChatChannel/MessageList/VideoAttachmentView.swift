//
// Copyright © 2024 Stream.io Inc. All rights reserved.
//

import AVKit
import StreamChat
import SwiftUI

public struct VideoAttachmentsContainer<Factory: ViewFactory>: View {

    @Injected(\.utils) private var utils

    var factory: Factory
    let message: ChatMessage
    let width: CGFloat
    /// Whether this is the last bubble of its sender's run: the words under the video carry the
    /// tail then.
    var isFirst: Bool = true
    @Binding var scrolledId: String?

    public var body: some View {
        // Poppin (2026-11-21): the sender's "Disappears" line stands under the bubble, not inside
        // its colour (it was drawn inside when the video had a caption or a quote).
        VStack(alignment: message.isSentByCurrentUser ? .trailing : .leading, spacing: 0) {
            bubble
            if message.isSentByCurrentUser, message.extraData["expiresAt"] != nil || message.blocksScreenshots {
                VanishingMediaCaption(opensOnce: message.extraData["expiresAt"] != nil, noScreenshots: message.blocksScreenshots)
            }
        }
        .accessibilityIdentifier("VideoAttachmentsContainer")
    }

    /// Poppin (2026-12-29): the video stands alone and its words under it in a bubble of their
    /// own (`MediaWords`), as a photo's do. A quote drawn inside a bubble goes with the words.
    private var bubble: some View {
        VStack(alignment: message.isSentByCurrentUser ? .trailing : .leading, spacing: MediaWordsLayout.gap) {
            if message.text.isEmpty, let quotedMessage = utils.messageCachingUtils.quotedMessage(for: message) {
                VStack {
                    factory.makeQuotedMessageView(
                        quotedMessage: quotedMessage,
                        fillAvailableSpace: !message.attachmentCounts.isEmpty,
                        isInComposer: false,
                        scrolledId: $scrolledId
                    )

                    VideoAttachmentsList(
                        message: message,
                        width: width
                    )
                }
                .modifier(
                    factory.makeMessageViewModifier(
                        for: MessageModifierInfo(
                            message: message,
                            isFirst: false
                        )
                    )
                )
            } else {
                VideoAttachmentsList(
                    message: message,
                    width: width
                )
            }

            if !message.text.isEmpty {
                MediaWords(factory: factory, message: message, isFirst: isFirst, width: width, scrolledId: $scrolledId)
            }
        }
    }
}

public struct VideoAttachmentsList: View {

    let message: ChatMessage
    let width: CGFloat

    public init(message: ChatMessage, width: CGFloat) {
        self.message = message
        self.width = width
    }

    public var body: some View {
        VStack {
            ForEach(message.videoAttachments, id: \.self) { attachment in
                VideoAttachmentView(
                    attachment: attachment,
                    message: message,
                    width: width
                )
                .withUploadingStateIndicator(
                    for: attachment.uploadingState,
                    url: attachment.videoURL
                )
            }
        }
    }
}

public struct VideoAttachmentView: View {
    @Injected(\.chatClient) private var chatClient


    let attachment: ChatMessageVideoAttachment
    let message: ChatMessage
    let width: CGFloat
    var ratio: CGFloat = 0.75
    var cornerRadius: CGFloat = 24

    /// Poppin (2026-11-06): a live dm/group video on the vanishing lifecycle is sealed for the
    /// other person until they open it; closing the player reports `viewed` (see
    /// ImageAttachmentContainer for the photo twin).
    private var isSealed: Bool { message.mediaOpensOnce }

    public init(
        attachment: ChatMessageVideoAttachment,
        message: ChatMessage,
        width: CGFloat,
        ratio: CGFloat = 0.75,
        cornerRadius: CGFloat = 24
    ) {
        self.attachment = attachment
        self.message = message
        self.width = width
        self.ratio = ratio
        self.cornerRadius = cornerRadius
    }

    @Environment(\.photoViewerReacts) private var photoViewerReacts
    @State var previewImage: UIImage?
    @State var error: Error?
    @State var fullScreenShown = false

    public var body: some View {
        Group {
            if message.mediaIsUnderInk {
                // Poppin (2026-11-22): under Invisible Ink until its reader taps it; the next
                // tap plays the video as on any other.
                InkMediaGate(message: message, part: attachment.videoURL.absoluteString) { covered, uncover in
                    player.inkCover(covered, cornerRadius: cornerRadius, uncover: uncover)
                }
            } else {
                player
            }
        }
        .accessibilityIdentifier("VideoAttachmentView")
    }

    private var player: some View {
        VideoAttachmentContentView(
            attachment: attachment,
            author: message.author,
            width: width,
            ratio: ratio,
            cornerRadius: cornerRadius,
            sealed: message.mediaIsSealed,
            opensOnce: isSealed,
            covered: message.mediaIsCovered,
            reactsTo: photoViewerReacts && !isSealed ? message : nil,
            onViewerClosed: {
                if isSealed, let cid = message.cid {
                    chatClient.reportMediaViewed(channelId: cid.id, messageId: message.id)
                }
            }
        )
    }
}

public struct VideoAttachmentContentView: View {

    @Injected(\.utils) private var utils
    @Injected(\.images) private var images

    private var videoPreviewLoader: VideoPreviewLoader {
        utils.videoPreviewLoader
    }

    public let attachment: ChatMessageVideoAttachment
    public let author: ChatUser
    public let width: CGFloat
    public var ratio: CGFloat = 0.75
    public var cornerRadius: CGFloat = 24
    /// Poppin (2026-11-06): a sealed vanishing video draws the "Tap to view" card instead of
    /// its poster; `onViewerClosed` fires when the full-screen player is dismissed.
    public var sealed: Bool = false
    /// Poppin (2026-11-21): false for a sealed video that stays (No Screenshots without View
    /// Once); `covered` shows its player inside the app's capture cover.
    public var opensOnce: Bool = true
    public var covered: Bool = false
    /// Poppin (2026-12-17): the message a reaction in the viewer goes to. Nil: none can be given.
    public var reactsTo: ChatMessage? = nil
    public var onViewerClosed: (() -> Void)? = nil
    @Environment(\.photoViewerReply) private var photoViewerReply
  
  
    public init(
        attachment: ChatMessageVideoAttachment,
        author: ChatUser,
        width: CGFloat,
        ratio: CGFloat,
        cornerRadius: CGFloat,
        sealed: Bool = false,
        opensOnce: Bool = true,
        covered: Bool = false,
        reactsTo: ChatMessage? = nil,
        onViewerClosed: (() -> Void)? = nil
    ) {
      self.attachment = attachment
      self.author = author
      self.width = width
      self.ratio = ratio
      self.cornerRadius = cornerRadius
      self.sealed = sealed
      self.opensOnce = opensOnce
      self.covered = covered
      self.reactsTo = reactsTo
      self.onViewerClosed = onViewerClosed
    }

    @State var previewImage: UIImage?
    @State var error: Error?
    @State var fullScreenShown = false

    public var body: some View {
        Group {
            if sealed {
                VanishingMediaCard(kind: .video, width: width, ratio: ratio, cornerRadius: cornerRadius, opensOnce: opensOnce) {
                    fullScreenShown = true
                }
            } else {
                videoPreview
            }
        }
        .opensViewer(when: $fullScreenShown, onClosed: { onViewerClosed?() }) { exit in
            GalleryView(
                video: attachment,
                poster: previewImage,
                author: author,
                isShown: exit.isShown,
                isOneTimeView: sealed && opensOnce,
                isProtected: covered,
                reactsTo: reactsTo,
                onReply: photoViewerReply.map { reply in { exit.close(then: reply) } }
            )
            .mediaCover(covered) { exit.close() }
        }
        .onAppear {
            guard !sealed else { return } // nothing to preview behind the seal
            videoPreviewLoader.loadPreviewForVideo(at: attachment.videoURL) { result in
                switch result {
                case let .success(image):
                    self.previewImage = image
                case let .failure(error):
                    self.error = error
                }
            }
        }
    }

    private var videoPreview: some View {
        ZStack {
            if let previewImage = previewImage {
                Image(uiImage: previewImage)
                    .resizable()
                    .scaledToFill()
                    .clipped()
                    .allowsHitTesting(false)

                if width > 64 && attachment.uploadingState == nil {
                    VStack {
                        Image(uiImage: images.playFilled)
                            .customizable()
                            .frame(width: 24)
                            .foregroundColor(.white)
                            .modifier(ShadowModifier())
                    }
                    .frame(width: width, height: width * ratio)
                    .contentShape(Rectangle())
                    .clipped()
                    .onTapGesture {
                        fullScreenShown = true
                    }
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
        .frame(width: width, height: width * ratio)
        // Poppin (2026-12-29): where the viewer's video comes from and goes back to.
        .background(ViewerAnchor(address: attachment.videoURL, picture: previewImage))
        .cornerRadius(cornerRadius)
    }
}
