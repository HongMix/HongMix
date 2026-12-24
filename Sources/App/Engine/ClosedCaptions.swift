import Foundation

/// 3.0.2 (#143, basvcds): finished Live Captions lines → CEA-608 in the H.264 of the outputs that have
/// "Embed closed captions (CC)" on. Works whatever is on Program (the caption engine only needs to run).
/// Main thread only (the caption engine calls it there; outputs start and stop there).
final class ClosedCaptionFeed {
    /// A line is skipped instead of queued when this much 608 data is already waiting, so captions never
    /// drift further and further behind the show.
    static let backlogSeconds = 6.0
    static var backlogPairs: Int { Int(backlogSeconds * 30000.0 / 1001.0) }

    weak var engine: SwitcherEngine?
    /// Per output: when its last line went out (the editor shows "last line sent N s ago").
    private(set) var lastSent: [UUID: Date] = [:]
    private(set) var skipped = 0
    private(set) var sentLines = 0

    // translation for "Translation" outputs, one line at a time and in order
    private var toTranslate: [String] = []
    private var translating = false
    /// Bumped by a clear: a translation that was on its way from before it is dropped (it would stay on screen).
    private var clearGen = 0
    /// One line is at most this many characters (3 rows of 32): a long recogniser result keeps its end, so
    /// captions can't fall far behind the picture.
    static let maxLineChars = 96

    /// Test hook (TestCaptionLine): lines arrive without the recogniser, so the editor counts captions as running.
    static var testCaptionsRunning = false

    enum Source: String { case original, translation }

    /// What an output would send now, for its editor: nil = it can send, else why not.
    enum Blocker: Equatable { case codec, captionsOff, language(String), translationOff }

    static func blocker(for c: OutputConfig, captions: CaptionEngine) -> Blocker? {
        guard c.ccSupported else { return .codec }
        if c.ccSource == Source.translation.rawValue {
            guard let t = captions.ccTranslationTarget else { return .translationOff }
            if !CEA608.supports(language: t) { return .language(t) }
        } else if !CEA608.supports(language: captions.settings.language) {
            return .language(captions.settings.language)
        }
        return captions.running || testCaptionsRunning ? nil : .captionsOff
    }

    /// A finished (final) line from the recogniser.
    func finished(_ text: String) {
        guard let e = engine else { return }
        let outs = e.outputs.filter { $0.ccActive && !e.showsDelay($0) }
        guard !outs.isEmpty else { return }
        let original = outs.filter { $0.config.ccSource != Source.translation.rawValue }
        if !original.isEmpty, CEA608.supports(language: e.captions.settings.language) { send(text, to: original) }
        if outs.contains(where: { $0.config.ccSource == Source.translation.rawValue }),
           let t = e.captions.ccTranslationTarget, CEA608.supports(language: t) {
            toTranslate.append(text)
            if toTranslate.count > 3 { toTranslate.removeFirst(toTranslate.count - 3); skipped += 1 }   // far behind: keep the newest
            translateNext()
        }
    }

    /// The caption was cleared (silence, or Clear in the captions window).
    func cleared() {
        guard let e = engine else { return }
        clearGen += 1
        toTranslate.removeAll()
        for o in e.outputs where o.ccActive { _ = o.pushCC(CEA608.clearPairs(), force: true) }   // 2 pairs: never skipped
    }

    private func translateNext() {
        guard !translating, !toTranslate.isEmpty, let e = engine else { return }
        translating = true
        let line = toTranslate.removeFirst(), gen = clearGen
        e.captions.translateLine(line) { [weak self] tr in
            guard let self else { return }
            self.translating = false
            if let tr, gen == self.clearGen, let e = self.engine {
                self.send(tr, to: e.outputs.filter { $0.ccActive && $0.config.ccSource == Source.translation.rawValue })
            }
            self.translateNext()
        }
    }

    private func send(_ text: String, to outs: [OutputChannel]) {
        var text = text
        if text.count > Self.maxLineChars {
            let tail = String(text.suffix(Self.maxLineChars))
            text = tail.firstIndex(of: " ").map { String(tail[tail.index(after: $0)...]) } ?? tail
        }
        let pairs = CEA608.encodeLine(text, start: true)
        guard !pairs.isEmpty else { return }
        var any = false
        // whatever sends (live, translated, test): an output with a delayed picture gets none, the words would run ahead of it
        for o in outs where engine?.showsDelay(o) != true {
            switch o.pushCC(pairs) {
            case .sent: lastSent[o.config.id] = Date(); any = true
            case .skipped: skipped += 1
            case .off: break
            }
        }
        if any { sentLines += 1 }
    }
}
