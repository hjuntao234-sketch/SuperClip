import AppKit

#if CLIP_TEST
    if CommandLine.arguments.count == 4 && CommandLine.arguments[1] == "--isolated-file-reader" {
        try fileReader(name: CommandLine.arguments[2], folder: CommandLine.arguments[3])
        exit(0)
    }
#endif
let app = NSApplication.shared
#if CLIP_TEST
    let suite = "io.github.hjuntao234-sketch.superclip.sample." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    let sampleBoard = NSPasteboard.withUniqueName()
    var boardUsed = false
    let clipboard = ClipApp(
        defaults, testing: true,
        board: {
            boardUsed = true
            return sampleBoard
        })
    clipboard.hotkeys.simulation = true
    var verifier: Checks?
    clipboard.afterLaunch = {
        Timer.scheduledTimer(withTimeInterval: 0.025, repeats: false) { _ in
            defer {
                sampleBoard.releaseGlobally()
                defaults.removePersistentDomain(forName: suite)
            }
            do {
                let checks = Checks(clipboard, board: sampleBoard)
                verifier = checks
                try checks.run()
                print("PASS", checks.passed, "checks")
            } catch {
                print("FAIL after", verifier?.passed ?? -1, "checks:", error)
                defaults.removePersistentDomain(forName: suite)
                sampleBoard.releaseGlobally()
                exit(1)
            }
            DispatchQueue.main.async { exit(0) }
        }
    }
#else
    let clipboard = ClipApp(.standard, testing: false, board: { NSPasteboard.general })
#endif
app.delegate = clipboard
app.run()
