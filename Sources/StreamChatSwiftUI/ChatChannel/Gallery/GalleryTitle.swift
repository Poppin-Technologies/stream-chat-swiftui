//
// Poppin (2026-12-17): the words over the chat's viewer and the menu under them, as in Messages
// (Jackie's pictures): "Photo" with a small chevron, and under it the phone's own document menu: a
// small picture, the kind and the size with Share beside it, then Save to Files and Print.
//

import LinkPresentation
import SwiftUI
import UIKit

/// What is on screen in the viewer, as the title's menu and Share need it.
struct GalleryDocument: Equatable {
    /// The file on the phone. Nil for a video nobody saved yet: it plays off its address.
    var file: URL?
    /// Where the file lives, for Share while the phone holds no copy.
    let address: URL
    /// The menu's first line while there is no file to read it off: "MPEG-4 Movie · 12 MB".
    var detail = ""
    /// The small picture beside that line. A file brings its own.
    var picture: UIImage?
    /// A photo and a GIF can go on paper, a video cannot.
    let prints: Bool

    /// What Share hands over.
    var shared: [Any] { [file ?? address] }
}

/// The title in the middle of the viewer's top bar. It is a system navigation bar with nothing but a
/// title in it: the bar is what draws the chevron and the document menu, on every iOS in its own look.
struct GalleryTitle: UIViewRepresentable {
    let title: String
    /// Nil: the words alone, no menu. A View Once and a No Screenshots photo have none.
    let document: GalleryDocument?
    let onSave: () -> Void
    let onPrint: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UINavigationBar {
        let look = UINavigationBarAppearance()
        look.configureWithTransparentBackground()
        look.titleTextAttributes = [
            .foregroundColor: UIColor.white,
            // The size and the weight of Done beside it.
            .font: UIFont.systemFont(ofSize: UIFont.preferredFont(forTextStyle: .body).pointSize, weight: .bold)
        ]
        let bar = UINavigationBar()
        // Said here so that a font the app sets for every bar stays off this one: on iOS 26 it lifts the
        // title 5 pt over the line of the buttons beside it, whatever the font.
        bar.titleTextAttributes = nil
        bar.largeTitleTextAttributes = nil
        bar.standardAppearance = look
        bar.scrollEdgeAppearance = look
        bar.overrideUserInterfaceStyle = .dark
        bar.accessibilityIdentifier = "GalleryTitle"
        bar.items = [UINavigationItem()]
        return bar
    }

    func updateUIView(_ bar: UINavigationBar, context: Context) {
        context.coordinator.onSave = onSave
        context.coordinator.onPrint = onPrint
        guard let item = bar.topItem else { return }
        if item.title != title { item.title = title }
        // Written only when it changes: a new menu closes the open one.
        if #available(iOS 16.0, *), context.coordinator.hung != document {
            context.coordinator.hang(document, on: item)
        }
    }

    final class Coordinator {
        var onSave: () -> Void = {}
        var onPrint: () -> Void = {}
        private(set) var hung: GalleryDocument?

        @available(iOS 16.0, *)
        func hang(_ document: GalleryDocument?, on item: UINavigationItem) {
            hung = document
            guard let document else {
                item.documentProperties = nil
                item.titleMenuProvider = nil
                return
            }
            // The kind and the size in two lines. Read off the file by the system they stand in one,
            // and a small iPhone cuts the size.
            let words = LPLinkMetadata()
            words.title = document.detail
            if let picture = document.picture {
                words.imageProvider = NSItemProvider(object: picture)
            }
            let head = UIDocumentProperties(metadata: words)
            head.activityViewControllerProvider = {
                UIActivityViewController(activityItems: document.shared, applicationActivities: nil)
            }
            item.documentProperties = head
            item.titleMenuProvider = { [weak self] _ in
                var rows = [UIAction(title: "Save to Files", image: UIImage(systemName: "folder")) { _ in
                    self?.onSave()
                }]
                if document.prints {
                    rows.append(UIAction(title: "Print", image: UIImage(systemName: "printer")) { _ in
                        self?.onPrint()
                    })
                }
                return UIMenu(children: rows)
            }
        }
    }
}

/// The system's "Save to Files" page.
struct GalleryFileSaver: UIViewControllerRepresentable {
    let file: URL

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting: [file], asCopy: true)
    }

    func updateUIViewController(_ picker: UIDocumentPickerViewController, context: Context) {}
}
