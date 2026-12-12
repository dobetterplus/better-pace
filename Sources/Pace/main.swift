import AppKit

MainActor.assumeIsolated {
    let args = CommandLine.arguments
    if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
        // Off-screen pictures only: never opens a window or touches the microphone.
        let script = args.firstIndex(of: "--script").flatMap { $0 + 1 < args.count ? URL(fileURLWithPath: args[$0 + 1]) : nil }
        Snapshot.render(to: URL(fileURLWithPath: args[i + 1]), script: script)
        exit(0)
    }
    if args.contains("--selftest") { exit(SelfTest.run()) }
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
