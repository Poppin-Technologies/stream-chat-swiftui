//
// Copyright © 2024 Stream.io Inc. All rights reserved.
//

import StreamChat
import SwiftUI

/// View for the giphy attachments.
public struct GiphyAttachmentView<Factory: ViewFactory>: View {

    @Injected(\.chatClient) private var chatClient
    @Injected(\.colors) private var colors
    @Injected(\.fonts) private var fonts
    @Injected(\.utils) private var utils

    let factory: Factory
    let message: ChatMessage
    let width: CGFloat
    let isFirst: Bool
    @Binding var scrolledId: String?

    /// Poppin (2026-11-21): an older GIF carries no size on the wire. Its shape then comes from the
    /// loaded file, so the GIF fills its frame and no bubble colour stands above and under it.
    @State private var loadedRatio: CGFloat?
    /// Poppin (2026-12-11): the GIF or sticker opened big, in the photo viewer.
    @State private var viewerShown = false
    /// Poppin (2026-12-17): the viewer has the same Reply and the same reactions as a photo's.
    @Environment(\.photoViewerReply) private var photoViewerReply
    @Environment(\.photoViewerReacts) private var photoViewerReacts

    public var body: some View {
        VStack(
            alignment: message.alignmentInBubble,
            spacing: 0
        ) {
            if let quotedMessage {
                factory.makeQuotedMessageView(
                    quotedMessage: quotedMessage,
                    fillAvailableSpace: !message.attachmentCounts.isEmpty,
                    isInComposer: false,
                    scrolledId: $scrolledId
                )
            }

            // Poppin: the row takes its final height before the GIF lands (the wire carries the
            // GIF's width and height). Without it a loading GIF was a strip that grew when its
            // file arrived, and pushed the rows under the finger.
            // Poppin (2026-11-21): no GIPHY tag on the GIF (Messages shows none; the GIF search
            // keeps GIPHY's name).
            // Poppin (2026-12-11, Jackie: "2x smaller they can click on it to see bigger"): a
            // GIF or a sticker is drawn at half the bubble's width, and a tap opens it big.
            LazyGiphyView(
                source: message.giphyAttachments[0].previewURL,
                width: shownWidth,
                aspectRatio: shownAspectRatio,
                onLoaded: giphyAspectRatio == nil ? { size in learnShape(from: size) } : nil
            )
            .frame(maxWidth: shownWidth)
            // Poppin (2026-12-29): where the viewer's GIF comes from and goes back to.
            .background(ViewerAnchor(
                address: message.giphyAttachments[0].previewURL,
                shape: CGSize(width: shownAspectRatio, height: 1)
            ))
            .contentShape(Rectangle())
            .onTapGesture {
                // Not while it is still being sent, and not a draft that still shows its buttons.
                guard message.localState == nil, giphyActions.isEmpty else { return }
                viewerShown = true
            }

            if !giphyActions.isEmpty {
                HStack {
                    ForEach(0..<giphyActions.count, id: \.self) { index in
                        let action = giphyActions[index]
                        Button {
                            execute(action: action)
                        } label: {
                            Text(action.value.firstUppercased)
                                .padding(.horizontal, 4)
                                .padding(.vertical)
                        }
                        .foregroundColor(
                            action.style == .primary ?
                                colors.tintColor :
                                Color(colors.textLowEmphasis)
                        )
                        .font(fonts.bodyBold)
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .modifier(
            factory.makeMessageViewModifier(
                for: MessageModifierInfo(
                    message: message,
                    isFirst: isFirst
                )
            )
        )
        // Poppin (2026-12-17, Jackie: "theres a big padding on the left"): a GIF on its own is a row as
        // wide as it, so it stands on the bubbles' edge and its reactions on its own corner. Since GIFs
        // went to half the width the row kept all of it, and centred them in it.
        .frame(
            maxWidth: standsAlone ? shownWidth : width,
            alignment: message.isSentByCurrentUser ? .trailing : .leading
        )
        .accessibilityIdentifier("GiphyAttachmentView")
        .opensViewer(when: $viewerShown) { exit in
            GalleryView(
                gif: message.giphyAttachments[0].previewURL,
                author: message.author,
                isShown: exit.isShown,
                reactsTo: photoViewerReacts ? message : nil,
                onReply: photoViewerReply.map { reply in { exit.close(then: reply) } }
            )
        }
    }

    /// Poppin (2026-12-11): the width a GIF or a sticker is drawn at, half the bubble's.
    private var shownWidth: CGFloat { width * 0.5 }

    private var quotedMessage: ChatMessage? {
        utils.messageCachingUtils.quotedMessage(for: message)
    }

    /// Nothing but the GIF in the row: no quote over it, and no buttons of a draft under it.
    private var standsAlone: Bool { quotedMessage == nil && giphyActions.isEmpty }

    /// Poppin: width over height from the message itself, nil when the wire did not carry them.
    private var giphyAspectRatio: CGFloat? {
        let extraData = message.giphyAttachments[0].extraData
        guard let width = extraData["width"]?.numberValue, let height = extraData["height"]?.numberValue,
              width > 0, height > 0 else { return nil }
        return CGFloat(width / height)
    }

    /// The wire's shape, else the one learned from the file (this view, or an earlier one of the same
    /// GIF), else 4:3 until the file lands.
    private var shownAspectRatio: CGFloat {
        giphyAspectRatio ?? loadedRatio ?? GiphyShapes.shared.ratio(for: message.giphyAttachments[0].previewURL) ?? 4 / 3
    }

    private func learnShape(from size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let ratio = size.width / size.height
        GiphyShapes.shared.note(ratio, for: message.giphyAttachments[0].previewURL)
        if loadedRatio != ratio {
            loadedRatio = ratio
        }
    }

    private var giphyActions: [AttachmentAction] {
        message.giphyAttachments[0].actions
    }

    private func execute(action: AttachmentAction) {
        guard let cid = message.cid else {
            log.error("Failed to take the tap on attachment action \(action)")
            return
        }

        chatClient
            .messageController(
                cid: cid,
                messageId: message.id
            )
            .dispatchEphemeralMessageAction(action)
    }
}

/// Poppin (2026-11-21): the shapes of GIFs whose message carried no size, learned from the loaded
/// file and kept for the session, so the row has its final height the next time it scrolls in.
final class GiphyShapes {
    static let shared = GiphyShapes()
    private var ratios = [URL: CGFloat]()

    func ratio(for url: URL) -> CGFloat? {
        ratios[url]
    }

    func note(_ ratio: CGFloat, for url: URL) {
        ratios[url] = ratio
    }
}

public struct LazyGiphyView: View {
  
  public init(source: URL, width: CGFloat, loadingBG: Color = Color(.secondarySystemBackground), fill: Bool = false, isAnimating: Bool = true, aspectRatio: CGFloat? = nil, onLoaded: ((CGSize) -> Void)? = nil) {
    self.source = source
    self.width = width
    self.loadingBG = loadingBG
    self.resizeMode = fill ? nil : .aspectFit
    self.isAnimating = isAnimating
    self.aspectRatio = aspectRatio
    self.onLoaded = onLoaded
  }

  public let source: URL
  public let width: CGFloat
  public let loadingBG: Color
  private let resizeMode: ImageResizingMode?
  /// When `false`, a loaded GIF stays mounted with its display link paused
  /// (resumes mid-loop on `true`). Default preserves prior behavior.
  private let isAnimating: Bool
  /// Width over height when the caller knows it: the view then has its final size while the GIF
  /// loads. `nil` keeps the size the loaded GIF brings (every caller before 2026-11-20).
  private let aspectRatio: CGFloat?
  /// The size of the loaded file, for a caller that has to learn the GIF's shape from it.
  private let onLoaded: ((CGSize) -> Void)?

  public var body: some View {
    LazyImage(imageURL: source) { state in
      if let imageContainer = state.imageContainer {
        NukeImage(imageContainer, resizingMode: resizeMode)
          .gifPlaybackEnabled(isAnimating)
      } else if state.error != nil {
        loadingBG
      } else {
        loadingBG
      }
    }
    .onDisappear(.cancel)
    .onSuccess { response in
      onLoaded?(response.image.size)
    }
    .processors([ImageProcessors.Resize(width: width), ImageProcessors.RoundedCorners(radius: 8.0)])
    .priority(.high)
    .aspectRatio(aspectRatio, contentMode: .fit)
  }
}
