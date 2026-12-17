//
// Poppin (2026-12-17): the file of a picture in the chat's viewer, as it was sent. The title's menu
// reads the kind and the size off it, and Share, Save to Files and Print hand it over.
//

import ImageIO
import UIKit
import UniformTypeIdentifiers

enum GalleryFile {
    private static let home = FileManager.default.temporaryDirectory
        .appendingPathComponent("poppin-gallery", isDirectory: true)

    /// Writes it away from the main thread. Nothing is loaded for it: the bytes are the ones the
    /// picture was drawn from, kept by its loader. `completion` runs on the main thread.
    static func write(
        _ picture: ImageContainer,
        of source: URL,
        named name: String,
        in folder: String,
        completion: @escaping (URL?) -> Void
    ) {
        let request = InjectedValues[\.utils].imageCDN.urlRequest(forImage: source)
        DispatchQueue.global(qos: .userInitiated).async {
            let sent = picture.data ?? DataLoader.sharedUrlCache.cachedResponse(for: request)?.data
            let bytes = sent ?? picture.image.jpegData(compressionQuality: 0.95)
            let file = bytes.flatMap { put($0, named: name, in: folder) }
            DispatchQueue.main.async { completion(file) }
        }
    }

    /// Takes away the files of viewers closed before. This one's own stay until the next viewer opens:
    /// a share or a print may still read them.
    static func sweep(keeping folder: String) {
        DispatchQueue.global(qos: .utility).async {
            let folders = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []
            for closed in folders where closed != folder {
                try? FileManager.default.removeItem(at: home.appendingPathComponent(closed))
            }
        }
    }

    private static func put(_ bytes: Data, named name: String, in folder: String) -> URL? {
        let kind = CGImageSourceCreateWithData(bytes as CFData, nil).flatMap(CGImageSourceGetType)
        let ext = kind.flatMap { UTType($0 as String)?.preferredFilenameExtension } ?? "jpg"
        let place = home
            .appendingPathComponent(folder, isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let file = place.appendingPathComponent(name).appendingPathExtension(ext)
        do {
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            try bytes.write(to: file)
            return file
        } catch {
            return nil
        }
    }
}
