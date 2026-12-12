import AppKit
import SwiftUI

/// `Pace --selftest`: checks, with no window on screen, that the script box and the paste paths work.
/// Uses a private pasteboard, never Chris's clipboard.
@MainActor
enum SelfTest {
    static var failures = 0
    static func check(_ ok: Bool, _ what: String) {
        print(ok ? "PASS" : "FAIL", what)
        if !ok { failures += 1 }
    }

    static func allSubviews(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(allSubviews) }

    static func run() -> Int32 {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Theme.registerFonts()
        let state = AppState.shared

        // 1. What a click on an empty script box actually reaches.
        state.loadText("", untitled: false)
        let window = NSWindow(contentRect: NSRect(x: -6000, y: -6000, width: 1060, height: 760),
                              styleMask: [.titled, .resizable, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: ControlView(state: state))
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        host.layoutSubtreeIfNeeded()
        let tv = allSubviews(host).compactMap { $0 as? NSTextView }.first
        check(tv != nil, "script box exists with no file open")
        print("  first responder at launch:", String(describing: window.firstResponder.map { type(of: $0) }))
        if let tv, let sv = tv.enclosingScrollView {
            let box = sv.convert(sv.bounds, to: nil)
            print("  script box frame in window:", box, " text view frame:", tv.frame, " clip:", sv.contentView.bounds)
            var hitsText = 0, total = 0
            let frameView = window.contentView!.superview!
            for fx in stride(from: 0.1, through: 0.9, by: 0.2) {
                for fy in stride(from: 0.1, through: 0.9, by: 0.2) {
                    let pt = NSPoint(x: box.minX + box.width * fx, y: box.minY + box.height * fy)
                    total += 1
                    if let hit = frameView.hitTest(pt), hit.isDescendant(of: tv) { hitsText += 1 }
                }
            }
            print("  empty box: clicks that land on the text view: \(hitsText) of \(total)")
            check(hitsText == total, "every click inside the empty script box reaches the editor")
            check(window.makeFirstResponder(tv), "script box can take focus with no file open")
            check(tv.isEditable, "script box is editable")
        }
        window.orderOut(nil)

        // 2. Pasted text goes through the same load path as everything else.
        let pb = NSPasteboard(name: NSPasteboard.Name("pace.selftest"))
        pb.clearContents()
        pb.setString("Hello there, this is take one.\n\n[look at camera] And this is take two, said slowly.\n\n\nThird take.", forType: .string)
        check(state.pasteFromClipboard(pb), "paste from clipboard loads the script")
        check(state.fileURL == nil, "pasted script is untitled (no file behind it)")
        check(state.edited, "pasted script counts as unsaved, so Save asks where")
        check(state.script.beats.count == 3, "blank lines still split takes (got \(state.script.beats.count))")
        let spoken = state.script.spoken.map { $0.key.lowercased() }
        check(!spoken.contains("look") && !spoken.contains("camera"), "[bracket] notes are never waited on")
        check(spoken.contains("slowly"), "words after the bracket note are still spoken")
        pb.clearContents(); pb.setString("   \n", forType: .string)
        check(!state.pasteFromClipboard(pb), "empty clipboard changes nothing")
        check(state.script.beats.count == 3, "script kept after an empty paste")

        // 3. Drops: text, and a file.
        pb.clearContents(); pb.setString("Dropped words here.\n\nSecond dropped take.", forType: .string)
        state.loadText("", untitled: false)
        check(state.handleDrop(pb) && state.script.beats.count == 2, "dropped text loads as the script")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pace-selftest-\(getpid())")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("drop.txt")
        try? "File take one.\n\nFile take two.\n\nFile take three.".write(to: file, atomically: true, encoding: .utf8)
        state.loadText("", untitled: false)
        pb.clearContents(); pb.writeObjects([file as NSURL])
        check(AppState.canAcceptDrop(pb), "a .txt file is accepted for dropping")
        check(state.handleDrop(pb) && state.script.beats.count == 3 && state.fileURL == file, "dropped .txt file loads as the script")
        let rtf = dir.appendingPathComponent("drop.rtf")
        try? NSAttributedString(string: "Rich one\nRich two").data(from: NSRange(location: 0, length: 17),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]).write(to: rtf)
        pb.clearContents(); pb.writeObjects([rtf as NSURL])
        check(state.handleDrop(pb) && state.script.beats.count == 2, "dropped .rtf file loads as the script")
        let png = dir.appendingPathComponent("pic.png")
        pb.clearContents(); pb.writeObjects([png as NSURL])
        check(!AppState.canAcceptDrop(pb), "other file types are refused")
        try? FileManager.default.removeItem(at: file)
        try? FileManager.default.removeItem(at: rtf)
        try? FileManager.default.removeItem(at: dir)
        return failures == 0 ? 0 : 1
    }
}
