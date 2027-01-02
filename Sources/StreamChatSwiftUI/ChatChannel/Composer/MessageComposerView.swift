//
// Copyright © 2024 Stream.io Inc. All rights reserved.
//

import StreamChat
import SwiftUI
import ShinySwiftUI

/// Main view for the message composer.
public struct MessageComposerView<Factory: ViewFactory>: View, KeyboardReadable {
  @Injected(\.colors) private var colors
  @Injected(\.fonts) private var fonts
  @Injected(\.utils) private var utils
  @Namespace var name
  
  // Initial popup size, before the keyboard is shown.
  @State private var popupSize: CGFloat = 350
  @State private var composerHeight: CGFloat = 0
  @State private var keyboardShown = false
  @State private var editedMessageWillShow = false
  /// Poppin (2026-12-24): this field has started the reply or the edit it was born inside.
  @State private var startedBornContext = false
  
  private var factory: Factory
  private var channelConfig: ChannelConfig?
  @Binding var quotedMessage: ChatMessage?
  @Binding var editedMessage: ChatMessage?
  
  /// Poppin: the recording / review bar height comes from `ComposerConfig.recordingViewHeight`.
  private var recordingViewHeight: CGFloat { utils.composerConfig.recordingViewHeight }
  
  public init(
    viewFactory: Factory,
    viewModel: MessageComposerViewModel? = nil,
    channelController: ChatChannelController,
    messageController: ChatMessageController? = nil,
    quotedMessage: Binding<ChatMessage?>,
    editedMessage: Binding<ChatMessage?>,
    onMessageSent: @escaping () -> Void
  ) {
    factory = viewFactory
    channelConfig = channelController.channel?.config
    _viewModel = StateObject(
      wrappedValue: viewModel ?? ViewModelsFactory.makeMessageComposerViewModel(
        with: channelController,
        messageController: messageController
      )
    )
    _quotedMessage = quotedMessage
    _editedMessage = editedMessage
    self.onMessageSent = onMessageSent
  }
  
  @StateObject var viewModel: MessageComposerViewModel
  @EnvironmentObject var vm: ChatChannelViewModel
  
  var onMessageSent: () -> Void
  
  var canSendMessage: Bool {
    guard let channel = viewModel.channelController.channel else { return true }
    // Poppin (2026-12-24): a broadcast channel that takes replies gives a plain member the
    // field for a Reply, and for an edit of an answer they wrote, and for nothing else.
    return channel.canSendMessage
      || channel.givesFieldForAnswer(replyingTo: quotedMessage, editing: editedMessage)
  }

  /// One send path for the arrow and for the voice review bar (`viewModel.voiceSendRequestCount`).
  private func sendFromComposer() {
    viewModel.sendMessage(quotedMessage: quotedMessage, editedMessage: editedMessage) {
      // Poppin: with the reply view on, a sent reply stays in its thread (Messages); the view's
      // own close ends it.
      if !utils.messageListConfig.replyThreadEnabled {
        quotedMessage = nil
      }
      editedMessage = nil
      onMessageSent()
    }
  }
  public var body: some View {
    VStack(spacing: 0) {
      VStack(spacing: 0) {
        if !canSendMessage {
          Text("Only hosts can post")
            .font(.footnote)
            .foregroundColor(Color(colors.textLowEmphasis))
            .frame(maxWidth: .infinity)
            .padding(.top, 14)
            .padding(.bottom, 6)
        } else {
          // Poppin: with the reply view on, the thread on screen is the context (no bar).
          if quotedMessage != nil, !utils.messageListConfig.replyThreadEnabled {
            factory.makeQuotedMessageHeaderView(
              quotedMessage: $quotedMessage
            )
            .transition(.identity)
          } else if editedMessage != nil {
            factory.makeEditedMessageHeaderView(
              editedMessage: $editedMessage
            )
            .transition(.identity)
          }

          // Poppin: one line of the app's own over the field row (Send Later's time pill).
          factory.makeComposerNoticeView(channelController: viewModel.channelController)
            .environmentObject(viewModel)

          // Poppin (2026-11-21): what this send does with its photos, in words (View Once).
          MediaChoiceLine(viewModel: viewModel)

          // Poppin (2026-12-09): what a finger that holds the send arrow does next, in words
          // (the slide that sizes a message, ComposerTextSize.swift).
          ComposerTextSizeLine(viewModel: viewModel)

          // Poppin (2026-12-08): the field's row and the attachment picker are each read in a body
          // of their own in a Debug build (`StackIsland`, Utils), and so is the field inside its
          // row. Read inline, this body kept them all by value: closures of 87, 81 and 19 KB over
          // its own 19 KB of the main thread's 1 MB when a chat opens. A Release build mounts the
          // views it mounted before. A new part of the composer goes in as an island.
          StackIsland { fieldRow }
          if viewModel.sendInChannelShown {
            factory.makeSendInChannelView(
              showReplyInChannel: $viewModel.showReplyInChannel,
              isDirectMessage: viewModel.isDirectChannel
            )
          }
          
          StackIsland { attachmentPicker }
        }
      }
      .environmentObject(viewModel)
      .background(
        GeometryReader { proxy in
          let frame = proxy.frame(in: .local)
          let height = frame.height
          Color.clear.preference(key: HeightPreferenceKey.self, value: height)
        }
      )
      .onPreferenceChange(HeightPreferenceKey.self) { value in
        if let value = value, value != composerHeight {
          self.composerHeight = value
        }
      }
      .onReceive(keyboardWillChangePublisher) { visible in
        if visible && !keyboardShown {
          if viewModel.composerCommand == nil && !editedMessageWillShow {
            withAnimation(.slickEaseInOut(duration: 0.02)) {
              viewModel.pickerTypeState = .expanded(.none)
            }
          }
        }
        keyboardShown = visible
        editedMessageWillShow = false
      }
      .onReceive(
        NotificationCenter.default.publisher(
          for: NSNotification.Name(rawValue: Constants.photoPickerDropDown),
          object: nil
        )
      ) { _ in
        withAnimation(.spring(response: 0.3, dampingFraction: 1.2)) {
          viewModel.pickerTypeState = .expanded(.none)
        }
      }
      .onReceive(keyboardHeight) { height in
        if height > 0 && height != popupSize {
          self.popupSize = height - bottomSafeArea
        }
      }
      .overlay(
        viewModel.showCommandsOverlay ?
        factory.makeCommandsContainerView(
          suggestions: viewModel.suggestions,
          handleCommand: { commandInfo in
            viewModel.handleCommand(
              for: $viewModel.text,
              selectedRangeLocation: $viewModel.selectedRangeLocation,
              command: $viewModel.composerCommand,
              extraData: commandInfo
            )
          }
        )
        .offset(y: -composerHeight)
        .animation(nil) : nil,
        alignment: .bottom
      )
      .modifier(factory.makeComposerViewModifier())
      // Poppin (2026-12-15): the card's motion is the composer's own, bar and all. The view model
      // flips the state plain, so the keyboard's lift stays Apple's and the bar rides the keys.
      .animation(ComposerExpansion.motion, value: viewModel.fieldExpanded)
      .onChange(of: viewModel.voiceSendRequestCount) { _ in
        // Poppin: the review bar asked to send the pending voice note. An edit in progress would
        // route the send through the text-only edit path, so it is dropped first.
        editedMessage = nil
        sendFromComposer()
      }
      .onChange(of: editedMessage) { _ in
        viewModel.fillText(for: editedMessage)
        if editedMessage != nil {
          becomeFirstResponder()
          editedMessageWillShow = true
          viewModel.selectedRangeLocation = editedMessage?.fullText.utf16.count ?? 0
        }
      }
      .onChange(of: quotedMessage?.id) { quotedId in
        // Poppin (2026-12-04): a reply starts with the keyboard up, as in Messages (Jackie: "when
        // i swipe for the reply i want the keyboard to pop up also"). One place for every way a
        // reply starts: the swipe on a bubble, Reply in the long press menu, Reply in the photo
        // viewer. By the id, so a fresh copy of the same message (a reaction landed on it) does
        // not bring back a keyboard the person put away. Closing the reply leaves the keyboard
        // as it is.
        if quotedId != nil {
          becomeFirstResponder()
        }
      }
      .onAppear {
        // Poppin (2026-12-24): a channel that gives its field for an answer alone (a broadcast
        // channel that takes replies) builds this view AFTER the Reply or the edit was asked,
        // and onChange never fires for a value a view is born with: the edit's words never
        // reached the field. A field born inside an edit or a reply starts as the two handlers
        // above start it, once: coming back to the screen changes nothing a person typed. One
        // turn of the main queue later, when the text view listens for the keyboard's call.
        guard !startedBornContext else { return }
        startedBornContext = true
        if let editedMessage {
          viewModel.fillText(for: editedMessage)
          editedMessageWillShow = true
          viewModel.selectedRangeLocation = editedMessage.fullText.utf16.count
          DispatchQueue.main.async { becomeFirstResponder() }
        } else if quotedMessage != nil {
          DispatchQueue.main.async { becomeFirstResponder() }
        }
      }
      .onChange(of: viewModel.composerCommand == nil) { c in
        if viewModel.composerCommand?.id == "/giphy" {
          if !c {
            becomeFirstResponder()
          } else {
            resignFirstResponder()
          }
        }
      }
      .accessibilityElement(children: .contain)
      .padding(.bottom, -4)
    }
    .if(true) { view in
      Group {
        if #available(iOS 15.0, *) {
          view
            .overlay(alignment: .top) {
              factory.makeMessageComposerTopBar(viewmodel: vm, composerViewModel: viewModel)
                .offset(y: -22)
            }
        }
      }
    }
  }

  /// Poppin (2026-12-08): the field's row: the + on its left, the field, and what a voice
  /// recording lays over the row. `body` mounts it as an island.
  private var fieldRow: some View {
    // Poppin (2026-12-09): while a finger holds the send arrow to size the words, the + fades
    // and gives the field its room (ComposerTextSize.swift). It stays mounted, so what it
    // holds is there when it comes back; -8 takes the row's own gap after it away as well.
    let sizing = viewModel.textSizing != nil
    // Poppin (2026-12-13): the field as a card of two rows (ComposerExpansion.swift). The + gives
    // the field its room here too and stays where it stood, at the row's bottom left: the card
    // grows around it, and the + stands over the card's second row.
    let expanded = viewModel.fieldExpanded
    // The open card takes the row from its left edge, so the row has no gap then: a view of no
    // width cannot take the gap back with a negative padding (the card stood 8 pt off centre).
    return HStack(alignment: .bottom, spacing: expanded ? 0 : nil) {
      factory.makeLeadingComposerView(
        state: $viewModel.pickerTypeState,
        channelConfig: channelConfig
      )
      .frame(width: sizing || expanded ? 0 : nil, alignment: .leading)
      .padding(.trailing, expanded ? 0 : (sizing ? -8 : -3))
      .opacity(sizing ? 0 : 1)
      .allowsHitTesting(!sizing)
      .accessibilityHidden(sizing)
      // The card is the later sibling: without this it would take the touches meant for the +.
      .zIndex(expanded ? 1 : 0)

      StackIsland { inputField }
    }
    .padding(.top, expanded || composerHeight > 60 ? 6 : 3)
    .padding(.horizontal, 8)
    // Poppin: the row's own views learn whether this draft is a reply or an edit of a sent
    // message (composerHasContext): the app offers Send Later on a plain new message only.
    .environment(\.composerHasContext, quotedMessage != nil || editedMessage != nil)
    // Poppin (2026-12-09): and whether it is an edit, which keeps its message's size.
    .environment(\.composerIsEditing, editedMessage != nil)
    // Poppin (2026-12-13): and whether the field stands as a card of two rows.
    .environment(\.composerExpanded, expanded)
    // Poppin: the app can move the field row's right edge in (composerRowTrailingInset).
    .modifier(ComposerRowTrailingInsetModifier(mirrored: expanded))
    // Poppin: 6, was 12. The app's bar modifier now brings 12 under the field (Messages'
    // 8pt above the home-bar area), so 6 keeps the keyboard-up gap where it was.
    .padding(.bottom, keyboardShown ? 6 : 0)
    .opacity(viewModel.recordingState.showsComposer ? 1 : 0)
    .overlay(
      ZStack {
        if viewModel.dragStarted || viewModel.recordingState == .locked || viewModel.recordingState == .stopped {
          factory.makeComposerRecordingLockedView(viewModel: viewModel, namespace: name)
            .frame(height: viewModel.recordingState == .locked ? recordingViewHeight : 60)
            .animation(.spring(response: 0.3, dampingFraction: 1.2), value: viewModel.recordingState)
            .transition(.opacity.animation(.easeInOut(duration: 0.5)))
        } else if viewModel.recordingState == .showingTip {
          factory.makeComposerRecordingTipView()
            .offset(y: -composerHeight + 12)
        } else {
          EmptyView()
        }
      }
    )
    .frame(height: viewModel.recordingState.showsComposer ? nil : recordingViewHeight)
  }

  /// Poppin (2026-12-08): the field itself, with send or mic inside its right edge.
  private var inputField: some View {
    factory.makeComposerInputView(
      text: $viewModel.text,
      selectedRangeLocation: $viewModel.selectedRangeLocation,
      command: $viewModel.composerCommand,
      addedAssets: viewModel.addedAssets,
      addedFileURLs: viewModel.addedFileURLs,
      addedCustomAttachments: viewModel.addedCustomAttachments,
      quotedMessage: $quotedMessage,
      maxMessageLength: channelConfig?.maxMessageLength,
      cooldownDuration: viewModel.cooldownDuration,
      onCustomAttachmentTap: viewModel.customAttachmentTapped(_:),
      shouldScroll: viewModel.inputComposerShouldScroll,
      removeAttachmentWithId: viewModel.removeAttachment(with:)
    )
    .alert(isPresented: $viewModel.attachmentSizeExceeded) {
      Alert(
        title: Text(L10n.Attachment.MaxSize.title),
        message: Text(L10n.Attachment.MaxSize.message),
        dismissButton: .cancel(Text(L10n.Alert.Actions.ok))
      )
    }
    .opacity(viewModel.dragStarted ? 0 : 1.0)
    .animation(.easeInOut, value: viewModel.dragStarted)
    // Poppin: send/mic renders inside the input pill's trailing edge
    // (the input reserves room via composerConfig.inputPaddingsConfig.trailing).
    .overlay(
      factory.makeTrailingComposerView(
        enabled: viewModel.sendButtonEnabled,
        cooldownDuration: viewModel.cooldownDuration
      ) {
        sendFromComposer()
      }
      .environmentObject(viewModel)
      .alert(isPresented: $viewModel.errorShown) {
        Alert.defaultErrorAlert
      }
      .padding(.trailing, 5),
      alignment: .bottomTrailing
    )
  }

  /// Poppin (2026-12-08): the attachment picker under the field's row.
  private var attachmentPicker: some View {
    factory.makeAttachmentPickerView(
      attachmentPickerState: $viewModel.pickerState,
      filePickerShown: $viewModel.filePickerShown,
      cameraPickerShown: $viewModel.cameraPickerShown,
      addedFileURLs: $viewModel.addedFileURLs,
      onPickerStateChange: viewModel.change(pickerState:),
      photoLibraryAssets: viewModel.imageAssets,
      onAssetTap: viewModel.imageTapped(_:),
      onCustomAttachmentTap: viewModel.customAttachmentTapped(_:),
      isAssetSelected: viewModel.isImageSelected(with:),
      addedCustomAttachments: viewModel.addedCustomAttachments,
      cameraImageAdded: viewModel.cameraImageAdded(_:),
      askForAssetsAccessPermissions: viewModel.askForPhotosPermission,
      isDisplayed: viewModel.overlayShown,
      height: viewModel.overlayShown ? popupSize : 0,
      popupHeight: popupSize
    )
  }
}

/// View for the composer's input (text and media).
public struct ComposerInputView<Factory: ViewFactory>: View, KeyboardReadable {
  
  @EnvironmentObject var viewModel: MessageComposerViewModel
  
  @Injected(\.colors) private var colors
  @Injected(\.fonts) private var fonts
  @Injected(\.images) private var images
  @Injected(\.utils) private var utils
  
  /// Poppin (2026-11-30): what the app's line inside the box says about the box (Send Later).
  @State private var boxNote: ComposerBoxNote?

  var factory: Factory
  @Binding var text: String
  @Binding var selectedRangeLocation: Int
  @Binding var command: ComposerCommand?
  var addedAssets: [AddedAsset]
  var addedFileURLs: [URL]
  var addedCustomAttachments: [CustomAttachment]
  var quotedMessage: Binding<ChatMessage?>
  var maxMessageLength: Int?
  var cooldownDuration: Int
  var onCustomAttachmentTap: (CustomAttachment) -> Void
  var removeAttachmentWithId: (String) -> Void
  
  @State var textHeight: CGFloat = TextSizeConstants.minimumHeight
  @State var keyboardShown = false
  
  public init(
    factory: Factory,
    text: Binding<String>,
    selectedRangeLocation: Binding<Int>,
    command: Binding<ComposerCommand?>,
    addedAssets: [AddedAsset],
    addedFileURLs: [URL],
    addedCustomAttachments: [CustomAttachment],
    quotedMessage: Binding<ChatMessage?>,
    maxMessageLength: Int? = nil,
    cooldownDuration: Int,
    onCustomAttachmentTap: @escaping (CustomAttachment) -> Void,
    removeAttachmentWithId: @escaping (String) -> Void
  ) {
    self.factory = factory
    _text = text
    _selectedRangeLocation = selectedRangeLocation
    _command = command
    self.addedAssets = addedAssets
    self.addedFileURLs = addedFileURLs
    self.addedCustomAttachments = addedCustomAttachments
    self.quotedMessage = quotedMessage
    self.maxMessageLength = maxMessageLength
    self.cooldownDuration = cooldownDuration
    self.onCustomAttachmentTap = onCustomAttachmentTap
    self.removeAttachmentWithId = removeAttachmentWithId
  }
  
  var textFieldHeight: CGFloat {
    let minHeight: CGFloat = TextSizeConstants.minimumHeight
    // Poppin (2026-12-09): words a finger is sizing stand as tall as the slide gives them
    // room (ComposerTextSize.swift); every other draft scrolls past the composer's own limit.
    let maxHeight: CGFloat = viewModel.textSize.fieldMaxHeight ?? TextSizeConstants.maximumHeight

    if textHeight < minHeight {
      return minHeight
    }
    
    if textHeight > maxHeight {
      return maxHeight
    }
    
    return textHeight
  }
  
  var inputPaddingsConfig: PaddingsConfig {
    utils.composerConfig.inputPaddingsConfig
  }
  
  var randomMessage: String {
    var messages = [
      "Song requests, rideshare, etc...",
      "Write something funny...",
      "Send a message..."
    ]
    
    let today = Date()
    
    let calendar = Calendar.current
    let dayOfYear = calendar.ordinality(of: .day, in: .year, for: today) ?? 1
    
    let randomIndex = dayOfYear % messages.count

    return messages[randomIndex]
  }
  
  /// Poppin: while a reply is being written in the reply view the field says "Reply" (Messages).
  private var idlePlaceholder: String {
    if quotedMessage.wrappedValue != nil, utils.messageListConfig.replyThreadEnabled {
      return L10n.Message.Actions.inlineReply
    }
    return utils.composerConfig.composerPlaceholder?(viewModel.channelController.channel) ?? randomMessage
  }

  /// Poppin (2026-11-30): the app's line inside the box names what the next plain send does
  /// ("Send Later"). A reply being written keeps its own word.
  private var hint: String {
    if quotedMessage.wrappedValue == nil, let note = boxNote {
      return note.hint
    }
    return idlePlaceholder
  }

  public var body: some View {
    VStack(spacing: 0) {
      // Poppin (2026-12-29): the picked pictures have a seat of their own over the box's rows
      // (PickedPicturesSeat.swift). It grows and folds in the pass that changed the draft, and
      // the rows under it stand where they stood: the seat brings the room the box kept around a
      // picture (over it, and under the words with no file in the draft), so the words' row
      // does not move.
      PickedPicturesSeat(
        images: addedAssets,
        leaving: viewModel.photosLeaving,
        topRoom: inputPaddingsConfig.vertical,
        gap: addedFileURLs.isEmpty ? PickedPicturesMotion.rowGap + inputPaddingsConfig.vertical : 0,
        sideRoom: inputPaddingsConfig.leading,
        onDiscardAttachment: removeAttachmentWithId
      )
      // A body of its own in a Debug build, as the composer's other parts are (`StackIsland`).
      StackIsland { boxRows }
        // Poppin (2027-01-02): the box's side room stands around its rows only. The seat of the
        // picked pictures over them is as wide as the box, so a thumbnail is cut by the box's
        // own outline, the same on both sides (`PickedPicturesSeat.sideRoom`).
        .padding(.leading, inputPaddingsConfig.leading)
        // Poppin (2026-12-13): in the card the words take the whole row, and a row under them, as
        // tall as one line, holds the leading and the trailing view (ComposerExpansion.swift).
        .padding(.trailing, expanded ? inputPaddingsConfig.leading : inputPaddingsConfig.trailing)
    }
    .padding(.bottom, expanded ? TextSizeConstants.minimumHeight : 0)
    // Poppin (2026-11-30): one line of the app's own inside the box, over everything in it and
    // as wide as the box (Send Later's time pill, as Apple Messages draws it). What that line
    // says about the box (`composerBoxNote`) sets the hint above and the outline below.
    .modifier(
      ComposerInputNoticeSlot(
        notice: factory.makeComposerInputNoticeView(channelController: viewModel.channelController),
        note: $boxNote
      )
    )
    .background(composerInputBackground)
    .overlay(
      RoundedRectangle(cornerRadius: TextSizeConstants.cornerRadius)
        .stroke(
          Color(keyboardShown ? highlightedBorder : colors.innerBorder),
          style: StrokeStyle(lineWidth: 1, dash: boxNote?.dashedOutline == true ? [4.5, 3] : [])
        )
    )
    .clipShape(
      RoundedRectangle(cornerRadius: TextSizeConstants.cornerRadius)
    )
    .shadow(color: Color.black.opacity(utils.composerConfig.inputViewShadowOpacity), radius: 8, y: 3)
    .onReceive(keyboardWillChangePublisher) { visible in
      keyboardShown = visible
    }
    .accessibilityIdentifier("ComposerInputView")
  }

  /// Poppin (2026-12-29): the box's rows under the picked pictures: what else the draft holds,
  /// then the words.
  private var boxRows: some View {
    VStack {
      if let quotedMessage = quotedMessage.wrappedValue, !utils.messageListConfig.replyThreadEnabled {
        factory.makeQuotedMessageView(
          quotedMessage: quotedMessage,
          fillAvailableSpace: true,
          isInComposer: true,
          scrolledId: .constant(nil)
        )
      }

      if !addedFileURLs.isEmpty {
        if !addedAssets.isEmpty {
          Divider()
        }
        
        AddedFileAttachmentsView(
          addedFileURLs: addedFileURLs,
          onDiscardAttachment: removeAttachmentWithId
        )
        .padding(.trailing, 8)
      }
      
      if !viewModel.addedVoiceRecordings.isEmpty {
        AddedVoiceRecordingsView(
          addedVoiceRecordings: viewModel.addedVoiceRecordings,
          onDiscardAttachment: removeAttachmentWithId
        )
        .padding(.trailing, 8)
        .padding(.top, 8)
      }
      
      if !addedCustomAttachments.isEmpty {
        factory.makeCustomAttachmentPreviewView(
          addedCustomAttachments: addedCustomAttachments,
          onCustomAttachmentTap: onCustomAttachmentTap
        )
      }
      
      HStack {
        let color = #colorLiteral(red: 0.88, green: 0.66, blue: 1.00, alpha: 1.00)
        if let command = command,
           let displayInfo = command.displayInfo,
           displayInfo.isInstant == true {
          HStack(spacing: 0) {
            Image(systemName: "bolt.fill")
            Text(displayInfo.displayName.uppercased())
          }
          .padding(.horizontal, 8)
          .font(fonts.footnoteBold)
          .frame(height: 24)
          .background(Color(color))
          .foregroundColor(.white)
          .cornerRadius(16)
        }
        
        factory.makeComposerTextInputView(
          text: $text,
          height: $textHeight,
          selectedRangeLocation: $selectedRangeLocation,
          placeholder: isInCooldown ? L10n.Composer.Placeholder.slowMode : viewModel.composerCommand?.id == "/giphy" ? "Search a term" : hint,
          editable: !isInCooldown,
          maxMessageLength: maxMessageLength,
          currentHeight: textFieldHeight
        )
        .environment(\.composerTextStyles, viewModel.textStyles)
        .environment(\.composerTextSize, viewModel.textSize)
        .environment(\.composerPasteTarget, viewModel.pasteTarget)
        .environment(\.composerKeyboardPanel, viewModel.keyboardPanel)
        .environment(\.composerFocusSink, { [weak viewModel] focused in
          viewModel?.fieldFocusChanged(focused)
        })
        .foregroundColor(Color(red: 0.57, green: 0.57, blue: 0.57))
        .accessibilityIdentifier("ComposerTextInputView")
        .accessibilityElement(children: .contain)
        .frame(height: textFieldHeight)
        .overlay(
          command?.displayInfo?.isInstant == true ?
          HStack {
            Spacer()
            Button {
              self.command = nil
            } label: {
              DiscardButtonView(
                color: Color(colors.background7)
              )
            }
          }
          : nil
        )
      }
      .frame(height: textFieldHeight)
      // Poppin (2026-11-21): the words keep clear of the app's choice buttons (View Once, No
      // Screenshots, and Invisible Ink since 2026-11-22), which stand beside the send arrow
      // while the draft holds a photo. In the card they stand under the words.
      .padding(.trailing, expanded ? ComposerExpansion.wordsInset : viewModel.choiceButtonsRoom)
      // Poppin (2026-12-13): the card keeps more room around its words, so the cursor stands
      // clear of the round corner (ComposerExpansion.wordsInset). Only the words move.
      .padding(.top, expanded ? ComposerExpansion.wordsInset : 0)
      .padding(.leading, expanded ? ComposerExpansion.wordsInset : 0)
    }
    .padding(.vertical, shouldAddVerticalPadding ? inputPaddingsConfig.vertical : 0)
  }

  private var composerInputBackground: Color {
    Color(colors.composerInputBackground)
  }
  
  private var highlightedBorder: UIColor {
    var colors = colors
    return colors.composerInputHighlightedBorder
  }
  
  /// Poppin (2026-12-29): for a file only. The room around a picked picture is its seat's
  /// (`PickedPicturesSeat`): it comes and goes with the seat, so the words' row stays put.
  private var shouldAddVerticalPadding: Bool {
    !addedFileURLs.isEmpty
  }
  
  /// Poppin (2026-12-13): the field stands as a card of two rows (ComposerExpansion.swift).
  private var expanded: Bool {
    viewModel.fieldExpanded
  }

  private var isInCooldown: Bool {
    cooldownDuration > 0
  }
}
