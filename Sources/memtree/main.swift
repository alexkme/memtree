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
            switch invocation.command {
            case .help:
                print(CLIHelp.text)
                return 0
            case .status, .top, .tree, .history:
                fputs("이 명령은 아직 준비되지 않았습니다.\n", stderr)
                return 1
            }
        } catch let error as CLIParseError {
            fputs("\(error.description)\n\n\(CLIHelp.text)\n", stderr)
            return 2
        } catch {
            fputs("\(error)\n", stderr)
            return 2
        }
    }
}
