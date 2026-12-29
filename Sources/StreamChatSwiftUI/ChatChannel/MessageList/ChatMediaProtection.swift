//
// Poppin (2026-11-21): View Once and No Screenshots (backend contract §3.4 / §3.5).
//

import StreamChat
import SwiftUI

/// What the fork asks the app about a photo or a video in a chat. The app answers once, where it
/// sets the fork up (`initStreamUI`), so no chat screen and no view factory has to know.
public enum ChatMediaProtection {
    /// Whether this build offers the sender the two choices: the app's own switch. The server's
    /// feature is asked on top of it (`isOffered(by:)`).
    public static var appOffers: () -> Bool = { false }

    /// Wraps the full-screen viewer of a photo or a video marked No Screenshots, so that a
    /// screenshot, a recording and a screen share show nothing of it. The second value closes
    /// the viewer, for a cover that takes the touches. As it stands the viewer is shown as it
    /// is: the app supplies its screenshot shield.
    public static var cover: (AnyView, @escaping () -> Void) -> AnyView = { viewer, _ in viewer }

    /// The name a server gives the feature in `hello.features`.
    public static let serverFeature = "viewOnce"

    /// The choices are offered: the app's switch is on and the server takes them.
    public static func isOffered(by client: ChatClient) -> Bool {
        appOffers() && client.serverFeatures.contains(serverFeature)
    }

    /// How wide the app's two choice buttons stand beside the send arrow. The app draws them,
    /// so it says; the field's words keep clear of that much while the buttons show. The
    /// Invisible Ink button is a third of the same size and takes half of this again
    /// (`MessageComposerViewModel.choiceButtonsRoom`).
    public static var choiceButtonsWidth: CGFloat = 0

    /// Whether the line "Opened" this message became takes a hold (2026-12-29). An opened View
    /// Once photo or video is a deleted message, and a deleted message takes none. The app
    /// says yes where it still holds something for the line (the sender's own copy on this
    /// phone, for Save to Photos) and supplies that line's menu. As it stands no line does.
    public static var openedLineTakesHold: (ChatMessage) -> Bool = { _ in false }
}

public extension ChatMessage {
    /// Another person's photo or video that opens once and is gone (the vanishing lifecycle).
    var mediaOpensOnce: Bool { extraData["expiresAt"] != nil && !isSentByCurrentUser }

    /// Another person's photo or video marked No Screenshots: shown only in the covered viewer.
    var mediaIsCovered: Bool { blocksScreenshots && !isSentByCurrentUser }

    /// Either: a message list draws the "Tap to view" card in its place, never the picture.
    var mediaIsSealed: Bool { mediaOpensOnce || mediaIsCovered }

    /// A photo or video its sender hid in Invisible Ink (2026-11-22): a message list draws it
    /// blurred under dust until its reader taps it (`InkMediaGate`), its sender's own list
    /// too. A cover only, so the sealed card wins where a message carries both.
    var mediaIsUnderInk: Bool { hidesMediaUnderInk && !mediaIsSealed }

    /// The line "Opened" this message became takes a hold: the app holds something for it
    /// (`ChatMediaProtection.openedLineTakesHold`). Asked at the hold, never while a list draws.
    var openedLineTakesHold: Bool { openedMedia != nil && ChatMediaProtection.openedLineTakesHold(self) }
}

extension View {
    /// The viewer as it is, or inside the app's cover when the media it shows is covered.
    @ViewBuilder
    func mediaCover(_ covered: Bool, close: @escaping () -> Void) -> some View {
        if covered {
            ChatMediaProtection.cover(AnyView(self), close)
        } else {
            self
        }
    }
}

/// The sealed card of another person's View Once or No Screenshots photo, whole: the card, the
/// viewer it opens, and the report that a View Once photo was seen. For a row the fork does not
/// draw itself (the event chat's own rows in the app).
public struct SealedPhotoCard: View {
    @Injected(\.chatClient) private var chatClient

    let message: ChatMessage
    let width: CGFloat
    @State private var viewerShown = false

    public init(message: ChatMessage, width: CGFloat) {
        self.message = message
        self.width = width
    }

    public var body: some View {
        VanishingMediaCard(kind: .photo, width: width, opensOnce: message.mediaOpensOnce) {
            viewerShown = true
        }
        .fullScreenCover(isPresented: $viewerShown, onDismiss: {
            if message.mediaOpensOnce, let cid = message.cid {
                chatClient.reportMediaViewed(channelId: cid.id, messageId: message.id)
            }
        }) {
            GalleryView(
                imageAttachments: message.imageAttachments,
                author: message.author,
                isShown: $viewerShown,
                selected: 0,
                startsInGrid: false,
                isOneTimeView: message.mediaOpensOnce,
                isProtected: message.mediaIsCovered,
                onReply: nil
            )
            .mediaCover(message.mediaIsCovered) { viewerShown = false }
        }
    }
}

public extension View {
    /// Opens the viewer of another person's sealed photo or video from outside a message list: a
    /// chat list's row that says New Snap (2026-12-23). It is the viewer the sealed card opens,
    /// under the app's cover where the media is covered. Once it is gone a View Once picture is
    /// reported as seen, then `onClosed` runs.
    func opensSealedMedia(
        of message: ChatMessage?,
        when isAsked: Binding<Bool>,
        onClosed: @escaping () -> Void = {}
    ) -> some View {
        modifier(SealedMediaOpener(message: message, isAsked: isAsked, onClosed: onClosed))
    }
}

private struct SealedMediaOpener: ViewModifier {
    @Injected(\.chatClient) private var chatClient

    let message: ChatMessage?
    @Binding var isAsked: Bool
    let onClosed: () -> Void

    func body(content: Content) -> some View {
        content.opensViewer(when: $isAsked, onClosed: {
            if let message, message.mediaOpensOnce, let cid = message.cid {
                chatClient.reportMediaViewed(channelId: cid.id, messageId: message.id)
            }
            onClosed()
        }) { exit in
            if let message {
                viewer(of: message, exit: exit)
                    .mediaCover(message.mediaIsCovered) { exit.close() }
            } else {
                // Asked for with no message at hand: nothing to show, so it closes at once.
                Color.clear.onAppear { exit.close() }
            }
        }
    }

    @ViewBuilder
    private func viewer(of message: ChatMessage, exit: ViewerExit) -> some View {
        if let video = message.videoAttachments.first {
            GalleryView(
                video: video,
                author: message.author,
                isShown: exit.isShown,
                isOneTimeView: message.mediaOpensOnce,
                isProtected: message.mediaIsCovered
            )
        } else {
            GalleryView(
                imageAttachments: message.imageAttachments,
                author: message.author,
                isShown: exit.isShown,
                selected: 0,
                startsInGrid: false,
                isOneTimeView: message.mediaOpensOnce,
                isProtected: message.mediaIsCovered,
                onReply: nil
            )
        }
    }
}

/// One line over the field while a choice is on: what this send does with its photos and videos.
struct MediaChoiceLine: View {
    @Injected(\.colors) private var colors

    @ObservedObject var viewModel: MessageComposerViewModel

    init(viewModel: MessageComposerViewModel) {
        self.viewModel = viewModel
    }

    var body: some View {
        if let line {
            Text(line)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Color(colors.textLowEmphasis))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 16)
                .padding(.bottom, 2)
                .accessibilityIdentifier("MediaChoiceLine")
        }
    }

    private var line: String? {
        // Invisible Ink (2026-11-22) and the two seals put each other out, so one line says it.
        if viewModel.offersInvisibleInk, viewModel.invisibleInkChosen { return "Hidden until tapped" }
        guard viewModel.offersMediaChoices else { return nil }
        switch (viewModel.viewOnceChosen, viewModel.noScreenshotsChosen) {
        case (true, true): return "Opens once. No screenshots."
        case (true, false): return "Opens once. Screenshots allowed."
        case (false, true): return "Stays in the chat. No screenshots."
        case (false, false): return nil
        }
    }
}
