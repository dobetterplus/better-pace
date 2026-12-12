import AppKit
import SwiftUI

/// `Pace --snapshot <folder> [script.txt]`: draws the glass (prompter) and the control window into PNGs, off screen.
/// For pictures and for checking the look without launching the app (no Dock icon, no window on screen, no microphone).
@MainActor
enum Snapshot {
    static func render(to folder: URL, script: URL?) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        Theme.registerFonts()
        Theme.drawFakeLights = true
        let state = AppState.shared
        state.loadForSnapshot(script)
        state.micName = "Built-in Microphone"
        state.status = "Loaded sample-script.txt: \(state.snapshotBeatCount) beats."
        // A few words in, partway through the first paragraph, as if the reader is mid-sentence.
        if let words = Optional(state.snapshotWordCount), words > 0 {
            state.nudgeWord(min(words - 1, 24))
        }
        state.heard = "welcome this is a short practice script for trying"

        let prompter = PrompterView(state: state)
        state.prompter = prompter
        capture(prompter, size: NSSize(width: 1100, height: 650), appearance: nil,
                to: folder.appendingPathComponent("glass.png"))
        prompter.rebuild()   // snap the reading line into place at the final size
        capture(prompter, size: NSSize(width: 1100, height: 650), appearance: nil,
                to: folder.appendingPathComponent("glass.png"))

        // The control window in both looks. control.png is the dark one (tools/make-screenshot.py uses it).
        for (name, look) in [("control-light", NSAppearance.Name.aqua), ("control-dark", NSAppearance.Name.darkAqua)] {
            capture(NSHostingView(rootView: ControlView(state: state)), size: NSSize(width: 1200, height: 760),
                    appearance: NSAppearance(named: look), to: folder.appendingPathComponent("\(name).png"))
        }
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("control.png"))
        try? FileManager.default.copyItem(at: folder.appendingPathComponent("control-dark.png"),
                                          to: folder.appendingPathComponent("control.png"))
    }

    /// Renders `view` at 2x inside a borderless window parked far off screen.
    private static func capture(_ view: NSView, size: NSSize, appearance: NSAppearance?, to url: URL) {
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -6000, y: -6000), size: size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = appearance
        window.contentView = view
        view.frame = NSRect(origin: .zero, size: size)
        window.orderFrontRegardless()
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        view.layoutSubtreeIfNeeded()
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2),
                                         pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = size
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        print("wrote", url.path)
        window.orderOut(nil)
    }
}
