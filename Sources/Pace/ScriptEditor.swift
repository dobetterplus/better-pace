import AppKit
import SwiftUI

/// The script box: a plain text view that fills its whole card (so a click anywhere in it types),
/// takes pasted text, and accepts dropped text or script files.
struct ScriptEditor: NSViewRepresentable {
    @Binding var text: String
    let state: AppState

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        let tv = ScriptTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        tv.state = state
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.isRichText = false
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.textContainerInset = NSSize(width: 14, height: 14)
        let para = NSMutableParagraphStyle()
        para.lineSpacing = 4
        let font = NSFont(name: "Sora-Regular", size: 15) ?? NSFont.systemFont(ofSize: 15)
        tv.font = font
        tv.defaultParagraphStyle = para
        tv.textColor = Theme.dynNS(0x0B192C, 0xF5F8FF)
        tv.insertionPointColor = Theme.dynNS(0x1666BA, 0x9CCBF7)
        tv.typingAttributes = [.font: font, .paragraphStyle: para, .foregroundColor: tv.textColor!]
        tv.delegate = context.coordinator
        tv.string = text
        scroll.documentView = tv
        // Keep the text view at least as tall as the visible box, so clicking empty space still lands in it.
        scroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.clipResized(_:)),
                                               name: NSView.frameDidChangeNotification, object: scroll.contentView)
        context.coordinator.textView = tv
        context.coordinator.clipResized(nil)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = context.coordinator.textView, tv.string != text else { return }
        let sel = tv.selectedRange()
        tv.string = text
        tv.setSelectedRange(NSRange(location: min(sel.location, (text as NSString).length), length: 0))
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ScriptEditor
        weak var textView: ScriptTextView?
        init(_ parent: ScriptEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            parent.text = tv.string
        }

        @objc func clipResized(_ note: Notification?) {
            guard let tv = textView, let clip = tv.enclosingScrollView?.contentView else { return }
            tv.minSize = NSSize(width: 0, height: clip.bounds.height)
            if tv.frame.height < clip.bounds.height {
                tv.setFrameSize(NSSize(width: tv.frame.width, height: clip.bounds.height))
            }
        }
    }
}

final class ScriptTextView: NSTextView {
    weak var state: AppState?

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        AppState.canAcceptDrop(sender.draggingPasteboard) ? .copy : super.draggingEntered(sender)
    }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        AppState.canAcceptDrop(sender.draggingPasteboard) ? .copy : super.draggingUpdated(sender)
    }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        if AppState.canAcceptDrop(sender.draggingPasteboard) {
            return MainActor.assumeIsolated { state?.handleDrop(sender.draggingPasteboard) ?? false }
        }
        return super.performDragOperation(sender)
    }
}

/// The control window's hosting view: a drop anywhere on the window (outside the script box) loads the script too.
final class DropHostingView<Content: View>: NSHostingView<Content> {
    var state: AppState?
    required init(rootView: Content) {
        super.init(rootView: rootView)
        registerForDraggedTypes([.fileURL, .string])
    }
    @MainActor required dynamic init?(coder: NSCoder) { fatalError() }
    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        AppState.canAcceptDrop(sender.draggingPasteboard) ? .copy : []
    }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        AppState.canAcceptDrop(sender.draggingPasteboard) ? .copy : []
    }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        MainActor.assumeIsolated { state?.handleDrop(sender.draggingPasteboard) ?? false }
    }
}
