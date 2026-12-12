import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var text = "" { didSet { if text != oldValue { textEdited() } } }
    @Published private(set) var script = Script()
    @Published private(set) var pos = 0
    @Published private(set) var listening = false { didSet { prompter?.needsDisplay = true; updateAwake() } }
    /// True while the glass fills a display (the prompter) rather than sitting in a window.
    @Published var glassFilled = false { didSet { updateAwake() } }
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var fileURL: URL?
    @Published private(set) var edited = false
    @Published var heard = ""
    @Published var status = "Open a script, then press Start and begin reading."
    @Published var level: Float = 0
    @Published var micName = Listener.defaultInputName() ?? "No microphone found"

    @Published var fontSize: Double = AppState.stored("fontSize", 72) {
        didSet { UserDefaults.standard.set(fontSize, forKey: "fontSize"); prompter?.rebuild() }
    }
    /// Text column width as a share of the glass width; the column stays centered.
    @Published var lineWidth: Double = AppState.stored("lineWidth", 0.86) {
        didSet { UserDefaults.standard.set(lineWidth, forKey: "lineWidth"); prompter?.relayout() }
    }
    @Published var marker: Double = AppState.stored("marker", 0.33) {
        didSet { UserDefaults.standard.set(marker, forKey: "marker"); prompter?.needsDisplay = true }
    }
    /// How the lines sit inside the text column on the glass: "left", "center" or "right".
    @Published var align: String = UserDefaults.standard.string(forKey: "align") ?? "left" {
        didSet { UserDefaults.standard.set(align, forKey: "align"); prompter?.rebuild() }
    }
    @Published var mirror: Bool = UserDefaults.standard.bool(forKey: "mirror") {
        didSet { UserDefaults.standard.set(mirror, forKey: "mirror"); prompter?.needsDisplay = true }
    }

    weak var prompter: PrompterView?
    let listener = Listener()

    private var loading = false
    private var reparseWork: DispatchWorkItem?
    private var clock: Timer?
    private var clockStarted: Date?
    private var clockBanked: TimeInterval = 0
    private var lastHeardKeys: [String] = []
    private var undoPos: Int?
    private var restartWork: DispatchWorkItem?
    private var lastAutoRestart = Date.distantPast
    private var awake: NSObjectProtocol?

    // Test mode (used to check voice following against a recording).
    var testLog: FileHandle?
    private var testStart = Date()
    private var lastLevelLog = Date.distantPast

    private static func stored(_ key: String, _ fallback: Double) -> Double {
        UserDefaults.standard.object(forKey: key) as? Double ?? fallback
    }

    init() {
        listener.onWords = { [weak self] words in self?.heardWords(words) }
        listener.onLevel = { [weak self] level in
            guard let self else { return }
            self.level = level
            if self.testLog != nil, Date().timeIntervalSince(self.lastLevelLog) > 2 {
                self.lastLevelLog = Date()
                self.logTest(String(format: "LEVEL %.2f", level))
            }
        }
        // Mic plugged/unplugged mid-session: the audio engine stops, so start listening again.
        // These come in bursts, so wait for things to settle first.
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.listening, self.testLog == nil else { return }
                self.restartWork?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    guard let self, self.listening else { return }
                    self.stopListening()
                    self.startListening(.microphone)
                }
                self.restartWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
            }
        }
        listener.onStatus = { [weak self] message in self?.status = message; self?.logTest("NOTE \(message)") }
        // The speech engine quit by itself: stop showing ON AIR, and try once to start again.
        listener.onEnded = { [weak self] reason in
            guard let self, self.listening else { return }
            self.logTest("ENDED \(reason)")
            self.stopListening()
            if self.testLog == nil, Date().timeIntervalSince(self.lastAutoRestart) > 30 {
                self.lastAutoRestart = Date()
                self.startListening(.microphone)
            } else {
                self.status = "Speech recognition stopped (\(reason)). Press GO to start again."
            }
        }
        // Keep the mic name current when Chris plugs in or picks a different input.
        Listener.watchInputDevices { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.refreshMicName() } }
        }
    }

    // MARK: - Script

    var currentBeat: Int {
        script.beats.lastIndex(where: { $0.firstSpoken <= pos && $0.firstSpoken < script.spoken.count }) ?? 0
    }

    /// End (UTF-16) of the last word already read, 0 if none.
    var readCharEnd: Int {
        guard pos > 0, !script.spoken.isEmpty else { return 0 }
        let r = script.spoken[min(pos, script.spoken.count) - 1].range
        return r.location + r.length
    }

    var nextWordRange: NSRange? {
        pos < script.spoken.count ? script.spoken[pos].range : nil
    }

    /// Where the glass should hold at the reading line.
    var focusCharLocation: Int {
        if pos < script.spoken.count { return script.spoken[pos].range.location }
        return script.spoken.last?.range.location ?? 0
    }

    func open(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        var loaded: String?
        if ["docx", "doc", "rtf", "rtfd"].contains(ext) {
            // Word paragraphs become beats separated by blank lines.
            if let attr = try? NSAttributedString(url: url, options: [:], documentAttributes: nil) {
                loaded = attr.string
                    .components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                    .joined(separator: "\n\n")
            }
        } else {
            loaded = (try? String(contentsOf: url, encoding: .utf8))
                ?? (try? String(contentsOf: url, encoding: .windowsCP1252))
        }
        guard let loaded else {
            status = "Couldn't open \(url.lastPathComponent)."
            return
        }
        loading = true
        text = loaded
        loading = false
        reparse()
        fileURL = url
        edited = false
        UserDefaults.standard.set(url.path, forKey: "lastScript")
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
        reset()
        status = "Loaded \(url.lastPathComponent): \(script.beats.count) beats."
    }

    /// Puts pasted or dropped text in as the script, with no file behind it yet ("untitled").
    func loadText(_ new: String, untitled: Bool = true) {
        loading = true
        text = new
        loading = false
        reparse()
        fileURL = nil
        edited = untitled && !new.isEmpty
        reset()
        status = new.isEmpty ? "New empty script." : "Pasted script: \(script.beats.count) beats. Save keeps it as a file."
    }

    static let scriptExtensions: Set<String> = ["txt", "text", "md", "rtf", "rtfd", "docx", "doc"]

    private static func droppedFile(_ pb: NSPasteboard) -> URL? {
        let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return urls?.first
    }

    static func canAcceptDrop(_ pb: NSPasteboard) -> Bool {
        if let url = droppedFile(pb) { return scriptExtensions.contains(url.pathExtension.lowercased()) }
        return !(pb.string(forType: .string) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Text or a .txt/.rtf/.docx file dropped on the window: loads it as the script.
    @discardableResult
    func handleDrop(_ pb: NSPasteboard) -> Bool {
        guard Self.canAcceptDrop(pb) else {
            status = "Drop plain text or a .txt, .rtf or .docx file."
            return false
        }
        guard confirmDiscardChanges() else { return false }
        if let url = Self.droppedFile(pb) { open(url) } else { loadText(pb.string(forType: .string) ?? "") }
        return true
    }

    /// The Paste button, and Cmd+V when the script box isn't focused: the clipboard's text becomes the script.
    @discardableResult
    func pasteFromClipboard(_ pb: NSPasteboard = .general) -> Bool {
        guard let clip = pb.string(forType: .string),
              !clip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            status = "Nothing to paste: copy your script text first."
            return false
        }
        guard confirmDiscardChanges() else { return false }
        loadText(clip)
        return true
    }

    /// The New button: an empty script, cursor in the box.
    func newScript() {
        guard confirmDiscardChanges() else { return }
        loadText("", untitled: false)
        AppDelegate.shared?.focusEditor()
    }

    func showOpenPanel() {
        guard confirmDiscardChanges() else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, .rtf] + [UTType(filenameExtension: "docx")].compactMap { $0 }
        panel.directoryURL = fileURL?.deletingLastPathComponent()
            ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    func save() {
        if let url = fileURL, url.pathExtension.lowercased() == "txt" {
            write(to: url)
        } else {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.plainText]
            panel.nameFieldStringValue = (fileURL?.deletingPathExtension().lastPathComponent ?? "Script") + ".txt"
            panel.directoryURL = fileURL?.deletingLastPathComponent()
            if panel.runModal() == .OK, let url = panel.url {
                write(to: url)
                guard !edited else { return }
                fileURL = url
                UserDefaults.standard.set(url.path, forKey: "lastScript")
                NSDocumentController.shared.noteNewRecentDocumentURL(url)
            }
        }
    }

    /// Asks before unsaved script edits get thrown away (Open, Close, Quit). False means Chris cancelled.
    func confirmDiscardChanges() -> Bool {
        guard edited, testLog == nil else { return true }
        let alert = NSAlert()
        alert.messageText = "Save your script changes?"
        alert.informativeText = "\(fileURL?.lastPathComponent ?? "This script") has edits that aren't saved yet."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Don't Save")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            save()
            return !edited
        case .alertSecondButtonReturn:
            edited = false
            return true
        default:
            return false
        }
    }

    private func write(to url: URL) {
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            edited = false
            status = "Saved \(url.lastPathComponent)."
        } catch {
            status = "Couldn't save: \(error.localizedDescription)"
        }
    }

    private func textEdited() {
        guard !loading else { return }
        edited = true
        reparseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.reparse() }
        reparseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    private func reparse() {
        script = Script.parse(text)
        listener.contextualStrings = script.contextualStrings
        pos = min(pos, script.spoken.count)
        prompter?.rebuild()
    }

    // MARK: - Moving through the script

    private func move(to newPos: Int, byVoice: Bool) {
        let clamped = max(0, min(newPos, script.spoken.count))
        guard clamped != pos else { return }
        pos = clamped
        if !byVoice {
            undoPos = nil
            forgetHeard()
        }
        prompter?.progressChanged()
    }

    /// After a manual jump, old words mustn't drag the prompter (or block the next match).
    private func forgetHeard() {
        listener.resetTranscript()
        lastHeardKeys = []
        heard = ""
    }

    /// Goes back to where it was before the last big voice jump (if the tracker guessed wrong).
    func undoJump() {
        guard let back = undoPos else { status = "No voice jump to undo."; return }
        move(to: back, byVoice: false)
        status = "Jump undone."
    }

    func jump(toBeat index: Int) {
        guard script.beats.indices.contains(index) else { return }
        move(to: script.beats[index].firstSpoken, byVoice: false)
        status = "Beat \(index + 1)."
    }

    func nextBeat(_ delta: Int) { jump(toBeat: max(0, min(script.beats.count - 1, currentBeat + delta))) }
    func nudgeWord(_ delta: Int) { move(to: pos + delta, byVoice: false) }

    func nudgeLine(_ delta: Int) {
        guard let target = prompter?.spokenIndex(lineDelta: delta, from: pos) else { return }
        move(to: target, byVoice: false)
    }

    func reset() {
        pos = 0
        undoPos = nil
        forgetHeard()
        clockBanked = 0
        clockStarted = listening ? Date() : nil
        elapsed = 0
        prompter?.progressChanged(snap: true)
    }

    // MARK: - Listening

    func toggleListening() { listening ? stopListening() : startListening(.microphone) }

    private var starting = false

    func startListening(_ source: Listener.Source) {
        guard !listening, !starting else { return }
        NSApp.keyWindow?.makeFirstResponder(nil)
        starting = true
        let begin = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                defer { self.starting = false }
                do {
                    self.status = "Getting ready to listen…"
                    self.listener.contextualStrings = self.script.contextualStrings
                    try await self.listener.start(source)
                    self.listening = true
                    self.lastHeardKeys = []
                    self.refreshMicName()
                    self.status = "Listening. Start reading; it follows you."
                    self.clockStarted = Date()
                    self.clock = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                        MainActor.assumeIsolated { self?.tickClock() }
                    }
                    self.logTest("START words=\(self.script.spoken.count)")
                } catch {
                    self.status = error.localizedDescription
                    self.logTest("ERROR \(error.localizedDescription)")
                }
            }
        }
        if case .file = source { begin(); return }
        status = "Asking macOS for microphone permission…"
        Listener.requestMicPermission { [weak self] problem in
            if let problem { self?.status = problem; self?.starting = false; return }
            begin()
        }
    }

    func stopListening() {
        guard listening else { return }
        listener.stop()
        listening = false
        level = 0
        clock?.invalidate(); clock = nil
        if let started = clockStarted { clockBanked += Date().timeIntervalSince(started) }
        clockStarted = nil
        status = "Stopped. Press Start to pick up where you left off."
    }

    func refreshMicName() {
        micName = Listener.defaultInputName() ?? "No microphone found"
    }

    /// Keeps the Mac (and the glass) from dozing off mid-take: while listening, or while the glass fills a display.
    private func updateAwake() {
        let want = listening || glassFilled
        if want, awake == nil {
            awake = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated],
                                                          reason: "Better Pace is prompting")
        } else if !want, let token = awake {
            ProcessInfo.processInfo.endActivity(token)
            awake = nil
        }
    }

    private func tickClock() {
        elapsed = clockBanked + (clockStarted.map { Date().timeIntervalSince($0) } ?? 0)
    }

    private func heardWords(_ words: [String]) {
        heard = words.suffix(10).joined(separator: " ")
        let keys = words.flatMap { Script.keys(for: $0) }
        guard keys != lastHeardKeys else { return }
        lastHeardKeys = keys
        logTest("HEARD …\(keys.suffix(6).joined(separator: " "))")
        guard let newPos = Tracker.advance(pos: pos, heard: keys, spoken: script.spoken,
                                           beatStarts: script.beatStarts) else { return }
        let from = pos
        move(to: newPos, byVoice: true)
        if abs(newPos - from) > 8 { undoPos = from }
        if newPos < from { status = "Retake: back to take \(currentBeat + 1). (U undoes it.)" }
        let next = newPos < script.spoken.count ? script.spoken[newPos].key : "(end)"
        logTest("MOVE pos=\(newPos)/\(script.spoken.count) beat=\(currentBeat + 1) next=\(next)")
    }

    // MARK: - Snapshot mode

    var snapshotWordCount: Int { script.spoken.count }
    var snapshotBeatCount: Int { script.beats.count }

    /// Loads a script for `--snapshot` without touching saved settings or the recent-files list.
    func loadForSnapshot(_ url: URL?) {
        guard let url, let loaded = try? String(contentsOf: url, encoding: .utf8) else { return }
        loading = true
        text = loaded
        loading = false
        reparse()
        fileURL = url
        edited = false
    }

    // MARK: - Test mode

    func beginTestLog(_ path: String) {
        FileManager.default.createFile(atPath: path, contents: nil)
        testLog = FileHandle(forWritingAtPath: path)
        testStart = Date()
    }

    func logTest(_ line: String) {
        guard let testLog else { return }
        let t = String(format: "%7.2f", Date().timeIntervalSince(testStart))
        testLog.write("\(t) \(line)\n".data(using: .utf8)!)
    }
}
