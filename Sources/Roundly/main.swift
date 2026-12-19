import AppKit
import RoundlyCore
import SwiftUI

@MainActor
final class RoundlyApp: NSObject, NSApplicationDelegate, NSWindowDelegate, ObservableObject {
    // Each addition gets its own preview, even if the same file is picked twice.
    struct Input: Identifiable {
        let id = UUID()
        let url: URL
    }

    @Published var options = WallpaperOptions()
    @Published var index = 0
    @Published private(set) var images: [Input] = []
    @Published private(set) var display: DisplayGeometry?
    @Published private(set) var exporting = false

    var selected: Input? {
        images.indices.contains(index) ? images[index] : nil
    }

    private let window = NSWindow(
        contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable],
        backing: .buffered, defer: false
    )
    private var picker: NSOpenPanel?
    private var queued: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        display = try? .current()
        let view = NSHostingView(rootView: OptionsWindow(editor: self))
        window.contentView = view
        window.title = "Roundly"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.setContentSize(view.fittingSize)
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(nil)
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        display = try? .current()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        // Finder can deliver files before launch finishes or during another export.
        if exporting {
            queued.append(contentsOf: urls)
        } else {
            addImages(urls)
            picker?.cancel(nil)
            if window.isVisible || window.isMiniaturized { window.makeKeyAndOrderFront(nil) }
        }
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.terminate(nil)
    }

    private func addImages(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let firstAdded = images.count
        images.append(contentsOf: urls.map(Input.init))
        index = firstAdded
    }

    func removeSelectedImage() {
        guard !exporting, images.indices.contains(index) else { return }
        images.remove(at: index).url.stopAccessingSecurityScopedResource()
        // Stay on the next image, or move back if the last one was removed.
        if index > 0 && index == images.count { index -= 1 }
    }

    private func present(_ panel: NSOpenPanel, onSelection: @escaping ([URL]) -> Void) {
        picker = panel
        panel.beginSheetModal(for: window) { response in
            self.picker = nil
            if response == .OK { onSelection(panel.urls) }
        }
    }

    func chooseImages() {
        let panel = NSOpenPanel()
        panel.title = "Choose Images"
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        present(panel, onSelection: addImages)
    }

    func chooseDestination() {
        guard let first = images.first?.url, !exporting else { return }
        let panel = NSOpenPanel()
        panel.title = "Export Wallpapers"
        panel.message = "Choose where to save the new PNG files. Your originals stay unchanged."
        panel.prompt = "Export Here"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = first.deletingLastPathComponent()
        present(panel) { urls in
            guard let folder = urls.first else { return }
            Task { await self.export(to: folder) }
        }
    }

    private func export(to folder: URL) async {
        defer { folder.stopAccessingSecurityScopedResource() }
        guard let display else { return }
        let processor = WallpaperProcessor(display: display, options: options)
        exporting = true
        window.standardWindowButton(.closeButton)?.isEnabled = false
        let inputs = images.map(\.url)
        let messages = await Task.detached(priority: .userInitiated) {
            processor.run(inputs, directory: folder)
        }.value
        let response = await resultsAlert(messages).beginSheetModal(for: window)
        window.standardWindowButton(.closeButton)?.isEnabled = true
        exporting = false

        if response != .alertSecondButtonReturn {
            guard !queued.isEmpty else { window.close(); return }
            inputs.forEach { $0.stopAccessingSecurityScopedResource() }
            images.removeAll()
        }
        addImages(queued)
        queued.removeAll()
    }

    private func resultsAlert(_ messages: [WallpaperProcessor.Message]) -> NSAlert {
        let failed = messages.contains(where: \.isError)
        let alert = NSAlert()
        alert.alertStyle = failed ? .warning : .informational
        alert.messageText = failed ? "Some images could not be exported" : "Wallpapers ready"
        alert.informativeText = failed
            ? "Your originals are unchanged. Check the results below."
            : "Choose a new PNG in System Settings → Wallpaper and use Fill Screen with the image centered."
        let scroll = NSTextView.scrollableTextView()
        scroll.frame.size = NSSize(width: 410, height: 100)
        scroll.borderType = .bezelBorder
        if let text = scroll.documentView as? NSTextView {
            text.isEditable = false
            text.font = .systemFont(ofSize: 12)
            text.string = messages.map(\.text).joined(separator: "\n")
        }
        alert.accessoryView = scroll
        alert.addButton(withTitle: "Done")
        if failed { alert.addButton(withTitle: "Back") }
        return alert
    }

    func showPrivacyPolicy() {
        let alert = NSAlert()
        alert.messageText = "Privacy Policy"
        alert.informativeText = Bundle.main.url(forResource: "Privacy", withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
            ?? "Roundly works entirely on your Mac and collects no data."
        alert.addButton(withTitle: "OK")
        alert.beginSheetModal(for: window)
    }
}

let app = NSApplication.shared
let delegate = RoundlyApp()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
