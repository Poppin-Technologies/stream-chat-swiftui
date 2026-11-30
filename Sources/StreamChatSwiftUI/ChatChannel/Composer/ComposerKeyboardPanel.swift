//
// Poppin (2026-11-30): the message box as Apple Messages' Send Later uses it. A line of the
// app's own stands inside the box and says what the box shows, and a view of the app's own
// takes the keyboard's place. This file knows nothing of Send Later itself: the app does.
//

import SwiftUI
import UIKit

// MARK: - What the app's line says about the box

/// What a line of the app's own inside the message box
/// (`ViewFactory.makeComposerInputNoticeView`) says about the box while it stands there: the
/// hint of the empty field, and whether the outline is dashed.
public struct ComposerBoxNote: Equatable {

    public var hint: String
    public var dashedOutline: Bool

    public init(hint: String, dashedOutline: Bool) {
        self.hint = hint
        self.dashedOutline = dashedOutline
    }
}

struct ComposerBoxNoteKey: PreferenceKey {

    static let defaultValue: ComposerBoxNote? = nil

    static func reduce(value: inout ComposerBoxNote?, nextValue: () -> ComposerBoxNote?) {
        value = value ?? nextValue()
    }
}

public extension View {

    /// Said by the app's line inside the message box. Nil says nothing: the box is as it was.
    func composerBoxNote(_ note: ComposerBoxNote?) -> some View {
        preference(key: ComposerBoxNoteKey.self, value: note)
    }
}

/// Stands the app's line on top of everything the box holds, inside its background and its
/// outline and as wide as the box, and hands what the line says to the box.
struct ComposerInputNoticeSlot: ViewModifier {

    let notice: AnyView
    @Binding var note: ComposerBoxNote?

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            notice
            content
        }
        .onPreferenceChange(ComposerBoxNoteKey.self) { said in
            note = said
        }
    }
}

// MARK: - A view of the app's own in the keyboard's place

/// Puts a view of the app's own where the keys are, at the keyboard's own height, and brings
/// the keys back: Send Later's time wheel as Apple Messages shows it, with no sheet and nothing
/// over the chat. A composer's view model owns one (`MessageComposerViewModel.keyboardPanel`);
/// the field under it does the work (`InputTextView`).
///
/// The panel also leaves without being told: a tap in the field brings the keys back, and a
/// field that gives up the focus takes the panel with it (the next focus brings the keys).
public final class ComposerKeyboardPanel {

    /// True while the app's view stands in the keyboard's place.
    public private(set) var isShown = false

    /// The field this composer types in, set by the field's own view.
    weak var field: InputTextView?

    public init() {}

    /// Puts `view` in the keyboard's place and gives the field the focus. False when this
    /// composer has no field on screen that can take it.
    @discardableResult
    public func show(_ view: UIView) -> Bool {
        guard let field, field.showKeyboardPanel(view) else {
            return false
        }
        isShown = true
        return true
    }

    /// The keys come back. The field keeps the focus it has.
    public func hide() {
        guard isShown else { return }
        isShown = false
        field?.hideKeyboardPanel()
    }

    /// The field's word that the panel is gone.
    func fieldClosedPanel() {
        isShown = false
    }
}

private struct ComposerKeyboardPanelKey: EnvironmentKey {
    static let defaultValue: ComposerKeyboardPanel? = nil
}

extension EnvironmentValues {
    /// The panel object of the composer a field sits in (`ComposerTextInputView` ties the two).
    var composerKeyboardPanel: ComposerKeyboardPanel? {
        get { self[ComposerKeyboardPanelKey.self] }
        set { self[ComposerKeyboardPanelKey.self] = newValue }
    }
}

/// The keyboard's own backdrop with the app's view on it, as wide as the screen and in the
/// middle of the room above the home bar.
final class ComposerKeyboardPanelView: UIInputView {

    /// `height` is the keyboard's as it last stood, so the message box does not move when the
    /// two change places. Nil (no keyboard was shown yet): the system gives a view of flexible
    /// height its standard keyboard height.
    init(content: UIView, height: CGFloat?, style: UIUserInterfaceStyle) {
        super.init(
            frame: CGRect(x: 0, y: 0, width: UIScreen.main.bounds.width, height: height ?? 291),
            inputViewStyle: .keyboard
        )
        autoresizingMask = height == nil ? [.flexibleWidth, .flexibleHeight] : [.flexibleWidth]
        // The field's own light or dark: the keyboard's window does not always follow the app.
        overrideUserInterfaceStyle = style
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor),
            content.centerYAnchor.constraint(equalTo: safeAreaLayoutGuide.centerYAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        return nil
    }
}
