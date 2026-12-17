//
// Copyright © 2024 Stream.io Inc. All rights reserved.
//

import StreamChat
import SwiftUI

/// View used for displaying image attachments in a gallery.
///
/// Poppin (2026-11-21): the look of Messages' photo viewer. Black, "2 of 8" on top with the grid
/// button and Done, Share bottom left, Reply bottom right, all over the picture (2026-12-17), a pull
/// down closes. The grid is the viewer's second face (`GridPhotosView`), not a sheet on top of it.
public struct GalleryView: View {

    @Environment(\.presentationMode) var presentationMode

    @Injected(\.colors) private var colors
    @Injected(\.fonts) private var fonts
    @Injected(\.images) private var images

    var imageAttachments: [ChatMessageImageAttachment]
    /// Poppin (2026-12-11): one GIF or sticker opened big from its bubble. It has no image
    /// attachment of its own, so the viewer takes the address of its file.
    private var gif: URL?
    var author: ChatUser
    @Binding var isShown: Bool
    /// The receiver's one view of a photo that disappears after viewing: no Share (it could be saved),
    /// no Reply (the message is gone when the viewer closes) and no grid. The sender's own photos keep
    /// all three: in a dm or a group every photo is on that lifecycle.
    var isOneTimeView: Bool
    /// Poppin (2026-11-21): a photo its sender marked No Screenshots. No Share: it could be saved.
    var isProtected: Bool
    /// Reply under a photo. The chat row sets it; nil on the group's media page, where there is no
    /// message to answer.
    var onReply: (() -> Void)?
    @State private var selected: Int
    @State private var loadedImages = [Int: UIImage]()
    @State private var gridShown: Bool
    /// The grid was opened from the chat ("8 Photos"): its back arrow closes the viewer.
    @State private var gridBackCloses: Bool
    /// The bars over the picture.
    @State private var barsShown = true
    /// The room over the top bar, as it was with the clock showing. On a phone with a home button the
    /// clock's bar is that room, and it does not come back with the clock while the viewer is up.
    @State private var topRoom: CGFloat = 0

    public init(
        imageAttachments: [ChatMessageImageAttachment],
        author: ChatUser,
        isShown: Binding<Bool>,
        selected: Int
    ) {
        self.init(
            imageAttachments: imageAttachments,
            author: author,
            isShown: isShown,
            selected: selected,
            startsInGrid: false,
            isOneTimeView: false,
            isProtected: false,
            onReply: nil
        )
    }

    /// Poppin (2026-12-11): the viewer for one GIF or sticker: no grid and no Reply.
    init(gif: URL, author: ChatUser, isShown: Binding<Bool>) {
        self.init(
            imageAttachments: [],
            author: author,
            isShown: isShown,
            selected: 0,
            startsInGrid: false,
            isOneTimeView: false,
            isProtected: false,
            onReply: nil
        )
        self.gif = gif
    }

    init(
        imageAttachments: [ChatMessageImageAttachment],
        author: ChatUser,
        isShown: Binding<Bool>,
        selected: Int,
        startsInGrid: Bool,
        isOneTimeView: Bool,
        isProtected: Bool = false,
        onReply: (() -> Void)?
    ) {
        self.imageAttachments = imageAttachments
        self.author = author
        _isShown = isShown
        self.isOneTimeView = isOneTimeView
        self.isProtected = isProtected
        self.onReply = onReply
        _selected = State(initialValue: selected)
        _gridShown = State(initialValue: startsInGrid && !isOneTimeView)
        _gridBackCloses = State(initialValue: startsInGrid)
    }

    public var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if gridShown {
                GridPhotosView(
                    imageAttachments: imageAttachments,
                    onBack: {
                        if gridBackCloses {
                            isShown = false
                        } else {
                            gridShown = false
                        }
                    },
                    onSelect: { index in
                        selected = index
                        gridBackCloses = false
                        gridShown = false
                    },
                    onReply: onReply
                )
                .transition(.opacity)
            } else {
                viewer
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: gridShown)
        .preferredColorScheme(.dark)
    }

    /// Poppin (2026-12-17, Jackie: "it should show full screen"): the picture has the whole screen and
    /// the bars lie over it. A tap on the picture takes the bars away and brings them back, so nothing
    /// covers a tall photo.
    private var viewer: some View {
        ZStack {
            // The pager is never moved or scaled as a whole (law 2026-11-20): the pull down is a
            // gesture only.
            TabView(selection: $selected) {
                ForEach(0..<sources.count, id: \.self) { index in
                    ZoomableScrollView {
                        barsShown.toggle()
                    } content: {
                        GalleryPicture(source: sources[index]) { loadedImages[index] = $0 }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color.black)
                    }
                    // The pager lays a page out inside the clock's and the home bar's room, whatever
                    // the pager itself ignores: each page says it for itself.
                    .ignoresSafeArea()
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()
            .background(Color.black)
            .gesture(
                DragGesture().onEnded { value in
                    if value.location.y - value.startLocation.y > 100 {
                        presentationMode.wrappedValue.dismiss()
                    }
                }
            )

            GeometryReader { reader in
                VStack(spacing: 0) {
                    topBar
                        .padding(.top, max(topRoom, reader.safeAreaInsets.top))
                        .background(shade(from: .top))
                    Spacer(minLength: 0)
                    bottomBar
                        .background(shade(from: .bottom))
                }
                .ignoresSafeArea(edges: .top)
                .onAppear { topRoom = max(topRoom, reader.safeAreaInsets.top) }
                .onChange(of: reader.safeAreaInsets.top) { topRoom = max(topRoom, $0) }
            }
            .opacity(barsShown ? 1 : 0)
            .allowsHitTesting(barsShown)
            .animation(.easeOut(duration: 0.2), value: barsShown)
        }
        .statusBar(hidden: !barsShown)
        .onChange(of: barsShown) { shown in GalleryClock.hide(!shown) }
        .onDisappear { GalleryClock.hide(false) }
    }

    /// Dark behind a bar, so its buttons read on a white picture too.
    private func shade(from edge: UnitPoint) -> some View {
        LinearGradient(
            colors: [Color.black.opacity(0.6), Color.black.opacity(0)],
            startPoint: edge,
            endPoint: edge == .top ? .bottom : .top
        )
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private var topBar: some View {
        ZStack {
            if sources.count > 1 {
                Text("\(selected + 1) of \(sources.count)")
                    .font(fonts.bodyBold)
                    .foregroundColor(.white)
                    .accessibilityIdentifier("GalleryCount")
            }

            HStack(spacing: 20) {
                Spacer()

                if showsGridButton {
                    Button {
                        gridBackCloses = false
                        gridShown = true
                    } label: {
                        Image(systemName: "square.grid.2x2")
                            .font(.system(size: 20, weight: .regular))
                            .frame(width: 32, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("GalleryGridButton")
                }

                Button {
                    isShown = false
                } label: {
                    Text("Done")
                        .font(fonts.bodyBold)
                        .frame(height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("GalleryDoneButton")
            }
            .foregroundColor(colors.tintColor)
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
    }

    private var bottomBar: some View {
        HStack {
            if !isOneTimeView, !isProtected {
                ShareButtonView(content: sharingContent, tint: colors.tintColor)
                    .frame(width: 44, height: 44)
            }

            Spacer()

            if !isOneTimeView, let onReply {
                Button(action: onReply) {
                    Image(systemName: "arrowshape.turn.up.left")
                        .font(.system(size: 21, weight: .regular))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("GalleryReplyButton")
            }
        }
        .foregroundColor(colors.tintColor)
        .padding(.horizontal, 12)
        .frame(height: 52)
    }

    private var showsGridButton: Bool {
        !isOneTimeView && sources.count > 1
    }

    private var sharingContent: [UIImage] {
        if let image = loadedImages[selected] {
            return [image]
        } else {
            return []
        }
    }

    private var sources: [URL] {
        if let gif { return [gif] }
        return imageAttachments.map { attachment in
            attachment.imageURL
        }
    }
}

/// Poppin (2026-12-17): the phone's clock and battery bar, gone with the viewer's bars. The viewer asks
/// for itself, and an app with a window over every screen answers for that window here.
public enum GalleryClock {
    /// `true` while the bars are away.
    public static var hide: (Bool) -> Void = { _ in }
}

/// Poppin (2026-12-17): a photo, a GIF or a sticker on its page of the viewer, drawn once: as large as
/// the page allows at its own shape, and with the pixels it was sent with, so a zoom stays sharp. Until
/// that day the page drew a copy no sharper than the screen inside a square as wide as the phone (a tall
/// photo stood 199 of 430 pt wide), and a second, nearly invisible one behind it.
private struct GalleryPicture: View {
    let source: URL
    /// The loaded picture, for Share.
    let onLoaded: (UIImage) -> Void

    /// What a side may keep in pixels: a camera's 48 megapixel original would take 190 MB.
    private static let longestSide: CGFloat = 4096

    var body: some View {
        LazyImage(imageURL: source) { state in
            if let container = state.imageContainer {
                NukeImage(container, resizingMode: .aspectFit)
                    .aspectRatio(container.image.size, contentMode: .fit)
            } else if state.error != nil {
                Image(systemName: "photo")
                    .font(.system(size: 34, weight: .light))
                    .foregroundColor(Color.white.opacity(0.4))
            } else {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: .white))
            }
        }
        .onSuccess { onLoaded($0.image) }
        .processors([
            ImageProcessors.Resize(
                size: CGSize(width: Self.longestSide, height: Self.longestSide),
                unit: .pixels,
                contentMode: .aspectFit
            )
        ])
        .priority(.high)
    }
}

private struct PhotoViewerReplyKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    /// Poppin: what Reply in the photo viewer does for the row above. Nil where a reply cannot start
    /// (inside the reply view, quotes off, a deleted message), so the button is not drawn there.
    var photoViewerReply: (() -> Void)? {
        get { self[PhotoViewerReplyKey.self] }
        set { self[PhotoViewerReplyKey.self] = newValue }
    }
}
