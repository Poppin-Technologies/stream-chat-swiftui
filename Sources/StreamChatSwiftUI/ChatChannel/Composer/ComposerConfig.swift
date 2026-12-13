//
// Copyright © 2024 Stream.io Inc. All rights reserved.
//

import StreamChat
import SwiftUI

/// Config for customizing the composer.
public struct ComposerConfig {

    public var isVoiceRecordingEnabled: Bool
    /// Height of the recording / review bar the composer swaps in while a voice note is
    /// recorded or reviewed (Poppin addition; 80 = the stock constant).
    public var recordingViewHeight: CGFloat
    /// A finished take always lands in the review bar as the pending note and waits for an
    /// explicit `requestVoiceSend()` instead of becoming a composer chip (Poppin addition).
    public var voiceRecordingReviewsBeforeSend: Bool
    public var inputViewMinHeight: CGFloat
    public var inputViewMaxHeight: CGFloat
    public var inputViewCornerRadius: CGFloat
    /// Opacity of the input pill's drop shadow (Poppin addition); 0 flattens it.
    public var inputViewShadowOpacity: Double
    public var inputFont: UIFont
    public var gallerySupportedTypes: GallerySupportedTypes
    public var inputPaddingsConfig: PaddingsConfig
    public var adjustMessageOnSend: (String) -> (String)
    public var adjustMessageOnRead: (String) -> (String)
    public var attachmentPayloadConverter: (ChatMessage) -> [AnyAttachmentPayload]
    /// Optional per-channel composer placeholder (Poppin addition).
    /// When nil, the built-in rotating placeholder is used.
    public var composerPlaceholder: ((ChatChannel?) -> String)?
    /// The field grows into a card of two rows while it has the focus or holds words: the words
    /// on top, the leading and the trailing view under them (Poppin addition, 2026-12-13; see
    /// ComposerExpansion.swift). Off: the field is the one row it always was.
    public var expandsOnFocus: Bool

    public init(
        isVoiceRecordingEnabled: Bool = false,
        recordingViewHeight: CGFloat = 80,
        voiceRecordingReviewsBeforeSend: Bool = false,
        inputViewMinHeight: CGFloat = 38,
        inputViewMaxHeight: CGFloat = 76,
        inputViewCornerRadius: CGFloat = 20,
        inputViewShadowOpacity: Double = 0.22,
        inputFont: UIFont = UIFont.preferredFont(forTextStyle: .body),
        gallerySupportedTypes: GallerySupportedTypes = .imagesAndVideo,
        inputPaddingsConfig: PaddingsConfig = .composerInput,
        adjustMessageOnSend: @escaping (String) -> (String) = { $0 },
        adjustMessageOnRead: @escaping (String) -> (String) = { $0 },
        attachmentPayloadConverter: @escaping (ChatMessage) -> [AnyAttachmentPayload]
            = ComposerConfig.defaultAttachmentPayloadConverter,
        composerPlaceholder: ((ChatChannel?) -> String)? = nil,
        expandsOnFocus: Bool = false
    ) {
        self.inputViewMinHeight = inputViewMinHeight
        self.inputViewMaxHeight = inputViewMaxHeight
        self.inputViewCornerRadius = inputViewCornerRadius
        self.inputViewShadowOpacity = inputViewShadowOpacity
        self.inputFont = inputFont
        self.adjustMessageOnSend = adjustMessageOnSend
        self.adjustMessageOnRead = adjustMessageOnRead
        self.attachmentPayloadConverter = attachmentPayloadConverter
        self.gallerySupportedTypes = gallerySupportedTypes
        self.inputPaddingsConfig = inputPaddingsConfig
        self.isVoiceRecordingEnabled = isVoiceRecordingEnabled
        self.recordingViewHeight = recordingViewHeight
        self.voiceRecordingReviewsBeforeSend = voiceRecordingReviewsBeforeSend
        self.composerPlaceholder = composerPlaceholder
        self.expandsOnFocus = expandsOnFocus
    }
    
    public static var defaultAttachmentPayloadConverter: (ChatMessage) -> [AnyAttachmentPayload] = { message in
        message.allAttachments.toAnyAttachmentPayload()
    }
}

public enum GallerySupportedTypes {
    case imagesAndVideo
    case images
    case videos
}

public struct PaddingsConfig {
    public let top: CGFloat
    public let bottom: CGFloat
    public let leading: CGFloat
    public let trailing: CGFloat
    
    public var horizontal: CGFloat {
        leading + trailing
    }
    
    public var vertical: CGFloat {
        top + bottom
    }
    
    public init(top: CGFloat, bottom: CGFloat, leading: CGFloat, trailing: CGFloat) {
        self.top = top
        self.bottom = bottom
        self.leading = leading
        self.trailing = trailing
    }
}

extension PaddingsConfig {
    public static let composerInput = PaddingsConfig(
        top: 4,
        bottom: 4,
        leading: 8,
        trailing: 0
    )
}
