//
// Copyright © 2024 Stream.io Inc. All rights reserved.
//

import StreamChat
import SwiftUI

/// View for an added file displayed in the composer input.
public struct AddedFileAttachmentsView: View {

    @Injected(\.colors) private var colors

    var addedFileURLs: [URL]
    var onDiscardAttachment: (String) -> Void

    public init(addedFileURLs: [URL], onDiscardAttachment: @escaping (String) -> Void) {
        self.addedFileURLs = addedFileURLs
        self.onDiscardAttachment = onDiscardAttachment
    }

    public var body: some View {
        // Poppin (2026-11-30): a waiting file is the card of a sent one, inside the message box
        // (Apple Messages' look): the same neutral surface, no border.
        VStack(alignment: .leading, spacing: 6) {
            ForEach(0..<addedFileURLs.count, id: \.self) { i in
                let url = addedFileURLs[i]
                FileAttachmentDisplayView(
                    url: url,
                    title: url.lastPathComponent,
                    sizeString: url.sizeString
                )
                .padding(.leading, 12)
                // The remove button stands on the card's top trailing corner.
                .padding(.trailing, 24)
                .padding(.vertical, 10)
                .frame(maxWidth: 300, alignment: .leading)
                .background(Color(colors.fileCardSurface))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .id(url)
                .overlay(
                    DiscardAttachmentButton(
                        attachmentIdentifier: url.absoluteString,
                        onDiscard: onDiscardAttachment
                    )
                )
            }
        }
    }
}

extension URL {

    var sizeString: String {
        _ = startAccessingSecurityScopedResource()
        if let file = try? AttachmentFile(url: self) {
            stopAccessingSecurityScopedResource()
            return file.sizeString
        }

        return ""
    }
}
