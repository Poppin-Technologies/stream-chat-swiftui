//
// Copyright © 2024 Stream.io Inc. All rights reserved.
//

import Combine
import Photos
import StreamChat
import SwiftUI

/// View model for the `MessageComposerView`.
open class MessageComposerViewModel: ObservableObject {
  
    @Injected(\.chatClient) private var chatClient
    @Injected(\.utils) internal var utils
    
    @Published public var pickerState: AttachmentPickerState = .photos {
        didSet {
            if pickerState == .camera {
                withAnimation {
                    cameraPickerShown = true
                }
            } else if pickerState == .files {
                withAnimation {
                    filePickerShown = true
                }
            }
        }
    }
    
    @Published var dragLocation: CGPoint = .zero
    @Published var dragStarted: Bool = false
    @Published public var imageAssets: PHFetchResult<PHAsset>?
    @Published public var addedAssets = [AddedAsset]() {
        didSet {
            checkPickerSelectionState()
            // Poppin: the two choices belong to the photos; a draft without one has none.
            if addedAssets.isEmpty, viewOnceChosen || noScreenshotsChosen || invisibleInkChosen {
                viewOnceChosen = false
                noScreenshotsChosen = false
                invisibleInkChosen = false
            }
            // Poppin (2026-12-29): a picked photo's picture for its bubble is made ahead of the
            // send (`SentPictures`), so the tap on Send waits for nothing.
            if messageController == nil {
                for asset in addedAssets where asset.type == .image {
                    SentPictures.shared.warm(asset.url)
                }
            }
        }
    }

    /// Poppin (2026-12-29): photos are on their way into the chat (`sendMessage`): the draft
    /// stands until their bubble does, and a second tap on Send must not send it twice.
    /// Published for the text box: its thumbnails blur away at the tap (`PickedPicturesSeat`).
    @Published private(set) var photosLeaving = false
    /// Which send of photos `photosLeaving` stands for: an answer or a timer of an earlier one
    /// leaves a later one alone.
    private var photoSendCount = 0

    /// Poppin (2026-12-29): the files of a draft that is photos, with or without words, and
    /// nothing else. Such a send stands in the chat at once.
    private var photoFilesOfDraft: [URL]? {
        guard !addedAssets.isEmpty, addedAssets.allSatisfy({ $0.type == .image }),
              addedFileURLs.isEmpty, addedVoiceRecordings.isEmpty, addedCustomAttachments.isEmpty
        else { return nil }
        return addedAssets.map(\.url)
    }

    /// Poppin (2026-11-21): View Once and No Screenshots, the sender's two choices for the
    /// photos and videos of this draft. Both start off: the photo stays, as in Messages.
    /// Turning one on turns the other on with it; a tap on one that is on turns off that one
    /// only (Jackie: "when one turn on the other auto turn on").
    @Published public private(set) var viewOnceChosen = false
    @Published public private(set) var noScreenshotsChosen = false

    /// The draft holds a photo or a video and the choices are offered (the app's switch and
    /// the server's `viewOnce`).
    public var offersMediaChoices: Bool {
        !addedAssets.isEmpty && ChatMediaProtection.isOffered(by: chatClient)
    }

    public func toggleViewOnce() {
        if viewOnceChosen {
            viewOnceChosen = false
        } else {
            viewOnceChosen = true
            noScreenshotsChosen = true
            invisibleInkChosen = false
        }
    }

    public func toggleNoScreenshots() {
        if noScreenshotsChosen {
            noScreenshotsChosen = false
        } else {
            noScreenshotsChosen = true
            viewOnceChosen = true
            invisibleInkChosen = false
        }
    }

    /// Poppin (2026-11-22): Invisible Ink for the photos and videos of this draft: they arrive
    /// blurred under dust and show at a tap. A cover, where the two above are seals, so the
    /// field takes one or the other: lighting it puts View Once and No Screenshots out, and
    /// lighting one of them puts it out.
    @Published public private(set) var invisibleInkChosen = false

    /// Invisible Ink is offered for this draft: the two choices above are (so the draft holds
    /// a photo or a video), and so are text styles (the app's switch and the server's
    /// `textStyles`). Never without the two: a send then says nothing about View Once, the
    /// server seals every photo of a dm or a group by its own rule, and the seal wins over
    /// the ink, so the reader would get "Tap to view" where the sender reads "Hidden until
    /// tapped".
    public var offersInvisibleInk: Bool {
        offersMediaChoices && ChatTextStyles.isOffered(by: chatClient)
    }

    public func toggleInvisibleInk() {
        if invisibleInkChosen {
            invisibleInkChosen = false
        } else {
            invisibleInkChosen = true
            viewOnceChosen = false
            noScreenshotsChosen = false
        }
    }

    /// The room the app's round choice buttons take beside the send arrow: the two seals, and
    /// Invisible Ink with them where it is offered (one button, half the room of the two).
    var choiceButtonsRoom: CGFloat {
        guard offersMediaChoices else { return 0 }
        return ChatMediaProtection.choiceButtonsWidth * (offersInvisibleInk ? 1.5 : 1)
    }

    /// What this send says about its photos and videos: nothing while the choices are not
    /// offered (the server's own rule holds), else the two as they stand, off included, and
    /// Invisible Ink where it is offered and lit.
    private var sendMediaChoices: MediaSendChoices {
        guard offersMediaChoices else { return MediaSendChoices() }
        return MediaSendChoices(
            viewOnce: viewOnceChosen,
            screenshotsBlocked: noScreenshotsChosen,
            invisibleInk: offersInvisibleInk && invisibleInkChosen
        )
    }

    /// Poppin (2026-11-22): the styles of the draft's words (bold, italic, underline,
    /// strikethrough, Invisible Ink). The field holds them: ComposerTextStyles.swift.
    public let textStyles = ComposerTextStyleBridge()

    /// The styles that go out with `sent`: the field's, as long as what is sent is the
    /// field's text as it stands. A command writes its own text, which the ranges would not
    /// fit.
    private func sendTextStyles(for sent: String) -> [ChatTextStyle] {
        sent == text ? textStyles.styles(fitting: sent) : []
    }

    /// Poppin (2026-12-09): a finger holds the send arrow to size the draft's words, and where
    /// that hold stands. The composer takes the + away and puts a line over the field while
    /// it lasts. ComposerTextSize.swift.
    @Published public internal(set) var textSizing: ComposerTextSizing?

    /// The size of the draft's words: what the field shows while the finger slides, and what
    /// the send it ends in carries.
    public let textSize = ComposerTextSizeBridge()

    /// Poppin (2026-12-27): the screen effect the next send carries ("Send with Effect", after
    /// Apple Messages), by name: "fireworks". The app sets it right before it calls
    /// `sendMessage`, and that one send takes it: a new message of the channel, a reply in a
    /// thread or a voice note (2026-12-28). Only for a server that names
    /// `ChatClient.screenEffectFeature`; on a message with no text (a photo, a voice note) the
    /// chat engine leaves it out unless the server takes one there
    /// (`ChatScreenEffect.sendable`). An edit goes out without one and keeps its message's own,
    /// in the chat engine.
    public var sendScreenEffect: String?

    /// Puts a message's words into the field for an edit, with their styles. The words as
    /// written: a message's `text` blocks the ones in Invisible Ink out.
    public func fillText(for message: ChatMessage?) {
        let words = message?.fullText ?? ""
        textStyles.expect(text: words, styles: message?.textStyles ?? [])
        text = words
    }

    /// Puts plain words into the field, in place of whatever it holds.
    public func setPlainText(_ words: String) {
        textStyles.expect(text: words, styles: [])
        text = words
    }
    
    @Published public var text = "" {
        didSet {
            if text != "" {
                checkTypingSuggestions()
                if pickerTypeState != .collapsed {
                    if composerCommand == nil && (abs(text.count - oldValue.count) < 10) {
                        withAnimation {
                            pickerTypeState = .collapsed
                        }
                    } else {
                        pickerTypeState = .collapsed
                    }
                }
              if let c = channelController.channel, !utils.isAnonModeOn(c) {
                channelController.sendKeystrokeEvent()
              }
            } else {
                if composerCommand?.displayInfo?.isInstant == false {
                    composerCommand = nil
                }
                selectedRangeLocation = 0
                suggestions = [String: Any]()
                mentionedUsers = Set<ChatUser>()
            }
            // Poppin (2026-12-13): words keep the field's card standing when the focus leaves, and
            // a field emptied without the focus folds back (ComposerExpansion.swift).
            settleFieldExpansion()
        }
    }

    // MARK: - Poppin: the field as a card of two rows (2026-12-13, ComposerExpansion.swift)

    /// The field has the focus: the keys are up, or a panel of the app's stands in their place.
    private var fieldFocused = false

    /// The field stands as a card of two rows: the app asked for the card
    /// (`ComposerConfig.expandsOnFocus`), and the field has the focus or holds words.
    @Published public private(set) var fieldExpanded = false

    /// The field's text view took or gave up the focus.
    func fieldFocusChanged(_ focused: Bool) {
        fieldFocused = focused
        settleFieldExpansion()
    }

    /// Grows or folds the field where its state asks for the other shape. The flip itself is
    /// plain: the composer animates its own card (`MessageComposerView`), and the keyboard's lift
    /// stays Apple's. A `withAnimation` here snapped the card open and shut in one frame
    /// (filmed on iOS 27.2, Poppin 2026-12-15).
    private func settleFieldExpansion() {
        let wanted = utils.composerConfig.expandsOnFocus && (fieldFocused || !text.isEmpty)
        guard wanted != fieldExpanded else { return }
        fieldExpanded = wanted
        // The message list moves its rows with the card (`RowsFollowComposerCard`).
        ComposerFoldPulse.shared.beat()
    }

    @Published public var selectedRangeLocation: Int = 0
    
    @Published public var addedFileURLs = [URL]() {
        didSet {
            if totalAttachmentsCount > chatClient.config.maxAttachmentCountPerMessage
                || !checkAttachmentSize(with: addedFileURLs.last, maxSize: chatClient.config.maxFileAttachmentSize) {
                addedFileURLs.removeLast()
            }
            checkPickerSelectionState()
        }
    }
    
    @Published public var addedVoiceRecordings = [AddedVoiceRecording]() {
        didSet {
            checkPickerSelectionState()
        }
    }

    @Published public var addedCustomAttachments = [CustomAttachment]() {
        didSet {
            checkPickerSelectionState()
        }
    }
    
    @Published public var pickerTypeState: PickerTypeState = .expanded(.none) {
        didSet {
            switch pickerTypeState {
            case let .expanded(attachmentPickerType):
                overlayShown = attachmentPickerType == .media || attachmentPickerType == .custom
                if attachmentPickerType == .instantCommands {
                    composerCommand = ComposerCommand(
                        id: "instantCommands",
                        typingSuggestion: TypingSuggestion.empty,
                        displayInfo: nil
                    )
                    showTypingSuggestions()
                } else {
                    composerCommand = nil
                }
            case .collapsed:
                log.debug("Collapsed state shown, no changes to overlay.")
            }
        }
    }
    
    @Published public private(set) var overlayShown = false {
        didSet {
            if overlayShown == true {
                resignFirstResponder()
            }
        }
    }

    @Published public var composerCommand: ComposerCommand? {
        didSet {
            if oldValue?.id != composerCommand?.id &&
                composerCommand?.displayInfo?.isInstant == true {
                clearText()
            }
            if oldValue != nil && composerCommand == nil {
                pickerTypeState = .expanded(.none)
            }
        }
    }
    
    @Published public var filePickerShown = false
    @Published public var cameraPickerShown = false
    @Published public var errorShown = false
    @Published public var showReplyInChannel = false
    @Published public var suggestions = [String: Any]()
    @Published public var cooldownDuration: Int = 0
    @Published public var attachmentSizeExceeded: Bool = false
    @Published public var recordingState: RecordingState = .initial {
        didSet {
            if case let .recording(location) = recordingState {
                if location.y < RecordingConstants.lockMaxDistance {
                    recordingState = .locked
                } else if location.x < RecordingConstants.cancelMaxDistance {
                    audioRecordingInfo = .initial
                    recordingState = .initial
                    stopRecording()
                }
            } else if recordingState == .showingTip {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                    self?.recordingState = .initial
                }
            }
        }
    }
    
    @Published public var audioRecordingInfo = AudioRecordingInfo.initial

    /// Poppin: a voice recording that broke (its recorder failed, or its take could not be read).
    /// The composer is back at its start by then, and the app says why. An event, never a state.
    public let recordingFailed = PassthroughSubject<Error, Never>()
    
    public let channelController: ChatChannelController
    public var messageController: ChatMessageController?
    public var waveformTargetSamples: Int = 100
    @Published public internal(set) var pendingAudioRecording: AddedVoiceRecording?
    /// The on-device transcript for `pendingAudioRecording`, set by the review bar right before
    /// `requestVoiceSend()`; rides `AnyAttachmentLocalMetadata.transcript` (Poppin addition).
    public var pendingVoiceTranscript: String?
    /// Bumped by `requestVoiceSend()`; `MessageComposerView` sends on change (Poppin addition).
    @Published public internal(set) var voiceSendRequestCount = 0
    /// The reviewed note on its way out: `requestVoiceSend()` parks it here so the stock chip
    /// (`addedVoiceRecordings`) never renders; `sendMessage` sends it alone, with empty text.
    var voiceRecordingToSend: (recording: AddedVoiceRecording, transcript: String?)?
  
  public var analyticsAction: (String, [String: Any]) -> Void = { _, _ in }
    
    internal lazy var audioRecorder: AudioRecording = {
        let audioRecorder = utils.audioRecorder
        audioRecorder.subscribe(self)
        return audioRecorder
    }()
    
    internal lazy var audioAnalysisFactory: AudioAnalysisEngine? = try? .init(
        assetPropertiesLoader: StreamAssetPropertyLoader()
    )
    
    private var timer: Timer?
    private var cooldownPeriod = 0
    private var isSlowModeDisabled: Bool {
        channelController.channel?.ownCapabilities.contains("skip-slow-mode") == true
    }
    
    private var cancellables = Set<AnyCancellable>()
    private lazy var commandsHandler = utils
        .commandsConfig
        .makeCommandsHandler(
            with: channelController
        )
    
    public var mentionedUsers = Set<ChatUser>()
    
    private var messageText: String {
        if let composerCommand = composerCommand,
           let displayInfo = composerCommand.displayInfo,
           displayInfo.isInstant == true {
            return "\(composerCommand.id) \(text)"
        } else {
            return adjustedText
        }
    }
    
    var adjustedText: String {
        utils.composerConfig.adjustMessageOnSend(text)
    }
    
    private var totalAttachmentsCount: Int {
        addedAssets.count +
            addedCustomAttachments.count +
            addedFileURLs.count
    }
    
    private var canAddAdditionalAttachments: Bool {
        totalAttachmentsCount < chatClient.config.maxAttachmentCountPerMessage
    }
    
    public init(
        channelController: ChatChannelController,
        messageController: ChatMessageController?
    ) {
        self.channelController = channelController
        self.messageController = messageController
        listenToCooldownUpdates()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationWillEnterForeground),
            name: UIApplication.willEnterForegroundNotification,
            object: nil
        )
    }
    
    public func sendMessage(
        quotedMessage: ChatMessage?,
        editedMessage: ChatMessage?,
        isSilent: Bool = false,
        skipPush: Bool = false,
        skipEnrichUrl: Bool = false,
        extraData: [String: RawJSON] = [:],
        completion: @escaping () -> Void
    ) {
        defer {
            checkChannelCooldown()
        }

        // Poppin (2026-12-09): the size a slide from the send arrow set for THIS send. Taken
        // first, so no way out of this function leaves it behind for a later message.
        let slidSize = textSize.takePending()
        // Poppin (2026-12-27): the screen effect picked for THIS send, taken first for the same
        // reason.
        let pickedEffect = sendScreenEffect
        sendScreenEffect = nil

        // Poppin: a reviewed voice note goes out alone (one voice attachment, empty text; the
        // server refuses voice + text) and never consumes the typed draft or the composer chips.
        if let pending = voiceRecordingToSend {
            voiceRecordingToSend = nil
            sendVoiceNote(
                pending, quotedMessage: quotedMessage, isSilent: isSilent, skipPush: skipPush, extraData: extraData,
                screenEffect: pickedEffect, completion: completion
            )
            return
        }

        // Poppin (2026-12-29): photos are leaving for the chat and their draft still stands for
        // a moment: a second tap must not send it twice. Below what a call takes (the size, the
        // effect, a reviewed voice note), so a call that stops here leaves nothing behind for a
        // later message.
        guard !photosLeaving else { return }
        
        if let composerCommand = composerCommand, composerCommand.id != "instantCommands" {
            commandsHandler.executeOnMessageSent(
                composerCommand: composerCommand
            ) { [weak self] _ in
                self?.clearInputData()
                completion()
            }
            
            if composerCommand.replacesMessageSent {
                return
            }
        }
        
        clearRemovedMentions()
        let mentionedUserIds = mentionedUsers.map(\.id)
      
      var data: [String: Any] = [
        "messageLength": messageText.count,
        "cid": self.channelController.channel?.cid
      ]
      
        if let editedMessage = editedMessage {
            edit(message: editedMessage, completion: { [weak self] in
              data["replyCount"] = editedMessage.replyCount
              data["attachmentsCount"] = editedMessage.allAttachments.count
              data["reactionsCount"] = editedMessage.totalReactionsCount
              data["readByCount"] = editedMessage.readBy.count
              self?.analyticsAction("edit_chat", data)
              completion()
            })
            return
        }
        
        // Captured before `clearInputData()` empties the composer below — the clear runs at
        // send-initiation, not on ack, so a failed send must hand the draft back to the user.
        let inputSnapshot = composerInputSnapshot()
        // Poppin: read before `clearInputData()` below empties the draft and its choices.
        let mediaChoices = sendMediaChoices
        let sentStyles = sendTextStyles(for: messageText)

        do {
            var attachments = try addedAssets.map { try $0.toAttachmentPayload() }
            attachments += try addedFileURLs.map { url in
                _ = url.startAccessingSecurityScopedResource()
                return try AnyAttachmentPayload(localFileURL: url, attachmentType: .file)
            }
            attachments += try addedVoiceRecordings.map { recording in
                _ = recording.url.startAccessingSecurityScopedResource()
                var localMetadata = AnyAttachmentLocalMetadata()
                localMetadata.duration = recording.duration
                localMetadata.waveformData = recording.waveform
                return try AnyAttachmentPayload(
                    localFileURL: recording.url,
                    attachmentType: .voiceRecording,
                    localMetadata: localMetadata
                )
            }
            
            attachments += addedCustomAttachments.map { attachment in
                attachment.content
            }
          
            data["attachmentsCount"] = attachments.count
          
          if let quotedMessage {
            data["replyCount"] = quotedMessage.replyCount
            data["reactionsCount"] = quotedMessage.totalReactionsCount
            data["readByCount"] = quotedMessage.readBy.count
          }
            
            if let messageController = messageController {
                messageController.createNewReply(
                    text: messageText,
                    attachments: attachments,
                    mentionedUserIds: mentionedUserIds,
                    showReplyInChannel: showReplyInChannel,
                    isSilent: isSilent,
                    quotedMessageId: quotedMessage?.id,
                    skipPush: skipPush,
                    skipEnrichUrl: skipEnrichUrl,
                    extraData: extraData,
                    mediaChoices: mediaChoices,
                    textStyles: sentStyles,
                    textSizePercent: slidSize,
                    screenEffect: pickedEffect,
                    quotedChecklistTaskId: quotedMessage?.quotedChecklistTask?.id
                ) { [weak self] in
                    switch $0 {
                    case .success:
                      self?.analyticsAction("thread_chat", data)
                      completion()
                    case .failure:
                        self?.restoreComposerInput(from: inputSnapshot)
                        self?.errorShown = true
                    }
                }
            } else if let files = photoFilesOfDraft {
                // Poppin (2026-12-29): photos stand in the chat at once, like Messages
                // (`SentPictures`). Their pictures are made first, off the main thread (ready
                // already when the photo was picked a moment ago), then the engine puts the
                // message in and the text box lets go of the draft with the motion the bubble
                // rides in on, so the chat does not drop first. A failure leaves the draft as
                // it stands (the size and the effect picked for this send are spent, as on the
                // road below).
                photosLeaving = true
                photoSendCount += 1
                let send = photoSendCount
                let words = messageText
                let quotedId = quotedMessage?.id
                let quotedTaskId = quotedMessage?.quotedChecklistTask?.id
                // The chat's own controller, not through this view model: a chat closed in the
                // same moment still sends what was tapped.
                let controller = channelController
                // An engine that cannot make the bubble stand uploads first and answers seconds
                // later (a full phone). The text box does not wait for that: after half a second
                // it is let go as on the road below, and a failure brings the draft back.
                var letGoEarly = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    guard let self, self.photosLeaving, self.photoSendCount == send else { return }
                    letGoEarly = true
                    self.photosLeaving = false
                    self.clearInputData()
                }
                SentPictures.shared.make(for: files) { [weak self] in
                    controller.createNewMessage(
                        text: words,
                        isSilent: isSilent,
                        attachments: attachments,
                        mentionedUserIds: mentionedUserIds,
                        quotedMessageId: quotedId,
                        skipPush: skipPush,
                        skipEnrichUrl: skipEnrichUrl,
                        extraData: extraData,
                        mediaChoices: mediaChoices,
                        textStyles: sentStyles,
                        textSizePercent: slidSize,
                        screenEffect: pickedEffect,
                        quotedChecklistTaskId: quotedTaskId,
                        photosStandAtOnce: true
                    ) { [weak self] result in
                        let stillLeaving = self.map { $0.photosLeaving && $0.photoSendCount == send } ?? false
                        switch result {
                        case .success:
                            if let self, stillLeaving {
                                self.photosLeaving = false
                                // The card's own fold is flipped plain (`settleFieldExpansion`):
                                // inside an animation it snaps shut in one frame.
                                withAnimation(self.fieldExpanded && !self.fieldFocused ? nil : ArrivalRide.motion) {
                                    self.clearInputData()
                                }
                            }
                            self?.analyticsAction("send_chat", data)
                            completion()
                        case .failure:
                            guard let self else { return }
                            if stillLeaving {
                                self.photosLeaving = false
                                self.textSize.showNormal()
                            } else if letGoEarly {
                                self.restoreComposerInput(from: inputSnapshot)
                            }
                            self.errorShown = true
                        }
                    }
                }
                return
            } else {
                channelController.createNewMessage(
                    text: messageText,
                    isSilent: isSilent,
                    attachments: attachments,
                    mentionedUserIds: mentionedUserIds,
                    quotedMessageId: quotedMessage?.id,
                    skipPush: skipPush,
                    skipEnrichUrl: skipEnrichUrl,
                    extraData: extraData,
                    mediaChoices: mediaChoices,
                    textStyles: sentStyles,
                    textSizePercent: slidSize,
                    screenEffect: pickedEffect,
                    quotedChecklistTaskId: quotedMessage?.quotedChecklistTask?.id
                ) { [weak self] in
                    switch $0 {
                    case .success:
                      self?.analyticsAction("send_chat", data)
                        completion()
                    case .failure:
                        self?.restoreComposerInput(from: inputSnapshot)
                        self?.errorShown = true
                    }
                }
            }
            
            clearInputData()
        } catch {
            errorShown = true
        }
    }
    
    /// The voice note's own send: no text, no chips, no draft touched; a failure puts the note
    /// back into the review bar.
    private func sendVoiceNote(
        _ pending: (recording: AddedVoiceRecording, transcript: String?),
        quotedMessage: ChatMessage?,
        isSilent: Bool,
        skipPush: Bool,
        extraData: [String: RawJSON],
        screenEffect: String?,
        completion: @escaping () -> Void
    ) {
        _ = pending.recording.url.startAccessingSecurityScopedResource()
        var localMetadata = AnyAttachmentLocalMetadata()
        localMetadata.duration = pending.recording.duration
        localMetadata.waveformData = pending.recording.waveform
        localMetadata.transcript = pending.transcript
        let attachment: AnyAttachmentPayload
        do {
            attachment = try AnyAttachmentPayload(
                localFileURL: pending.recording.url,
                attachmentType: .voiceRecording,
                localMetadata: localMetadata
            )
        } catch {
            restorePendingVoiceNote(pending)
            errorShown = true
            return
        }
        let data: [String: Any] = [
            "durationMs": Int(pending.recording.duration * 1000),
            "hasTranscript": pending.transcript != nil,
            "cid": channelController.channel?.cid.id ?? ""
        ]
        if let messageController {
            messageController.createNewReply(
                text: "",
                attachments: [attachment],
                mentionedUserIds: [],
                showReplyInChannel: showReplyInChannel,
                isSilent: isSilent,
                quotedMessageId: quotedMessage?.id,
                skipPush: skipPush,
                skipEnrichUrl: false,
                extraData: extraData,
                screenEffect: screenEffect,
                quotedChecklistTaskId: quotedMessage?.quotedChecklistTask?.id
            ) { [weak self] in
                switch $0 {
                case .success:
                    self?.analyticsAction("send_voice_note", data)
                    completion()
                case .failure:
                    self?.restorePendingVoiceNote(pending)
                    self?.errorShown = true
                }
            }
        } else {
            channelController.createNewMessage(
                text: "",
                isSilent: isSilent,
                attachments: [attachment],
                mentionedUserIds: [],
                quotedMessageId: quotedMessage?.id,
                skipPush: skipPush,
                skipEnrichUrl: false,
                extraData: extraData,
                screenEffect: screenEffect,
                quotedChecklistTaskId: quotedMessage?.quotedChecklistTask?.id
            ) { [weak self] in
                switch $0 {
                case .success:
                    self?.analyticsAction("send_voice_note", data)
                    completion()
                case .failure:
                    self?.restorePendingVoiceNote(pending)
                    self?.errorShown = true
                }
            }
        }
    }

    /// A failed voice send hands the note back to the review bar; the typed draft was never touched.
    func restorePendingVoiceNote(_ pending: (recording: AddedVoiceRecording, transcript: String?)) {
        pendingAudioRecording = pending.recording
        pendingVoiceTranscript = pending.transcript
        audioRecordingInfo = AudioRecordingInfo(waveform: pending.recording.waveform, duration: pending.recording.duration)
        recordingState = .stopped
    }

    public var sendButtonEnabled: Bool {
        if let composerCommand = composerCommand,
           let handler = commandsHandler.commandHandler(for: composerCommand) {
            return handler
                .canBeExecuted(composerCommand: composerCommand)
        }
        
        return !addedAssets.isEmpty ||
            !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            !addedFileURLs.isEmpty ||
            !addedCustomAttachments.isEmpty ||
            !addedVoiceRecordings.isEmpty
    }
    
    public var sendInChannelShown: Bool {
        messageController != nil
    }
    
    public var isDirectChannel: Bool {
        channelController.channel?.isDirectMessageChannel ?? false
    }
    
    public var showCommandsOverlay: Bool {
        let commandAvailable = composerCommand != nil
        let configuredCommandsAvailable = channelController.channel?.config.commands.count ?? 0 > 0
        return commandAvailable && configuredCommandsAvailable
    }
    
    public func change(pickerState: AttachmentPickerState) {
        if pickerState != self.pickerState {
            self.pickerState = pickerState
        }
    }
    
    public var inputComposerShouldScroll: Bool {
        if addedCustomAttachments.count > 3 {
            return true
        }
        
        if addedFileURLs.count > 2 {
            return true
        }
        
        if addedFileURLs.count == 2 && !addedAssets.isEmpty {
            return true
        }
        
        if addedVoiceRecordings.count > 2 {
            return true
        }
        
        return false
    }
    
    public func imageTapped(_ addedAsset: AddedAsset) {
        var images = [AddedAsset]()
        var imageRemoved = false
        for image in addedAssets {
            if image.id != addedAsset.id {
                images.append(image)
            } else {
                imageRemoved = true
            }
        }
        
        if !imageRemoved {
            let asset = preparedForUpload(addedAsset)
            if canAddAttachment(with: asset.url, type: asset.type) {
                images.append(asset)
            }
        }
        
        addedAssets = images
    }

    /// Poppin (2026-11-06): a photo is re-encoded as a bounded JPEG on the phone BEFORE the size
    /// gate (`PhotoAssetLoader.prepareImageForUpload`), so a 24/48 MP shot is sent, not refused.
    /// Videos pass through untouched. The asset keeps its id, so selection toggling still works.
    private func preparedForUpload(_ asset: AddedAsset) -> AddedAsset {
        guard asset.type == .image, let prepared = PhotoAssetLoader.prepareImageForUpload(at: asset.url) else {
            return asset
        }
        return AddedAsset(image: asset.image, id: asset.id, url: prepared, type: asset.type, extraData: asset.extraData)
    }
    
    public func removeAttachment(with id: String) {
        if id.isURL, let url = URL(string: id) {
            var urls = [URL]()
            for added in addedFileURLs {
                if url != added {
                    urls.append(added)
                }
            }
            if addedFileURLs.count == urls.count {
                var addedRecordings = [AddedVoiceRecording]()
                for added in addedVoiceRecordings {
                    if added.url != url {
                        addedRecordings.append(added)
                    }
                }
                addedVoiceRecordings = addedRecordings
            } else {
                addedFileURLs = urls
            }
        } else {
            var images = [AddedAsset]()
            for image in addedAssets {
                if image.id != id {
                    images.append(image)
                }
            }
            addedAssets = images
        }
    }
    
    public func cameraImageAdded(_ image: AddedAsset) {
        let asset = preparedForUpload(image)
        if canAddAttachment(with: asset.url, type: asset.type) {
            addedAssets.append(asset)
        }
        pickerState = .photos
    }

    /// Poppin (2026-11-30): where the message box hands a pasted file or picture
    /// (ComposerPaste.swift). One object for the life of the draft.
    public private(set) lazy var pasteTarget = ComposerPasteTarget { [weak self] item in
        self?.takePasted(item)
    }

    /// Poppin (2026-11-30): puts a view of the app's own in the keyboard's place under this
    /// composer's field, and brings the keys back (ComposerKeyboardPanel.swift): Send Later's
    /// time wheel. One object for the life of the composer.
    public let keyboardPanel = ComposerKeyboardPanel()

    /// Poppin (2026-11-30): what Paste in the message box brought. A file goes where a picked
    /// file goes and a picture where a camera picture goes, so every limit on count and size
    /// holds for a pasted one too.
    public func takePasted(_ item: ComposerPastedItem) {
        switch item {
        case let .file(url):
            withAnimation {
                addedFileURLs.append(url)
            }
        case let .picture(url):
            guard let image = UIImage(contentsOfFile: url.path) else { return }
            let asset = preparedForUpload(
                AddedAsset(image: image, id: UUID().uuidString, url: url, type: .image)
            )
            if canAddAttachment(with: asset.url, type: asset.type) {
                withAnimation {
                    addedAssets.append(asset)
                }
            }
        }
    }

    public func isImageSelected(with id: String) -> Bool {
        for image in addedAssets {
            if image.id == id {
                return true
            }
        }
        
        return false
    }
    
    public func customAttachmentTapped(_ attachment: CustomAttachment) {
        var temp = [CustomAttachment]()
        var attachmentRemoved = false
        for existing in addedCustomAttachments {
            if existing.id != attachment.id {
                temp.append(existing)
            } else {
                attachmentRemoved = true
            }
        }
        
        if !attachmentRemoved && canAddAdditionalAttachments {
            temp.append(attachment)
        }
        
        addedCustomAttachments = temp
    }
    
    public func isCustomAttachmentSelected(_ attachment: CustomAttachment) -> Bool {
        for existing in addedCustomAttachments {
            if existing.id == attachment.id {
                return true
            }
        }
        
        return false
    }
    
    public func askForPhotosPermission() {
        PHPhotoLibrary.requestAuthorization { [weak self] (status) in
            guard let self else { return }
            switch status {
            case .authorized, .limited:
                log.debug("Access to photos granted.")
                self.fetchAssets()
            case .denied, .restricted, .notDetermined:
                DispatchQueue.main.async { [weak self] in
                    self?.imageAssets = PHFetchResult<PHAsset>()
                }
                log.debug("Access to photos is denied or not determined, showing the no permissions screen.")
            @unknown default:
                log.debug("Unknown authorization status.")
            }
        }
    }
    
    public func handleCommand(
        for text: Binding<String>,
        selectedRangeLocation: Binding<Int>,
        command: Binding<ComposerCommand?>,
        extraData: [String: Any]
    ) {
        let commandId = command.wrappedValue?.id
        commandsHandler.handleCommand(
            for: text,
            selectedRangeLocation: selectedRangeLocation,
            command: command,
            extraData: extraData
        )
        checkForMentionedUsers(
            commandId: commandId,
            extraData: extraData
        )
    }
    
    // MARK: - private
    
    private func fetchAssets() {
        let fetchOptions = PHFetchOptions()
        let supportedTypes = utils.composerConfig.gallerySupportedTypes
        var predicate: NSPredicate?
        if supportedTypes == .images {
            predicate = NSPredicate(format: "mediaType = \(PHAssetMediaType.image.rawValue)")
        } else if supportedTypes == .videos {
            predicate = NSPredicate(format: "mediaType = \(PHAssetMediaType.video.rawValue)")
        }
        if let predicate {
            fetchOptions.predicate = predicate
        }
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let assets = PHAsset.fetchAssets(with: fetchOptions)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.imageAssets = assets
        }
    }
    
    private func checkForMentionedUsers(
        commandId: String?,
        extraData: [String: Any]
    ) {
        guard commandId == "mentions",
              let user = extraData["chatUser"] as? ChatUser else {
            return
        }
        mentionedUsers.insert(user)
    }
    
    private func clearRemovedMentions() {
        for user in mentionedUsers {
            if !text.contains("@\(user.mentionText)") {
                mentionedUsers.remove(user)
            }
        }
    }

    /// Poppin: the draft's words and the people it still names, as a send would take them, for
    /// a message the app stores itself instead of sending (Send Later).
    public func textDraft() -> (text: String, mentionedUserIds: [String]) {
        clearRemovedMentions()
        return (adjustedText, mentionedUsers.map(\.id))
    }

    /// Poppin: empties the field after the app took the draft itself (Send Later).
    public func clearDraft() {
        clearInputData()
    }

    private func edit(
        message: ChatMessage,
        completion: @escaping () -> Void
    ) {
        guard let channelId = channelController.channel?.cid else {
            return
        }
        let messageController = chatClient.messageController(
            cid: channelId,
            messageId: message.id
        )
        
        messageController.editMessage(
            text: adjustedText,
            attachments: utils.composerConfig.attachmentPayloadConverter(message),
            textStyles: sendTextStyles(for: adjustedText),
            // Poppin (2026-12-09): an edit keeps the size its message was sent at. Left out,
            // the server would put the words back to normal.
            textSizePercent: message.textSizePercent
        ) { [weak self] error in
            if error != nil {
                self?.errorShown = true
            } else {
                completion()
            }
        }
        
        clearInputData()
    }
    
    private func clearInputData() {
        text = ""
        textStyles.clear()
        addedAssets = []
        addedFileURLs = []
        addedVoiceRecordings = []
        voiceRecordingToSend = nil
        addedCustomAttachments = []
        composerCommand = nil
        mentionedUsers = Set<ChatUser>()
        clearText()
    }

    /// Everything `clearInputData()` destroys, captured pre-send so a failed send can hand the
    /// draft back instead of losing it. Public since 2026-12-23 as a value the app only holds
    /// (`heldDraft()`, `takeUp(_:)`): what is in it stays the composer's own.
    public struct ComposerInputSnapshot {
        let text: String
        let addedAssets: [AddedAsset]
        let addedFileURLs: [URL]
        let addedVoiceRecordings: [AddedVoiceRecording]
        let addedCustomAttachments: [CustomAttachment]
        let mentionedUsers: Set<ChatUser>
        let viewOnceChosen: Bool
        let noScreenshotsChosen: Bool
        let invisibleInkChosen: Bool
        let textStyles: [ChatTextStyle]

        /// Nothing is in the field: no words and nothing added.
        var isEmpty: Bool {
            text.isEmpty
                && addedAssets.isEmpty
                && addedFileURLs.isEmpty
                && addedVoiceRecordings.isEmpty
                && addedCustomAttachments.isEmpty
        }
    }

    private func composerInputSnapshot() -> ComposerInputSnapshot {
        ComposerInputSnapshot(
            text: text,
            addedAssets: addedAssets,
            addedFileURLs: addedFileURLs,
            addedVoiceRecordings: addedVoiceRecordings,
            addedCustomAttachments: addedCustomAttachments,
            mentionedUsers: mentionedUsers,
            viewOnceChosen: viewOnceChosen,
            noScreenshotsChosen: noScreenshotsChosen,
            invisibleInkChosen: invisibleInkChosen,
            textStyles: textStyles.styles
        )
    }

    /// No-op unless the composer is still empty — a draft the user typed after the failed send wins.
    private func restoreComposerInput(from snapshot: ComposerInputSnapshot) {
        guard text.isEmpty,
              addedAssets.isEmpty,
              addedFileURLs.isEmpty,
              addedVoiceRecordings.isEmpty,
              addedCustomAttachments.isEmpty
        else { return }
        textStyles.expect(text: snapshot.text, styles: snapshot.textStyles)
        text = snapshot.text
        addedAssets = snapshot.addedAssets
        addedFileURLs = snapshot.addedFileURLs
        addedVoiceRecordings = snapshot.addedVoiceRecordings
        addedCustomAttachments = snapshot.addedCustomAttachments
        mentionedUsers = snapshot.mentionedUsers
        viewOnceChosen = snapshot.viewOnceChosen
        noScreenshotsChosen = snapshot.noScreenshotsChosen
        invisibleInkChosen = snapshot.invisibleInkChosen
    }

    // MARK: - Poppin: the draft as one value, for a screen that is built anew (2026-12-23)

    /// What the field holds now, as one value: its words with their styles and mentions, its
    /// photos, files and voice notes, and the sender's choices for them. nil while it holds
    /// nothing. For the app, when the open chat's screen is built anew in another place of
    /// the view tree (a fold of the iPhone Duo): the new screen's field takes it up with
    /// `takeUp(_:)`. The composer does not know whether its words are an edit of a sent
    /// message: the app does, and does not carry those.
    public func heldDraft() -> ComposerInputSnapshot? {
        // Poppin (2026-12-29): photos that are leaving for the chat are no draft any more.
        guard !photosLeaving else { return nil }
        let draft = composerInputSnapshot()
        return draft.isEmpty ? nil : draft
    }

    /// Puts a draft that another field of this chat held into this one. Nothing happens
    /// unless this field is still empty: what was written here since wins.
    public func takeUp(_ draft: ComposerInputSnapshot) {
        restoreComposerInput(from: draft)
    }
    
    private func checkPickerSelectionState() {
        if (!addedAssets.isEmpty || !addedFileURLs.isEmpty) {
            pickerTypeState = .collapsed
        }
    }
    
    private func checkTypingSuggestions() {
        if composerCommand?.displayInfo?.isInstant == true {
            let typingSuggestion = TypingSuggestion(
                text: text,
                locationRange: NSRange(
                    location: 0,
                    length: selectedRangeLocation
                )
            )
            composerCommand?.typingSuggestion = typingSuggestion
            showTypingSuggestions()
            return
        }
        composerCommand = commandsHandler.canHandleCommand(
            in: text,
            caretLocation: selectedRangeLocation
        )
        
        showTypingSuggestions()
    }
    
    private func showTypingSuggestions() {
        if let composerCommand = composerCommand {
            commandsHandler.showSuggestions(for: composerCommand)
                .sink { _ in
                    log.debug("Finished showing suggestions")
                } receiveValue: { [weak self] suggestionInfo in
                    withAnimation {
                        self?.suggestions[suggestionInfo.key] = suggestionInfo.value
                    }
                }
                .store(in: &cancellables)
        }
    }
    
    private func listenToCooldownUpdates() {
        channelController.channelChangePublisher.sink { [weak self] _ in
            guard self?.isSlowModeDisabled == false else { return }
            let cooldownDuration = self?.channelController.channel?.cooldownDuration ?? 0
            if self?.cooldownPeriod == cooldownDuration {
                return
            }
            self?.cooldownPeriod = cooldownDuration
            self?.checkChannelCooldown()
        }
        .store(in: &cancellables)
    }
    
    private func checkChannelCooldown() {
        let duration = channelController.channel?.cooldownDuration ?? 0
        if duration > 0 && timer == nil && !isSlowModeDisabled {
            cooldownDuration = duration
            timer = Timer.scheduledTimer(
                withTimeInterval: 1,
                repeats: true,
                block: { [weak self] _ in
                    self?.cooldownDuration -= 1
                    if self?.cooldownDuration == 0 {
                        self?.timer?.invalidate()
                        self?.timer = nil
                    }
                }
            )
            timer?.fire()
        }
    }
    
    private func clearText() {
        // This is needed because of autocompleting text from the keyboard.
        // The update of the text is done in the next cycle, so it overrides
        // the setting of this value to empty string.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.text = ""
        }
    }
    
    private func canAddAttachment(with url: URL, type: AssetType) -> Bool {
        if !canAddAdditionalAttachments {
            return false
        }

        let maxSize = type == .video
            ? chatClient.config.maxVideoAttachmentSize
            : chatClient.config.maxImageAttachmentSize
        return checkAttachmentSize(with: url, maxSize: maxSize)
    }

    // The server enforces per-type caps (image/video/file differ), so callers pass the cap
    // matching what they're adding rather than one flat limit.
    private func checkAttachmentSize(with url: URL?, maxSize: Int64) -> Bool {
        guard let url = url else { return true }

        _ = url.startAccessingSecurityScopedResource()

        do {
            let fileSize = try AttachmentFile(url: url).size
            let canAdd = fileSize < maxSize
            attachmentSizeExceeded = !canAdd
            return canAdd
        } catch {
            return false
        }
    }
    
    @objc
    private func applicationWillEnterForeground() {
        if (imageAssets?.count ?? 0) > 0 {
            fetchAssets()
        }
    }
}
