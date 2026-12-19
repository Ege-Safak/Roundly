import AppKit
import RoundlyCore

@MainActor
final class OptionsWindow: NSWindow {
    private let top = NSButton(checkboxWithTitle: "Round top corners", target: nil, action: nil)
    private let bottom = NSButton(checkboxWithTitle: "Round bottom corners", target: nil, action: nil)
    private let bar = NSButton(checkboxWithTitle: "Hide menu bar", target: nil, action: nil)
    private let confirm: NSButton

    var options: WallpaperOptions {
        WallpaperOptions(
            roundTopCorners: top.state == .on,
            roundBottomCorners: bottom.state == .on,
            hideMenuBar: bar.state == .on
        )
    }

    init(target: AnyObject, action: Selector) {
        confirm = NSButton(title: "Choose Images…", target: target, action: action)
        super.init(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        title = "Roundly"
        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
            title += " \(version)"
        }
        isReleasedWhenClosed = false
        let defaults = WallpaperOptions()
        top.state = defaults.roundTopCorners ? .on : .off
        bottom.state = defaults.roundBottomCorners ? .on : .off
        bar.state = defaults.hideMenuBar ? .on : .off
        bar.toolTip = "Paint the wallpaper behind the menu bar black."

        let cancel = NSButton(title: "Cancel", target: self, action: #selector(performClose(_:)))
        cancel.keyEquivalent = "\u{1b}"
        confirm.keyEquivalent = "\r"
        let buttons = NSStackView(views: [cancel, confirm])
        buttons.spacing = 8

        let separator = NSBox()
        separator.boxType = .separator
        let choices = NSStackView(views: [top, bottom, bar])
        choices.orientation = .vertical
        choices.alignment = .leading
        choices.spacing = 12

        let content = NSView()
        contentView = content
        for view in [choices, separator, buttons] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            choices.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
            choices.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 22),
            separator.topAnchor.constraint(equalTo: choices.bottomAnchor, constant: 18),
            separator.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            separator.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            buttons.topAnchor.constraint(equalTo: separator.bottomAnchor, constant: 14),
            buttons.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: 20),
            buttons.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
            content.widthAnchor.constraint(greaterThanOrEqualToConstant: 284)
        ])
        setContentSize(content.fittingSize)
        center()
    }

    func updateFileCount(_ count: Int) {
        guard count > 0 else { return }
        confirm.title = count == 1 ? "Create Wallpaper" : "Create \(count) Wallpapers"
        if let contentView { setContentSize(contentView.fittingSize) }
    }
}
