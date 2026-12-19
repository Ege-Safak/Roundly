import RoundlyCore
import SwiftUI

struct OptionsWindow: View {
    @ObservedObject var editor: RoundlyApp
    private let contentWidth: CGFloat = 416

    var body: some View {
        VStack(spacing: 11) {
            header
            if let display = editor.display {
                WallpaperPreview(display: display, url: editor.selected?.url, options: editor.options)
                    .id(editor.selected?.id)
                    .frame(width: min(contentWidth, 268 * display.aspectRatio),
                           height: min(268, contentWidth / display.aspectRatio))
            } else {
                Text("Connect a display to preview your wallpaper.").frame(height: 240)
            }
            options
            Divider()
            actions
        }
        .frame(width: contentWidth)
        .padding(14)
        .disabled(editor.exporting)
    }

    private var header: some View {
        HStack {
            if editor.images.count > 1 {
                Button { editor.index -= 1 } label: { Label("Previous", systemImage: "chevron.left") }
                    .disabled(editor.index == 0)
                Text("\(editor.index + 1) of \(editor.images.count)").monospacedDigit()
                Button { editor.index += 1 } label: { Label("Next", systemImage: "chevron.right") }
                    .disabled(editor.index + 1 >= editor.images.count)
            }
            if let selected = editor.selected?.url {
                HStack(spacing: 2) {
                    Text(selected.lastPathComponent)
                        .lineLimit(1).truncationMode(.middle)
                    Button(action: editor.removeSelectedImage) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove \(selected.lastPathComponent) from batch")
                    .help("Remove from batch")
                }
                .foregroundStyle(.secondary)
            } else {
                Button("Choose images to get started", action: editor.chooseImages)
                    .buttonStyle(.link)
            }
            Spacer()
        }
        .controlSize(.small)
        .frame(height: 22)
        .labelStyle(.iconOnly)
    }

    private var options: some View {
        HStack {
            Toggle("Top corners", isOn: $editor.options.roundTopCorners)
                .help("Round the top corners of the wallpaper")
            Spacer()
            Toggle("Bottom corners", isOn: $editor.options.roundBottomCorners)
                .help("Round the bottom corners of the wallpaper")
            Spacer()
            Toggle("Black menu bar", isOn: $editor.options.hideMenuBar)
                .help("Paint the wallpaper behind the menu bar black to blend in the notch")
        }
        .toggleStyle(.checkbox)
    }

    private var actions: some View {
        HStack {
            Button("Privacy Policy", action: editor.showPrivacyPolicy).buttonStyle(.link)
            Spacer()
            if editor.exporting {
                ProgressView().controlSize(.small)
                Text("Exporting and verifying PNGs…")
            } else {
                let count = editor.images.count
                Button(count == 0 ? "Choose Images…" : "Add Images…", action: editor.chooseImages)
                    .keyboardShortcut(count == 0 ? .defaultAction : nil)
                if count > 0 {
                    Button(count == 1 ? "Export PNG…" : "Export \(count) PNGs…", action: editor.chooseDestination)
                        .keyboardShortcut(.defaultAction)
                        .disabled(editor.display == nil)
                }
            }
        }
    }
}

private struct WallpaperPreview: View {
    let display: DisplayGeometry
    let url: URL?
    let options: WallpaperOptions
    @State private var phase: Phase = .loading

    private enum Phase {
        case loading, unavailable, loaded(Thumbnail)
    }

    var body: some View {
        ZStack {
            if url == nil {
                wallpaper(nil)
            } else {
                switch phase {
                case .loaded(let photo):
                    wallpaper(photo)
                case .loading:
                    Color.black
                    ProgressView().controlSize(.small).colorScheme(.dark).accessibilityLabel("Loading preview")
                case .unavailable:
                    Color.black
                    Text("Preview unavailable").foregroundStyle(.white)
                }
            }
        }
        .allowsHitTesting(false)
        .task {
            guard let url else { return }
            let result = await Thumbnail.load(url)
            guard !Task.isCancelled else { return }
            phase = result.map(Phase.loaded) ?? .unavailable
        }
    }

    // Keep the drawing surface fixed. Only the photo inside it is scaled to fill.
    private func wallpaper(_ photo: Thumbnail?) -> some View {
        Canvas { context, size in
            let bounds = CGRect(origin: .zero, size: size)
            let layout = display.previewLayout(for: photo?.size, in: bounds, options: options)
            let mask = Path(layout.mask)
            // Back the menu bar and top corners, leaving the bottom cutouts transparent.
            let top = bounds.divided(atDistance: bounds.height / 2, from: .minYEdge).slice
            context.fill(Path(top), with: .color(.black))
            context.clip(to: mask)
            if let photo {
                context.drawLayer { layer in
                    layer.fill(Path(bounds), with: .color(.black))
                    layer.draw(Image(decorative: photo.image, scale: 1), in: layout.imageRect)
                }
            } else {
                drawSample(in: &context, size: size)
            }
            context.stroke(mask, with: .color(.primary.opacity(0.12)), lineWidth: 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel("Wallpaper preview")
    }

    private func drawSample(in context: inout GraphicsContext, size: CGSize) {
        let w = size.width, h = size.height
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: w * x, y: h * y) }
        func gradient(_ colors: [Color], from: CGFloat, to: CGFloat) -> GraphicsContext.Shading {
            .linearGradient(Gradient(colors: colors), startPoint: point(0, from), endPoint: point(0, to))
        }
        let sky = Path(CGRect(origin: .zero, size: size))
        context.fill(sky, with: gradient([
            Color(red: 0.42, green: 0.26, blue: 0.80),
            Color(red: 0.92, green: 0.34, blue: 0.63),
            Color(red: 1, green: 0.64, blue: 0.35)
        ], from: 0, to: 0.8))
        let sun = CGRect(x: w * 0.5 - h * 0.145, y: h * 0.535, width: h * 0.29, height: h * 0.29)
        context.fill(Path(ellipseIn: sun), with: .color(Color(red: 1, green: 0.92, blue: 0.65)))
        var back = Path()
        back.move(to: point(0, 0.49))
        back.addCurve(to: point(1, 0.9), control1: point(0.32, 0.48), control2: point(0.71, 0.90))
        back.addLine(to: point(1, 1))
        back.addLine(to: point(0, 1))
        back.closeSubpath()
        context.fill(back, with: gradient([
            Color(red: 0.84, green: 0.24, blue: 0.41), Color(red: 0.43, green: 0.10, blue: 0.40)
        ], from: 0.48, to: 1))
        var front = Path()
        front.move(to: point(0, 0.91))
        front.addCurve(to: point(1, 0.52), control1: point(0.37, 0.815), control2: point(0.75, 0.48))
        front.addLine(to: point(1, 1))
        front.addLine(to: point(0, 1))
        front.closeSubpath()
        context.fill(front, with: gradient([
            Color(red: 0.43, green: 0.09, blue: 0.39), Color(red: 0.15, green: 0.04, blue: 0.24)
        ], from: 0.52, to: 1))
    }
}
