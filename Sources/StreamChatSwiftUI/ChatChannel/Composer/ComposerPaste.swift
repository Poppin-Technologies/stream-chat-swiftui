//
// Poppin (2026-11-30): Paste in the message box takes a copied file or picture, like Apple
// Messages (Jackie: "i want copied file"). A text field offers Paste for words alone, so
// `InputTextView` asks here what of the clipboard is an attachment, and reads it from here.
//

import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// What a paste brought into the message box: a copy that the draft owns.
public enum ComposerPastedItem {
    case file(URL)
    case picture(URL)
}

/// Where the message box hands what a paste brought. A class, so the field's environment holds
/// one unchanging reference for the life of the draft.
public final class ComposerPasteTarget {

    let take: (ComposerPastedItem) -> Void

    public init(take: @escaping (ComposerPastedItem) -> Void) {
        self.take = take
    }
}

private struct ComposerPasteTargetKey: EnvironmentKey {
    static let defaultValue: ComposerPasteTarget? = nil
}

extension EnvironmentValues {
    /// Nil where a field takes words alone (every field but the chat's message box).
    var composerPasteTarget: ComposerPasteTarget? {
        get { self[ComposerPasteTargetKey.self] }
        set { self[ComposerPasteTargetKey.self] = newValue }
    }
}

enum ComposerPaste {

    enum Kind {
        case picture(UTType)
        case file(UTType)
        /// The clipboard holds where the file is, not the file.
        case address
    }

    /// What one clipboard item is to the message box. Nil for words and links: the field pastes
    /// those itself, as it always did. Told from the item's types alone, so asking reads
    /// nothing off the clipboard (iOS asks the person before an app reads it unasked).
    ///
    /// A file is a kind with a file extension of its own (pdf, docx, zip, mov). That leaves out
    /// what apps put on the clipboard for themselves: a colour, a rich text scrap.
    static func kind(ofTypes identifiers: [String]) -> Kind? {
        let types = identifiers.compactMap { UTType($0) }
        let isWords = types.contains { $0.conforms(to: .text) }
        let isLink = types.contains { $0.conforms(to: .url) && !$0.conforms(to: .fileURL) }
        guard !isWords else { return nil }
        if let picture = types.first(where: { $0.conforms(to: .image) && $0.preferredFilenameExtension != nil }) {
            return .picture(picture)
        }
        guard !isLink else { return nil }
        if let file = types.first(where: {
            $0.conforms(to: .data) && !$0.conforms(to: .url) && $0.preferredFilenameExtension != nil
        }) {
            return .file(file)
        }
        return types.contains { $0.conforms(to: .fileURL) } ? .address : nil
    }

    /// True when the clipboard holds a file or a picture the message box takes.
    static var clipboardHoldsAnAttachment: Bool {
        let clipboard = UIPasteboard.general
        guard clipboard.numberOfItems > 0 else { return false }
        return (clipboard.types(forItemSet: nil) ?? []).contains { kind(ofTypes: $0) != nil }
    }

    /// Hands every file and picture on the clipboard to `target`, each as a copy in a folder of
    /// its own. False when the clipboard holds none: the field then pastes as it always did.
    /// Call it from the field's own `paste(_:)`: the person tapped Paste, so iOS lets the app
    /// read without asking.
    static func paste(into target: ComposerPasteTarget) -> Bool {
        let found: [(NSItemProvider, Kind)] = UIPasteboard.general.itemProviders.compactMap { provider in
            kind(ofTypes: provider.registeredTypeIdentifiers).map { (provider, $0) }
        }
        guard !found.isEmpty else { return false }
        for (provider, kind) in found {
            let name = provider.suggestedName
            switch kind {
            case let .picture(type):
                provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { handed, _ in
                    hand(keep(handed, named: name, type: type).map { .picture($0) }, to: target)
                }
            case let .file(type):
                provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { handed, _ in
                    hand(keep(handed, named: name, type: type).map { .file($0) }, to: target)
                }
            case .address:
                _ = provider.loadObject(ofClass: URL.self) { address, _ in
                    guard let address, address.isFileURL else { return }
                    let scoped = address.startAccessingSecurityScopedResource()
                    let kept = keep(address, named: name, type: nil)
                    if scoped { address.stopAccessingSecurityScopedResource() }
                    hand(kept.map { .file($0) }, to: target)
                }
            }
        }
        return true
    }

    private static func hand(_ item: ComposerPastedItem?, to target: ComposerPasteTarget) {
        guard let item else { return }
        DispatchQueue.main.async {
            target.take(item)
        }
    }

    /// Copies what the clipboard handed over into a folder of its own, under a name fit to
    /// show. The handed file is gone when the load's closure returns, hence the copy here.
    private static func keep(_ handed: URL?, named suggested: String?, type: UTType?) -> URL? {
        guard let handed else { return nil }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: handed.path, isDirectory: &isFolder),
              !isFolder.boolValue else { return nil }

        var name = suggested ?? ""
        if name.isEmpty { name = handed.lastPathComponent }
        name = name.replacingOccurrences(of: "/", with: "-")
        if let type, let ext = type.preferredFilenameExtension {
            let has = (name as NSString).pathExtension
            if has.isEmpty || UTType(filenameExtension: has)?.conforms(to: type) != true {
                name += ".\(ext)"
            }
        }

        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("poppin-pasted", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let place = folder.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: handed, to: place)
            return place
        } catch {
            return nil
        }
    }
}
