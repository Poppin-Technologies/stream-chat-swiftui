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

    /// The card grows and folds on one cubic ease out of 0.35 s. SwiftUI moves the keyboard's lift
    /// in the same transaction, so the field's whole rise follows this curve: 56 % at 0.1 s, 88 %
    /// at 0.2 s and 97 % at 0.3 s (measured 2026-12-13, iOS 17.5 simulator). The keys are up about
    /// 0.1 s sooner. An interpolating spring of mass 3, stiffness 1000, damping 500 (the numbers
    /// passed around as the keyboard's) gave a rise in two sweeps with a stop between them.
    public static let motion: Animation = .timingCurve(0.215, 0.61, 0.355, 1, duration: 0.35)

    /// The room the card keeps around its words on top of the field's own, over them and on both
    /// sides: 4 pt (Jackie 2026-12-14: "add some more padding so blue cursor not so close to the
    /// corner just a tiny bit space and make sure it uniform all 4 corner"; 1 pt since
    /// 2026-12-13). The bars the app draws itself read the same number for their card, and the
    /// app moves the glyphs of the card's second row to match (`ChatChrome.cardPlusShift`).
    public static let wordsInset: CGFloat = 4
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

/// Poppin (2026-12-15): beats in the very update in which a composer's card unfolds or folds, so
/// that the message list can move its rows with the card (`RowsFollowComposerCard`): the list
/// stands outside the composer and cannot read its state. One for the app: a beat that reaches
/// a list whose composer did not move changes nothing there.
final class ComposerFoldPulse: ObservableObject {
    static let shared = ComposerFoldPulse()

    @Published private(set) var beats = 0

    func beat() {
        beats &+= 1
    }
}

/// Poppin (2026-12-15): the rows of the message list move with the composer's card. The card
/// animates its fold itself (`MessageComposerView`), and the rows stand outside that: filmed on
/// iOS 27.2, they jumped the card's second row at the tap, ahead of the card. Only an
/// update that carries no animation of its own takes the card's curve: where the keyboard's
/// lift comes in the same update the rows keep the keyboard's, and ride it.
struct RowsFollowComposerCard: ViewModifier {
    @ObservedObject private var pulse = ComposerFoldPulse.shared

    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.transaction(value: pulse.beats) { transaction in
                if transaction.animation == nil, !transaction.disablesAnimations {
                    transaction.animation = ComposerExpansion.motion
                }
            }
        } else {
            content
        }
    }
}
