import AppKit

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.first == "--probe" {
    exit(await Probe.run(Array(arguments.dropFirst())))
}
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
