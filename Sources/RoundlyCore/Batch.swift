import Foundation

extension WallpaperProcessor {
    package enum Message: Sendable {
        case saved(String)
        case note(String)
        case error(String)

        package var text: String {
            switch self {
            case .saved(let text), .note(let text), .error(let text): return text
            }
        }

        package var isError: Bool {
            if case .error = self { return true }
            return false
        }
    }

    package func run(_ inputs: [URL], directory: URL? = nil) -> [Message] {
        var messages = [Message]()
        for input in inputs {
            do {
                let output = try process(input, directory: directory)
                if output.usedFirstFrame {
                    messages.append(.note("Note: used the first frame/page of \(input.lastPathComponent)."))
                }
                messages.append(.saved(output.url.path))
            } catch {
                messages.append(.error("\(input.path): \(error.localizedDescription)"))
            }
        }
        return messages
    }
}
