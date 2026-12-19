import Foundation
import RoundlyCore

func usage() -> Never {
    print("""
    Roundly

    Usage: roundly-tool [--output-dir FOLDER] IMAGE [IMAGE ...]

    Creates a lossless PNG at the original image size with a mask aligned to the
    primary display's current resolution, menu bar and display scaling. Use
    centered Fill Screen in Wallpaper settings. The source image is preserved.
    """)
    exit(0)
}

func writeError(_ text: String) {
    FileHandle.standardError.write(Data((text + "\n").utf8))
}

var inputs = [URL]()
var directory: URL?
var arguments = CommandLine.arguments.dropFirst().makeIterator()
var parseOptions = true
while let argument = arguments.next() {
    if parseOptions && argument.hasPrefix("-") {
        switch argument {
        case "--":
            parseOptions = false
        case "-h", "--help":
            usage()
        case "--output-dir":
            guard let path = arguments.next() else {
                writeError("--output-dir needs a folder path.")
                exit(2)
            }
            directory = URL(fileURLWithPath: path, isDirectory: true)
        default:
            writeError("Unknown option: \(argument)")
            exit(2)
        }
    } else {
        inputs.append(URL(fileURLWithPath: argument))
    }
}

guard !inputs.isEmpty else { usage() }
do {
    let processor = try WallpaperProcessor(display: .current())
    let messages = processor.run(inputs, directory: directory)
    for message in messages {
        switch message {
        case .saved(let path): print(path)
        case .error, .note: writeError(message.text)
        }
    }
    if messages.contains(where: \.isError) { exit(1) }
} catch {
    writeError(error.localizedDescription)
    exit(1)
}
