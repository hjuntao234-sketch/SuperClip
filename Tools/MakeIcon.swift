import AppKit

// Share the drawing code with the app, without launching it or accessing a pasteboard.
@main
enum MakeIcon {
    static func main() throws {
        guard CommandLine.arguments.count == 2 else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try ClipLogo.makeIcon(directory)
    }
}
