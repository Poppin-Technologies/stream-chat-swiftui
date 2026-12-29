//
// Poppin (2026-12-09): hold the send arrow and slide to size the message.
//

import StreamChat
import SwiftUI
import UIKit

/// A message sent at a size (contract §3.4 "Text size", 2026-12-09). A finger that rests on
/// the send arrow and slides up makes the draft's words bigger, up to seven times, and lifting
/// it sends them at that size. Jackie: "when i hold the send button i have option to swipe up
/// and down to adjust the size of my messages like font size".
///
/// The size rides beside a message's text as one percent (`ChatTextSize`, in the chat engine).
/// This file is the composer's half: the field that shows the words growing, and what the view
/// model keeps of a hold. How a finger's travel becomes a size, and how big a bubble draws on
/// its reader's screen, are the app's.
public extension ChatTextSize {
    /// The slide is offered: the server takes a size. A server from before it refuses a style
    /// it does not know, so the message would not go out at all.
    static func isOffered(by client: ChatClient) -> Bool {
        client.serverFeatures.contains(ChatClient.textSizeFeature)
    }
}

/// Where a hold on the send arrow stands.
public enum ComposerTextSizing: Equatable {
    /// The finger rests on the arrow and has not slid.
    case held
    /// The finger has slid: lifting it sends the words at the size they show.
    case sliding
}

/// What the message field and the composer's view model share about the size of the draft's
/// words. The field shows it, and this keeps it where a send can read it. A plain reference on
/// purpose, never observed: a slide changes the size sixty times a second, and each change goes
/// straight to the field's text. Only the field's height goes through SwiftUI.
public final class ComposerTextSizeBridge {
    /// The size the field shows its words at, in percent. Normal unless a slide set another.
    public private(set) var percent = ChatTextSize.normalPercent

    /// The size the send that is on its way carries. Set for the length of that one call.
    var pending: Int?

    /// A finger holds the send arrow.
    private var held = false

    private weak var field: InputTextView?
    /// Tells the field's SwiftUI side that its words stand at another height.
    private var heightChanged: ((InputTextView) -> Void)?

    /// How tall the field may stand while its words are sized.
    private var heightLimit: CGFloat?
    /// The smallest size found not to fit the field, and the field's width it was found at.
    private var tooBig: (percent: Int, width: CGFloat)?

    /// What stays in sight over the field at its tallest: the chat's top bar, and the line
    /// that says what the finger does.
    private static let keptAbove: CGFloat = 76
    /// The most of the window the field takes.
    private static let mostOfWindow: CGFloat = 0.42

    public init() {}

    func attach(_ field: InputTextView, heightChanged: @escaping (InputTextView) -> Void) {
        self.field = field
        self.heightChanged = heightChanged
    }

    /// The tallest the field stands while its words are bigger than normal. Nil at the normal
    /// size: the composer's own limit holds.
    var fieldMaxHeight: CGFloat? {
        percent > ChatTextSize.normalPercent ? heightLimit : nil
    }

    /// A finger came to rest on the send arrow. The field grows up from where it stands.
    func begin() {
        held = true
        tooBig = nil
        heightLimit = nil
        guard let field, let window = field.window else { return }
        let bottom = field.convert(field.bounds, to: nil).maxY
        let room = bottom - window.safeAreaInsets.top - Self.keptAbove
        heightLimit = max(TextSizeConstants.maximumHeight, min(window.bounds.height * Self.mostOfWindow, room))
    }

    /// Shows the words at `wanted` percent, or at the biggest size under it that the field has
    /// room for. Answers the size shown.
    @discardableResult
    func show(_ wanted: Int) -> Int {
        let asked = min(max(wanted, ChatTextSize.normalPercent), ChatTextSize.maxPercent)
        guard let field, asked != percent else { return percent }
        var shown = asked
        if asked > percent {
            if let tooBig, tooBig.width == field.bounds.width, asked >= tooBig.percent {
                shown = tooBig.percent - 1
            }
            guard shown > percent else { return percent }
            paint(field, at: shown)
            if !fits(field) {
                // The biggest size that fits, between the one the words stand at and this one.
                var fitting = percent
                var over = shown
                while over - fitting > 1 {
                    let middle = (fitting + over) / 2
                    paint(field, at: middle)
                    if fits(field) {
                        fitting = middle
                    } else {
                        over = middle
                    }
                }
                tooBig = (over, field.bounds.width)
                shown = fitting
                paint(field, at: shown)
            }
        } else {
            paint(field, at: shown)
        }
        guard shown != percent else { return percent }
        percent = shown
        field.contentOffset = .zero
        heightChanged?(field)
        return shown
    }

    /// The finger left the send arrow. A sized draft that is on its way out keeps its size
    /// until the field takes its next words (`fieldTakesText`); any other is normal at once.
    func end(keepingSize: Bool) {
        held = false
        if !keepingSize {
            showNormal()
        }
    }

    /// The words stand at the normal size again.
    func showNormal() {
        guard let field else {
            percent = ChatTextSize.normalPercent
            return
        }
        guard percent != ChatTextSize.normalPercent || field.textScale != 1 else { return }
        paint(field, at: ChatTextSize.normalPercent)
        field.typingAttributes = field.plainTextAttributes
        percent = ChatTextSize.normalPercent
        heightChanged?(field)
        // The + comes back over the next moments and the field gives its room back: words
        // that wrap anew there are measured once more.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self, weak field] in
            guard let self, let field, !self.held else { return }
            self.heightChanged?(field)
        }
    }

    /// The view model is about to put words in the field (a sized draft went out, or came
    /// back from a send that failed). They stand at the normal size, and so does what is typed
    /// after them: the words in the field are made normal first, so nothing of their size
    /// hangs on to the next ones.
    func fieldTakesText(_ field: InputTextView) {
        guard !held, field.textScale != 1 else { return }
        paint(field, at: ChatTextSize.normalPercent)
        field.typingAttributes = field.plainTextAttributes
        percent = ChatTextSize.normalPercent
    }

    /// The size the send in hand carries, taken once.
    func takePending() -> Int? {
        defer { pending = nil }
        return pending
    }

    private func paint(_ field: InputTextView, at percent: Int) {
        field.textScale = CGFloat(percent) / CGFloat(ChatTextSize.normalPercent)
        field.paintTextStyles()
    }

    private func fits(_ field: InputTextView) -> Bool {
        guard let heightLimit else { return true }
        return field.sizeThatFits(field.bounds.size).height <= heightLimit
    }
}

private struct ComposerTextSizeKey: EnvironmentKey {
    static let defaultValue: ComposerTextSizeBridge? = nil
}

extension EnvironmentValues {
    /// The size of the draft's words, shared by the composer's view model and its field. Nil
    /// where a field stands alone: its words keep the normal size.
    var composerTextSize: ComposerTextSizeBridge? {
        get { self[ComposerTextSizeKey.self] }
        set { self[ComposerTextSizeKey.self] = newValue }
    }
}

// MARK: - The view model

public extension MessageComposerViewModel {
    /// Holding the send arrow can size this chat's messages: its server takes a size.
    var offersTextSize: Bool {
        ChatTextSize.isOffered(by: InjectedValues[\.chatClient])
    }

    /// A finger came to rest on the send arrow.
    func beginTextSizing() {
        guard textSizing == nil else { return }
        textSize.begin()
        ComposerTextSizeMotion.run { textSizing = .held }
    }

    /// The held finger slid: the field shows its words at `percent`, or at the biggest size
    /// under it that it has room for. Answers the size shown.
    @discardableResult
    func slideTextSize(to percent: Int) -> Int {
        guard textSizing != nil else { return textSize.percent }
        if textSizing == .held {
            withAnimation(.easeOut(duration: 0.15)) { textSizing = .sliding }
        }
        return textSize.show(percent)
    }

    /// The finger left the send arrow. With `send` it lifted after a slide: `send` runs as a
    /// tap on the arrow does, and the message it sends carries the size the words show.
    /// Without it nothing goes out, and words that were sized are normal again.
    func endTextSizing(sending send: (() -> Void)? = nil) {
        guard textSizing != nil else { return }
        textSize.end(keepingSize: send != nil)
        ComposerTextSizeMotion.run { textSizing = nil }
        guard let send else { return }
        textSize.pending = ChatTextSize.carried(textSize.percent)
        send()
        // A send that took no draft leaves no size behind for a later message, and the draft
        // it left in the field is normal again.
        textSize.pending = nil
        // Poppin (2026-12-29): photos that are leaving keep their words in the field for a
        // moment (`sendMessage`): that draft was taken, and stays as it was sized.
        if !text.isEmpty, !photosLeaving {
            textSize.showNormal()
        }
    }
}

/// How the composer moves when a hold on the send arrow begins and ends: its own spring, so
/// the + leaving, the field taking its room and the line coming read as one move. With Reduce
/// Motion, a short fade.
enum ComposerTextSizeMotion {
    static func run(_ change: () -> Void) {
        let motion: Animation = UIAccessibility.isReduceMotionEnabled
            ? .easeOut(duration: 0.2)
            : .spring(response: 0.3, dampingFraction: 1.2)
        withAnimation(motion, change)
    }
}

// MARK: - The line over the field

/// One line over the field while a finger holds the send arrow: what that finger does next.
struct ComposerTextSizeLine: View {
    @Injected(\.colors) private var colors

    @ObservedObject var viewModel: MessageComposerViewModel

    init(viewModel: MessageComposerViewModel) {
        self.viewModel = viewModel
    }

    var body: some View {
        if let sizing = viewModel.textSizing {
            // Both lines stand in one place, so the words change without a jump.
            ZStack {
                Text("Slide to size")
                    .opacity(sizing == .held ? 1 : 0)
                Text("Release to send")
                    .opacity(sizing == .sliding ? 1 : 0)
            }
            .font(Font.caption.weight(.semibold))
            .foregroundColor(Color(colors.textLowEmphasis))
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.bottom, 2)
            .transition(.opacity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(sizing == .held ? "Slide to size" : "Release to send")
            .accessibilityIdentifier("ComposerTextSizeLine")
        }
    }
}

// MARK: - A message of large emoji

extension ChatMessage {
    /// The font of a message drawn as large emoji. One sent at a size stands at that size
    /// where it is bigger than the large emoji are: normal is the smallest.
    func jumbomojiFont(_ normal: Font) -> Font {
        guard let percent = textSizePercent else { return normal }
        let slid = UIFont.preferredFont(forTextStyle: .body).pointSize * CGFloat(percent) / CGFloat(ChatTextSize.normalPercent)
        // 50: the size of `Fonts.emoji`.
        return slid > 50 ? Font.system(size: slid) : normal
    }
}
