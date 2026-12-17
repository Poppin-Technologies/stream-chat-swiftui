//
// Poppin (2026-12-17): a video in the chat's viewer, edge to edge like a photo and under the same
// bars (Jackie: "when i click on image or video etc it should show full screen"). Before, it played
// in the system's player under a header with the sender's name and "Offline".
//

import AVFoundation
import Combine
import SwiftUI

/// The video on screen: what plays, and the clock its scrubber follows.
final class GalleryPlayer: ObservableObject {
    let player: AVPlayer
    @Published private(set) var isPlaying = false
    /// It wants to play and has nothing to show yet.
    @Published private(set) var isWaiting = false
    @Published private(set) var seconds: Double = 0
    @Published private(set) var length: Double = 0
    /// What the video weighs, for the title's menu. The message does not say, so it is read off the
    /// video's own table of frames, which the player loads anyway. 0 until then.
    @Published private(set) var bytes: Int64 = 0

    private var clock: Any?
    private var watches: Set<AnyCancellable> = []
    /// A finger is on the scrubber: it sets the time, the clock does not.
    private var isScrubbing = false
    private var playsAfterScrub = false
    /// Where the finger went while the last jump was under way. One jump at a time.
    private var nextJump: Double?
    private var isJumping = false

    init(address: URL) {
        player = AVPlayer(url: address)
        player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                self?.isPlaying = status != .paused
                self?.isWaiting = status == .waitingToPlayAtSpecifiedRate
            }
            .store(in: &watches)
        player.publisher(for: \.currentItem?.duration)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] duration in
                guard let duration, duration.isNumeric else { return }
                self?.length = duration.seconds
            }
            .store(in: &watches)
        clock = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 10),
            queue: .main
        ) { [weak self] time in
            guard let self, !self.isScrubbing, !self.isJumping else { return }
            self.seconds = time.seconds
        }
        if #available(iOS 16.0, *), let asset = player.currentItem?.asset {
            Task { @MainActor [weak self] in
                var sum: Int64 = 0
                for track in (try? await asset.load(.tracks)) ?? [] {
                    sum += (try? await track.load(.totalSampleDataLength)) ?? 0
                }
                self?.bytes = sum
            }
        }
    }

    deinit {
        if let clock { player.removeTimeObserver(clock) }
    }

    func start() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: [])
        player.play()
    }

    func pause() {
        player.pause()
    }

    func toggle() {
        if isPlaying {
            player.pause()
        } else {
            // Play at the end starts it over.
            if length > 0, seconds >= length - 0.15 { jump(to: 0) }
            player.play()
        }
    }

    /// The finger goes on the scrubber or comes off it.
    func scrubbing(_ began: Bool) {
        isScrubbing = began
        if began {
            playsAfterScrub = isPlaying
            player.pause()
        } else if playsAfterScrub {
            player.play()
        }
    }

    func jump(to second: Double) {
        seconds = second
        guard !isJumping else {
            nextJump = second
            return
        }
        isJumping = true
        player.seek(
            to: CMTime(seconds: second, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        ) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isJumping = false
                if let next = self.nextJump {
                    self.nextJump = nil
                    self.jump(to: next)
                }
            }
        }
    }
}

/// The video's picture, as large as the screen allows at its own shape. Its poster from the chat
/// stands there until the first frame.
struct GalleryVideo: View {
    @ObservedObject var video: GalleryPlayer
    let poster: UIImage?

    var body: some View {
        ZStack {
            if let poster, video.seconds == 0 {
                Image(uiImage: poster)
                    .resizable()
                    .scaledToFit()
            }
            GalleryVideoLayer(player: video.player)
            if video.isWaiting {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: .white))
            }
        }
        .accessibilityIdentifier("GalleryVideo")
    }
}

private struct GalleryVideoLayer: UIViewRepresentable {
    let player: AVPlayer

    final class LayerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
    }

    func makeUIView(context: Context) -> LayerView {
        let view = LayerView()
        view.isUserInteractionEnabled = false
        (view.layer as? AVPlayerLayer)?.videoGravity = .resizeAspect
        (view.layer as? AVPlayerLayer)?.player = player
        return view
    }

    func updateUIView(_ view: LayerView, context: Context) {}
}

private extension View {
    /// The played part in white, whatever tint the app stands in.
    @ViewBuilder
    func whiteTrack() -> some View {
        if #available(iOS 15.0, *) {
            tint(.white)
        } else {
            accentColor(.white)
        }
    }
}

/// Play, the time gone, the line a finger drags, the time left. It stands over the viewer's bottom bar.
struct GalleryScrubber: View {
    @ObservedObject var video: GalleryPlayer
    let tint: Color

    var body: some View {
        HStack(spacing: 10) {
            Button(action: video.toggle) {
                Image(systemName: video.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 20))
                    .foregroundColor(tint)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(video.isPlaying ? "Pause" : "Play")
            .accessibilityIdentifier("GalleryPlayButton")

            Text(Self.clock(video.seconds))
            Slider(
                value: Binding(get: { min(video.seconds, span) }, set: { video.jump(to: $0) }),
                in: 0...span,
                onEditingChanged: video.scrubbing
            )
            .whiteTrack()
            .accessibilityLabel("Position")
            .accessibilityIdentifier("GalleryScrubber")
            Text("-" + Self.clock(max(0, video.length - video.seconds)))
        }
        .font(.system(size: 13, weight: .medium).monospacedDigit())
        .foregroundColor(.white)
        .padding(.leading, 12)
        .padding(.trailing, 20)
        .frame(height: 44)
    }

    /// The length, and a line to draw before it is known.
    private var span: Double { max(video.length, 0.1) }

    /// "0:07", "12:40", "1:02:05".
    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let whole = Int(seconds.rounded(.down))
        let (hours, minutes, rest) = (whole / 3600, whole / 60 % 60, whole % 60)
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, rest)
            : String(format: "%d:%02d", minutes, rest)
    }
}
