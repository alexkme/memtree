import AppKit
import MemtreeCore

let guiArguments = CommandLine.arguments.filter { $0 != "--show" }
if CLIParser.isGUILaunch(guiArguments) {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    delegate.openTreemapOnLaunch = CommandLine.arguments.contains("--show")
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
} else {
    exit(CLIMain.run(CommandLine.arguments))
}

enum CLIMain {
    static func run(_ arguments: [String]) -> Int32 {
        do {
            let invocation = try CLIParser.parse(arguments)
            let result = CLIRunner.execute(invocation)
            if !result.stdout.isEmpty { print(result.stdout, terminator: result.stdout.hasSuffix("\n") ? "" : "\n") }
            if !result.stderr.isEmpty { fputs(result.stderr, stderr) }
            if let path = result.openURL {
                NSWorkspace.shared.open(URL(fileURLWithPath: path))
            }
            return result.code
        } catch let error as CLIParseError {
            fputs("\(error.description)\n\n\(CLIHelp.text)\n", stderr)
            return 2
        } catch {
            fputs("\(error)\n", stderr)
            return 2
        }
    }
}
