//
// Copyright © 2024 Stream.io Inc. All rights reserved.
//

import StreamChat
import SwiftUI

/// View used for displaying image attachments in a gallery.
///
/// Poppin (2026-11-21): the look of Messages' photo viewer. Black, the title on top ("Photo", "2 of 8")
/// with its menu, the grid button and Done, Share bottom left, the reactions in the middle, Reply
/// bottom right, all over the picture (2026-12-17), a pull down closes. The grid is the viewer's
/// second face (`GridPhotosView`), not a sheet on top of it. A GIF, a sticker and a video open in it too.
///
/// Poppin (2026-12-29, Jackie: "open and close smooth ... when open show just image and tap on image to
/// show top and bottom navbar"): opened from a chat's row it comes out of its tile and goes back into
/// it (`ViewerFlight`), and it opens with no bar on the picture. The picture follows a pull down.
///
/// Poppin (2026-12-29, his tick "Other viewers": "so it is uniform"): pictures that stand outside a
/// chat open in it too, by their addresses (`opensPictureViewer`): an event's photos, a flyer.
///
/// Poppin (2026-12-29, his tick "Venue photos too": "It moves to the chat's viewer and keeps its
/// cropped pages"): a place's photos keep the frame the place gave them (`crop`).
public struct GalleryView: View {

    /// The flight of the cover this viewer stands in. Nil outside a chat's rows: the viewer then
    /// paints its own black, opens with its bars and closes under the system's slide.
    @Environment(\.viewerFlight) private var flight

    @Injected(\.colors) private var colors
    @Injected(\.fonts) private var fonts
    @Injected(\.images) private var images

    var imageAttachments: [ChatMessageImageAttachment]
    /// Poppin (2026-12-11): one GIF or sticker opened big from its bubble. It has no image
    /// attachment of its own, so the viewer takes the address of its file.
    private var gif: URL?
    /// Poppin (2026-12-17): one video opened from its bubble, and the picture drawn of it there.
    private var video: ChatMessageVideoAttachment?
    private var poster: UIImage?
    /// Poppin (2026-12-29): pictures from outside a chat, by their addresses. No message stands behind
    /// them: no Reply, no reactions and nobody who sent them.
    private var pictures: [URL]?
    /// Poppin (2026-12-29): the frame of every page, this high for 1 wide, for pictures their place
    /// framed itself (a venue's 15 / 16, an organization's 1). Nil: each picture whole.
    private var crop: CGFloat?
    /// Poppin (2026-12-30): hears the page the viewer has gone to, counted in `pictures`
    /// (`opensPictureViewer`'s `onPage`). Nil: no screen follows the viewer.
    private var onPage: ((Int) -> Void)?
    /// Who sent it. Nil for pictures from outside a chat.
    var author: ChatUser?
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
    /// Poppin (2026-12-17): the message a reaction goes to. Nil where nobody can react to it: the
    /// group's media page, a View Once photo, a chat without reactions.
    var reactsTo: ChatMessage?
    /// Poppin (2026-12-19): who sent what is on screen and when (`posted(_:)`). The bottom bar says it in
    /// its middle, where a chat's viewer has the reactions.
    private var posted: GalleryPosted?
    @State private var selected: Int
    /// The pictures that stand on their page and have no file yet.
    @State private var drawn = [Int: ImageContainer]()
    /// What the title's menu and Share know of each page. Never one of a sealed photo or video.
    @State private var documents = [Int: GalleryDocument]()
    /// Where this viewer puts its files.
    @State private var folder = UUID().uuidString
    @State private var player: GalleryPlayer?
    @State private var reactionsShown = false
    /// The file the system's "Save to Files" page is open on.
    @State private var saving: SavedFile?
    /// A video is on its way to the phone for that page.
    @State private var isFetching = false
    @State private var fetchFailed = false
    @State private var gridShown: Bool
    /// The grid was opened from the chat ("8 Photos"): its back arrow closes the viewer.
    @State private var gridBackCloses: Bool
    /// The bars over the picture, once a tap has said so. Until then a viewer that flew out of its
    /// tile shows the picture alone, and every other one its bars.
    @State private var barsAsked: Bool?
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

    /// Poppin (2026-12-11): the viewer for one GIF or sticker.
    public init(
        gif: URL,
        author: ChatUser,
        isShown: Binding<Bool>,
        reactsTo: ChatMessage? = nil,
        onReply: (() -> Void)? = nil
    ) {
        self.init(
            imageAttachments: [],
            author: author,
            isShown: isShown,
            selected: 0,
            startsInGrid: false,
            isOneTimeView: false,
            reactsTo: reactsTo,
            onReply: onReply
        )
        self.gif = gif
    }

    /// Poppin (2026-12-17): the viewer for one video.
    public init(
        video: ChatMessageVideoAttachment,
        poster: UIImage? = nil,
        author: ChatUser,
        isShown: Binding<Bool>,
        isOneTimeView: Bool = false,
        isProtected: Bool = false,
        reactsTo: ChatMessage? = nil,
        onReply: (() -> Void)? = nil
    ) {
        self.init(
            imageAttachments: [],
            author: author,
            isShown: isShown,
            selected: 0,
            startsInGrid: false,
            isOneTimeView: isOneTimeView,
            isProtected: isProtected,
            reactsTo: reactsTo,
            onReply: onReply
        )
        self.video = video
        self.poster = poster
    }

    /// Poppin (2026-12-29): the viewer for pictures that stand outside a chat (`opensPictureViewer`).
    init(
        pictures: [URL],
        isShown: Binding<Bool>,
        selected: Int,
        crop: CGFloat? = nil,
        onPage: ((Int) -> Void)? = nil
    ) {
        self.init(
            imageAttachments: [],
            author: nil,
            isShown: isShown,
            selected: min(max(selected, 0), max(pictures.count - 1, 0)),
            startsInGrid: false,
            isOneTimeView: false,
            onReply: nil
        )
        self.pictures = pictures
        self.onPage = onPage
        // A frame has a height: anything else shows the pictures whole.
        if let crop, crop > 0 { self.crop = crop }
    }

    init(
        imageAttachments: [ChatMessageImageAttachment],
        author: ChatUser?,
        isShown: Binding<Bool>,
        selected: Int,
        startsInGrid: Bool,
        isOneTimeView: Bool,
        isProtected: Bool = false,
        reactsTo: ChatMessage? = nil,
        onReply: (() -> Void)?
    ) {
        self.imageAttachments = imageAttachments
        self.author = author
        _isShown = isShown
        self.isOneTimeView = isOneTimeView
        self.isProtected = isProtected
        self.reactsTo = reactsTo
        self.onReply = onReply
        _selected = State(initialValue: selected)
        _gridShown = State(initialValue: startsInGrid && !isOneTimeView)
        _gridBackCloses = State(initialValue: startsInGrid)
    }

    /// Poppin (2026-12-19): the same viewer, saying who sent what it is open on and when. The page of
    /// what a chat holds asks for it. A chat's own viewer does not: there the message is in sight.
    public func posted(_ posted: GalleryPosted?) -> GalleryView {
        var viewer = self
        viewer.posted = posted
        return viewer
    }

    private var barsShown: Bool { barsAsked ?? (flight == nil) }

    public var body: some View {
        ZStack {
            // With a flight the black is the cover's own layer, which fades (`ViewerStage`).
            if flight == nil {
                Color.black.ignoresSafeArea()
            }

            if gridShown {
                GridPhotosView(
                    pictures: sources,
                    ratio: { index in
                        // A picture from outside a chat brings no size: it fills a square.
                        imageAttachments.indices.contains(index) ? PhotoShape.ratio(of: imageAttachments[index]) : nil
                    },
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
        // Told from here and not from the pager below: a picture picked in the grid changes the
        // page while the pager is away.
        .onChange(of: selected) { onPage?($0) }
        .preferredColorScheme(.dark)
    }

    /// Poppin (2026-12-17, Jackie: "it should show full screen"): the picture has the whole screen and
    /// the bars lie over it. A tap on the picture takes the bars away and brings them back, so nothing
    /// covers a tall photo.
    private var viewer: some View {
        ZStack {
            // The pager is never moved or scaled as a whole (law 2026-11-20): a pull down and a flight
            // move the one page's own scroll view (`ZoomableScrollView`).
            TabView(selection: $selected) {
                ForEach(0..<sources.count, id: \.self) { index in
                    ZoomableScrollView(
                        onTap: { barsAsked = !barsShown },
                        ride: ViewerRide(
                            address: sources[index],
                            flight: flight,
                            isCurrent: index == selected,
                            crop: crop,
                            onPull: { barsAsked = false },
                            onPulledAway: { isShown = false }
                        )
                    ) {
                        page(index)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(flight == nil ? Color.black : Color.clear)
                    }
                    // The pager lays a page out inside the clock's and the home bar's room, whatever
                    // the pager itself ignores: each page says it for itself.
                    .ignoresSafeArea()
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()
            .background(flight == nil ? Color.black : Color.clear)

            if reactionsShown {
                // The picture steps back behind the row of reactions, and a tap beside the row closes it.
                Color.black.opacity(0.5)
                    .ignoresSafeArea()
                    .onTapGesture { reactionsShown = false }
                    .transition(.opacity)
            }

            GeometryReader { reader in
                VStack(spacing: 0) {
                    topBar
                        .padding(.top, max(topRoom, reader.safeAreaInsets.top))
                        .background(shade(from: .top))
                    Spacer(minLength: 0)
                    VStack(spacing: 0) {
                        if let player {
                            GalleryScrubber(video: player, tint: colors.tintColor)
                                // The row of reactions lies where it stands.
                                .opacity(reactionsShown ? 0 : 1)
                        }
                        bottomBar
                    }
                    .background(shade(from: .bottom))
                }
                .ignoresSafeArea(edges: .top)
                .onAppear { topRoom = max(topRoom, reader.safeAreaInsets.top) }
                .onChange(of: reader.safeAreaInsets.top) { topRoom = max(topRoom, $0) }
            }
            .opacity(barsShown ? 1 : 0)
            .allowsHitTesting(barsShown)
            .animation(.easeOut(duration: 0.2), value: barsShown)
            // They go as the picture starts back to its tile.
            .modifier(FadesAsViewerLeaves(flight: flight))
        }
        .animation(.easeOut(duration: 0.2), value: reactionsShown)
        .statusBar(hidden: !barsShown)
        .onChange(of: barsShown) { shown in GalleryClock.hide(!shown) }
        .onChange(of: selected) { writeFile(of: $0) }
        .onAppear(perform: open)
        .onDisappear {
            GalleryClock.hide(false)
            player?.pause()
        }
        .sheet(item: $saving) { GalleryFileSaver(file: $0.id).ignoresSafeArea() }
        .alert(isPresented: $fetchFailed) {
            Alert(
                title: Text("Couldn't get the video"),
                message: Text("Check your connection and try again."),
                dismissButton: .default(Text("OK"))
            )
        }
    }

    /// The video, or a picture that says what it was drawn from once it stands.
    @ViewBuilder
    private func page(_ index: Int) -> some View {
        if video != nil {
            if let player {
                GalleryVideo(video: player, poster: poster)
                    .onReceive(player.$bytes) { documents[0]?.detail = videoDetail(bytes: $0) }
            } else if let poster {
                // The first moment, before the player is made: what flies out of the tile is its picture.
                Image(uiImage: poster)
                    .resizable()
                    .scaledToFit()
            }
        } else {
            GalleryPicture(
                source: sources[index],
                standIn: ViewerAnchors.anchor(for: sources[index])?.picture,
                crop: crop
            ) { picture in
                guard !isSealed, documents[index] == nil else { return }
                drawn[index] = picture
                if index == selected { writeFile(of: index) }
            }
        }
    }

    private func open() {
        // A viewer that opens with no bars opens with no clock either.
        if !barsShown { GalleryClock.hide(true) }
        GalleryFile.sweep(keeping: folder)
        guard let video, player == nil else { return }
        let kept = ChatFileStore.shared.keptCopy(of: video.videoURL, named: videoName(video))
        if !isSealed {
            documents[0] = GalleryDocument(
                file: kept,
                address: video.videoURL,
                detail: videoDetail(bytes: 0),
                picture: poster,
                prints: false
            )
        }
        let player = GalleryPlayer(address: kept ?? video.videoURL)
        self.player = player
        player.start()
    }

    /// Puts the picture on screen into a file, for the title's menu, Share, Save to Files and Print.
    private func writeFile(of index: Int) {
        guard !isSealed, let picture = drawn.removeValue(forKey: index) else { return }
        let source = sources[index]
        GalleryFile.write(picture, of: source, named: gif == nil ? "Photo" : "GIF", in: folder) { file in
            guard let file else { return }
            let bytes = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            documents[index] = GalleryDocument(
                file: file,
                address: source,
                detail: detail(ChatFileLabel.kind(of: file.lastPathComponent, url: file), bytes: Int64(bytes)),
                picture: picture.image,
                prints: true
            )
        }
    }

    /// A picture has its file. A video plays off its address, so its file is fetched here, once.
    private func saveToFiles() {
        if let file = document?.file {
            saving = SavedFile(id: file)
            return
        }
        guard let video, !isFetching else { return }
        isFetching = true
        ChatFileStore.shared.localCopy(of: video.videoURL, named: videoName(video)) { result in
            isFetching = false
            switch result {
            case let .success(file):
                documents[0]?.file = file
                saving = SavedFile(id: file)
            case .failure:
                fetchFailed = true
            }
        }
    }

    private func putOnPaper() {
        guard let file = document?.file else { return }
        let job = UIPrintInfo(dictionary: nil)
        job.outputType = .photo
        job.jobName = title
        let printer = UIPrintInteractionController.shared
        printer.printInfo = job
        printer.printingItem = file
        printer.present(animated: true)
    }

    /// "MPEG-4 Movie" and "12.4 MB" under it, once the size is known.
    private func videoDetail(bytes: Int64) -> String {
        guard let video else { return "" }
        return detail(ChatFileLabel.kind(of: video.title ?? "", url: video.videoURL), bytes: bytes)
    }

    /// What the menu says over its rows: "JPEG Image", and "205 KB" under it.
    private func detail(_ kind: String, bytes: Int64) -> String {
        guard bytes > 0 else { return kind }
        return kind + "\n" + ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// The name of the video's copy on the phone, which its menu and the Files app show.
    private func videoName(_ video: ChatMessageVideoAttachment) -> String {
        let ext = ChatFileLabel.fileExtension(of: video.title, url: video.videoURL)
        return "Video." + (ext.isEmpty ? "mp4" : ext)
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
            GalleryTitle(title: title, document: document, onSave: saveToFiles, onPrint: putOnPaper)

            HStack(spacing: 20) {
                Spacer()

                if isFetching {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: .white))
                }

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
        ZStack {
            HStack {
                if !isSealed {
                    ShareButtonView(content: document?.shared ?? [], tint: colors.tintColor)
                        .frame(width: 44, height: 44)
                        .disabled(document == nil)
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
            .opacity(reactionsShown ? 0.4 : 1)

            if let reactsTo {
                GalleryReactButton(message: reactsTo, isOpen: $reactionsShown)
            } else if let posted {
                GalleryPostedLine(posted: posted)
                    // Clear of a 44 pt button and its gap at both ends: the words keep to the middle.
                    .padding(.horizontal, 44 + 8)
            }
        }
        .foregroundColor(colors.tintColor)
        .padding(.horizontal, 12)
        .frame(height: 52)
    }

    private var showsGridButton: Bool {
        !isOneTimeView && sources.count > 1
    }

    private var title: String {
        if sources.count > 1 { return "\(selected + 1) of \(sources.count)" }
        if video != nil { return "Video" }
        return gif == nil ? "Photo" : "GIF"
    }

    /// The page on screen. Nil while its picture loads, and for a sealed one: no menu, nothing to share.
    private var document: GalleryDocument? { documents[selected] }

    /// Shown once, or marked No Screenshots: it must not leave the viewer.
    private var isSealed: Bool { isOneTimeView || isProtected }

    private var sources: [URL] {
        if let video { return [video.videoURL] }
        if let gif { return [gif] }
        if let pictures { return pictures }
        return imageAttachments.map { attachment in
            attachment.imageURL
        }
    }
}

/// Poppin (2026-12-19, Jackie: "I want to know who posted it when etc and click again redirect to where it
/// was in the chat"): who sent what the viewer is open on and when, and what a tap on those words does. The
/// page of what a chat holds hands it in and goes to the message's place in the chat. The words are the
/// caller's: the app knows the names people go by and how it says a time.
public struct GalleryPosted {
    let name: String
    let time: String
    let onTap: () -> Void

    public init(by name: String, time: String, onTap: @escaping () -> Void) {
        self.name = name
        self.time = time
        self.onTap = onTap
    }
}

/// The middle of the bottom bar on the page of what a chat holds: the sender's name over the day and the
/// time, as Telegram's viewer says it. The arrow says the words lead somewhere.
private struct GalleryPostedLine: View {
    @Injected(\.fonts) private var fonts

    let posted: GalleryPosted

    var body: some View {
        Button(action: posted.onTap) {
            VStack(spacing: 1) {
                HStack(spacing: 4) {
                    Text(posted.name)
                        .font(fonts.subheadlineBold)
                        .lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .opacity(0.6)
                }
                Text(posted.time)
                    .font(fonts.footnote)
                    .opacity(0.7)
                    .lineLimit(1)
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("\(posted.name), \(posted.time)")
        .accessibilityHint("Shows the message in the chat")
        .accessibilityIdentifier("GalleryPostedLine")
    }
}

/// Poppin (2026-12-17): the phone's clock and battery bar, gone with the viewer's bars. The viewer asks
/// for itself, and an app with a window over every screen answers for that window here.
public enum GalleryClock {
    /// `true` while the bars are away.
    public static var hide: (Bool) -> Void = { _ in }
}

/// Poppin (2026-12-17): the reactions over a picture are the ones a held message gets, and those are
/// the app's. It hands them over here.
public enum GalleryReactions {
    /// The row. The second value is told the reaction a finger chose.
    public static var row: ((ChatMessage, @escaping (MessageReactionType) -> Void) -> AnyView)?
    /// A reaction as the emoji it stands for.
    public static var emoji: (MessageReactionType) -> String? = { _ in nil }
}

/// The button in the middle of the bottom bar, as in Messages. It opens the row of reactions over itself
/// and wears the reader's own reaction once there is one.
private struct GalleryReactButton: View {
    @StateObject private var viewModel: ReactionsOverlayViewModel
    @Binding var isOpen: Bool
    /// What was given last in here: of several reactions of one's own, the button wears that one.
    @State private var given: MessageReactionType?

    init(message: ChatMessage, isOpen: Binding<Bool>) {
        _viewModel = StateObject(wrappedValue: ReactionsOverlayViewModel(message: message))
        _isOpen = isOpen
    }

    var body: some View {
        Button {
            isOpen.toggle()
        } label: {
            Group {
                if let mine {
                    Text(mine).font(.system(size: 24))
                } else {
                    // Messages' sign: a plus in a bubble with its dot.
                    Image(systemName: "plus.circle")
                        .font(.system(size: 23, weight: .regular))
                        .overlay(Circle().frame(width: 5, height: 5).offset(x: 3, y: 2), alignment: .bottomTrailing)
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("React")
        .accessibilityIdentifier("GalleryReactButton")
        .overlay(
            Group {
                if isOpen, let row = GalleryReactions.row {
                    row(viewModel.message) { reaction in
                        isOpen = false
                        given = reaction
                        viewModel.reactionTapped(reaction)
                    }
                    .fixedSize()
                    .offset(y: -54)
                    .transition(.scale(scale: 0.7, anchor: .bottom).combined(with: .opacity))
                    .accessibilityIdentifier("GalleryReactionRow")
                }
            },
            alignment: .bottom
        )
    }

    private var mine: String? {
        let own = viewModel.message.currentUserReactions.map(\.type)
        let worn = own.first { $0 == given } ?? own.min { $0.rawValue < $1.rawValue }
        return worn.flatMap { GalleryReactions.emoji($0) }
    }
}

/// The file a system page is open on.
private struct SavedFile: Identifiable {
    let id: URL
}

/// Poppin (2026-12-17): a photo, a GIF or a sticker on its page of the viewer, drawn once: as large as
/// the page allows at its own shape, and with the pixels it was sent with, so a zoom stays sharp. Until
/// that day the page drew a copy no sharper than the screen inside a square as wide as the phone (a tall
/// photo stood 199 of 430 pt wide), and a second, nearly invisible one behind it.
private struct GalleryPicture: View {
    let source: URL
    /// Poppin (2026-12-29): the picture as its tile in the chat draws it. It stands, at the same place
    /// and in the same shape, until the sharp one is loaded: what flies out of the tile is a picture,
    /// never a spinner.
    var standIn: UIImage?
    /// Poppin (2026-12-29): the page's frame, this high for 1 wide (`GalleryView`'s `crop`). The
    /// picture fills it, and what the frame leaves out stays out at every zoom: the page is cut
    /// before it is zoomed. Nil: the picture whole.
    var crop: CGFloat?
    /// The loaded picture, for the file behind the title's menu and Share.
    let onLoaded: (ImageContainer) -> Void

    /// What a side may keep in pixels: a camera's 48 megapixel original would take 190 MB.
    private static let longestSide: CGFloat = 4096

    /// Poppin (2026-12-30, Jackie's tick "A GIF flies with its picture"): a GIF's first frame stands on
    /// its page from the first moment. The player shows nothing until the first frame's time is over,
    /// so the page went black for that long right as the GIF's own file was read: after the picture
    /// that flew out of the tile, or inside the flight when the file was at hand (filmed: 1 s of black
    /// with frames of 1 s). The player's own frames then take the first frame's place.
    private static func showFirstFrame(of container: ImageContainer, in view: ImageView) {
        #if (os(iOS) || os(tvOS)) && !targetEnvironment(macCatalyst)
        guard container.type == .gif, container.data != nil else { return }
        view.animatedImageView.image = container.image
        #endif
    }

    var body: some View {
        LazyImage(imageURL: source) { state in
            if let container = state.imageContainer {
                framed(
                    NukeImage(container, resizingMode: .aspectFit) { Self.showFirstFrame(of: container, in: $0) },
                    shape: container.image.size
                )
            } else if let standIn {
                framed(Image(uiImage: standIn).resizable(), shape: standIn.size)
            } else if state.error != nil {
                Image(systemName: "photo")
                    .font(.system(size: 34, weight: .light))
                    .foregroundColor(Color.white.opacity(0.4))
            } else {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: .white))
            }
        }
        .onSuccess { onLoaded($0.container) }
        .processors([
            ImageProcessors.Resize(
                size: CGSize(width: Self.longestSide, height: Self.longestSide),
                unit: .pixels,
                contentMode: .aspectFit
            )
        ])
        .priority(.high)
        // Poppin (2026-12-29): the sharp picture takes the stand-in's place in one frame. The loader
        // shows what it loaded inside an animation, and two pictures that fade through each other
        // over black read as one picture that dims: measured on the first build, a quarter darker
        // for 0.4 s right as the picture lands.
        .transaction { if standIn != nil { $0.animation = nil } }
    }

    /// A picture of `shape` on its page: whole, as large as the page allows, or filling the page's
    /// frame with its middle (`crop`). The frame is fitted into the page, as the flight reads it
    /// (`ViewerFlightPath.fitted`).
    @ViewBuilder
    private func framed<Picture: View>(_ picture: Picture, shape: CGSize) -> some View {
        if let crop {
            Color.clear
                .aspectRatio(1 / crop, contentMode: .fit)
                .overlay(picture.aspectRatio(shape, contentMode: .fill))
                .clipped()
        } else {
            picture.aspectRatio(shape, contentMode: .fit)
        }
    }
}

private struct PhotoViewerReplyKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

private struct PhotoViewerReactsKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Poppin: what Reply in the photo viewer does for the row above. Nil where a reply cannot start
    /// (inside the reply view, quotes off, a deleted message), so the button is not drawn there.
    var photoViewerReply: (() -> Void)? {
        get { self[PhotoViewerReplyKey.self] }
        set { self[PhotoViewerReplyKey.self] = newValue }
    }

    /// Poppin (2026-12-17): the photo viewer opened from the row above offers the reactions.
    var photoViewerReacts: Bool {
        get { self[PhotoViewerReactsKey.self] }
        set { self[PhotoViewerReactsKey.self] = newValue }
    }
}
