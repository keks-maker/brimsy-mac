import AppKit

// Ein Helfer startet `Brimsy --helper <id>`: vor allem anderen und ohne AppKit.
let helperExit = brimsy_helper(CommandLine.argc, CommandLine.unsafeArgv.withMemoryRebound(
    to: UnsafePointer<CChar>?.self, capacity: Int(CommandLine.argc)) { $0 })
if helperExit >= 0 { exit(helperExit) }

let args = CommandLine.arguments
if let i = args.firstIndex(of: "--shots"), i + 1 < args.count {
    Shots.run(into: URL(fileURLWithPath: args[i + 1]))
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
