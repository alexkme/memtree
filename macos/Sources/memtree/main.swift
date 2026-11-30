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
        let result: CLIResult
        do {
            let invocation = try CLIParser.parse(arguments)
            result = CLIRunner.execute(invocation)
        } catch let error as CLIParseError {
            result = CLIErrors.parseFailure(arguments: arguments, error: error)
        } catch {
            fputs("\(error)\n", stderr)
            return 2
        }
        if !result.stdout.isEmpty { print(result.stdout, terminator: result.stdout.hasSuffix("\n") ? "" : "\n") }
        if !result.stderr.isEmpty { fputs(result.stderr, stderr) }
        if let path = result.openURL {
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
        }
        return result.code
    }
}
