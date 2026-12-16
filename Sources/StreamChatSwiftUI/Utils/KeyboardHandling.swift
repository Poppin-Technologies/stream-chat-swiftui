//
// Copyright © 2024 Stream.io Inc. All rights reserved.
//

import Combine
import SwiftUI
import UIKit

/// Publisher to read keyboard changes.
public protocol KeyboardReadable {
    var keyboardWillChangePublisher: AnyPublisher<Bool, Never> { get }
    var keyboardDidChangePublisher: AnyPublisher<Bool, Never> { get }
    var keyboardHeight: AnyPublisher<CGFloat, Never> { get }
}

/// Default implementation.
extension KeyboardReadable {
    public var keyboardWillChangePublisher: AnyPublisher<Bool, Never> {
        Publishers.Merge(
            NotificationCenter.default
                .publisher(for: UIResponder.keyboardWillShowNotification)
                .map { _ in true },
            NotificationCenter.default
                .publisher(for: UIResponder.keyboardWillHideNotification)
                .map { _ in false }
        )
        .eraseToAnyPublisher()
    }

    public var keyboardDidChangePublisher: AnyPublisher<Bool, Never> {
        Publishers.Merge(
            NotificationCenter.default
                .publisher(for: UIResponder.keyboardDidShowNotification)
                .map { _ in true },
            NotificationCenter.default
                .publisher(for: UIResponder.keyboardDidHideNotification)
                .map { _ in false }
        )
        .eraseToAnyPublisher()
    }

    public var keyboardHeight: AnyPublisher<CGFloat, Never> {
        NotificationCenter
            .default
            .publisher(for: UIResponder.keyboardDidShowNotification)
            .map { notification in
                if let keyboardFrame: NSValue = notification
                    .userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue {
                    let keyboardRectangle = keyboardFrame.cgRectValue
                    let keyboardHeight = keyboardRectangle.height
                    return keyboardHeight
                } else {
                    return 0
                }
            }
            .eraseToAnyPublisher()
    }
}

/// View modifier for hiding the keyboard on tap.
public struct HideKeyboardOnTapGesture: ViewModifier {
    var shouldAdd: Bool
    var onTapped: (() -> Void)?

    public init(shouldAdd: Bool, onTapped: (() -> Void)? = nil) {
        self.shouldAdd = shouldAdd
        self.onTapped = onTapped
    }

    public func body(content: Content) -> some View {
        content
            .gesture(shouldAdd ? TapGesture().onEnded { _ in
                resignFirstResponder()
                if let onTapped = onTapped {
                    onTapped()
                }
            } : nil)
    }
}

/// Resigns first responder and hides the keyboard.
public func resignFirstResponder() {
    UIApplication.shared.sendAction(
        #selector(UIResponder.resignFirstResponder),
        to: nil,
        from: nil,
        for: nil
    )
}

public let getStreamFirstResponderNotification = "io.getstream.inputView.becomeFirstResponder"

func becomeFirstResponder() {
    NotificationCenter.default.post(
        name: NSNotification.Name(getStreamFirstResponderNotification),
        object: nil
    )
}

/// Poppin (2026-12-15): how often the message list was scrolled toward older messages while the
/// keyboard stood. The keyboard stays through a tap and through a first and a second scroll and
/// steps down at the third (Jackie: "when i scroll up it should close but after few scroll not
/// immediate"). A class, so the list's scroll reports redraw nothing.
final class KeyboardScrollAllowance {
    /// "A few scrolls": the keyboard steps down at this one.
    static let scrolls = 3
    /// A scroll is a new one after this long with no way toward older messages, or after a way back.
    private static let pause: TimeInterval = 0.4
    /// A scroll counts once it went this far: the last crawl of a flick is not one.
    private static let least: CGFloat = 45
    /// A scroll that runs on, flick upon flick with no pause, counts again with each of these.
    private static let run: CGFloat = 750

    private var counted = 0
    private var scroll: CGFloat = 0
    private var scrollWorth = 0
    private var lastStep: Date?

    /// `step` is how far the list went since its last report, under 0 toward older messages, and
    /// `offset` where it stands now: 0 at the newest message, under 0 toward older ones. True
    /// once the keyboard is to step down. Back at the newest message the count starts again, and
    /// the list's bounce there is no scroll.
    func wentFar(by step: CGFloat, at offset: CGFloat, now: Date = Date()) -> Bool {
        guard offset < -5 else {
            forget()
            return false
        }
        guard step < 0 else {
            lastStep = nil
            return false
        }
        let goesOn = lastStep.map { now.timeIntervalSince($0) < Self.pause } ?? false
        if !goesOn {
            scroll = 0
            scrollWorth = 0
        }
        lastStep = now
        scroll -= step
        let worth = scroll < Self.least ? 0 : 1 + Int((scroll - Self.least) / Self.run)
        if worth > scrollWorth {
            counted += worth - scrollWorth
            scrollWorth = worth
        }
        guard counted >= Self.scrolls else { return false }
        forget()
        return true
    }

    func forget() {
        counted = 0
        scroll = 0
        scrollWorth = 0
        lastStep = nil
    }
}
