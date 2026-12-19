import AppKit
import UniformTypeIdentifiers
import RoundlyCore

@MainActor
final class RoundlyApp: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var optionsWindow: OptionsWindow?
    private var picker: NSOpenPanel?
    private var pending = [URL]()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Finder can deliver files before didFinishLaunching.
        NSApp.activate(ignoringOtherApps: true)
        let window = OptionsWindow(target: self, action: #selector(chooseImages))
        window.delegate = self
        window.updateFileCount(pending.count)
        optionsWindow = window
        window.makeKeyAndOrderFront(nil)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        pending.append(contentsOf: urls)
        optionsWindow?.updateFileCount(pending.count)
        picker?.cancel(nil)
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.terminate(nil)
    }

    @objc private func chooseImages() {
        guard let optionsWindow else { return }
        if !pending.isEmpty {
            process(options: optionsWindow.options)
            return
        }
        let panel = NSOpenPanel()
        panel.title = "Choose wallpapers"
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        picker = panel
        panel.beginSheetModal(for: optionsWindow) { [weak self] response in
            guard let self else { return }
            self.picker = nil
            if response == .OK {
                self.pending.append(contentsOf: panel.urls)
                self.process(options: optionsWindow.options)
            }
        }
    }

    private func process(options: WallpaperOptions) {
        optionsWindow?.orderOut(nil)
        optionsWindow = nil
        Task {
            // Finder can send another open event while the results alert is up.
            while !pending.isEmpty {
                let progress = showProgress()
                let messages = await processPending(options: options)
                progress.close()
                showResults(messages)
            }
            NSApp.terminate(nil)
        }
    }

    private func processPending(options: WallpaperOptions) async -> [WallpaperProcessor.Message] {
        do {
            let processor = try WallpaperProcessor(display: .current(), options: options)
            var messages = [WallpaperProcessor.Message]()
            while !pending.isEmpty {
                let batch = pending
                pending.removeAll()
                let results = await Task.detached(priority: .userInitiated) {
                    processor.run(batch)
                }.value
                messages.append(contentsOf: results)
            }
            return messages
        } catch {
            pending.removeAll()
            return [.error(error.localizedDescription)]
        }
    }

    private func showProgress() -> NSWindow {
        NSApp.activate(ignoringOtherApps: true)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 100),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.title = "Roundly"
        window.isReleasedWhenClosed = false
        let spinner = NSProgressIndicator(frame: NSRect(x: 24, y: 36, width: 28, height: 28))
        spinner.style = .spinning
        spinner.startAnimation(nil)
        let label = NSTextField(labelWithString: "Creating and verifying lossless PNGs…")
        label.frame = NSRect(x: 68, y: 41, width: 316, height: 20)
        window.contentView?.addSubview(spinner)
        window.contentView?.addSubview(label)
        window.center()
        window.makeKeyAndOrderFront(nil)
        return window
    }

    private func showResults(_ messages: [WallpaperProcessor.Message]) {
        let failed = messages.contains(where: \.isError)
        let alert = NSAlert()
        alert.alertStyle = failed ? .warning : .informational
        alert.messageText = failed ? "Some images could not be processed" : "Wallpapers ready"
        alert.informativeText = failed
            ? "Successful outputs are listed below along with any errors. Originals were preserved."
            : "Saved beside the originals. Use centered Fill Screen in Wallpaper settings."
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 480, height: 150))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let text = NSTextView(frame: scroll.contentView.bounds)
        text.isEditable = false
        text.isSelectable = true
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        text.string = messages.map(\.text).joined(separator: "\n")
        scroll.documentView = text
        alert.accessoryView = scroll
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

let app = NSApplication.shared
let delegate = RoundlyApp()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
