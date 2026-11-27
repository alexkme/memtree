import AppKit
import MemtreeCore

if CLIParser.isGUILaunch(CommandLine.arguments) {
    let app = NSApplication.shared
    let delegate = AppDelegate()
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
