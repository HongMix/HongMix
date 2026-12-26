import Foundation
import AVFoundation
import Speech
#if canImport(Translation)
import Translation
#endif

/// Live captions: on-device speech recognition of a mixer bus (Master or A–G), shown in every
/// "Live Captions" title input, optionally translated, and written to an .srt file for the VOD.
final class CaptionEngine: ObservableObject {
    struct Settings: Codable, Equatable {
        var language = "ko-KR"
        var translateTo = ""            // "" = off, else e.g. "en", "es", "ja"
        var bus = 0                     // 0 Master, 1…7 A…G
        var saveSRT = true
        var clearAfter: Double = 4      // seconds of silence before the caption disappears
        var style = CaptionStyle()
        var engine = "auto"             // auto = SpeechAnalyzer (macOS 26+, long-form) · classic = SFSpeechRecognizer
        var minLineSeconds: Double = 1.5   // a new line pushes an old one out at most this often (0 = no pacing)
        var termsPath = ""              // glossary file ("" = built-in Korean list)
        var correctionsPath = ""        // corrections CSV ("" = built-in)
        var useGlossary = true

        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let d = Settings()
            language = c.value(.language, d.language)
            translateTo = c.value(.translateTo, d.translateTo)
            bus = c.value(.bus, d.bus)
            saveSRT = c.value(.saveSRT, d.saveSRT)
            clearAfter = c.value(.clearAfter, d.clearAfter)
            style = c.value(.style, d.style)
            engine = c.value(.engine, d.engine)
            minLineSeconds = c.value(.minLineSeconds, d.minLineSeconds)
            termsPath = c.value(.termsPath, d.termsPath)
            correctionsPath = c.value(.correctionsPath, d.correctionsPath)
            useGlossary = c.value(.useGlossary, d.useGlossary)
        }
    }

    @Published var settings = Settings() {
        didSet {
            save(); busIndex = settings.bus
            if settings.style != oldValue.style { revealedUpTo = (currentBase + 1) * 1000; rebuildRows() }
            if settings.translateTo != oldValue.translateTo || settings.language != oldValue.language {
                translationBroken = false; translationText = ""; translateGen += 1; pendingTranslation = nil
                pairCache = [:]; pairCacheOrder = []; resetPairs()
            }
            if settings.correctionsPath != oldValue.correctionsPath || settings.useGlossary != oldValue.useGlossary {
                loadCorrections()
            }
        }
    }
    /// Read by the render thread (plain Int; written on the main thread).
    private(set) var busIndex = 0
    @Published private(set) var running = false
    @Published private(set) var status = ""
    @Published private(set) var lastText = ""
    @Published private(set) var lastTranslation = ""
    /// 3.0.1: the last finished lines (newest first), for "add a correction" in the caption window.
    @Published private(set) var recentLines: [CaptionHistoryLine] = []

    /// Spoken languages: the ones macOS speech recognition offers (SFSpeechRecognizer; the new engine where it has
    /// the language). 2.8.5: all of Europe it covers, Southeast Asia and Chinese (Mandarin, Taiwan, Cantonese).
    static var languages: [(String, String)] { [
        ("ko-KR", L("한국어")), ("en-US", "English (US)"), ("en-GB", "English (UK)"), ("ja-JP", "日本語"),
        ("zh-CN", "中文 普通话 (简体)"), ("zh-TW", "中文 國語 (台灣)"), ("zh-HK", "中文 粵語 (香港)"), ("yue-CN", "粤语 (广东)"),
        // Europe
        ("de-DE", "Deutsch"), ("fr-FR", "Français"), ("es-ES", "Español (España)"), ("es-MX", "Español (México)"),
        ("it-IT", "Italiano"), ("pt-PT", "Português (Portugal)"), ("pt-BR", "Português (Brasil)"), ("nl-NL", "Nederlands"),
        ("ca-ES", "Català"), ("da-DK", "Dansk"), ("sv-SE", "Svenska"), ("nb-NO", "Norsk bokmål"), ("fi-FI", "Suomi"),
        ("pl-PL", "Polski"), ("cs-CZ", "Čeština"), ("sk-SK", "Slovenčina"), ("hu-HU", "Magyar"), ("ro-RO", "Română"),
        ("hr-HR", "Hrvatski"), ("el-GR", "Ελληνικά"), ("uk-UA", "Українська"), ("ru-RU", "Русский"), ("tr-TR", "Türkçe"),
        // Southeast Asia
        ("vi-VN", "Tiếng Việt"), ("th-TH", "ไทย"), ("id-ID", "Bahasa Indonesia"), ("ms-MY", "Bahasa Melayu"),
        ("en-PH", "English (Philippines)"), ("en-SG", "English (Singapore)"),
    ] }
    /// Translation targets: the languages Apple Translation offers.
    static var targets: [(String, String)] { [
        ("", L("번역 안 함")), ("en", "English"), ("ko", L("한국어")), ("ja", "日本語"),
        ("zh-Hans", "中文 (简体)"), ("zh-Hant", "中文 (繁體)"),
        ("de", "Deutsch"), ("fr", "Français"), ("es", "Español"), ("it", "Italiano"), ("pt", "Português"),
        ("nl", "Nederlands"), ("pl", "Polski"), ("uk", "Українська"), ("ru", "Русский"), ("tr", "Türkçe"),
        ("vi", "Tiếng Việt"), ("th", "ไทย"), ("id", "Bahasa Indonesia"),
    ] }

    /// The spoken language as a translation source: Chinese by script (Taiwan/Hong Kong = Traditional).
    static func translationSource(_ spoken: String) -> String {
        switch spoken {
        case "zh-TW", "zh-HK": return "zh-Hant"
        case "zh-CN": return "zh-Hans"
        default: return String(spoken.split(separator: "-").first ?? Substring(spoken))
        }
    }

    weak var engine: SwitcherEngine?
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var taskStarted = Date()
    private var segmentStart: TimeInterval = 0
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 1, interleaved: false)!

    // audio handed over from the render thread
    private let lock = NSLock()
    private var pending: [Float] = []
    private var feeding = false                  // render thread reads this (lock)
    private var pump: Timer?
    private var lastSpeech = Date()
    private var sessionStart = Date()
    private var srt: CaptionFile?
    private var closing: [CaptionFile] = []      // stopped, waiting for the recogniser's last words

    // caption rows (main thread)
    private var finals: [(seg: Int, text: String)] = []   // finished sentences (re-wrapped when the look changes)
    private var taskText = ""                     // transcript of the running recognition task
    private var committedChars = 0                // non-space characters of `taskText` already in `finals`
    private var lastVoice = Date.distantPast      // last time the audio itself was above the speech level
    private var currentBase = 1                   // segment number of the uncommitted text (row id = seg × 1000 + line)
    private var translationText = ""
    private var testClearWork: DispatchWorkItem?
    // recogniser health: never restart in a tight loop (each request costs the speech service a sandbox
    // extension; hundreds per second exhaust it and every request then fails with "Cannot allocate memory")
    private var onDevice = false                  // checked once per start (an XPC round trip — slow)
    private var analyzerBox: AnyObject?           // CaptionAnalyzerSession (macOS 26) while the new engine runs
    private var volatileText = ""                 // new engine: words not final yet (without the cleared ones)
    private var volatileCleared = 0               // non-space characters of the running sentence taken away by "clear"
    private var corrections: [(String, String)] = []
    private var revealedUpTo = Int.min            // reading pace: newest row id allowed on screen
    private var lastReveal = Date.distantPast
    private var paceTimer: Timer?
    /// Engine in use (shown in the captions window).
    @Published private(set) var engineLabel = ""
    private var failures = 0
    private var restartWork: DispatchWorkItem?

    init() {
        if let d = UserDefaults.standard.data(forKey: "captionSettings"),
           let s = try? JSONDecoder().decode(Settings.self, from: d) { settings = s }
        busIndex = settings.bus
        CaptionEngine.latestFrame = CaptionFrame(rows: [], style: settings.style)
        loadCorrections()
    }

    private func save() {
        if let d = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(d, forKey: "captionSettings") }
    }

    // MARK: render thread

    /// Called every tick with the chosen bus (interleaved stereo); cheap copy, mono mixdown.
    func feed(_ p: UnsafePointer<Float>, frames n: Int) {
        lock.lock()
        defer { lock.unlock() }
        guard feeding else { return }
        if pending.count > 48000 * 15 { pending.removeFirst(pending.count - 48000 * 15) }  // never grow unbounded
        pending.reserveCapacity(pending.count + n)
        for i in 0..<n { pending.append((p[i * 2] + p[i * 2 + 1]) * 0.5) }
    }

    var feedBus: Int { busIndex }

    // MARK: control (main thread)

    func start() {
        guard !running else { return }
        SFSpeechRecognizer.requestAuthorization { auth in
            DispatchQueue.main.async {
                guard auth == .authorized else {
                    self.status = L("음성 인식 권한이 필요합니다 (시스템 설정 → 개인정보 보호 및 보안 → 음성 인식)")
                    return
                }
                self.begin()
            }
        }
    }

    private func begin() {
        if settings.engine != "classic", #available(macOS 26.0, *) {
            let lang = settings.language
            Task { @MainActor in
                if await CaptionAnalyzerSession.supports(lang) { self.beginAnalyzer() } else { self.beginClassic() }
            }
            return
        }
        beginClassic()
    }

    private var glossaryTerms: [String] { settings.useGlossary ? CaptionGlossary.terms(path: settings.termsPath) : [] }

    /// Re-reads the corrections list (after the in-app editor saved it).
    func reloadCorrections() { loadCorrections() }

    private func loadCorrections() {
        corrections = settings.useGlossary ? CaptionGlossary.corrections(path: settings.correctionsPath) : []
    }

    private func startCommon() {
        running = true
        sessionStart = Date()
        openSRT()
        lock.lock(); feeding = true; pending.removeAll(); lock.unlock()
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.pumpAudio() }
        RunLoop.main.add(t, forMode: .common)
        pump = t
    }

    /// New engine: one continuous on-device session for the whole show.
    @available(macOS 26.0, *)
    private func beginAnalyzer() {
        guard !running else { return }
        failures = 0
        translationBroken = false
        let s = CaptionAnalyzerSession()
        s.onVolatile = { [weak self] t, a, b in self?.analyzerText(t, final: false, start: a, end: b) }
        s.onFinal = { [weak self] t, a, b in self?.analyzerText(t, final: true, start: a, end: b) }
        s.onError = { [weak self] msg in
            guard let self, self.running else { return }
            self.status = Lf("새 엔진 오류 — 기존 엔진으로 전환: %@", msg)
            self.switchToClassic()
        }
        analyzerBox = s
        startCommon()
        engineLabel = L("새 엔진 (장시간 · 맥 안에서 처리)")
        status = L("음성 인식 준비 중…")
        let lang = settings.language, terms = glossaryTerms
        Task { @MainActor in
            do {
                try await s.start(language: lang, terms: terms) { [weak self] st in self?.status = st }
                if self.running, self.analyzerBox === s { self.status = L("인식 중 (새 엔진 · 맥 안에서 처리)") }
            } catch {
                guard self.running, self.analyzerBox === s else { return }
                self.status = Lf("새 엔진을 시작하지 못해 기존 엔진으로 전환: %@", error.localizedDescription)
                self.switchToClassic()
            }
        }
    }

    private func switchToClassic() {
        if #available(macOS 26.0, *) { (analyzerBox as? CaptionAnalyzerSession)?.stop() }
        analyzerBox = nil
        srt?.writeOpen()                                // the sentence it broke off in
        volatileText = ""; volatileCleared = 0
        guard running, let r = SFSpeechRecognizer(locale: Locale(identifier: settings.language)), r.isAvailable else { return }
        recognizer = r
        onDevice = r.supportsOnDeviceRecognition
        engineLabel = L("기존 엔진")
        startTask()
    }

    private func analyzerText(_ raw: String, final: Bool, start: Double, end: Double) {
        guard running else { return }
        let t = CaptionGlossary.apply(raw, corrections)
        if CaptionEngine.wrongScript(t, language: settings.language) {
            if final { volatileText = ""; volatileCleared = 0 }        // its sentence is over all the same
            return
        }
        lastSpeech = Date()
        let shown = CaptionEngine.dropping(t, nonSpace: volatileCleared)       // the SRT keeps the whole sentence
        if final {
            volatileText = ""
            volatileCleared = 0
            srt?.write(t, start: start, end: end)
            if !shown.isEmpty {
                finals.append((currentBase, shown))
                currentBase += 1
                if finals.count > 12 { finals.removeFirst(finals.count - 12) }
                finishedLine(shown)
            }
        } else {
            volatileText = shown
            srt?.hears(t, start: start, end: end)
        }
        rebuildRows()
        if shown.isEmpty && !t.isEmpty { return }      // all of it was cleared
        textChanged(shown)
    }

    private func beginClassic() {
        guard let r = SFSpeechRecognizer(locale: Locale(identifier: settings.language)), r.isAvailable else {
            status = L("이 언어의 음성 인식을 쓸 수 없습니다")
            return
        }
        recognizer = r
        onDevice = r.supportsOnDeviceRecognition
        failures = 0
        translationBroken = false
        startCommon()
        engineLabel = L("기존 엔진")
        startTask()
        status = onDevice ? L("인식 중 (맥 안에서 처리)") : L("인식 중 (Apple 서버 사용)")
    }

    func stop() {
        guard running else { return }
        running = false
        pump?.invalidate(); pump = nil
        restartWork?.cancel(); restartWork = nil
        if #available(macOS 26.0, *), let s = analyzerBox as? CaptionAnalyzerSession { finishFile(s) }
        if analyzerBox == nil { commit(taskText) }      // classic engine: up to 50 s were not in the SRT yet
        taskText = ""; committedChars = 0
        taskGen &+= 1                                   // a late result of this task belongs to nothing any more
        analyzerBox = nil
        volatileText = ""; volatileCleared = 0
        lock.lock(); feeding = false; pending.removeAll(); lock.unlock()
        task?.cancel(); task = nil
        request?.endAudio(); request = nil
        srt?.close(); srt = nil
        clearRows()
        publish("", "")
        captionsCleared()      // closed captions: the last line doesn't stay on viewers' screens
        status = L("중지됨")
    }

    /// New engine: the sentence it was in when captions stopped is not final yet. The file waits for it, off the screen.
    @available(macOS 26.0, *)
    private func finishFile(_ s: CaptionAnalyzerSession) {
        s.onVolatile = nil; s.onError = nil; s.onFinal = nil
        guard let file = srt else { s.stop(); return }
        srt = nil
        closing.append(file)
        let rules = corrections, language = settings.language
        s.onFinal = { t, a, b in
            let t = CaptionGlossary.apply(t, rules)
            if !CaptionEngine.wrongScript(t, language: language) { file.write(t, start: a, end: b) }
        }
        let end = { [weak self] in
            file.close()
            self?.closing.removeAll { $0 === file }
        }
        s.stop(done: end)
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: end)
    }

    /// The app quits: nothing more is waited for.
    func appQuits() {
        if running { stop() }
        for f in closing { f.close() }
        closing = []
    }

    private func startTask() {
        guard let r = recognizer else { return }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if onDevice { req.requiresOnDeviceRecognition = true }
        let terms = glossaryTerms
        if !terms.isEmpty { req.contextualStrings = Array(terms.prefix(100)) }
        req.addsPunctuation = true
        request = req
        taskStarted = Date()
        segmentStart = Date().timeIntervalSince(sessionStart)
        taskGen &+= 1
        let gen = taskGen
        task = r.recognitionTask(with: req) { [weak self] result, error in
            guard let self = self else { return }
            DispatchQueue.main.async {
                // 3.0.2 review: a task already replaced (finish() on restart) can still deliver its final
                // result; it was committed already, so it would go out twice (SRT and CC) and restart the new task
                guard gen == self.taskGen else { return }
                if let res = result {
                    if self.failures > 0 {
                        self.failures = 0
                        self.status = self.onDevice ? L("인식 중 (맥 안에서 처리)") : L("인식 중 (Apple 서버 사용)")
                    }
                    let text = res.bestTranscription.formattedString
                    if CaptionEngine.wrongScript(text, language: self.settings.language) { return }
                    self.lastSpeech = Date()
                    self.show(text)
                    if res.isFinal {
                        self.commit(text)
                        self.commitPending()
                        self.restartTask()
                    }
                } else if let error, self.running {
                    self.recognitionFailed(error)
                }
            }
        }
    }

    /// A failed request is retried after a growing pause (0.5 s … 5 s); after many failures in a row the
    /// recogniser itself is recreated. Silence also ends requests with an error — that's normal and cheap.
    private func recognitionFailed(_ error: Error) {
        let ns = error as NSError
        commit(taskText)            // the next task starts empty: what this one heard goes into the SRT now
        commitPending()
        taskText = ""; committedChars = 0
        task?.cancel(); task = nil
        request?.endAudio(); request = nil
        // 1110 = "no speech detected" (silence) and 216/301 = request cancelled: normal, restart shortly
        if [1110, 216, 301].contains(ns.code) {
            restartWork?.cancel()
            let w = DispatchWorkItem { [weak self] in
                guard let self, self.running else { return }
                self.taskText = ""
                self.committedChars = 0
                self.startTask()
            }
            restartWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
            return
        }
        failures += 1
        let delay = min(5.0, 0.5 * pow(2.0, Double(max(0, failures - 1))))
        if failures >= 3 {
            let code = (error as NSError).code
            status = Lf("음성 인식이 응답하지 않아 다시 연결하는 중 (%@회, 오류 %@)", "\(failures)", "\(code)")
        }
        restartWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.running else { return }
            if self.failures >= 8, self.failures % 8 == 0,
               let r = SFSpeechRecognizer(locale: Locale(identifier: self.settings.language)) {
                self.recognizer = r          // fresh recogniser (new connection to the speech service)
            }
            self.taskText = ""
            self.committedChars = 0
            self.startTask()
        }
        restartWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    /// Bumped by startTask: callbacks of an older task are ignored.
    private var taskGen = 0
    private func restartTask() {
        guard running else { return }
        taskText = ""
        committedChars = 0
        task?.finish(); task = nil
        request?.endAudio(); request = nil
        startTask()
    }

    private func pumpAudio() {
        // Audio is only taken when something can receive it: while the classic engine reconnects it
        // stays queued (up to 15 s) and is fed when the new request starts — nothing is lost.
        let sink = analyzerBox != nil || request != nil
        lock.lock()
        let level = pending.suffix(4800)
        let samples = sink ? pending : []
        if sink { pending.removeAll(keepingCapacity: true) }
        lock.unlock()
        if !level.isEmpty {
            var e: Float = 0
            for v in level { e += v * v }
            if sqrt(e / Float(level.count)) > 0.006 { lastVoice = Date() }      // ≈ −44 dBFS: someone is talking
        }
        if #available(macOS 26.0, *), let s = analyzerBox as? CaptionAnalyzerSession {
            if !samples.isEmpty { s.feed(samples) }
            if (!finals.isEmpty || !volatileText.isEmpty) && Date().timeIntervalSince(lastSpeech) > settings.clearAfter
                && Date().timeIntervalSince(lastVoice) > settings.clearAfter {
                clearRows()
                publish("", "")
                captionsCleared()
            }
            return
        }
        if !samples.isEmpty, let req = request,
           let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) {
            buf.frameLength = AVAudioFrameCount(samples.count)
            samples.withUnsafeBufferPointer { src in
                buf.floatChannelData![0].update(from: src.baseAddress!, count: samples.count)
            }
            req.append(buf)
        }
        // long utterances: finish the segment so the recogniser never hits its time limit
        if task != nil, Date().timeIntervalSince(taskStarted) > 50 {     // (not while a retry is waiting)
            commit(taskText)
            commitPending()
            restartTask()
        }
        // a real pause in the audio ends the line group: it moves up and the next words start a new line
        let quiet = Date().timeIntervalSince(lastVoice)
        if !pendingText.isEmpty && quiet > 0.7 && Date().timeIntervalSince(lastSpeech) > 0.4 { commitPending() }
        if (!finals.isEmpty || !lastText.isEmpty) && Date().timeIntervalSince(lastSpeech) > settings.clearAfter
            && Date().timeIntervalSince(lastVoice) > settings.clearAfter {
            clearRows()
            publish("", "")
            captionsCleared()
        }
    }

    // MARK: output

    /// Last ~2 lines of the running transcript.
    private static func tail(_ s: String, max: Int = 90) -> String {
        guard s.count > max else { return s }
        let cut = s.suffix(max)
        if let sp = cut.firstIndex(of: " ") { return String(cut[cut.index(after: sp)...]) }
        return String(cut)
    }

    private var translateGen = 0
    private var translationBroken = false        // a failed translation stops further attempts this session
    /// Translation target, or "" when off — translating into the spoken language counts as off.
    private var translateTarget: String {
        let t = settings.translateTo
        return t.isEmpty || CaptionEngine.translationSource(settings.language) == t || settings.language.hasPrefix(t + "-") ? "" : t
    }
    private func show(_ text: String) {
        // Korean spacing is often revised by the recogniser — count committed text by non-space characters
        taskText = text
        committedChars = min(committedChars, CaptionEngine.nonSpace(text))
        rebuildRows()
        textChanged(pendingText.isEmpty ? text : pendingText)
    }

    /// Recognised-now line in the window + translation of the newest text.
    private func textChanged(_ text: String) {
        let t = CaptionEngine.tail(text)
        publish(t, lastTranslation)
        guard !translateTarget.isEmpty, !translationBroken, settings.style.translationOnly else { return }
        // A translation takes ~1–2 s and the recogniser revises its text several times a second. Cancelling the
        // running one for every revision meant nothing was ever shown while someone kept talking — so let it
        // finish, show it, then translate the newest text.
        if translating { pendingTranslation = t; return }
        startTranslation(t)
    }

    private var translating = false
    private var translationSession: Any?       // TranslationSession (macOS 26+)
    private var translationPair = ""
    private var pendingTranslation: String?
    private func startTranslation(_ t: String) {
        translating = true
        let gen = translateGen
        translate(t) { [weak self] tr in
            guard let self = self else { return }
            self.translating = false
            if gen == self.translateGen, let tr = tr { self.showTranslation(tr) }
            if let next = self.pendingTranslation, !self.translationBroken {
                self.pendingTranslation = nil
                if self.settings.style.translationOnly { self.startTranslation(next) } else { self.requestPairTranslation(next) }
            }
        }
    }

    /// A translation stays on screen at least this long, so it can be read before the next one replaces it
    /// (the recogniser revises its text several times a second and each revision is translated again).
    private var translationHold: Double { max(3.0, settings.minLineSeconds) }
    private var translationShownAt = Date.distantPast
    private var translationShownGen = 0
    private var heldTranslation: String?
    private var holdScheduled = false
    private func showTranslation(_ tr: String) {
        let wait = translationHold - Date().timeIntervalSince(translationShownAt)
        if wait <= 0 { applyTranslation(tr); return }
        heldTranslation = tr                       // newest result wins when the hold ends
        guard !holdScheduled else { return }
        holdScheduled = true
        let gen = translateGen
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self else { return }
            self.holdScheduled = false
            if gen == self.translateGen, let h = self.heldTranslation { self.applyTranslation(h) }
            self.heldTranslation = nil
        }
    }
    private func applyTranslation(_ tr: String) {
        if tr != translationText { translationShownGen += 1 }
        translationText = tr
        translationShownAt = Date()
        rebuildRows()
        publish(lastText, tr)
    }

    // MARK: rows (line-by-line captions)

    /// Words of the running task not yet moved into `finals`.
    private var pendingText: String {
        if analyzerBox != nil { return volatileText }
        return CaptionGlossary.apply(rawPendingText, corrections)
    }
    private var rawPendingText: String {
        CaptionEngine.dropping(taskText, nonSpace: committedChars)
    }
    /// `s` without its first `n` non-space characters.
    static func dropping(_ s: String, nonSpace n: Int) -> String {
        guard n > 0 else { return s.trimmingCharacters(in: .whitespaces) }
        var skip = n, idx = s.startIndex
        while skip > 0, idx < s.endIndex {
            if !s[idx].isWhitespace { skip -= 1 }
            idx = s.index(after: idx)
        }
        return String(s[idx...]).trimmingCharacters(in: .whitespaces)
    }
    static func nonSpace(_ s: String) -> Int { s.reduce(0) { $0 + ($1.isWhitespace ? 0 : 1) } }

    /// The current lines move up as finished lines; the next words start a new line group.
    private func commitPending() {
        let text = pendingText
        guard !text.isEmpty else { return }
        finishedLine(text)            // closed captions: line by line at each pause (they came up to 50 s late)
        finals.append((currentBase, text))
        currentBase += 1
        committedChars = CaptionEngine.nonSpace(taskText)
        if finals.count > 12 { finals.removeFirst(finals.count - 12) }
        rebuildRows()
    }

    /// Lines are waiting for their turn. #153: the 5 Hz pace timer runs only then (main thread).
    private var paceBacklog = false {
        didSet {
            if !paceBacklog {
                paceTimer?.invalidate(); paceTimer = nil
            } else if paceTimer == nil {
                let t = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in self?.paceTick() }
                RunLoop.main.add(t, forMode: .common)
                paceTimer = t
            }
        }
    }
    private func paceTick() {
        if paceBacklog { rebuildRows() }
    }

    private func clearRows() {
        finals = []
        currentBase += 1
        committedChars = CaptionEngine.nonSpace(taskText)
        volatileCleared += CaptionEngine.nonSpace(volatileText)
        volatileText = ""
        translationText = ""
        translateGen += 1           // a translation still running belongs to the cleared text
        pendingTranslation = nil
        heldTranslation = nil
        translationShownAt = .distantPast
        resetPairs()
        rebuildRows()
    }

    /// Rows every caption input shows (newest last).
    private func rebuildRows() {
        let st = settings.style
        var rows: [CaptionRow]
        if st.translationOnly && !translateTarget.isEmpty {
            rows = CaptionStyle.wrap(translationText, units: st.lineUnits).enumerated()
                .map { CaptionRow(id: 1_000_000 + $0.offset, text: $0.element, kind: .translation) }
        } else {
            rows = []
            for f in finals {
                for (k, l) in CaptionStyle.wrap(f.text, units: st.lineUnits).enumerated() {
                    rows.append(CaptionRow(id: f.seg * 1000 + k, text: l))
                }
            }
            let cur = CaptionStyle.wrap(pendingText, units: st.lineUnits)
            for (k, l) in cur.enumerated() {
                let draft = st.showDraft && k == cur.count - 1
                rows.append(CaptionRow(id: currentBase * 1000 + k, text: l, kind: draft ? .draft : .final))
            }
            if translateTarget.isEmpty {
                rows = Array(paced(rows, lines: max(1, st.lines)).suffix(max(1, st.lines)))
            } else {
                // translating: the pair hold sets the pace (line pacing on top of it only added delay)
                rows = pairedRows(Array(rows.suffix(max(1, st.lines))), st)
            }
        }
        let frame = CaptionFrame(rows: rows, style: st)
        guard let e = engine else { return }
        for case let t as TitleInput in e.inputs where t.document.template == .liveCaptions { t.setCaptionFrame(frame) }
        currentFrame = frame
        CaptionEngine.latestFrame = frame
    }
    // MARK: paired translation (2.3.6)
    // The original and its translation change together: the original lines on screen wait until their
    // translation is ready, then both are shown. Before, the translation was made from the newest recognised
    // text while the original was still paced, so the translation often appeared before its original.

    private struct PairCandidate { var seq: Int; var text: String; var rows: [CaptionRow]; var at: Date }
    private var candidates: [PairCandidate] = []
    private var candidateSeq = 0
    private var pairCache: [String: String] = [:]
    private var pairCacheOrder: [String] = []
    private var shownPairSeq = 0
    private var shownPairRows: [CaptionRow] = []
    private var shownPairTranslation = ""
    private var shownPairAt = Date.distantPast
    private var pairRebuildScheduled = false
    /// Least time between two caption updates while translating (the minimum time per line, at least 1.5 s).
    private var pairHold: Double { max(1.5, settings.minLineSeconds) }

    private func pairedRows(_ original: [CaptionRow], _ st: CaptionStyle) -> [CaptionRow] {
        let text = original.map(\.text).joined(separator: " ")
        if text.isEmpty {
            shownPairRows = []; shownPairTranslation = ""
            return []
        }
        if candidates.last?.text != text {
            candidateSeq += 1
            candidates.append(PairCandidate(seq: candidateSeq, text: text, rows: original, at: Date()))
            if candidates.count > 16 { candidates.removeFirst(candidates.count - 16) }
            requestPairTranslation(text)
        } else if let i = candidates.indices.last {
            candidates[i].rows = original       // same words, newer row ids / kinds
        }
        let now = Date()
        var next: PairCandidate?
        var nextTranslation = ""
        if let c = candidates.last(where: { pairCache[$0.text] != nil }), c.seq > shownPairSeq {
            next = c; nextTranslation = pairCache[c.text] ?? ""
        } else if let newest = candidates.last, newest.seq > shownPairSeq,
                  translationBroken || now.timeIntervalSince(newest.at) > 4 {
            next = newest                           // translation unavailable or stalled: show the original alone
        }
        if let n = next {
            let wait = pairHold - now.timeIntervalSince(shownPairAt)
            if wait <= 0 || shownPairRows.isEmpty {
                shownPairSeq = n.seq
                shownPairRows = n.rows
                if nextTranslation != shownPairTranslation { translationShownGen += 1 }
                shownPairTranslation = nextTranslation
                translationText = nextTranslation
                shownPairAt = now
                publish(lastText, nextTranslation)
            } else if !pairRebuildScheduled {
                pairRebuildScheduled = true
                DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                    self?.pairRebuildScheduled = false
                    self?.rebuildRows()
                }
            }
        }
        var rows = shownPairRows
        for (k, l) in CaptionStyle.wrap(shownPairTranslation, units: st.lineUnits).suffix(max(1, st.translationLines)).enumerated() {
            rows.append(CaptionRow(id: -(translationShownGen * 1000 + k + 1), text: l, kind: .translation))
        }
        return rows
    }

    private func requestPairTranslation(_ text: String) {
        guard pairCache[text] == nil, !translationBroken else { return }
        if translating { pendingTranslation = text; return }
        translating = true
        let gen = translateGen
        translate(text) { [weak self] tr in
            guard let self else { return }
            self.translating = false
            if gen == self.translateGen, let tr {
                self.pairCache[text] = tr
                self.pairCacheOrder.append(text)
                if self.pairCacheOrder.count > 40 { self.pairCache[self.pairCacheOrder.removeFirst()] = nil }
                self.rebuildRows()
            }
            if let next = self.pendingTranslation {
                self.pendingTranslation = nil
                if self.settings.style.translationOnly { self.startTranslation(next) } else { self.requestPairTranslation(next) }
            }
        }
    }

    private func resetPairs() {
        candidates = []
        shownPairRows = []
        shownPairTranslation = ""
        shownPairSeq = candidateSeq
        shownPairAt = .distantPast
    }

    /// Reading pace: a new line may push the oldest line off screen at most every `minLineSeconds`
    /// (lines appear at once while there is room). A long backlog catches up so captions never lag far behind.
    private func paced(_ all: [CaptionRow], lines: Int) -> [CaptionRow] {
        let minT = settings.minLineSeconds
        guard minT > 0, !all.isEmpty else {
            revealedUpTo = max(revealedUpTo, all.last?.id ?? revealedUpTo)
            paceBacklog = false
            return all
        }
        let unrevealed = all.filter { $0.id > revealedUpTo }.count
        if unrevealed > lines * 2 {                     // far behind: jump so only `lines` rows are still queued
            revealedUpTo = all[all.count - 1 - lines].id
        }
        while let next = all.first(where: { $0.id > revealedUpTo }) {
            let shown = all.filter { $0.id <= revealedUpTo }.count
            if shown < lines {                          // room on screen: show right away
                revealedUpTo = next.id
            } else if Date().timeIntervalSince(lastReveal) >= minT {
                revealedUpTo = next.id
                lastReveal = Date()
            } else {
                break
            }
        }
        paceBacklog = all.contains { $0.id > revealedUpTo }
        return all.filter { $0.id <= revealedUpTo }
    }

    /// Last frame sent (new caption inputs pick it up).
    private(set) var currentFrame = CaptionFrame(rows: [], style: CaptionStyle())
    /// Main thread: the newest caption frame, for caption inputs created later (session load, Add Input).
    static var latestFrame = CaptionFrame(rows: [], style: CaptionStyle())

    /// Settings › "Send test sentence": shows a sample line group without recognition (style check).
    func sendTest() {
        // sample in the spoken language (Korean captions get a Korean sample even in the English UI)
        let samples: [String]
        if settings.language.hasPrefix("ko") {
            samples = ["위원님들께서 지금 여기 계시는 위원님들은 대부분 큰 지역 대도시에 있는 위원님들이신데",
                       "연락한 부분이 많이 있습니다. 자료를 다시 한번 확인해 주시기 바랍니다."]
        } else if settings.language.hasPrefix("nl") {
            samples = ["De meeste commissieleden hier vandaag vertegenwoordigen grote steden en regio's",
                       "We hebben veel partijen benaderd. Kijk de stukken nog één keer goed na."]
        } else {
            samples = ["Most of the committee members here today represent large cities and major regions",
                       "There are many areas we contacted. Please check the documents once more."]
        }
        let text = samples[currentBase % samples.count]
        finals.append((currentBase, text))
        currentBase += 1
        if finals.count > 12 { finals.removeFirst(finals.count - 12) }
        lastSpeech = Date()
        rebuildRows()
        textChanged(text)               // translated too, so the translation lines can be checked (2.3.4)
        testClearWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, !self.running else { return }
            self.clearRows()
        }
        testClearWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + max(3, settings.clearAfter + 4), execute: w)
    }

    func clearCaptions() {
        clearRows()
        publish("", "")
        captionsCleared()
    }

    /// Korean recognition that came back as only kana / hanzi is a wrong-language guess: drop it.
    static func wrongScript(_ text: String, language: String) -> Bool {
        guard language.hasPrefix("ko") else { return false }
        var hangul = 0, foreign = 0
        for u in text.unicodeScalars {
            if (0xAC00...0xD7A3).contains(u.value) { hangul += 1 }
            else if (0x3040...0x30FF).contains(u.value) || (0x3400...0x9FFF).contains(u.value) { foreign += 1 }
        }
        return foreign > 0 && (hangul == 0 || foreign > hangul)
    }

    // MARK: closed captions (3.0.2, #143)

    /// Translation language for closed captions, nil when translation is off (or failed this session).
    var ccTranslationTarget: String? {
        let t = translateTarget
        return t.isEmpty || translationBroken ? nil : t
    }
    /// Test hook (TestCaptionLine): a fixed translation instead of the Translation framework.
    static var testTranslation: ((String) -> String)?
    /// One finished line, translated for closed captions (same session as the on-screen translation).
    func translateLine(_ text: String, done: @escaping (String?) -> Void) {
        if let t = Self.testTranslation { done(t(text)); return }
        translate(text, done: done)
    }
    private func finishedLine(_ t: String) { engine?.closedCaptions.finished(t) }
    private func captionsCleared() { engine?.closedCaptions.cleared() }

    private func translate(_ text: String, done: @escaping (String?) -> Void) {
        #if canImport(Translation)
        if #available(macOS 26.0, *) {
            let src = Locale.Language(identifier: CaptionEngine.translationSource(settings.language))
            let dst = Locale.Language(identifier: settings.translateTo)
            // one session per language pair (making one for every line added most of the delay)
            let pair = "\(CaptionEngine.translationSource(settings.language))>\(settings.translateTo)"
            let session: TranslationSession
            if pair == translationPair, let s = translationSession as? TranslationSession { session = s }
            else {
                session = TranslationSession(installedSource: src, target: dst)
                translationSession = session
                translationPair = pair
            }
            Task {
                do {
                    let r = try await session.translate(text)
                    await MainActor.run { done(r.targetText) }
                } catch {
                    await MainActor.run {
                        if !self.translationBroken {
                            self.translationBroken = true
                            self.status = L("번역 실패 — 시스템 설정 › 일반 › 언어 및 지역 › 번역 언어에서 언어를 내려받으세요 (자막은 계속 표시)")
                        }
                        done(nil)
                    }
                }
            }
            return
        }
        #endif
        done(nil)
    }

    private func publish(_ text: String, _ translation: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty {
            // a growing partial line replaces itself; a new sentence becomes a new history line
            if let first = recentLines.first, t.hasPrefix(first.text) || first.text.hasPrefix(t) {
                if t.count >= first.text.count { recentLines[0].text = t }
            } else {
                recentLines.insert(CaptionHistoryLine(time: Date(), text: t), at: 0)
                if recentLines.count > 20 { recentLines.removeLast(recentLines.count - 20) }
            }
        }
        lastText = text
        lastTranslation = translation
        guard let e = engine else { return }
        for case let t as TitleInput in e.inputs where t.document.template == .liveCaptions {
            var doc = t.document
            if let i = doc.fields.firstIndex(where: { $0.id == "Caption.Text" }) { doc.fields[i].text = text }
            if let i = doc.fields.firstIndex(where: { $0.id == "Translation.Text" }) {
                doc.fields[i].text = translation
                doc.fields[i].visible = !translation.isEmpty
            }
            if let i = doc.fields.firstIndex(where: { $0.id == "Background.Fill" }) { doc.fields[i].visible = !text.isEmpty }
            if doc != t.document { t.document = doc }
        }
    }

    // MARK: SRT file

    private func openSRT() {
        guard settings.saveSRT else { return }
        let folder = ("~/Movies/HongMix" as NSString).expandingTildeInPath
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        srt = CaptionFile(folder: folder, name: "captions_\(f.string(from: Date()))")
    }

    private func commit(_ text: String) {
        let t = CaptionGlossary.apply(text, corrections).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let srt else { return }
        let end = Date().timeIntervalSince(sessionStart)
        srt.write(t, start: segmentStart, end: end)
        segmentStart = end
    }
}


struct CaptionHistoryLine: Identifiable, Equatable {
    let id = UUID()
    var time: Date
    var text: String
}
