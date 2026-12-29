//
// Poppin (2026-12-29): the pictures of a message the viewer just sent.
//

import ImageIO
import StreamChat
import UIKit

/// Poppin (2026-12-29): a photo's bubble stands in the chat the moment Send is tapped.
///
/// Jackie, 2026-12-28, of a film of Messages: "can you make sending a picture or message more
/// smooth like this". There the picture's bubble fades in at its full size at the tap, and no
/// frame shows a spinner, a grey box or a second picture. Poppin's bubble came only once the
/// file was uploaded (4.3 s on a simulator), as a grey box with a spinner while its tile
/// fetched the uploaded file.
///
/// The engine now puts the message into the chat first (`createNewMessage(photosStandAtOnce:)`),
/// and its photo has three addresses in turn: the picked file, the engine's waiting copy of it,
/// and after the server's answer the uploaded photo's address, on a row with a new identity.
/// This shelf holds ONE picture per picked file, made from the file before the send, and hands
/// it to a tile for any of those addresses (`ChatClient.originOfSentPhoto(at:)`), in the tile's
/// first frame. The tile never loads, so nothing is swapped.
///
/// In memory only, the newest few: a tile that finds none loads its file or address as before.
final class SentPictures {
    static let shared = SentPictures()

    @Injected(\.chatClient) private var chatClient

    /// A picture with what its file looked like when it was made (`stamp(of:)`).
    private final class Held {
        let picture: UIImage
        let stamp: String

        init(_ picture: UIImage, stamp: String) {
            self.picture = picture
            self.stamp = stamp
        }
    }

    private let held = NSCache<NSURL, Held>()
    private let lock = NSLock()
    /// The files whose picture is being made, with who waits for each.
    private var making: [URL: [() -> Void]] = [:]
    private let work = DispatchQueue(label: "com.poppin.chat.sent-pictures", qos: .userInitiated, attributes: .concurrent)

    private init() {
        held.countLimit = 24
        held.totalCostLimit = 96 * 1024 * 1024
    }

    /// The picture a tile at `address` draws at once, nil when the shelf has none for it.
    func picture(at address: URL) -> UIImage? {
        if let own = held.object(forKey: address as NSURL) {
            return own.picture
        }
        guard let origin = chatClient.originOfSentPhoto(at: address) else { return nil }
        return held.object(forKey: origin as NSURL)?.picture
    }

    /// A tile loaded a file of this phone itself (a send put back after a restart): its picture
    /// stands on when the server's message names the uploaded address.
    func hold(_ picture: UIImage, at file: URL) {
        guard file.isFileURL else { return }
        held.setObject(Held(picture, stamp: Self.stamp(of: file)), forKey: file as NSURL, cost: Self.cost(of: picture))
    }

    /// Makes the pictures of picked files off the main thread. `done` runs on the main thread
    /// once every one is on the shelf, or could not be made: that tile then loads its file itself.
    func make(for files: [URL], then done: @escaping () -> Void) {
        let all = DispatchGroup()
        for file in files {
            all.enter()
            make(file) { all.leave() }
        }
        all.notify(queue: .main, execute: done)
    }

    /// Starts on a picked file's picture ahead of the send, so the tap waits for nothing.
    func warm(_ file: URL) {
        make(file) {}
    }

    private func make(_ file: URL, then done: @escaping () -> Void) {
        // A picked photo's file is new at every pick, but one sent as it lies in the library
        // keeps its address: after an edit in Photos its picture is made again.
        let stamp = Self.stamp(of: file)
        guard held.object(forKey: file as NSURL)?.stamp != stamp else { return done() }
        lock.lock()
        if making[file] != nil {
            making[file]?.append(done)
            lock.unlock()
            return
        }
        making[file] = [done]
        lock.unlock()
        let side = Self.longSide
        work.async {
            if let picture = Self.picture(of: file, longSide: side) {
                self.held.setObject(Held(picture, stamp: stamp), forKey: file as NSURL, cost: Self.cost(of: picture))
            }
            self.lock.lock()
            let waiting = self.making.removeValue(forKey: file) ?? []
            self.lock.unlock()
            waiting.forEach { $0() }
        }
    }

    /// As many pixels as the phone is wide: a photo's tile is three quarters of that wide and at
    /// most a quarter taller than wide. A picture much longer than it is wide gets more
    /// (`picture(of:longSide:)`).
    private static var longSide: CGFloat {
        // The screen as the rest of this package asks for it: it is also built into the share sheet.
        let screen = UIScreen.main
        return max(640, min(screen.bounds.width, screen.bounds.height) * screen.scale)
    }

    /// The file's picture, upright, decoded here and not at its first draw. No longer than
    /// `longSide`, unless it is much longer than wide (a screenshot, a panorama): a tile is
    /// filled across its width, so such a picture keeps its short side as wide as a tile, up to
    /// the file's own size. It is never drawn larger than it was made, and no sharper one is
    /// loaded after it.
    static func picture(of file: URL, longSide: CGFloat) -> UIImage? {
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        guard let source = CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        var most = longSide
        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let wide = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
           let high = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
           min(wide, high) > 0 {
            most = longSide * CGFloat(max(1, 0.75 * max(wide, high) / min(wide, high)))
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: most
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    /// When the file was last written and how large it is: a file that changed has another.
    private static func stamp(of file: URL) -> String {
        let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        return "\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)-\(values?.fileSize ?? 0)"
    }

    private static func cost(of picture: UIImage) -> Int {
        guard let image = picture.cgImage else { return 0 }
        return image.bytesPerRow * image.height
    }
}
