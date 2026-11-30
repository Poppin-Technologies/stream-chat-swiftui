//
// Copyright © 2024 Stream.io Inc. All rights reserved.
//

import QuickLook
import StreamChat
import SwiftUI

public struct FileAttachmentsContainer<Factory: ViewFactory>: View {

    @Injected(\.utils) private var utils
    @Injected(\.colors) private var colors

    var factory: Factory
    var message: ChatMessage
    var width: CGFloat
    var isFirst: Bool
    @Binding var scrolledId: String?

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

    public var body: some View {
        VStack(alignment: message.alignmentInBubble) {
            if let quotedMessage = utils.messageCachingUtils.quotedMessage(for: message) {
                factory.makeQuotedMessageView(
                    quotedMessage: quotedMessage,
                    fillAvailableSpace: !message.attachmentCounts.isEmpty,
                    isInComposer: false,
                    scrolledId: $scrolledId
                )
            }

            VStack(spacing: 0) {
                // Poppin (2026-11-30): the files stand on ONE neutral surface that reaches the
                // bubble's edges, and the bubble's own shape clips it. They used to be cards
                // with 4 points of the bubble around them: on a message you sent that was a
                // thick purple ring (Jackie: "notice the purple it doesnt look nice").
                VStack(spacing: 0) {
                    ForEach(Array(message.fileAttachments.enumerated()), id: \.element) { index, attachment in
                        if index > 0 {
                            Color(colors.innerBorder)
                                .frame(height: 1 / UIScreen.main.scale)
                                .padding(.leading, 58)
                        }
                        FileAttachmentView(
                            attachment: attachment,
                            width: width,
                            isFirst: isFirst
                        )
                    }
                }
                .background(Color(colors.fileCardSurface))
                if !message.text.isEmpty {
                    HStack {
                        Text(message.adjustedText)
                            .foregroundColor(textColor(for: message))
                            .standardPadding()
                        Spacer()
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
        .accessibilityIdentifier("FileAttachmentsContainer")
    }
}

public struct FileAttachmentView: View {
    @Injected(\.images) private var images
    @Injected(\.fonts) private var fonts
    @Injected(\.colors) private var colors

    /// Poppin (2026-11-30): a tap opens the system's full preview (Quick Look), like Apple
    /// Messages: the name on top, Done, the pages, share and markup. Quick Look reads a file on
    /// the phone, so the first tap fetches it and `ChatFileStore` keeps it. It was a web view
    /// in a sheet, which loaded the file again on every tap.
    @State private var previewURL: URL?
    @State private var isFetching = false
    @State private var fetchFailed = false

    var attachment: ChatMessageFileAttachment
    var width: CGFloat
    var isFirst: Bool

    public init(attachment: ChatMessageFileAttachment, width: CGFloat, isFirst: Bool) {
        self.attachment = attachment
        self.width = width
        self.isFirst = isFirst
    }

    public var body: some View {
        HStack {
            FileAttachmentDisplayView(
                url: attachment.assetURL,
                title: attachment.title ?? "",
                sizeString: attachment.file.sizeString
            )
            if isFetching {
                ProgressView()
            }
        }
        // Poppin (2026-11-30): no fill and no border of its own. The container paints the one
        // surface every file of the message stands on (`ColorPalette.fileCardSurface`).
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(width: width)
        .contentShape(Rectangle())
        .onTapGesture {
            openPreview()
        }
        .withUploadingStateIndicator(for: attachment.uploadingState, url: attachment.assetURL)
        .quickLookPreview($previewURL)
        .alert(isPresented: $fetchFailed) {
            Alert(
                title: Text("This file could not be opened"),
                message: Text("Check your connection and try again."),
                dismissButton: .default(Text("OK"))
            )
        }
        .accessibilityIdentifier("FileAttachmentView")
    }

    private func openPreview() {
        guard !isFetching else { return }
        isFetching = true
        ChatFileStore.shared.localCopy(of: attachment.assetURL, named: attachment.title) { result in
            isFetching = false
            switch result {
            case let .success(file):
                previewURL = file
            case .failure:
                fetchFailed = true
            }
        }
    }
}

public struct FileAttachmentDisplayView: View {

    @Injected(\.images) private var images
    @Injected(\.fonts) private var fonts
    @Injected(\.colors) private var colors

    var url: URL
    var title: String
    var sizeString: String

    public init(url: URL, title: String, sizeString: String) {
        self.url = url
        self.title = title
        self.sizeString = sizeString
    }

    // Poppin (2026-11-30): the two lines of Apple Messages' file card, the name in bold and
    // "PDF Document · 345 KB" under it (`ChatFileLabel`). The icon is the one Poppin had.
    public var body: some View {
        HStack(spacing: 10) {
            Image(uiImage: previewImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 34, height: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(ChatFileLabel.title(title, url: url))
                    .font(fonts.bodyBold)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundColor(Color(colors.text))
                Text(ChatFileLabel.detail(title, url: url, size: sizeString))
                    .font(fonts.footnote)
                    .lineLimit(1)
                    // A narrow card (the message box on a small phone) keeps the size in
                    // sight: the line shrinks a little before it is cut.
                    .minimumScaleFactor(0.85)
                    .foregroundColor(Color(colors.textLowEmphasis))
            }
            // The words take all the room the row has (a spacer after them cost 10 points).
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var previewImage: UIImage {
        let iconName = ChatFileLabel.fileExtension(of: title, url: url)
        return images.documentPreviews[iconName] ?? images.documentPreviews[url.pathExtension] ?? images.fileFallback
    }
}

extension ColorPalette {
    /// Poppin (2026-11-30): the neutral surface a file stands on, in a chat and in the message
    /// box: the grey of a received bubble, whoever sent the file. Never the sender's colour.
    var fileCardSurface: UIColor {
        var palette = self
        return palette.messageOtherUserBackground.first ?? background6
    }
}
