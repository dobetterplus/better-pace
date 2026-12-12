import AppKit
import SwiftUI

/// Borderless windows can't take keyboard focus unless told they may.
final class PrompterWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static weak var shared: AppDelegate?

    let state = AppState.shared
    private var controlWindow: NSWindow!
    private var prompterWindow: PrompterWindow!
    private var prompterView: PrompterView!
    private var pendingOpen: URL?
    private var screenSignature = ""

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        buildMenu()

        prompterView = PrompterView(state: state)
        state.prompter = prompterView
        prompterWindow = PrompterWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 650),
                                        styleMask: [.titled, .resizable, .closable, .miniaturizable],
                                        backing: .buffered, defer: false)
        prompterWindow.title = "Better Pace — Glass"
        prompterWindow.contentView = prompterView
        prompterWindow.backgroundColor = .black
        prompterWindow.isReleasedWhenClosed = false

        controlWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1060, height: 760),
                                 styleMask: [.titled, .resizable, .closable, .miniaturizable, .fullSizeContentView],
                                 backing: .buffered, defer: false)
        controlWindow.title = "Better Pace"
        controlWindow.titleVisibility = .hidden
        controlWindow.titlebarAppearsTransparent = true
        controlWindow.backgroundColor = Theme.canvasNS   // follows the system light/dark appearance
        controlWindow.contentMinSize = NSSize(width: 900, height: 620)
        // An empty unified toolbar makes the title bar 52pt tall so the window buttons sit
        // centered in Pace's own top bar.
        controlWindow.toolbar = NSToolbar(identifier: "PaceToolbar")
        controlWindow.toolbarStyle = .unified
        let hosting = DropHostingView(rootView: ControlView(state: state))
        hosting.state = state
        controlWindow.contentView = hosting
        Theme.registerFonts()
        controlWindow.setFrameAutosaveName("PaceControl")
        if !controlWindow.setFrameUsingName("PaceControl") { controlWindow.center() }
        controlWindow.isReleasedWhenClosed = false
        controlWindow.delegate = self   // asks about unsaved script edits before closing
        // The control window is the app: closing it quits Pace (the glass window goes with it).
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: controlWindow,
                                               queue: .main) { _ in
            MainActor.assumeIsolated { NSApp.terminate(nil) }
        }

        installKeys()
        installClickFocus()
        // Fires for real display changes AND for the Dock or menu bar resizing; only the first matters.
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        }
        // Dragging the glass window onto the prompter display snaps it to fill that display.
        NotificationCenter.default.addObserver(forName: NSWindow.didChangeScreenNotification,
                                               object: prompterWindow, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.snapIfDraggedOntoGlass() }
        }

        // Launch arguments: --script <file>  --test-audio <file>  --log <file>
        let args = CommandLine.arguments
        func arg(_ name: String) -> String? {
            guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        if let url = pendingOpen {
            state.open(url)
        } else if let path = arg("--script") {
            state.open(URL(fileURLWithPath: path))
        } else if let last = UserDefaults.standard.string(forKey: "lastScript"),
                  FileManager.default.fileExists(atPath: last) {
            state.open(URL(fileURLWithPath: last))
        } else {
            state.prompter?.rebuild()
        }

        screenSignature = currentScreenSignature()
        if let glass = namedGlass() {
            fill(glass)
        } else {
            fill(nil)
            prompterWindow.orderFront(nil)
        }
        controlWindow.makeKeyAndOrderFront(nil)   // the control window stays in front
        NSApp.activate()
        if state.text.isEmpty { focusEditor() }   // nothing open yet: the cursor starts in the script box

        if args.contains("--test-mic") {
            state.beginTestLog(arg("--log") ?? NSTemporaryDirectory() + "pace-test.log")
            state.startListening(.microphone)
        }
        if let audio = arg("--test-audio") {
            state.beginTestLog(arg("--log") ?? NSTemporaryDirectory() + "pace-test.log")
            state.listener.onFileFinished = { [weak self] in
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.state.logTest("DONE pos=\(self.state.pos)/\(self.state.script.spoken.count)")
                        NSApp.terminate(nil)
                    }
                }
            }
            state.startListening(.file(URL(fileURLWithPath: audio)))
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        if controlWindow == nil { pendingOpen = url } else if state.confirmDiscardChanges() { state.open(url) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        state.confirmDiscardChanges() ? .terminateNow : .terminateCancel
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender !== controlWindow || state.confirmDiscardChanges()
    }

    /// Clicking Pace in the Dock (or opening it again) always brings the control window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controlWindow.makeKeyAndOrderFront(nil)
        return true
    }

    // MARK: - Prompter placement

    private func currentScreenSignature() -> String {
        NSScreen.screens.map { "\($0.displayID):\(NSStringFromRect($0.frame))" }.sorted().joined(separator: "|")
    }

    /// A display whose name says it's a teleprompter (Chris's is "Prompter XL").
    private func namedGlass() -> NSScreen? {
        NSScreen.screens.first { $0.localizedName.localizedCaseInsensitiveContains("prompter") }
    }

    /// The display Chris last sent the glass to, if it's plugged in and isn't the control window's.
    private func rememberedGlass() -> NSScreen? {
        guard let name = UserDefaults.standard.string(forKey: "glassDisplay") else { return nil }
        return NSScreen.screens.first { $0.localizedName == name && $0.displayID != controlWindow.screen?.displayID }
    }

    private func isGlass(_ screen: NSScreen) -> Bool {
        screen.displayID == namedGlass()?.displayID || screen.displayID == rememberedGlass()?.displayID
    }

    /// Fills `screen` edge to edge with the borderless glass, or (nil) puts the glass in a normal window.
    private func fill(_ screen: NSScreen?) {
        if let screen {
            if prompterWindow.isMiniaturized { prompterWindow.deminiaturize(nil) }
            prompterWindow.styleMask = [.borderless]
            prompterWindow.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
            prompterWindow.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            prompterWindow.setFrame(screen.frame, display: true)
            prompterWindow.orderFront(nil)
        } else {
            let wasFilled = state.glassFilled || prompterWindow.styleMask.contains(.borderless)
            prompterWindow.styleMask = [.titled, .resizable, .closable, .miniaturizable]
            prompterWindow.title = "Better Pace — Glass"
            prompterWindow.level = .normal
            prompterWindow.collectionBehavior = []
            if wasFilled || !prompterWindow.isVisible {
                let main = (controlWindow.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1400, height: 900)
                prompterWindow.setFrame(NSRect(x: main.minX + 40, y: main.maxY - 700, width: 1100, height: 650), display: true)
            }
        }
        state.glassFilled = screen != nil
        state.prompter?.rebuild()
    }

    /// Displays plugged in, unplugged or resized. Dock and menu bar changes are ignored, and a
    /// minimized or closed glass window is left alone unless the prompter itself just appeared.
    private func screensChanged() {
        let signature = currentScreenSignature()
        guard signature != screenSignature else { return }
        screenSignature = signature
        if let glass = namedGlass() ?? (state.glassFilled ? rememberedGlass() : nil) {
            fill(glass)
        } else if state.glassFilled {
            fill(nil)   // the glass display went away: back to a window, where it was
        }
    }

    private func snapIfDraggedOntoGlass() {
        guard !state.glassFilled, let screen = prompterWindow.screen, isGlass(screen) else { return }
        // Wait for the mouse to let go so the window isn't yanked mid-drag.
        if NSEvent.pressedMouseButtons != 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                MainActor.assumeIsolated { self?.snapIfDraggedOntoGlass() }
            }
            return
        }
        fill(screen)
    }

    /// SEND TO GLASS: the prompter display if there is one; else the display the glass window was
    /// dragged to; else the one used last time; else the only other display. Remembered for next time.
    func placePrompter() {
        let others = NSScreen.screens.filter { $0.displayID != controlWindow.screen?.displayID }
        let dragged = prompterWindow.screen.flatMap { s in others.contains { $0.displayID == s.displayID } ? s : nil }
        let target = namedGlass() ?? dragged ?? rememberedGlass() ?? (others.count == 1 ? others[0] : nil)
        guard let target else {
            fill(nil)
            if prompterWindow.isMiniaturized { prompterWindow.deminiaturize(nil) }
            prompterWindow.orderFront(nil)
            state.status = "Only one display is connected, so the glass is in a window. Plug in the prompter and press Send to Glass."
            return
        }
        if !target.localizedName.localizedCaseInsensitiveContains("prompter") {
            UserDefaults.standard.set(target.localizedName, forKey: "glassDisplay")
        }
        fill(target)
        state.status = "Glass is filling \(target.localizedName)."
    }

    /// Takes the glass off its display and back into a normal window (and forgets that display).
    func glassToWindow() {
        UserDefaults.standard.removeObject(forKey: "glassDisplay")
        fill(nil)
        prompterWindow.orderFront(nil)
        state.status = "Glass is in a window. Send to Glass puts it back."
    }

    // MARK: - Keyboard

    /// Clicking anything outside the script editor (a slider, a button, a take) takes the typing
    /// cursor out of the editor, so Space and the arrows drive the prompter again.
    private func installClickFocus() {
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            MainActor.assumeIsolated { self?.leaveEditorIfClickedElsewhere(event) }
            return event
        }
    }

    private func leaveEditorIfClickedElsewhere(_ event: NSEvent) {
        guard event.window === controlWindow, let editor = controlWindow.firstResponder as? NSTextView,
              editor.isEditable, let frame = controlWindow.contentView?.superview else { return }
        if let hit = frame.hitTest(event.locationInWindow), hit.isDescendant(of: editor.enclosingScrollView ?? editor) { return }
        controlWindow.makeFirstResponder(nil)
    }

    private func installKeys() {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return MainActor.assumeIsolated { self.handle(event) ? nil : event }
        }
    }

    private func handle(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if mods == .command, event.charactersIgnoringModifiers?.lowercased() == "v",
           NSApp.keyWindow === controlWindow, controlWindow.attachedSheet == nil {
            // Cmd+V with the script box focused pastes into it as usual; anywhere else it replaces the script.
            if let editor = controlWindow.firstResponder as? NSTextView, editor.isEditable { return false }
            state.pasteFromClipboard()
            return true
        }
        if !event.modifierFlags.intersection([.command, .control, .option]).isEmpty { return false }
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.isEditable {
            if event.keyCode == 53 {   // Esc leaves the script editor
                NSApp.keyWindow?.makeFirstResponder(nil)
                return true
            }
            return false
        }
        switch event.keyCode {
        case 49, 125, 121: state.nudgeLine(1); return true  // space, down, page down (clickers, pedals)
        case 126, 116: state.nudgeLine(-1); return true     // up, page up
        case 124: state.nudgeWord(1); return true          // right
        case 123: state.nudgeWord(-1); return true         // left
        default: break
        }
        guard let ch = event.charactersIgnoringModifiers?.lowercased(), ch.count == 1 else { return false }
        switch ch {
        case "1", "2", "3", "4", "5", "6", "7", "8", "9":
            state.jump(toBeat: Int(ch)! - 1)
        case "0": state.jump(toBeat: 9)
        case "[": state.nextBeat(-1)
        case "]": state.nextBeat(1)
        case "p": state.toggleListening()
        case "m": state.mirror.toggle()
        case "u": state.undoJump()
        default: return false
        }
        return true
    }

    // MARK: - Menu

    private func buildMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Better Pace", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Better Pace", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit Better Pace", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(withTitle: "New Script", action: #selector(newScript), keyEquivalent: "n").target = self
        fileMenu.addItem(withTitle: "Open Script…", action: #selector(openScript), keyEquivalent: "o").target = self
        fileMenu.addItem(withTitle: "Save", action: #selector(saveScript), keyEquivalent: "s").target = self
        fileItem.submenu = fileMenu
        main.addItem(fileItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(pasteMenu), keyEquivalent: "v").target = self
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        main.addItem(editItem)

        let promptItem = NSMenuItem()
        let promptMenu = NSMenu(title: "Prompter")
        promptMenu.addItem(withTitle: "Start / Stop Listening", action: #selector(toggleListening), keyEquivalent: "\r").target = self
        promptMenu.addItem(withTitle: "Back to Top", action: #selector(resetScript), keyEquivalent: "r").target = self
        promptMenu.addItem(withTitle: "Mirror Glass", action: #selector(toggleMirror), keyEquivalent: "M").target = self
        promptMenu.addItem(withTitle: "Send Prompter to Glass", action: #selector(sendToGlass), keyEquivalent: "g").target = self
        promptMenu.addItem(withTitle: "Glass in a Window", action: #selector(glassWindowed), keyEquivalent: "G").target = self
        promptItem.submenu = promptMenu
        main.addItem(promptItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Show Control Window", action: #selector(showControl), keyEquivalent: "1").target = self
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = main
    }

    /// Puts the typing cursor in the script box.
    func focusEditor() {
        func find(_ v: NSView) -> NSTextView? {
            if let t = v as? ScriptTextView { return t }
            for s in v.subviews { if let t = find(s) { return t } }
            return nil
        }
        if let root = controlWindow.contentView, let tv = find(root) { controlWindow.makeFirstResponder(tv) }
    }

    /// Edit > Paste: into the script box when it has the cursor, otherwise it replaces the script.
    @objc private func pasteMenu() {
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.isEditable { editor.paste(nil) }
        else if NSApp.keyWindow === controlWindow { state.pasteFromClipboard() }
    }
    @objc private func newScript() { state.newScript() }
    @objc private func openScript() { state.showOpenPanel() }
    @objc private func saveScript() { state.save() }
    @objc private func toggleListening() { state.toggleListening() }
    @objc private func resetScript() { state.reset() }
    @objc private func toggleMirror() { state.mirror.toggle() }
    @objc private func sendToGlass() { placePrompter() }
    @objc private func glassWindowed() { glassToWindow() }
    @objc private func showControl() { controlWindow.makeKeyAndOrderFront(nil) }
}
