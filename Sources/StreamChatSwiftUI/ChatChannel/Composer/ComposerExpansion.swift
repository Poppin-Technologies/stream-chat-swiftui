//
// ComposerExpansion.swift
// StreamChatSwiftUI (Poppin fork)
//
// Poppin (2026-12-13): the message field grows into a card of two rows (Jackie 2026-12-12, with
// a recording of ChatGPT's field: "when you click on textbox it expand and put everything below
// it"). At rest the field is the one row it always was: the leading view, then the field with
// the trailing view inside its right edge. While the field has the focus, or holds words, the
// field takes the whole row: its words stand on the top row at full width, and a row under
// them, as tall as one line, holds the leading view at the left and the trailing view at the
// right. Neither of the two moves: both stand at the row's bottom before and after, and the
// card grows up and to the left around them. It folds back when the focus leaves an empty field.
//
// Off unless the app asks for it (`ComposerConfig.expandsOnFocus`).
//

import SwiftUI

public enum ComposerExpansion {

    /// The card grows and folds in the keyboard's time. Measured frame by frame on iOS 17.5
    /// (2026-12-13): the keys rise like a cubic ease out of 0.35 s, and the field follows them
    /// within 10 ms. The spring passed around as "the keyboard's" (mass 3, stiffness 1000,
    /// damping 500) is far slower: with it the card fell up to 110 pt behind the keys and caught
    /// up in a second sweep.
    public static let motion: Animation = .timingCurve(0.215, 0.61, 0.355, 1, duration: 0.35)
}

private struct ComposerExpandedKey: EnvironmentKey {
    static let defaultValue: Bool = false
}

public extension EnvironmentValues {
    /// True while the message field stands as a card of two rows. The composer sets it on its
    /// field row, so the app's own views in that row (the leading view, the trailing view) can
    /// draw for the card. Defaults to false.
    var composerExpanded: Bool {
        get { self[ComposerExpandedKey.self] }
        set { self[ComposerExpandedKey.self] = newValue }
    }
}

private struct ComposerFocusSinkKey: EnvironmentKey {
    static let defaultValue: ((Bool) -> Void)? = nil
}

extension EnvironmentValues {
    /// Where the field's text view says that it took or gave up the focus
    /// (`ComposerTextInputView`): the composer's view model, which decides the field's shape.
    var composerFocusSink: ((Bool) -> Void)? {
        get { self[ComposerFocusSinkKey.self] }
        set { self[ComposerFocusSinkKey.self] = newValue }
    }
}
