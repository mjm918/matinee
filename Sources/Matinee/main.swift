import AppKit

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.first == "--lab" { MainActor.assumeIsolated { Lab.run(Array(arguments.dropFirst())) }; exit(0) }

MainActor.assumeIsolated {
    let app = NSApplication.shared, delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { app.run() }
}
