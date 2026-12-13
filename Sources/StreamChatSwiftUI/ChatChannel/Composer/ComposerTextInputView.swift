//
// Copyright © 2024 Stream.io Inc. All rights reserved.
//

import StreamChat
import SwiftUI
import UIKit

/// SwiftUI wrapper for a text field with multiple rows.
struct ComposerTextInputView: UIViewRepresentable {

    @Injected(\.utils) private var utils

    @Binding var text: String
    @Binding var height: CGFloat
    @Binding var selectedRangeLocation: Int

    var placeholder: String
    var editable: Bool
    var maxMessageLength: Int?
    var currentHeight: CGFloat

    func makeUIView(context: Context) -> InputTextView {
        let inputTextView: InputTextView
        if #available(iOS 16.0, *) {
            inputTextView = InputTextView(usingTextLayoutManager: false)
        } else {
            inputTextView = InputTextView()
        }
        context.coordinator.textView = inputTextView
        inputTextView.delegate = context.coordinator
        inputTextView.isEditable = editable
        inputTextView.layoutManager.delegate = context.coordinator
        // Poppin (2026-11-22): text styles, see ComposerTextStyles.swift.
        context.coordinator.styles = context.environment.composerTextStyles
        inputTextView.textStorage.delegate = context.coordinator
        // Poppin (2026-12-09): the size of the draft's words, see ComposerTextSize.swift.
        context.coordinator.takeSize(context.environment.composerTextSize, for: inputTextView)
        // Poppin (2026-11-30): Paste takes a copied file or picture, see ComposerPaste.swift.
        inputTextView.pasteTarget = context.environment.composerPasteTarget
        inputTextView.keyboardPanel = context.environment.composerKeyboardPanel
        context.environment.composerKeyboardPanel?.field = inputTextView
        // Poppin (2026-12-13): the field tells its composer when it takes or gives up the focus,
        // see ComposerExpansion.swift.
        context.coordinator.focusSink = context.environment.composerFocusSink
        inputTextView.placeholderLabel.text = placeholder
        inputTextView.contentInsetAdjustmentBehavior = .never
        inputTextView.setContentCompressionResistancePriority(.streamLow, for: .horizontal)

        if utils.messageListConfig.becomesFirstResponderOnOpen {
            inputTextView.becomeFirstResponder()
        }

        return inputTextView
    }

    func updateUIView(_ uiView: InputTextView, context: Context) {
        context.coordinator.styles = context.environment.composerTextStyles
        context.coordinator.takeSize(context.environment.composerTextSize, for: uiView)
        uiView.pasteTarget = context.environment.composerPasteTarget
        uiView.keyboardPanel = context.environment.composerKeyboardPanel
        context.environment.composerKeyboardPanel?.field = uiView
        context.coordinator.focusSink = context.environment.composerFocusSink
        DispatchQueue.main.async {
            if uiView.markedTextRange == nil {
                var shouldAnimate = false
                if uiView.text != text {
                    let previousLocation = selectedRangeLocation
                    shouldAnimate = uiView.shouldAnimate(text)
                    context.coordinator.setText(text, in: uiView)
                    selectedRangeLocation = previousLocation
                }
                uiView.selectedRange.location = selectedRangeLocation
                uiView.isEditable = editable
                uiView.placeholderLabel.text = placeholder
                uiView.handleTextChange()
                context.coordinator.updateHeight(uiView, shouldAnimate: shouldAnimate)
                if uiView.frame.size.height != currentHeight {
                    uiView.frame.size = CGSize(
                        width: uiView.frame.size.width,
                        height: currentHeight
                    )
                }
                if uiView.contentSize.height != height {
                    uiView.contentSize.height = height
                }
                // Poppin (2026-12-09): sized words always fit the field (the slide stops where
                // they would not), so they stand from its top. The field grows a moment after
                // its words do, and in that moment it may have scrolled to its caret.
                if let size = context.coordinator.size, size.percent > ChatTextSize.normalPercent {
                    uiView.contentOffset = .zero
                }
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(textInput: self, maxMessageLength: maxMessageLength)
    }

    class Coordinator: NSObject, UITextViewDelegate, NSLayoutManagerDelegate {
        weak var textView: InputTextView?

        var textInput: ComposerTextInputView
        var maxMessageLength: Int?

        /// Poppin (2026-11-22): the draft's styles, and how this field keeps them. See
        /// ComposerTextStyles.swift.
        var styles: ComposerTextStyleBridge?
        /// The text is being set by code: the storage keeps the marks it is given.
        var settingTextByCode = false
        /// This field has held styled words. Until then nothing is painted or stripped, so a
        /// plain draft is handled exactly as before.
        var paintsStyles = false

        /// Poppin (2026-12-09): the size of the draft's words, and this field as the one that
        /// shows it. See ComposerTextSize.swift.
        private(set) var size: ComposerTextSizeBridge?

        func takeSize(_ size: ComposerTextSizeBridge?, for field: InputTextView) {
            self.size = size
            size?.attach(field) { [weak self] field in
                self?.updateHeight(field, shouldAnimate: false)
            }
        }

        init(
            textInput: ComposerTextInputView,
            maxMessageLength: Int?
        ) {
            self.textInput = textInput
            self.maxMessageLength = maxMessageLength
        }

        func textViewDidChange(_ textView: UITextView) {
            if let field = textView as? InputTextView {
                textStylesDidChange(in: field)
            }
            let shouldAnimate = (textView as? InputTextView)?.shouldAnimate(textInput.text) ?? false
            textInput.text = textView.text
            textInput.selectedRangeLocation = textView.selectedRange.location
            updateHeight(textView, shouldAnimate: shouldAnimate)
        }

        func updateHeight(_ textView: UITextView, shouldAnimate: Bool) {
            var height = textView.sizeThatFits(textView.bounds.size).height
            if height < TextSizeConstants.minThreshold {
                height = TextSizeConstants.minimumHeight
            }
            if textInput.height != height {
                if shouldAnimate {
                    withAnimation {
                        textInput.height = height
                    }
                } else {
                    textInput.height = height
                }
            }
        }

        /// Poppin (2026-12-13): where this field says that it took or gave up the focus
        /// (ComposerExpansion.swift).
        var focusSink: ((Bool) -> Void)?

        func textViewDidBeginEditing(_ textView: UITextView) {
            focusSink?(true)
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            focusSink?(false)
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            textInput.selectedRangeLocation = textView.selectedRange.location
        }

        func textView(
            _ textView: UITextView,
            shouldChangeTextIn range: NSRange,
            replacementText text: String
        ) -> Bool {
            guard let maxMessageLength = maxMessageLength else { return true }
            let newMessageLength = textView.text.count + (text.count - range.length)
            return newMessageLength <= maxMessageLength
        }
    }
}

extension UITextView {
    func scrollToBottom() {
        let textCount: Int = text.count
        guard textCount >= 1 else { return }
        scrollRangeToVisible(NSRange(location: textCount - 1, length: 1))
    }
}
