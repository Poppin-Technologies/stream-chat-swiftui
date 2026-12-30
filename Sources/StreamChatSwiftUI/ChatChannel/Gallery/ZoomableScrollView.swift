//
// Copyright © 2024 Stream.io Inc. All rights reserved.
//

import Combine
import SwiftUI

/// What a page of the viewer is told for its pull and its flight (Poppin, 2026-12-29).
struct ViewerRide {
    /// The file the page shows: its tile in the chat is found by it.
    var address: URL?
    /// Nil: the page stands on the viewer's own black, and a pull closes under the system's slide.
    var flight: ViewerFlight?
    /// The page is the one on screen.
    var isCurrent = true
    /// The page's picture fills a frame of its place's own, this high for 1 wide (`GalleryView`'s
    /// `crop`): the flight lays that frame over the tile. Nil: the picture stands whole on its page.
    var crop: CGFloat?
    /// A finger has started to pull the picture down.
    var onPull: () -> Void = {}
    /// The pull let go far enough and no flight takes the picture back: the viewer closes itself.
    var onPulledAway: () -> Void = {}
}

/// View used for displaying zoomable content.
///
/// Poppin (2026-12-29): a page of the chat's viewer. A pull down moves the picture under the finger,
/// and with a flight (`ViewerFlight`) the page comes out of its tile in the chat and goes back into it.
struct ZoomableScrollView<Content: View>: View {
    let content: Content
    /// One tap, once it is sure that no second one follows (that is the zoom).
    let onTap: () -> Void
    let ride: ViewerRide

    init(onTap: @escaping () -> Void = {}, ride: ViewerRide = ViewerRide(), @ViewBuilder content: () -> Content) {
        self.onTap = onTap
        self.ride = ride
        self.content = content()
    }

    @State var doubleTap = PassthroughSubject<Void, Never>()

    var body: some View {
        ZoomableScrollViewImpl(
            content: content,
            doubleTap: doubleTap.eraseToAnyPublisher(),
            ride: ride
        )
        .onTapGesture(count: 2) {
            doubleTap.send()
        }
        .onTapGesture(perform: onTap)
    }
}

private struct ZoomableScrollViewImpl<Content: View>: UIViewControllerRepresentable {
    let content: Content
    let doubleTap: AnyPublisher<Void, Never>
    let ride: ViewerRide

    func makeUIViewController(context: Context) -> ZoomableScrollViewController {
        ZoomableScrollViewController(coordinator: context.coordinator, doubleTap: doubleTap, ride: ride)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(hostingController: UIHostingController(rootView: content))
    }

    func updateUIViewController(_ viewController: ZoomableScrollViewController, context: Context) {
        viewController.update(content: content, doubleTap: doubleTap, ride: ride)
    }

    // MARK: - ZoomableScrollViewController

    class ZoomableScrollViewController: UIViewController, UIScrollViewDelegate, UIGestureRecognizerDelegate, ViewerPage {
        let coordinator: Coordinator
        let scrollView = UIScrollView()

        var doubleTapCancellable: Combine.Cancellable?
        var updateConstraintsCancellable: Combine.Cancellable?

        private var ride: ViewerRide
        private lazy var pull = UIPanGestureRecognizer(target: self, action: #selector(pulled(_:)))
        /// Where the finger took hold of the picture.
        private var hold = CGPoint.zero
        /// The page stands unseen until it starts on its way in.
        private var waitsToFlyIn = false
        /// The way in is asked for once.
        private var flyInIsAsked = false

        /// The page's own view: it says when it comes into a window.
        private final class Room: UIView {
            var onWindow: (() -> Void)?

            override func didMoveToWindow() {
                super.didMoveToWindow()
                if window != nil { onWindow?() }
            }
        }

        private var hostedView: UIView { coordinator.hostingController.view! }

        private var contentSizeConstraints: [NSLayoutConstraint] = [] {
            willSet { NSLayoutConstraint.deactivate(contentSizeConstraints) }
            didSet { NSLayoutConstraint.activate(contentSizeConstraints) }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }
        init(coordinator: Coordinator, doubleTap: AnyPublisher<Void, Never>, ride: ViewerRide) {
            self.coordinator = coordinator
            self.ride = ride
            super.init(nibName: nil, bundle: nil)
            // Poppin (2026-12-29): the scroll view is what a pull and a flight move, so it stands in a
            // view of the page's own. The page's view itself is SwiftUI's to place.
            let room = Room()
            room.backgroundColor = .clear
            room.addSubview(scrollView)
            room.onWindow = { [weak self] in self?.askToFlyIn() }
            view = room

            scrollView.delegate = self
            scrollView.maximumZoomScale = 10
            scrollView.minimumZoomScale = 1
            scrollView.bouncesZoom = true
            scrollView.showsHorizontalScrollIndicator = false
            scrollView.showsVerticalScrollIndicator = false
            scrollView.clipsToBounds = false
            // Poppin (2026-12-17): the page is the whole screen, under the clock and the home bar too.
            // Neither the scroll view nor the hosted page may step in from them.
            scrollView.contentInsetAdjustmentBehavior = .never
            if #available(iOS 16.4, *) {
                coordinator.hostingController.safeAreaRegions = []
            }

            let hostedView = coordinator.hostingController.view!
            hostedView.translatesAutoresizingMaskIntoConstraints = false
            // With a flight the black is the stage's (`ViewerBackdrop`): the chat shows around the picture
            // while it is on its way.
            hostedView.backgroundColor = ride.flight == nil ? .black : .clear
            scrollView.addSubview(hostedView)
            NSLayoutConstraint.activate([
                hostedView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
                hostedView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
                hostedView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
                hostedView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor)
            ])

            updateConstraintsCancellable = scrollView.publisher(for: \.bounds).map(\.size).removeDuplicates()
                .sink { [unowned self] _ in
                    view.setNeedsUpdateConstraints()
                }
            doubleTapCancellable = doubleTap.sink { [unowned self] in handleDoubleTap() }

            pull.delegate = self
            pull.maximumNumberOfTouches = 1
            scrollView.addGestureRecognizer(pull)

            if let flight = ride.flight, ride.isCurrent {
                flight.page = self
                if !flight.hasLanded {
                    waitsToFlyIn = true
                    scrollView.alpha = 0
                    // The net: a page nobody tells that it is on screen still comes into sight.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.flyIn() }
                }
            }
        }

        func update(content: Content, doubleTap: AnyPublisher<Void, Never>, ride: ViewerRide) {
            coordinator.hostingController.rootView = content
            view.setNeedsUpdateConstraints()
            doubleTapCancellable = doubleTap.sink { [unowned self] in handleDoubleTap() }
            self.ride = ride
            if ride.isCurrent { ride.flight?.page = self }
        }

        func handleDoubleTap() {
            scrollView.setZoomScale(
                scrollView.zoomScale > 1 ? scrollView.minimumZoomScale : 2,
                animated: true
            )
        }

        override func updateViewConstraints() {
            super.updateViewConstraints()
            let hostedContentSize = coordinator.hostingController.sizeThatFits(in: view.bounds.size)
            contentSizeConstraints = [
                hostedView.widthAnchor.constraint(equalToConstant: hostedContentSize.width),
                hostedView.heightAnchor.constraint(equalToConstant: hostedContentSize.height)
            ]
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            scrollView.zoom(to: hostedView.bounds, animated: false)
            // Through the same door, one turn later: started straight from here with the keyboard
            // on its way down, the picture faded in where it lands on iOS 18.3, with no flight out
            // of its tile. On iOS 26.4 the door costs one frame at most (both filmed 2026-12-29).
            askToFlyIn()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()

            // The scroll view fills the page. Its size and its middle are written, never its frame: a
            // pull or a flight may be moving it.
            if scrollView.bounds.size != view.bounds.size {
                scrollView.bounds = CGRect(origin: scrollView.bounds.origin, size: view.bounds.size)
            }
            scrollView.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
            askToFlyIn()

            let hostedContentSize = coordinator.hostingController.sizeThatFits(in: view.bounds.size)
            // A page that has no room yet has no scale either.
            guard hostedContentSize.width > 0, hostedContentSize.height > 0 else { return }
            scrollView.minimumZoomScale = min(
                scrollView.bounds.width / hostedContentSize.width,
                scrollView.bounds.height / hostedContentSize.height
            )
        }

        override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
            coordinator.animate(alongsideTransition: { _ in
                self.scrollView.zoom(to: self.hostedView.bounds, animated: false)
            })
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            hostedView
        }

        // MARK: - The flight (Poppin, 2026-12-29)

        /// The way in starts once the page stands in its window with a size, never only with
        /// `viewDidAppear`: iOS 18.3 tells a page of the pager late that it appeared, and the picture
        /// stood unseen on the black for 0.6 s (filmed on an iOS 18.3 simulator; iOS 26 tells it at
        /// once). It starts one turn later, outside a pass that SwiftUI may run with animations off.
        private func askToFlyIn() {
            guard waitsToFlyIn, !flyInIsAsked, view.window != nil,
                  view.bounds.width > 0, view.bounds.height > 0 else { return }
            flyInIsAsked = true
            DispatchQueue.main.async { [weak self] in self?.flyIn() }
        }

        /// Out of its tile in the chat, or out of nothing where no tile is on screen.
        private func flyIn() {
            guard waitsToFlyIn else { return }
            waitsToFlyIn = false
            ride.flight?.landed()
            if !UIAccessibility.isReduceMotionEnabled {
                let tapped = ride.address.flatMap { ride.flight?.placesAtOpen[$0] }
                scrollView.transform = seat(over: ViewerAnchors.anchor(for: ride.address), at: tapped)
                    ?? CGAffineTransform(scaleX: 0.94, y: 0.94)
            }
            UIView.animate(withDuration: 0.12, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                self.scrollView.alpha = 1
            }
            UIView.animate(
                withDuration: ViewerFlight.seconds,
                delay: 0,
                usingSpringWithDamping: 0.9,
                initialSpringVelocity: 0,
                options: [.allowUserInteraction]
            ) {
                self.scrollView.transform = .identity
            }
        }

        func flyOut(then done: @escaping () -> Void) {
            pull.isEnabled = false
            let calm = UIAccessibility.isReduceMotionEnabled
            let end = calm ? nil : seat(over: ViewerAnchors.anchor(for: ride.address))
            UIView.animate(
                withDuration: ViewerFlight.seconds,
                delay: 0,
                usingSpringWithDamping: 0.9,
                initialSpringVelocity: 0,
                options: [.beginFromCurrentState]
            ) {
                if let end {
                    self.scrollView.transform = end
                } else if !calm {
                    // No tile to go back to: it shrinks away where it was let go.
                    self.scrollView.transform = self.scrollView.transform.scaledBy(x: 0.8, y: 0.8)
                }
            } completion: { _ in
                // Reduce Motion moves nothing, and an animation that changes nothing ends at once:
                // it took the viewer away in one frame (filmed 2026-12-29). There the fade below
                // says when the picture is gone.
                if !calm { done() }
            }
            // Into its tile the picture fades over the last part of the way: the tile shows the same
            // picture, cut to its own shape. With Reduce Motion it fades where it stands, as long as
            // the black behind it takes to go.
            UIView.animate(
                withDuration: calm ? ViewerFlight.seconds * 0.8 : 0.14,
                delay: end == nil ? 0 : ViewerFlight.seconds * 0.4,
                options: [.curveEaseIn, .beginFromCurrentState]
            ) {
                self.scrollView.alpha = 0
            } completion: { _ in
                if calm { done() }
            }
        }

        /// What lays the picture, as the page shows it now, over its tile in the chat. Nil when the
        /// tile is not on screen.
        private func seat(over tile: ViewerAnchorView?, at knownPlace: CGRect? = nil) -> CGAffineTransform? {
            guard let tile, let place = knownPlace ?? tile.place, view.bounds.width > 0, view.bounds.height > 0 else {
                return nil
            }
            let target = view.window == nil ? place : view.convert(place, from: nil)
            // Where the picture stands on the page with the scroll view at rest: fitted into the
            // page, then zoomed and scrolled. A page with a frame of its own shows that frame,
            // whatever the picture's shape.
            let shape = ride.crop.map { CGSize(width: 1, height: $0) } ?? tile.pictureShape
            let shown: CGRect
            if hostedView.bounds.width > 0, hostedView.bounds.height > 0 {
                let fitted = ViewerFlightPath.fitted(shape, in: hostedView.bounds)
                shown = hostedView.convert(fitted, to: scrollView).offsetBy(
                    dx: scrollView.center.x - scrollView.bounds.midX,
                    dy: scrollView.center.y - scrollView.bounds.midY
                )
            } else {
                shown = ViewerFlightPath.fitted(shape, in: view.bounds)
            }
            return ViewerFlightPath.move(from: shown, onto: target, about: scrollView.center)
        }

        // MARK: - The pull down (Poppin, 2026-12-29)

        @objc private func pulled(_ pan: UIPanGestureRecognizer) {
            let move = pan.translation(in: view)
            switch pan.state {
            case .began:
                scrollView.layer.removeAllAnimations()
                let finger = pan.location(in: view)
                hold = CGPoint(x: finger.x - move.x, y: finger.y - move.y)
                ride.onPull()
            case .changed:
                let down = max(move.y, 0)
                let part = min(down / max(view.bounds.height * 0.5, 1), 1)
                // A pull up gives a little and no more.
                let shift = CGPoint(x: move.x, y: move.y >= 0 ? move.y : move.y / 4)
                scrollView.transform = ViewerFlightPath.pulled(
                    by: shift,
                    scale: 1 - 0.45 * part,
                    heldAt: hold,
                    about: scrollView.center
                )
                ride.flight?.pull(min(down / 240, 1))
            case .ended, .cancelled, .failed:
                let speed = pan.velocity(in: view)
                let goes = pan.state == .ended && speed.y > -150 && (move.y > 90 || speed.y > 900)
                guard goes else {
                    UIView.animate(
                        withDuration: 0.3,
                        delay: 0,
                        usingSpringWithDamping: 0.85,
                        initialSpringVelocity: 0,
                        options: [.allowUserInteraction, .beginFromCurrentState]
                    ) {
                        self.scrollView.transform = .identity
                    }
                    ride.flight?.stay()
                    return
                }
                if let flight = ride.flight {
                    flight.leave()
                } else {
                    ride.onPulledAway()
                    // The cover takes the page away. Where nothing does, the picture is not left
                    // where the finger let go.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                        guard let self, self.view.window != nil else { return }
                        UIView.animate(withDuration: 0.2) { self.scrollView.transform = .identity }
                    }
                }
            default:
                break
            }
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard recognizer === pull else { return true }
            // Only a picture at rest is pulled: zoomed in, a finger moves about it.
            guard scrollView.zoomScale <= scrollView.minimumZoomScale + 0.01 else { return false }
            // Nor a picture on its way in or back: it is not drawn where a grab would find it.
            guard scrollView.layer.animationKeys()?.contains(where: { $0.hasPrefix("transform") }) != true else {
                return false
            }
            let speed = pull.velocity(in: view)
            return speed.y > 0 && speed.y > abs(speed.x)
        }

        func gestureRecognizer(
            _ recognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            // At rest the page's own scroll has nowhere to go: it may run beside the pull.
            recognizer === pull && other === scrollView.panGestureRecognizer
        }

        func gestureRecognizer(
            _ recognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy other: UIGestureRecognizer
        ) -> Bool {
            // The pager's swipe to the next picture waits to hear that this is no pull down.
            guard recognizer === pull, other is UIPanGestureRecognizer,
                  let pager = other.view as? UIScrollView else { return false }
            return pager !== scrollView && scrollView.isDescendant(of: pager)
        }
    }

    // MARK: - Coordinator

    class Coordinator: NSObject, UIScrollViewDelegate {
        var hostingController: UIHostingController<Content>

        init(hostingController: UIHostingController<Content>) {
            self.hostingController = hostingController
        }
    }
}
