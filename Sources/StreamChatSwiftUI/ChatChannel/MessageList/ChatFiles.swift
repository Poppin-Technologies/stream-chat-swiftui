//
// Poppin (2026-11-30): a file in a chat, like Apple Messages (Jackie: "i want it look like
// that"). What its card says, the copy kept on the phone, and the picture of its first page.
//

import CryptoKit
import QuickLookThumbnailing
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// What a file's card says: the name in bold, then "PDF Document · 345 KB".
enum ChatFileLabel {

    /// The name the card shows. A file sent before 2026-11-30 carries the name of the chat
    /// engine's upload copy, a UUID, which says nothing: the card names the kind instead.
    static func title(_ name: String?, url: URL) -> String {
        let given = givenName(name, url: url)
        return isMachineName(given) ? kind(of: given, url: url) : given
    }

    /// The second line: the kind and the size, or the size alone under a title that already
    /// names the kind.
    static func detail(_ name: String?, url: URL, size: String) -> String {
        let given = givenName(name, url: url)
        if isMachineName(given) { return size }
        let kind = kind(of: given, url: url)
        return size.isEmpty ? kind : "\(kind) · \(size)"
    }

    /// The name of the copy kept on the phone, which Quick Look shows on top: the shown name
    /// with the file's extension.
    static func fileName(_ name: String?, url: URL) -> String {
        let ext = fileExtension(of: givenName(name, url: url), url: url)
        var shown = title(name, url: url)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        if shown.isEmpty { shown = "File" }
        if !ext.isEmpty, (shown as NSString).pathExtension.lowercased() != ext {
            shown += ".\(ext)"
        }
        return shown
    }

    /// The file's extension in small letters, from its name or else from its address.
    static func fileExtension(of name: String?, url: URL) -> String {
        let fromName = ((name ?? "") as NSString).pathExtension
        return (fromName.isEmpty ? url.pathExtension : fromName).lowercased()
    }

    private static func givenName(_ name: String?, url: URL) -> String {
        if let name, !name.isEmpty { return name }
        return url.lastPathComponent
    }

    private static func isMachineName(_ name: String) -> Bool {
        UUID(uuidString: (name as NSString).deletingPathExtension) != nil
    }

    /// "PDF Document", as iOS names the kind. A kind iOS does not know reads "ZZZ File".
    static func kind(of name: String, url: URL) -> String {
        let ext = fileExtension(of: name, url: url)
        if !ext.isEmpty,
           let described = UTType(filenameExtension: ext)?.localizedDescription,
           !described.isEmpty {
            return headlined(described)
        }
        return ext.isEmpty ? "File" : "\(ext.uppercased()) File"
    }

    /// iOS writes "PDF document", Apple Messages shows "PDF Document". English alone: other
    /// languages have their own rules for capitals.
    private static func headlined(_ text: String) -> String {
        guard Bundle.main.preferredLocalizations.first?.hasPrefix("en") ?? true else { return text }
        return text.split(separator: " ")
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }
}

/// The copy of a chat file kept on the phone, and the picture of its first page.
///
/// A tap opens Quick Look and a hold shows page 1, and both need the file on the phone. The
/// first of them fetches it once. The copy lives in the caches folder, which iOS empties by
/// itself when the phone runs short of room. Before this, every tap loaded the file again.
final class ChatFileStore {

    static let shared = ChatFileStore()

    private let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("poppin-chat-files", isDirectory: true)
    private let pages = NSCache<NSString, UIImage>()
    /// Who waits for a fetch under way, by file: a second ask for the same file joins the
    /// first. Read and written on the main thread alone.
    private var waiting: [String: [(Result<URL, Error>) -> Void]] = [:]

    private init() {
        pages.countLimit = 12
    }

    /// The copy of `remote` on the phone, fetched when it is not there yet. A file still on its
    /// way up is read where it lies. `completion` runs on the main thread, at once when the
    /// copy is there. Call it on the main thread.
    func localCopy(
        of remote: URL,
        named name: String?,
        completion: @escaping (Result<URL, Error>) -> Void
    ) {
        if let kept = keptCopy(of: remote, named: name) {
            completion(.success(kept))
            return
        }
        let key = Self.key(for: remote)
        let place = place(of: remote, named: name)
        if waiting[key] != nil {
            waiting[key]?.append(completion)
            return
        }
        waiting[key] = [completion]
        URLSession.shared.downloadTask(with: remote) { [weak self] fetched, response, error in
            let result: Result<URL, Error>
            let status = (response as? HTTPURLResponse)?.statusCode ?? 200
            if let fetched, (200..<300).contains(status) {
                do {
                    try FileManager.default.createDirectory(
                        at: place.deletingLastPathComponent(),
                        withIntermediateDirectories: true
                    )
                    try? FileManager.default.removeItem(at: place)
                    try FileManager.default.moveItem(at: fetched, to: place)
                    result = .success(place)
                } catch {
                    result = .failure(error)
                }
            } else {
                result = .failure(error ?? URLError(.badServerResponse))
            }
            DispatchQueue.main.async {
                let callers = self?.waiting.removeValue(forKey: key) ?? []
                callers.forEach { $0(result) }
            }
        }
        .resume()
    }

    /// The copy of `remote` that is on the phone already. Nil when it was never fetched.
    func keptCopy(of remote: URL, named name: String?) -> URL? {
        if remote.isFileURL { return remote }
        let place = place(of: remote, named: name)
        return FileManager.default.fileExists(atPath: place.path) ? place : nil
    }

    private func place(of remote: URL, named name: String?) -> URL {
        folder
            .appendingPathComponent(Self.key(for: remote), isDirectory: true)
            .appendingPathComponent(ChatFileLabel.fileName(name, url: remote))
    }

    /// The picture of the file's first page, for the hold. Nil for a kind with no page to show
    /// (an archive, say) and when the file cannot be fetched. `completion` runs on the main
    /// thread, at once when the picture was drawn before. Call it on the main thread.
    func firstPage(of remote: URL, named name: String?, completion: @escaping (UIImage?) -> Void) {
        let key = Self.key(for: remote) as NSString
        if let page = pages.object(forKey: key) {
            completion(page)
            return
        }
        localCopy(of: remote, named: name) { [pages] result in
            guard case let .success(file) = result else {
                completion(nil)
                return
            }
            let request = QLThumbnailGenerator.Request(
                fileAt: file,
                size: CGSize(width: 320, height: 440),
                scale: UIScreen.main.scale,
                representationTypes: .thumbnail
            )
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { drawn, _ in
                let page = drawn?.uiImage
                DispatchQueue.main.async {
                    if let page {
                        pages.setObject(page, forKey: key)
                    }
                    completion(page)
                }
            }
        }
    }

    /// One folder a file, named by where the file lives: the address without its query, which
    /// may change from one read of the chat to the next.
    private static func key(for remote: URL) -> String {
        let place = (remote.host ?? "") + remote.path
        return SHA256.hash(data: Data(place.utf8))
            .prefix(12)
            .map { String(format: "%02x", $0) }
            .joined()
    }
}
