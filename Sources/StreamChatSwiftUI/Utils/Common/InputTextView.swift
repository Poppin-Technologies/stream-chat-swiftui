//
// Copyright © 2024 Stream.io Inc. All rights reserved.
//

import UIKit

struct TextSizeConstants {
    static let composerConfig = InjectedValues[\.utils].composerConfig
    static let defaultInputViewHeight: CGFloat = 38.0
    static var minimumHeight: CGFloat {
        composerConfig.inputViewMinHeight
    }

    static var maximumHeight: CGFloat {
        composerConfig.inputViewMaxHeight
    }

    static var minThreshold: CGFloat {
        composerConfig.inputViewMinHeight
    }

    static var cornerRadius: CGFloat {
        composerConfig.inputViewCornerRadius
    }
}

class InputTextView: UITextView, AccessibilityView {
    @Injected(\.colors) private var colors
    @Injected(\.utils) private var utils

    /// Label used as placeholder for textView when it's empty.
    open private(set) lazy var placeholderLabel: UILabel = UILabel()
        .withoutAutoresizingMaskConstraints

    /// The minimum height of the text view.
    /// When there is no content in the text view OR the height of the content is less than this value,
    /// the text view will be of this height
    open var minimumHeight: CGFloat {
        TextSizeConstants.minimumHeight
    }

    /// The maximum height of the text view.
    /// When the content in the text view is greater than this height, scrolling will be enabled and the text view's height will be restricted to this value
    open var maximumHeight: CGFloat {
        TextSizeConstants.maximumHeight
    }

    override open var text: String! {
        didSet {
            if !oldValue.isEmpty && text.isEmpty {
                textDidChangeProgrammatically()
            }
        }
    }

    override open func didMoveToSuperview() {
        super.didMoveToSuperview()
        guard superview != nil else { return }

        setAccessibilityIdentifier()
        setUp()
        setUpLayout()
        setUpAppearance()
    }

    open func setUp() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleTextChange),
            name: UITextView.textDidChangeNotification,
            object: self
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(becomeFirstResponder),
            name: NSNotification.Name(getStreamFirstResponderNotification),
            object: nil
        )
        // Poppin (2026-11-30): for the panel in the keyboard's place (the end of this file).
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(keyboardFrameChanged(_:)),
            name: UIResponder.keyboardDidChangeFrameNotification,
            object: nil
        )
        addGestureRecognizer(panelTap)
    }

    open func setUpAppearance() {
        backgroundColor = .clear
        textContainer.lineFragmentPadding = 8
        font = InjectedValues[\.utils].composerConfig.inputFont
        textColor = InjectedValues[\.colors].text
        textAlignment = .natural

        placeholderLabel.font = font
        // The label is pinned to this view's edges, and this view's horizontal compression
        // resistance is deliberately low so SwiftUI's proposal wins — but the label kept the
        // default (750) resistance, so a long placeholder ("Message <long name>") forced the
        // text view wider than the field and ran under the trailing send/GIF slot; the old
        // `.center` alignment only looked leading-aligned because the view was exactly as
        // wide as its placeholder. Now the label yields, truncates with an ellipsis before
        // the trailing inset, and reads from the leading edge like typed text.
        placeholderLabel.textAlignment = .natural
        placeholderLabel.numberOfLines = 1
        placeholderLabel.lineBreakMode = .byTruncatingTail
        placeholderLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        placeholderLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        placeholderLabel.textColor = InjectedValues[\.colors].composerPlaceholderColor
    }

    open func setUpLayout() {
        embed(
            placeholderLabel,
            insets: .init(
                top: .zero,
                leading: directionalLayoutMargins.leading,
                bottom: .zero,
                trailing: .zero
            )
        )
        placeholderLabel.pin(anchors: [.centerY], to: self)
        // A scrolling view's edges are its content's, and its content grows with
        // the label: the field's own width is what makes a long placeholder end
        // in dots (it was cut in the middle of a letter on an iPhone SE).
        placeholderLabel.widthAnchor.constraint(
            lessThanOrEqualTo: widthAnchor, constant: -directionalLayoutMargins.leading
        ).isActive = true
        isScrollEnabled = true
    }

    /// Sets the given text in the current caret position.
    /// In case the caret is selecting a range of text, it replaces that text.
    ///
    /// - Parameter text: A string to replace the text in the caret position.
    open func replaceSelectedText(_ text: String) {
        guard let selectedRange = selectedTextRange else {
            self.text.append(text)
            return
        }

        replace(selectedRange, withText: text)
    }

    open func textDidChangeProgrammatically() {
        delegate?.textViewDidChange?(self)
        handleTextChange()
    }

    @objc open func handleTextChange() {
        placeholderLabel.isHidden = !text.isEmpty
    }

    open func shouldAnimate(_ newText: String) -> Bool {
        abs(newText.count - text.count) < 10
    }

    override func layoutSubviews() {
        super.layoutSubviews()

        if TextSizeConstants.defaultInputViewHeight != minimumHeight
            && minimumHeight == frame.size.height {
            let rect = layoutManager.usedRect(for: textContainer)
            let topInset = (frame.size.height - rect.height) / 2.0
            textContainerInset.top = max(0, topInset)
        }
    }

    /// Poppin (2026-12-09): how many times their normal size the words stand at, while a finger
    /// slides from the send arrow (ComposerTextSize.swift). 1 at every other moment.
    var textScale: CGFloat = 1

    /// Poppin (2026-11-30): where a pasted file or picture goes (ComposerPaste.swift). Nil: the
    /// field pastes words alone, as it always did.
    var pasteTarget: ComposerPasteTarget?

    /// Poppin (2026-11-30): a text field offers Paste for words alone. The chat's message box
    /// offers it for a copied file or picture too, like Apple Messages.
    override open func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)), pasteTarget != nil, isEditable,
           ComposerPaste.clipboardHoldsAnAttachment {
            return true
        }
        return super.canPerformAction(action, withSender: sender)
    }

    override open func paste(_ sender: Any?) {
        if let pasteTarget, ComposerPaste.paste(into: pasteTarget) {
            return
        }
        super.paste(sender)
        handleTextChange()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.scrollToBottom()
        }
    }

    // MARK: - Poppin: a view of the app's own in the keyboard's place (2026-11-30)

    /// The composer's panel object, told when the panel leaves by the field's own doing
    /// (ComposerKeyboardPanel.swift).
    weak var keyboardPanel: ComposerKeyboardPanel?

    /// The keys' height as they last stood under a message field, so the panel takes exactly
    /// their place and the message box does not move. Nil until a keyboard was shown.
    private static var keyboardHeight: CGFloat?

    private let panelTapDelegate = ComposerPanelTapDelegate()
    /// On only while the panel stands: typing never meets it.
    private lazy var panelTap: UITapGestureRecognizer = {
        let tap = UITapGestureRecognizer(target: self, action: #selector(tappedWhilePanelStands))
        // The field's own taps (the caret, a selection) work beside this one.
        tap.cancelsTouchesInView = false
        tap.delegate = panelTapDelegate
        tap.isEnabled = false
        return tap
    }()

    @objc private func keyboardFrameChanged(_ note: Notification) {
        // The keys' own height only: not the panel's, and not the bar a hardware keyboard leaves.
        guard isFirstResponder, inputView == nil,
              let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue,
              frame.height > 200 else { return }
        Self.keyboardHeight = frame.height
    }

    /// Puts `view` in the keyboard's place and takes the focus. False when the field cannot.
    func showKeyboardPanel(_ view: UIView) -> Bool {
        inputView = ComposerKeyboardPanelView(
            content: view,
            height: Self.keyboardHeight,
            style: traitCollection.userInterfaceStyle
        )
        if isFirstResponder {
            reloadInputViews()
        } else if !becomeFirstResponder() {
            inputView = nil
            return false
        }
        panelTap.isEnabled = true
        return true
    }

    /// The keys come back while the field has the focus.
    func hideKeyboardPanel() {
        guard inputView != nil else { return }
        inputView = nil
        panelTap.isEnabled = false
        if isFirstResponder {
            reloadInputViews()
        }
    }

    /// A tap in the field while the panel stands there asks for the keys (Apple Messages).
    @objc private func tappedWhilePanelStands() {
        guard inputView != nil else { return }
        hideKeyboardPanel()
        keyboardPanel?.fieldClosedPanel()
    }

    @discardableResult
    override open func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned, inputView != nil {
            // The panel left with the focus: the next focus brings the keys.
            inputView = nil
            panelTap.isEnabled = false
            keyboardPanel?.fieldClosedPanel()
        }
        return resigned
    }
}

/// Poppin (2026-11-30): lets the field's own gestures run beside the tap that brings the keys
/// back from the panel.
private final class ComposerPanelTapDelegate: NSObject, UIGestureRecognizerDelegate {
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }
}
