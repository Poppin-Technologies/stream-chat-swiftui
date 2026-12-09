//
//  ChatHoldGesture.swift
//  StreamChatSwiftUI
//
//  Poppin (2026-12-09): the hold on a message that opens its menu, as a UIKit recognizer of
//  its own class. Jackie: "when i hold onto either my mesages or the person im chatting I
//  need to relase from the hold so the thing pop up, I want it so that i can keep hold and it
//  automatically pop up".
//
//  Why SwiftUI's `onLongPressGesture` could not: on a pushed screen the app's back swipe makes
//  every other recognizer wait for it (`InteractivePopGesture`, `shouldBeRequiredToFailBy`),
//  and a still finger does not fail a pan until it lifts. So the hold's timer rang at the
//  lift. All of SwiftUI's gestures ride recognizers that rule cannot tell apart; a recognizer
//  with a class of its own is named in the rule and goes without waiting, as the charts' hold
//  does (`ScrubHoldGestureRecognizer`, 2026-11-11).
//
//  ONE recognizer per list, on the list's scroll view. While it waits it takes no touch from
//  what is in a bubble (a link, a photo, a double tap, the swipe to reply), and a touch on a
//  bar that floats over the list never reaches it. A bubble marks its place with
//  `.chatHold { ... }`; where the finger rests is asked of those marks.
//

import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// The hold of a chat's message list. A class of its own: the app's back swipe names it in
/// its priority rule, so it goes without waiting for that pan. Once it has begun, UIKit's own
/// rule (one recognizer at a time) keeps the back swipe out of that touch: no rule lets
/// anything recognize beside it, and none may be added.
public final class ChatHoldGestureRecognizer: UILongPressGestureRecognizer {

    /// How long a finger rests on a bubble before its menu opens. Longer than a thumb rests
    /// before it scrolls the list.
    public static let holdDuration: TimeInterval = 0.3

    public init() {
        super.init(target: nil, action: nil)
        minimumPressDuration = Self.holdDuration
        delegate = self
        addTarget(self, action: #selector(held))
    }

    /// The touch whose hold is being timed, to end what else rides it once the hold begins.
    private weak var heldTouch: UITouch?

    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if heldTouch == nil {
            heldTouch = touches.first
        }
        super.touchesBegan(touches, with: event)
    }

    public override func reset() {
        super.reset()
        heldTouch = nil
    }

    @objc private func held() {
        guard state == .began, let list = view else { return }
        guard let mark = ChatHoldMarkView.mark(in: list, at: location(in: nil)) else { return }
        endOthers(on: list)
        mark.onHold?()
    }

    /// The rest of this touch is the menu's. The list does not scroll under it, and what SwiftUI
    /// was following in the bubble (the swipe to reply's drag) ends here. UIKit ends those by
    /// itself on iOS 17 and on iOS 26; on iOS 18 the drag went on beside the hold and slid the
    /// row under the open menu (lab app with real touches, iOS 18.3, 2026-12-09). A recognizer
    /// that someone has switched off stays off.
    private func endOthers(on list: UIView) {
        var others = heldTouch?.gestureRecognizers ?? []
        if let pan = (list as? UIScrollView)?.panGestureRecognizer, !others.contains(pan) {
            others.append(pan)
        }
        for other in others where other !== self && other.isEnabled {
            other.isEnabled = false
            other.isEnabled = true
        }
    }
}

extension ChatHoldGestureRecognizer: UIGestureRecognizerDelegate {

    /// Only a touch that comes down on a bubble: anywhere else the list keeps every touch.
    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let list = view else { return false }
        return ChatHoldMarkView.mark(in: list, at: touch.location(in: nil)) != nil
    }
}

/// A bubble's place in the list, for the list's hold. It draws nothing and takes no touch.
final class ChatHoldMarkView: UIView {

    var onHold: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The list's scroll view gets its one hold when the first mark stands in it.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, let scroller = enclosingScroller else { return }
        let has = (scroller.gestureRecognizers ?? []).contains { $0 is ChatHoldGestureRecognizer }
        if !has {
            scroller.addGestureRecognizer(ChatHoldGestureRecognizer())
        }
    }

    private var enclosingScroller: UIScrollView? {
        var next = superview
        while let view = next {
            if let scroller = view as? UIScrollView {
                return scroller
            }
            next = view.superview
        }
        return nil
    }

    private var area: CGFloat {
        bounds.width * bounds.height
    }

    /// The mark that holds a point of the window. Where two hold it (a reaction that sits on
    /// its bubble) it is the smaller one: the part, never the bubble under it. Of two equal
    /// ones it is the later drawn.
    static func mark(in root: UIView, at point: CGPoint) -> ChatHoldMarkView? {
        if root.isHidden {
            return nil
        }
        var best: ChatHoldMarkView?
        if let mark = root as? ChatHoldMarkView, mark.window != nil, mark.convert(mark.bounds, to: nil).contains(point) {
            best = mark
        }
        for child in root.subviews {
            if let found = mark(in: child, at: point), found.area <= (best?.area ?? .greatestFiniteMagnitude) {
                best = found
            }
        }
        return best
    }
}

private struct ChatHoldMark: UIViewRepresentable {

    let onHold: () -> Void

    func makeUIView(context: Context) -> ChatHoldMarkView {
        ChatHoldMarkView()
    }

    func updateUIView(_ uiView: ChatHoldMarkView, context: Context) {
        uiView.onHold = onHold
    }
}

public extension View {
    /// Marks this view as a part of the chat's list that answers a hold: a finger that rests
    /// on it runs `action` while it is still down (`ChatHoldGestureRecognizer`). In place of
    /// `onLongPressGesture`, which on a pushed screen runs only when the finger lifts.
    func chatHold(perform action: @escaping () -> Void) -> some View {
        background(ChatHoldMark(onHold: action))
    }
}
