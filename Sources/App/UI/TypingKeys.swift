import AppKit

/// Plain keys (Space, Return, digits, letters, arrows) are also button shortcuts in several windows. While a field has
/// the cursor they belong to the field: typing "30" must not switch a camera, Space in a name must not cut.
@MainActor enum TypingKeys {
    /// true = a field is being typed in and got the key; the button must not act. A mouse click is never taken.
    static func toField() -> Bool {
        forward(NSApp.currentEvent, to: NSApp.keyWindow?.firstResponder)
    }

    /// The real event goes to the field, so Return submits, arrows move and the Korean input method composes as usual.
    static func forward(_ event: NSEvent?, to responder: NSResponder?) -> Bool {
        guard let event, event.type == .keyDown, event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
              let field = responder as? NSTextView, field.isEditable else { return false }
        field.keyDown(with: event)
        return true
    }

    // MARK: Leaving a one-line field

    /// A name typed and confirmed: Space / Return must cut again. In these windows Return and Esc (and a click on
    /// anything but a text field) take the cursor out of a one-line field. Multi-line editors keep theirs.
    static let leavingWindows: Set<String> = ["main", "replay", "videocue", "multilayouts", "audioplayer", "toolviewer"]

    enum Ending { case enter, escape }

    /// `composing`: the input method held unfinished text when the key came. `submitted`: the field ended editing.
    /// A Return / Esc that only confirms or cancels a Korean syllable leaves the cursor where it is.
    static func leaves(_ key: Ending, oneLine: Bool, composing: Bool, submitted: Bool) -> Bool {
        guard oneLine else { return false }
        return !composing || (key == .enter && submitted)
    }

    /// Return / Enter / Esc in a one-line field: the field gets the key, then loses the cursor. true = the key is used
    /// up, so it can never also press Quick Play or TAKE.
    static func end(_ event: NSEvent, in responder: NSResponder?, release: () -> Void) -> Bool {
        guard event.type == .keyDown, event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
              let key: Ending = event.keyCode == 36 || event.keyCode == 76 ? .enter : event.keyCode == 53 ? .escape : nil,
              let field = responder as? NSTextView, field.isFieldEditor else { return false }
        let composing = field.hasMarkedText()
        let ended = Flag()
        let watch = [NSText.didEndEditingNotification, NSControl.textDidEndEditingNotification].map {
            NotificationCenter.default.addObserver(forName: $0, object: nil, queue: nil) { _ in ended.set = true }
        }
        field.keyDown(with: event)
        watch.forEach(NotificationCenter.default.removeObserver)
        if leaves(key, oneLine: true, composing: composing, submitted: ended.set) { release() }
        return true
    }

    private final class Flag: @unchecked Sendable { var set = false }

    /// A click there goes on editing (or starts editing another field).
    static func isText(_ view: NSView?) -> Bool {
        var v = view
        while let now = v {
            if now is NSTextView { return true }
            if let f = now as? NSTextField, f.isEditable || f.isSelectable { return true }
            v = now.superview
        }
        return false
    }

    private static var monitor: Any?
    private static var used: UInt16?      // the key that left a field: its auto-repeat must not reach a button either

    static func install(windowID: @escaping (NSWindow?) -> String?) {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { ev in
            if ev.type == .keyDown {
                if ev.isARepeat && ev.keyCode == used { return nil }
                used = nil
            }
            guard let w = ev.window, let id = windowID(w), leavingWindows.contains(id) else { return ev }
            if ev.type == .keyDown {
                guard end(ev, in: w.firstResponder, release: { w.makeFirstResponder(nil) }) else { return ev }
                used = ev.keyCode
                return nil
            }
            if let field = w.firstResponder as? NSTextView, field.isFieldEditor,
               !isText(w.contentView?.superview?.hitTest(ev.locationInWindow)) {
                w.makeFirstResponder(nil)
            }
            return ev
        }
    }
}
