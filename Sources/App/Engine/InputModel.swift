import Foundation
import CoreVideo
import QuartzCore

enum InputKind: String, Codable, CaseIterable {
    case camera, media, stream, ndi, decklink, color, image, title, screen, browser, audio, replay
    case photos, pdfSlides, virtualSet      // SlideInputs.swift
    case videoCue                           // VideoCue.swift
    case multiLayout                        // MultiLayout.swift
    case videoCall                          // GuestCall.swift (a browser input showing one VDO.Ninja guest)
    case clock                              // ClockInput.swift
    case prompter                           // Prompter.swift (teleprompter text)
    case omt                                // OMT (Open Media Transport), Inputs.swift
    case audioPlayer                        // AudioPlayer.swift (music player: sound only)
    case telestrator                        // TelestratorPlayer.swift (clips a presenter plays and draws on)

    /// Sound only, no picture (audio device input, Audio Player): no tile picture, never a video source.
    var isAudioOnly: Bool { self == .audio || self == .audioPlayer }

    /// Korean source text of the label (the en.json key): default input names are matched against it.
    var labelKey: String {
        switch self {
        case .camera: return "카메라/캡처"
        case .media: return "미디어 파일"
        case .stream: return "스트림 (SRT/RTMP/URL)"
        case .ndi: return "NDI"
        case .omt: return "OMT"
        case .decklink: return "DeckLink"
        case .color: return "컬러/컬러바"
        case .image: return "이미지"
        case .title: return "타이틀 (GT)"
        case .screen: return "화면/창 캡처"
        case .browser: return "웹 브라우저"
        case .audio: return "오디오 입력"
        case .replay: return "Instant Replay"
        case .videoCue: return "Video Cue"
        case .audioPlayer: return "Audio Player"
        case .telestrator: return "Telestrator"
        case .photos: return "사진 (슬라이드쇼)"
        case .pdfSlides: return "PDF 슬라이드"
        case .virtualSet: return "가상 세트"
        case .multiLayout: return "MultiLayout"
        case .videoCall: return "Remote Guest"
        case .clock: return "시계"
        case .prompter: return "텔레프롬프터"
        }
    }
    var label: String { L(labelKey) }

    var symbol: String {
        switch self {
        case .camera: return "video"
        case .media: return "film"
        case .stream: return "antenna.radiowaves.left.and.right"
        case .ndi: return "network"
        case .omt: return "point.3.connected.trianglepath.dotted"
        case .decklink: return "cable.connector"
        case .color: return "paintpalette"
        case .image: return "photo"
        case .title: return "textformat"
        case .screen: return "rectangle.on.rectangle"
        case .browser: return "globe"
        case .audio: return "mic"
        case .replay: return "gobackward"
        case .videoCue: return "play.rectangle.on.rectangle"
        case .audioPlayer: return "music.note.list"
        case .telestrator: return "hand.draw"
        case .photos: return "photo.on.rectangle.angled"
        case .pdfSlides: return "doc.richtext"
        case .virtualSet: return "person.crop.rectangle"
        case .multiLayout: return "rectangle.3.group"
        case .videoCall: return "phone.connection"
        case .clock: return "clock"
        case .prompter: return "text.alignleft"
        }
    }
}

extension KeyedDecodingContainer {
    /// Decodes a value if present (and valid), otherwise returns the default.
    func value<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        ((try? decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
    }
}

/// Per-input picture settings: position, crop, opacity, colour correction.
struct VideoAdjust: Codable, Equatable {
    /// Nothing that changes where/how the picture sits in the frame (Preview can show the raw input).
    var isIdentityPlacement: Bool {
        zoom == 1 && zoomX == 1 && zoomY == 1 && fitMode == 0
            && panX == 0 && panY == 0 && cropL == 0 && cropT == 0 && cropR == 0 && cropB == 0 && alpha >= 1
            && !mirror && !keyOn
    }

    var zoom: Float = 1
    /// Extra horizontal / vertical scale on top of `zoom` (1 = proportional). vMix SetZoomX / SetZoomY.
    var zoomX: Float = 1
    var zoomY: Float = 1
    /// 0 = fit (letterbox), 1 = fill (crop to fill), 2 = stretch (ignore aspect)
    var fitMode: Int = 0
    var panX: Float = 0
    var panY: Float = 0
    var cropL: Float = 0
    var cropT: Float = 0
    var cropR: Float = 0
    var cropB: Float = 0
    var alpha: Float = 1
    var mirror = false
    var deinterlace = false
    var sharpen = false
    var gainR: Float = 1
    var gainG: Float = 1
    var gainB: Float = 1
    var gammaR: Float = 1
    var gammaG: Float = 1
    var gammaB: Float = 1
    var liftR: Float = 0
    var liftG: Float = 0
    var liftB: Float = 0
    var saturation: Float = 1
    var hue: Float = 0
    // light and white balance (Color Adjust, before Lift/Gamma/Gain): exposure in stops (-3…3), the rest -100…100
    var exposure: Float = 0
    var contrast: Float = 0
    var highlights: Float = 0
    var shadows: Float = 0
    var blacks: Float = 0
    var temperature: Float = 0          // + warmer (more red), - cooler (more blue)
    var tint: Float = 0                 // + magenta, - green
    // colour key / chroma key
    var keyOn = false
    var keyColor: String = "#00B140"
    var keyTolerance: Float = 0.12
    var keySoftness: Float = 0.08
    var keySpill: Float = 0.5
    /// 0 classic (colour distance, every project before the advanced key), 1 advanced (ChromaKey.swift).
    /// Classic by default (new inputs and saved projects key exactly as before); advanced is chosen in the Key tab.
    var keyMode = 0
    var keyStrength: Float = 1
    var keyClipBlack: Float = 0.25
    var keyClipWhite: Float = 0.85
    var keyChoke: Float = 0            // px, > 0 shrinks the matte
    var keyFeather: Float = 1          // px of soft edge
    var keyDespill: Float = 0.8

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = VideoAdjust()
        zoom = c.value(.zoom, d.zoom)
        zoomX = c.value(.zoomX, d.zoomX)
        zoomY = c.value(.zoomY, d.zoomY)
        fitMode = c.value(.fitMode, d.fitMode)
        panX = c.value(.panX, d.panX)
        panY = c.value(.panY, d.panY)
        cropL = c.value(.cropL, d.cropL)
        cropT = c.value(.cropT, d.cropT)
        cropR = c.value(.cropR, d.cropR)
        cropB = c.value(.cropB, d.cropB)
        alpha = c.value(.alpha, d.alpha)
        mirror = c.value(.mirror, d.mirror)
        deinterlace = c.value(.deinterlace, d.deinterlace)
        sharpen = c.value(.sharpen, d.sharpen)
        gainR = c.value(.gainR, d.gainR)
        gainG = c.value(.gainG, d.gainG)
        gainB = c.value(.gainB, d.gainB)
        gammaR = c.value(.gammaR, d.gammaR)
        gammaG = c.value(.gammaG, d.gammaG)
        gammaB = c.value(.gammaB, d.gammaB)
        liftR = c.value(.liftR, d.liftR)
        liftG = c.value(.liftG, d.liftG)
        liftB = c.value(.liftB, d.liftB)
        saturation = c.value(.saturation, d.saturation)
        hue = c.value(.hue, d.hue)
        exposure = c.value(.exposure, d.exposure)
        contrast = c.value(.contrast, d.contrast)
        highlights = c.value(.highlights, d.highlights)
        shadows = c.value(.shadows, d.shadows)
        blacks = c.value(.blacks, d.blacks)
        temperature = c.value(.temperature, d.temperature)
        tint = c.value(.tint, d.tint)
        keyOn = c.value(.keyOn, d.keyOn)
        keyColor = c.value(.keyColor, d.keyColor)
        keyTolerance = c.value(.keyTolerance, d.keyTolerance)
        keySoftness = c.value(.keySoftness, d.keySoftness)
        keySpill = c.value(.keySpill, d.keySpill)
        keyMode = c.value(.keyMode, 0)
        keyStrength = c.value(.keyStrength, d.keyStrength)
        keyClipBlack = c.value(.keyClipBlack, d.keyClipBlack)
        keyClipWhite = c.value(.keyClipWhite, d.keyClipWhite)
        keyChoke = c.value(.keyChoke, d.keyChoke)
        keyFeather = c.value(.keyFeather, d.keyFeather)
        keyDespill = c.value(.keyDespill, d.keyDespill)
    }

    /// The advanced key as the per-input pre-pass runs it; nil = off or classic (the layer shader keys).
    var chromaKey: ChromaKeySettings? {
        guard keyOn, keyMode == 1, let k = HexColor.parse(keyColor) else { return nil }
        return ChromaKeySettings(r: Float(k.0), g: Float(k.1), b: Float(k.2), strength: keyStrength, clipBlack: keyClipBlack,
                                 clipWhite: keyClipWhite, despill: keyDespill, choke: VideoAdjust.px(keyChoke, -32, 32),
                                 feather: VideoAdjust.px(keyFeather, 0, 32))
    }

    /// Pixels for choke / feather: NaN or a huge value from a hand-edited project must not trap (Int(…) of a
    /// non-finite Float crashes the render thread).
    static func px(_ v: Float, _ lo: Float, _ hi: Float) -> Int {
        guard v.isFinite else { return 0 }
        return Int(max(lo, min(hi, v)).rounded())
    }

    var hasColorCorrection: Bool {
        gainR != 1 || gainG != 1 || gainB != 1 || gammaR != 1 || gammaG != 1 || gammaB != 1 ||
            liftR != 0 || liftG != 0 || liftB != 0 || saturation != 1 || hue != 0 ||
            exposure != 0 || contrast != 0 || highlights != 0 || shadows != 0 || blacks != 0 || temperature != 0 || tint != 0
    }

    mutating func resetColor() {
        let d = VideoAdjust()
        gainR = d.gainR; gainG = d.gainG; gainB = d.gainB
        gammaR = d.gammaR; gammaG = d.gammaG; gammaB = d.gammaB
        liftR = d.liftR; liftG = d.liftG; liftB = d.liftB
        saturation = d.saturation; hue = d.hue
        exposure = d.exposure; contrast = d.contrast; highlights = d.highlights; shadows = d.shadows; blacks = d.blacks
        temperature = d.temperature; tint = d.tint
    }

    func layerParams(premultiplied: Bool, mixAlpha: Float = 1) -> LayerParams {
        var p = LayerParams()
        p.premul = premultiplied ? 1 : 0
        p.mirror = mirror ? 1 : 0
        p.deinterlace = deinterlace ? 1 : 0
        p.sharpen = sharpen ? 1 : 0
        p.hasCC = hasColorCorrection ? 1 : 0
        p.zoom = zoom
        p.zoomX = zoomX
        p.zoomY = zoomY
        p.fitMode = Int32(fitMode)
        p.panX = panX
        p.panY = panY
        p.cropL = cropL
        p.cropT = cropT
        p.cropR = cropR
        p.cropB = cropB
        p.alpha = alpha
        p.mixAlpha = mixAlpha
        p.gainR = gainR; p.gainG = gainG; p.gainB = gainB
        p.gammaR = gammaR; p.gammaG = gammaG; p.gammaB = gammaB
        p.liftR = liftR; p.liftG = liftG; p.liftB = liftB
        p.saturation = saturation
        p.hue = hue
        p.exposure = exposure; p.contrast = contrast; p.highlights = highlights; p.shadows = shadows; p.blacks = blacks
        p.temperature = temperature; p.tint = tint
        if keyOn, keyMode == 0, let k = HexColor.parse(keyColor) {   // advanced: keyed before, in the pre-pass
            p.keyOn = 1
            p.keyR = Float(k.0)
            p.keyG = Float(k.1)
            p.keyB = Float(k.2)
            p.keyTol = keyTolerance
            p.keySoft = keySoftness
            p.keySpill = keySpill
        }
        return p
    }
}

/// Per-input audio processing (the input's Audio Settings window).
struct AudioFX: Codable, Equatable {
    var channelMode: Int = 0          // 0 stereo, 1 mono (left), 2 mono (right), 3 separate mono (L/R swapped)
    /// Audio delay in ms: + plays the sound later (every input), − earlier (2.8.10, file inputs only:
    /// live sound cannot be played before it arrives). Saved as before; older versions read − as 0 and cap at 1000.
    var delayMs: Int = 0
    /// The delay in effect (AudioDelay.swift): −1000…+6000 ms for files, 0…+6000 ms for everything else.
    static func clampedDelayMs(_ v: Int, file: Bool) -> Int { AudioDelay.clamped(v, file: file) }
    static var maxDelayMs: Int { AudioDelay.maxDelayMs }
    static var maxAdvanceMs: Int { AudioDelay.maxAdvanceMs }
    static func ringSeconds(forDelayMs d: Int) -> Double { AudioDelay.ringSeconds(forDelayMs: d) }
    var eqOn = false
    /// The EQ (ParametricEQ.swift). Bands 1–3 start as the old 3-band EQ; their gains are Low / Mid / High.
    var eq = ParametricEQ()
    /// dB, band 1 (low shelf 100 Hz unless changed in the detailed EQ). Saved as before ("eqLow").
    var eqLow: Float { get { eq.band1.gain } set { eq.band1.gain = newValue } }
    /// dB, band 2 (bell 1 kHz)
    var eqMid: Float { get { eq.band2.gain } set { eq.band2.gain = newValue } }
    /// dB, band 3 (high shelf 8 kHz)
    var eqHigh: Float { get { eq.band3.gain } set { eq.band3.gain = newValue } }
    var compOn = false
    var compThreshold: Float = -18    // dBFS
    var compRatio: Float = 4
    var gateOn = false
    var gateThreshold: Float = -50    // dBFS
    var denoiseOn = false             // light noise reduction (Denoiser.swift), no added delay
    var denoiseAmount: Float = 12     // dB, most the noise goes down
    var visibleInMixer = true
    /// Auto ducking: this input's voice lowers the 'ducked' inputs (e.g. presenter mic)
    var duckTrigger = false
    /// Auto ducking: this input is lowered while a trigger input speaks (e.g. music, VT)
    var ducked = false
    /// Audio Unit plugins after the built-in ones, in order (AUPlugins.swift).
    var au: [AUPluginSlot] = []

    private enum CodingKeys: String, CodingKey {
        case channelMode, delayMs, eqOn, eqLow, eqMid, eqHigh, eqDetail, compOn, compThreshold, compRatio, gateOn, gateThreshold
        case denoiseOn, denoiseAmount, visibleInMixer, duckTrigger, ducked, au
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AudioFX()
        channelMode = c.value(.channelMode, d.channelMode)
        delayMs = c.value(.delayMs, d.delayMs)
        eqOn = c.value(.eqOn, d.eqOn)
        // the detailed EQ only when it was changed; the gains of bands 1–3 always come from the old keys
        eq = ParametricEQ.decoded(c.value(.eqDetail, ParametricEQ?.none),
                                  low: c.value(.eqLow, Float(0)), mid: c.value(.eqMid, Float(0)), high: c.value(.eqHigh, Float(0)))
        compOn = c.value(.compOn, d.compOn)
        compThreshold = c.value(.compThreshold, d.compThreshold)
        compRatio = c.value(.compRatio, d.compRatio)
        gateOn = c.value(.gateOn, d.gateOn)
        gateThreshold = c.value(.gateThreshold, d.gateThreshold)
        denoiseOn = c.value(.denoiseOn, d.denoiseOn)
        denoiseAmount = c.value(.denoiseAmount, d.denoiseAmount)
        visibleInMixer = c.value(.visibleInMixer, d.visibleInMixer)
        duckTrigger = c.value(.duckTrigger, d.duckTrigger)
        ducked = c.value(.ducked, d.ducked)
        au = c.value(.au, d.au)
    }

    /// As the synthesized one, but `au` only when the strip has plugins: projects without any save as before.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(channelMode, forKey: .channelMode)
        try c.encode(delayMs, forKey: .delayMs)
        try c.encode(eqOn, forKey: .eqOn)
        try c.encode(eqLow, forKey: .eqLow)
        try c.encode(eqMid, forKey: .eqMid)
        try c.encode(eqHigh, forKey: .eqHigh)
        if !eq.isLegacyShape { try c.encode(eq, forKey: .eqDetail) }   // untouched: saved exactly as before
        try c.encode(compOn, forKey: .compOn)
        try c.encode(compThreshold, forKey: .compThreshold)
        try c.encode(compRatio, forKey: .compRatio)
        try c.encode(gateOn, forKey: .gateOn)
        try c.encode(gateThreshold, forKey: .gateThreshold)
        try c.encode(denoiseOn, forKey: .denoiseOn)
        try c.encode(denoiseAmount, forKey: .denoiseAmount)
        try c.encode(visibleInMixer, forKey: .visibleInMixer)
        try c.encode(duckTrigger, forKey: .duckTrigger)
        try c.encode(ducked, forKey: .ducked)
        if !au.isEmpty { try c.encode(au, forKey: .au) }
    }

    /// "gate,eq,comp" — the plugins switched on (API XML).
    var pluginList: String {
        [denoiseOn ? "denoise" : nil, gateOn ? "gate" : nil, eqOn ? "eq" : nil, compOn ? "comp" : nil].compactMap { $0 }.joined(separator: ",")
    }
    /// Any of the plugins (gate, EQ, compressor) switched on.
    var anyPlugin: Bool { denoiseOn || gateOn || eqOn || compOn }
    /// Only the plugins: for a bus (no channel mode or delay of an input).
    var pluginsOnly: AudioFX {
        var f = AudioFX()
        f.gateOn = gateOn; f.gateThreshold = gateThreshold
        f.denoiseOn = denoiseOn; f.denoiseAmount = denoiseAmount
        f.eqOn = eqOn; f.eq = eq
        f.compOn = compOn; f.compThreshold = compThreshold; f.compRatio = compRatio
        f.au = au
        return f
    }
}

/// One vMix-style layer of an input: another input placed in a rectangle (normalised 0…1, top-left).
struct InputLayer: Codable, Equatable, Identifiable {
    var id = UUID()
    var inputID: UUID? = nil
    var visible = true
    var x: Double = 0, y: Double = 0, w: Double = 0.5, h: Double = 0.5
    var fill = true                 // true: crop to fill the box; false: fit inside (letterbox)
    var cropL: Float = 0, cropT: Float = 0, cropR: Float = 0, cropB: Float = 0
    var border: Double = 0          // px at output size
    var borderColor: String = "#FFFFFF"
    /// 0…1 (vMix layer opacity)
    var opacity: Float = 1
    /// degrees, clockwise, around the box centre
    var rotation: Double = 0
    /// rounded corners, px at output size (MultiLayout boxes)
    var radius: Double = 0
    /// locked layers can't be moved / resized / cropped in the editor
    var locked = false
    /// Saved by 2.1.7+: the cropped part fills the box (vMix). Older files hid the cropped part inside
    /// the box instead; they are converted when loaded (see init(from:)).
    var cropFills = true
    /// -1…1: with Fill, which part of the picture shows when it is wider/taller than the box (0 = centred)
    var fillPanX: Float = 0, fillPanY: Float = 0

    init(inputID: UUID? = nil, x: Double, y: Double, w: Double, h: Double, fill: Bool = true) {
        self.inputID = inputID; self.x = x; self.y = y; self.w = w; self.h = h; self.fill = fill
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, UUID())
        inputID = c.value(.inputID, UUID?.none)
        visible = c.value(.visible, true)
        x = c.value(.x, 0); y = c.value(.y, 0); w = c.value(.w, 0.5); h = c.value(.h, 0.5)
        fill = c.value(.fill, true)
        cropL = c.value(.cropL, Float(0)); cropT = c.value(.cropT, Float(0))
        cropR = c.value(.cropR, Float(0)); cropB = c.value(.cropB, Float(0))
        border = c.value(.border, 0)
        borderColor = c.value(.borderColor, "#FFFFFF")
        opacity = c.value(.opacity, Float(1))
        rotation = c.value(.rotation, 0)
        radius = c.value(.radius, 0)
        locked = c.value(.locked, false)
        fillPanX = c.value(.fillPanX, Float(0)); fillPanY = c.value(.fillPanY, Float(0))
        cropFills = true
        if !c.contains(.cropFills), cropL > 0 || cropT > 0 || cropR > 0 || cropB > 0 {
            // ≤ 2.1.6: crop only hid that part of the picture, which kept its full-box size. Shrink the
            // box to the part that was visible so the layer looks the same (exact for sources with the
            // output's aspect — cameras, full-screen graphics, titles).
            let l = Double(cropL), t = Double(cropT), r = Double(cropR), b = Double(cropB)
            if l + r < 0.98, t + b < 0.98 {
                x += w * l; y += h * t
                w *= 1 - l - r; h *= 1 - t - b
            }
        }
    }
}

/// Ready-made layer layouts (vMix MultiView templates: split screens, PIP …).
enum LayerLayout: String, CaseIterable, Identifiable {
    case split2, split2Fit, split3, quad, nine, sixteen, onePlus3, onePlus5, pipBR, pipBL, pipTR, twoPip
    var id: String { rawValue }
    var label: String {
        switch self {
        case .split2: return L("2분할 좌우 (꽉 채우기)")
        case .split2Fit: return L("2분할 좌우 (16:9 그대로)")
        case .split3: return L("3분할 세로")
        case .quad: return L("4분할 (2×2)")
        case .nine: return L("9분할 (3×3)")
        case .sixteen: return L("16분할 (4×4)")
        case .onePlus3: return L("1 + 3 (큰 화면 + 오른쪽 3개)")
        case .onePlus5: return L("1 + 5 (큰 화면 + L자 5개)")
        case .pipBR: return L("PIP 오른쪽 아래")
        case .pipBL: return L("PIP 왼쪽 아래")
        case .pipTR: return L("PIP 오른쪽 위")
        case .twoPip: return L("PIP 2개 (아래 좌우)")
        }
    }

    /// Rectangles with `gap` (fraction of width) between cells and around the edge.
    func rects(gap g: Double) -> [(Double, Double, Double, Double, Bool)] {
        func grid(_ n: Int) -> [(Double, Double, Double, Double, Bool)] {
            let gy = g * 16 / 9
            let cw = (1 - g * Double(n + 1)) / Double(n), ch = (1 - gy * Double(n + 1)) / Double(n)
            var r: [(Double, Double, Double, Double, Bool)] = []
            for row in 0..<n { for col in 0..<n {
                r.append((g + Double(col) * (cw + g), gy + Double(row) * (ch + gy), cw, ch, true))
            } }
            return r
        }
        let gy = g * 16 / 9
        switch self {
        case .split2:
            let w = (1 - 3 * g) / 2
            return [(g, gy, w, 1 - 2 * gy, true), (2 * g + w, gy, w, 1 - 2 * gy, true)]
        case .split2Fit:
            let w = (1 - 3 * g) / 2, h = w * 1 // same aspect as the frame: h fraction = w fraction
            let y = (1 - h) / 2
            return [(g, y, w, h, true), (2 * g + w, y, w, h, true)]
        case .split3:
            let w = (1 - 4 * g) / 3
            return (0..<3).map { (g + Double($0) * (w + g), gy, w, 1 - 2 * gy, true) }
        case .quad: return grid(2)
        case .nine: return grid(3)
        case .sixteen: return grid(4)
        case .onePlus3:
            let small = (1 - 4 * gy) / 3                     // height of each right cell
            let sw = small                                    // 16:9 cells: width fraction == height fraction
            let bw = 1 - 3 * g - sw
            var r: [(Double, Double, Double, Double, Bool)] = [(g, gy, bw, 1 - 2 * gy, true)]
            for k in 0..<3 { r.append((2 * g + bw, gy + Double(k) * (small + gy), sw, small, true)) }
            return r
        case .onePlus5:
            let c = (1 - 4 * g) / 3, ch = (1 - 4 * gy) / 3
            var r: [(Double, Double, Double, Double, Bool)] = [(g, gy, 2 * c + g, 2 * ch + gy, true)]
            r.append((3 * g + 2 * c, gy, c, ch, true))
            r.append((3 * g + 2 * c, 2 * gy + ch, c, ch, true))
            for k in 0..<3 { r.append((g + Double(k) * (c + g), 3 * gy + 2 * ch, c, ch, true)) }
            return r
        case .pipBR: return [(0.66, 0.66, 0.3, 0.3, true)]
        case .pipBL: return [(0.04, 0.66, 0.3, 0.3, true)]
        case .pipTR: return [(0.66, 0.04, 0.3, 0.3, true)]
        case .twoPip: return [(0.04, 0.62, 0.32, 0.32, true), (0.64, 0.62, 0.32, 0.32, true)]
        }
    }
}

/// Everything needed to recreate an input (saved in project files).
struct InputConfig: Codable, Identifiable, Equatable {
    /// Settings › General › "Loop new video inputs" (default off). Used when an input is *created*
    /// (Add Input, Finder drop, API AddInput) — loading a project keeps each input's saved value.
    static let newVideoLoopKey = "newVideoLoop"
    static var newVideoLoop: Bool { UserDefaults.standard.bool(forKey: newVideoLoopKey) }

    var id = UUID()
    var kind: InputKind
    var name: String
    // media / stream
    var url: String = ""
    var loop: Bool = true
    var lowLatency: Bool = true
    /// Network stream: picture and sound wait only as long as the sound needs (LiveSoundSync), e.g. a return feed.
    var shortestDelay: Bool = false
    var hardwareDecode: Bool = true
    /// Files: turned and with square pixels as the file says. New inputs only; missing in an older project = off, as it looked then.
    var uprightFile: Bool = false
    var autoPlay: Bool = true
    var autoPause: Bool = true
    var autoRestart: Bool = false
    /// With ME 2: where this input may go (Normal / Always both / Only ME 1 / Only ME 2).
    var destination: InputDestination = .normal
    /// Only ME 2: when this clip ends on ME 2, ME 2 follows ME 1 again.
    var returnAfterEnd: Bool = true
    var markIn: Double = -1
    var markOut: Double = -1
    var rate: Double = 1
    // ndi
    var ndiSource: String = ""
    var ndiLowBandwidth: Bool = false
    // omt: a discovered name ("HOST (Source)") or omt://host:port
    var omtSource: String = ""
    // decklink
    var deckLinkIndex: Int = 0
    /// Which device that is, learned when it opens ("" / 0 = a project from before: only its place in the list).
    var deckLinkName = ""
    var deckLinkID: Int64 = 0
    // camera
    var cameraID: String = ""
    /// Its USB serial number, learned when it opens ("" = none, or a project from before). cameraID names the USB port (CameraMatch).
    var cameraSerial: String = ""
    var audioDeviceID: String = ""
    /// Audio input: channels of the interface (nil = 1/2 as always; AudioChannels.swift)
    var audioChannels: AudioChannelPick? = nil
    /// Capture format (vMix "Format"): "" = automatic (match the program), else "1920x1080@29.97"
    var cameraFormat: String = ""
    // color
    var color: String = "bars"   // "bars", "black", "white", or "#RRGGBB"
    // image
    var imagePath: String = ""
    // title
    var title: TitleDocument? = nil
    // screen / window capture (ScreenCaptureKit)
    var screenDisplayID: UInt32 = 0     // 0 = main display
    var screenWindowID: UInt32 = 0      // 0 = whole display
    var showCursor: Bool = true
    /// Also capture sound: display = whole Mac (minus HongMix), window = the owning app only.
    var captureAudio: Bool = false
    var captureFPS: Int = 30
    // web browser
    var browserURL: String = "https://"
    var browserWidth: Int = 1920
    var browserHeight: Int = 1080
    var browserTransparent: Bool = true
    /// false = embedded Chromium (default, like vMix); true = Safari/WebKit (plays H.264/AAC pages,
    /// but needs Screen Recording permission for smooth frames)
    var browserUseWebKit: Bool = false
    // picture
    var adjust = VideoAdjust()
    // audio
    var volume: Float = 0.8
    var muted: Bool = false
    var audioFollowsVideo: Bool = true
    var buses: String = "M"          // any of "MABCDEFG"
    /// Own level per aux bus ("A"…"G"); missing = level 1, follows the fader (as before)
    var busSends: [String: BusSend] = [:]
    /// 2.9.6 (#131, option "mixerMuteOnly"): buses this input is muted on only ("M" = Master), e.g. "A".
    /// Separate from `buses`: a bus mute never adds or removes routing. Ignored while the option is off.
    var mutedBuses: String = ""
    var gainDB: Float = 0
    var balance: Float = 0
    var channel1: Float = 1
    var channel2: Float = 1
    var audioFX = AudioFX()
    // recording
    var multiCorder: Bool = false
    /// Never on air: not to Preview / Program, no overlay or layer; still in a MultiView and on monitors (a clock).
    var neverOnAir: Bool = false
    /// Clock input settings (ClockFace.swift).
    var clock: ClockSettings? = nil
    /// Test Signal settings (TestSignalLogic.swift). Stored on a colour input showing bars: older versions open it
    /// as bars and ignore this key.
    var testSignal: TestSignalSettings? = nil
    /// Show this input using the compact thumbnail tile layout.
    var collapsed: Bool = false
    /// Fully fold an input card to its title bar while leaving the switcher input available.
    var folded: Bool = false
    /// Not listed among the input tiles (audio inputs: they live in the mixer; off by default)
    var hiddenInInputs: Bool = false
    /// Signal loss (live inputs): 0 keep last frame, 1 black, 2 colour bars "NO SIGNAL"
    var lossMode: Int = 2
    var backupInputID: UUID? = nil      // failover: cut to this input when this one is live and loses signal
    var autoReturn: Bool = true         // cut back when the signal returns
    var lossAlert: Bool = true          // sound + red banner
    /// vMix Layers / MultiView: up to 10 inputs drawn on top of this one (split screens, PIP, backgrounds)
    var layers: [InputLayer] = []
    /// vMix input category (colour tab): 0 none, 1…6 red, green, orange, purple, aqua, blue
    var category: Int = 0
    /// vMix Triggers: run functions when this input goes on air, comes off, finishes …
    var triggers: [InputTrigger] = []
    /// List input: files played one after another (empty = single file in `url`)
    var playlist: [String] = []
    var playlistIndex: Int = 0
    /// 3D LUT (.cube) applied to this input's picture
    var lutPath: String = ""
    var lutStrength: Float = 1
    /// Alpha / Fill & Key mapping
    var alphaKey = AlphaKeySettings()
    /// AI background removal (person segmentation, no green screen)
    var bgRemoval = BGRemovalSettings()
    /// AI upscaling of low-resolution sources (VideoToolbox super resolution, macOS 26+)
    var upscale = false
    /// Instant Replay input: 0 = channel A, 1 = channel B
    var replayChannel: Int = 0
    /// Photos (folder slideshow) / PDF Slides settings (SlideInputs.swift)
    var slides = SlideSettings()
    /// Virtual Set settings (SlideInputs.swift)
    var virtualSet = VirtualSetSettings()
    /// MultiLayout boxes, scenes, background (MultiLayoutLogic.swift)
    var multiLayout = MultiLayoutSettings()
    /// Remote Guest input: which guest slot it shows (Remote Guests window assigns guests to slots)
    var guestSlot = 1
    /// Video Cue input: which cue player it shows (1 = the first; each player has its own playlists)
    var cuePlayer = 1
    /// Teleprompter input: which display profile it draws with (PrompterLogic.swift); nil = the first
    var prompterProfile: UUID? = nil
    /// PTZ camera control (PTZ.swift); nil = not configured
    var ptz: PTZCameraConfig? = nil
    /// CCU: the camera's make / protocol (CameraControl.swift); nil = VISCA when the PTZ link speaks it, else none
    var cameraBrand: CameraBrand? = nil
    /// CCU Sony: the camera picked from the search (IP address or USB serial) and its SSH fingerprint the operator
    /// accepted on the first connect (the camera password is never saved)
    var sonyCamera: String? = nil
    var sonyFingerprint: String? = nil
    /// 2.9.6 CCU: a network camera's address (Blackmagic REST, ATEM, Panasonic AW, Canon XC); nil = not set
    var ccu: CCUConnection? = nil
    /// Virtual input (vMix Virtual Input, VirtualInput.swift): id of the input whose picture it shares; "" = normal input
    var virtualOf: String = ""
    /// 3.0.0 Virtual PTZ (VirtualPTZ.swift): a virtual input whose picture is a moving box of the original; nil = none
    var vptz: VirtualPTZConfig? = nil

    /// Settings › Mistake prevention: new Teleprompter inputs start with "Never on air" on (default off).
    static let prompterNeverOnAirKey = "prompterNeverOnAir"

    init(kind: InputKind, name: String) {
        self.kind = kind
        self.name = name
        uprightFile = kind == .media
        collapsed = kind.isAudioOnly          // audio-only inputs start collapsed (no empty picture box)
        // a clock (and, if chosen, a prompter) is for the MultiView / monitors, not for Program
        neverOnAir = kind == .clock || (kind == .prompter && UserDefaults.standard.bool(forKey: Self.prompterNeverOnAirKey))
        if kind == .clock { clock = ClockSettings() }
        if kind == .pdfSlides { slides.transition = .cut }   // presentations: Cut by default
    }

    private enum LegacyKeys: String, CodingKey { case busMaster }

    // Tolerant decoding: project files from older versions may miss newer keys.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let k = try c.decode(InputKind.self, forKey: .kind)
        let d = InputConfig(kind: k, name: k.label)
        kind = k
        id = c.value(.id, UUID())
        name = c.value(.name, d.name)
        url = c.value(.url, d.url)
        loop = c.value(.loop, d.loop)
        lowLatency = c.value(.lowLatency, d.lowLatency)
        shortestDelay = c.value(.shortestDelay, false)
        hardwareDecode = c.value(.hardwareDecode, d.hardwareDecode)
        uprightFile = c.value(.uprightFile, false)
        audioFX = c.value(.audioFX, d.audioFX)
        autoPlay = c.value(.autoPlay, d.autoPlay)
        autoPause = c.value(.autoPause, d.autoPause)
        autoRestart = c.value(.autoRestart, d.autoRestart)
        destination = c.value(.destination, d.destination)
        returnAfterEnd = c.value(.returnAfterEnd, d.returnAfterEnd)
        markIn = c.value(.markIn, d.markIn)
        markOut = c.value(.markOut, d.markOut)
        rate = c.value(.rate, d.rate)
        ndiSource = c.value(.ndiSource, d.ndiSource)
        ndiLowBandwidth = c.value(.ndiLowBandwidth, d.ndiLowBandwidth)
        omtSource = c.value(.omtSource, d.omtSource)
        deckLinkIndex = c.value(.deckLinkIndex, d.deckLinkIndex)
        deckLinkName = c.value(.deckLinkName, d.deckLinkName)
        deckLinkID = c.value(.deckLinkID, d.deckLinkID)
        cameraID = c.value(.cameraID, d.cameraID)
        cameraSerial = c.value(.cameraSerial, d.cameraSerial)
        audioDeviceID = c.value(.audioDeviceID, d.audioDeviceID)
        audioChannels = try? c.decodeIfPresent(AudioChannelPick.self, forKey: .audioChannels)
        cameraFormat = c.value(.cameraFormat, d.cameraFormat)
        color = c.value(.color, d.color)
        imagePath = c.value(.imagePath, d.imagePath)
        title = c.value(.title, d.title)
        screenDisplayID = c.value(.screenDisplayID, d.screenDisplayID)
        screenWindowID = c.value(.screenWindowID, d.screenWindowID)
        showCursor = c.value(.showCursor, d.showCursor)
        captureAudio = c.value(.captureAudio, d.captureAudio)
        captureFPS = c.value(.captureFPS, d.captureFPS)
        browserURL = c.value(.browserURL, d.browserURL)
        browserWidth = c.value(.browserWidth, d.browserWidth)
        browserHeight = c.value(.browserHeight, d.browserHeight)
        browserTransparent = c.value(.browserTransparent, d.browserTransparent)
        browserUseWebKit = c.value(.browserUseWebKit, d.browserUseWebKit)
        adjust = c.value(.adjust, d.adjust)
        volume = c.value(.volume, d.volume)
        muted = c.value(.muted, d.muted)
        audioFollowsVideo = c.value(.audioFollowsVideo, d.audioFollowsVideo)
        gainDB = c.value(.gainDB, d.gainDB)
        balance = c.value(.balance, d.balance)
        channel1 = c.value(.channel1, d.channel1)
        channel2 = c.value(.channel2, d.channel2)
        multiCorder = c.value(.multiCorder, d.multiCorder)
        neverOnAir = c.value(.neverOnAir, k == .clock)
        clock = c.value(.clock, d.clock)
        testSignal = try? c.decodeIfPresent(TestSignalSettings.self, forKey: .testSignal)
        collapsed = c.value(.collapsed, d.collapsed)
        folded = c.value(.folded, d.folded)
        hiddenInInputs = c.value(.hiddenInInputs, d.hiddenInInputs)
        lossMode = c.value(.lossMode, d.lossMode)
        backupInputID = c.value(.backupInputID, d.backupInputID)
        autoReturn = c.value(.autoReturn, d.autoReturn)
        lossAlert = c.value(.lossAlert, d.lossAlert)
        layers = c.value(.layers, d.layers)
        category = c.value(.category, d.category)
        triggers = c.value(.triggers, d.triggers)
        playlist = c.value(.playlist, d.playlist)
        playlistIndex = c.value(.playlistIndex, d.playlistIndex)
        lutPath = c.value(.lutPath, d.lutPath)
        lutStrength = c.value(.lutStrength, d.lutStrength)
        alphaKey = c.value(.alphaKey, d.alphaKey)
        bgRemoval = c.value(.bgRemoval, d.bgRemoval)
        upscale = c.value(.upscale, d.upscale)
        replayChannel = c.value(.replayChannel, d.replayChannel)
        slides = c.value(.slides, d.slides)
        virtualSet = c.value(.virtualSet, d.virtualSet)
        multiLayout = c.value(.multiLayout, d.multiLayout)
        guestSlot = c.value(.guestSlot, d.guestSlot)
        cuePlayer = min(max(1, c.value(.cuePlayer, d.cuePlayer)), VideoCueEngine.maxPlayers)
        prompterProfile = c.value(.prompterProfile, d.prompterProfile)
        ptz = c.value(.ptz, d.ptz)
        cameraBrand = c.value(.cameraBrand, d.cameraBrand)
        sonyCamera = c.value(.sonyCamera, d.sonyCamera)
        sonyFingerprint = c.value(.sonyFingerprint, d.sonyFingerprint)
        ccu = c.value(.ccu, d.ccu)
        virtualOf = c.value(.virtualOf, d.virtualOf)
        vptz = c.value(.vptz, d.vptz)
        busSends = c.value(.busSends, d.busSends)
        mutedBuses = AudioBus.letters(c.value(.mutedBuses, d.mutedBuses))
        if let b: String = try? c.decodeIfPresent(String.self, forKey: .buses) {
            buses = b
        } else {
            let legacy = try? decoder.container(keyedBy: LegacyKeys.self)
            let master = legacy.map { $0.value(.busMaster, true) } ?? true
            buses = master ? "M" : ""
        }
    }
}

enum AudioBus {
    static let all = ["M", "A", "B", "C", "D", "E", "F", "G"]
    static let aux = ["A", "B", "C", "D", "E", "F", "G"]

    static func index(_ name: String) -> Int? { all.firstIndex(of: name.uppercased()) }

    static func mask(_ buses: String) -> UInt8 {
        var m: UInt8 = 0
        for ch in buses.uppercased() {
            if let i = all.firstIndex(of: String(ch)) { m |= UInt8(1 << i) }
        }
        return m
    }

    static func letters(_ buses: String) -> String {
        all.filter { buses.uppercased().contains($0) }.joined()
    }
}

/// 2.9.6 (#131, otiumvisuals): Settings key: the audio key can mute one bus only (bus view: that bus;
/// Master view: right-click › Master only). Off (default): `mutedBuses` is ignored, the key mutes everywhere.
enum MuteOnly {
    static let key = "mixerMuteOnly"
    static var enabled: Bool { UserDefaults.standard.bool(forKey: key) }
}

/// What an input sends to one aux bus (A–G). Master always takes the channel fader.
struct BusSend: Codable, Equatable {
    /// fader position 0…1 (gain = level², like the channel fader); 1 = the same as Master
    var level: Float = 1
    /// true: × the channel fader (turning the channel down turns this bus down too);
    /// false: own level, independent of the channel fader (mute and Audio Auto still apply)
    var followsFader = true

    init(level: Float = 1, followsFader: Bool = true) { self.level = level; self.followsFader = followsFader }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        level = (try? c.decode(Float.self, forKey: .level)) ?? 1
        followsFader = (try? c.decode(Bool.self, forKey: .followsFader)) ?? true
    }
    var isDefault: Bool { level == 1 && followsFader }
}

/// Audio parameters read by the render thread.
struct AudioParams {
    var gain: Float = 0.64            // fader (volume²)
    var trim: Float = 1               // input gain (linear)
    var leftGain: Float = 1           // balance × channel volume
    var rightGain: Float = 1
    var muted = false
    var followsVideo = true
    var busMask: UInt8 = 1            // bit 0 = Master, 1 = A … 7 = G
    var sendGain = [Float](repeating: 1, count: 8)   // per bus (index as busMask), aux buses only
    var sendOwn: UInt8 = 0            // buses whose send ignores the channel fader
    var busMute: UInt8 = 0            // 2.9.6: buses this input is muted on only (bits as busMask); routing unchanged
    var solo = false
    var quick = false                 // InputConfig.shortestDelay
    var fx = AudioFX()
}

final class InputTransportState: ObservableObject {
    @Published var position: Double = 0
    @Published var duration: Double = 0
}

/// Base class for all inputs.
class InputSource: ObservableObject, Identifiable {
    let id: UUID
    let kind: InputKind
    @Published var name: String { didSet { paramsLock.lock(); nameStore = name; paramsLock.unlock() } }
    private var nameStore = ""
    /// Render thread (MultiView labels): a String read while the main thread renames it can crash.
    var nameSnapshot: String {
        paramsLock.lock(); defer { paramsLock.unlock() }
        return nameStore
    }
    @Published var status: String = ""
    @Published var state: Int32 = Int32(MC_STATE_IDLE)

    // audio
    @Published var volume: Float { didSet { syncAudioParams() } }
    @Published var muted: Bool { didSet { syncAudioParams() } }
    @Published var audioFollowsVideo: Bool { didSet { syncAudioParams() } }
    @Published var buses: String { didSet { syncAudioParams() } }
    @Published var busSends: [String: BusSend] { didSet { syncAudioParams() } }
    /// 2.9.6 (#131): buses muted for this input only (letters, "M" = Master). Never changes `buses`.
    @Published var mutedBuses: String { didSet { syncAudioParams() } }
    @Published var gainDB: Float { didSet { syncAudioParams() } }
    @Published var balance: Float { didSet { syncAudioParams() } }
    @Published var channel1: Float { didSet { syncAudioParams() } }
    @Published var channel2: Float { didSet { syncAudioParams() } }
    @Published var solo: Bool = false { didSet { syncAudioParams() } }
    @Published var audioFX: AudioFX { didSet { syncAudioParams(); if audioFX.delayMs != oldValue.delayMs { applyAudioLead() } } }
    @Published private(set) var hasAudioSignal = false
    @Published private(set) var hasAudioTrack = false
    var hasAudio: Bool { hasAudioTrack || hasAudioSignal }
    private let audioPresenceLock = NSLock()
    private var audioPresenceNotified = false

    // media transport
    @Published var playing: Bool = true { didSet { if !playing { pausedAt = CACurrentMediaTime() }; applyTransport() } }
    /// Main thread: the last time it was paused, or stopped at its end.
    private(set) var pausedAt: CFTimeInterval = 0
    @Published var looping: Bool { didSet { applyTransport() } }
    @Published var markIn: Double { didSet { applyTransport() } }
    @Published var markOut: Double { didSet { applyTransport() } }
    @Published var rate: Double { didSet { applyTransport() } }
    @Published var autoPlay: Bool
    @Published var autoPause: Bool
    @Published var autoRestart: Bool
    @Published var destination: InputDestination
    @Published var returnAfterEnd: Bool
    // Keep the high-frequency playhead clock out of InputSource.objectWillChange. The input
    // card observes InputSource for configuration and status; only transport controls observe this.
    let transport = InputTransportState()
    var position: Double {
        get { transport.position }
        set { transport.position = newValue }
    }
    var duration: Double {
        get { transport.duration }
        set { transport.duration = newValue }
    }

    // picture / recording
    @Published var adjust: VideoAdjust {
        didSet {
            // "changes direct live" off and this input on air: the air keeps the old look until the next take
            if heldAdjust == nil, adjust != oldValue, InputSource.holdOnAir?(self) == true { heldAdjust = oldValue }
            syncVideoParams()
        }
    }
    /// The look on air while changes wait (nil = none waiting). Main thread writes, the render thread reads airAdjust.
    @Published private(set) var heldAdjust: VideoAdjust? { didSet { syncVideoParams(); InputSource.heldChanged?() } }
    /// Engine hook: a change started or stopped waiting (the Preview bar's "Apply changes" key follows it).
    static var heldChanged: (() -> Void)?
    /// Engine hook: should a change to this input wait for the next take? (main thread)
    static var holdOnAir: ((InputSource) -> Bool)?
    /// Engine hook: these inputs are about to show in this one's layers / boxes (main thread, before the render thread sees it).
    static var layersEnter: ((InputSource, [UUID]) -> Void)?
    /// 2.9.4: inputs whose next look change waits for the take even with "changes direct live" on (colour match)
    static var forceHold: Set<UUID> = []
    /// Something waits for the next take (look; a MultiLayout also its box changes).
    var hasHeld: Bool { heldAdjust != nil || heldLUT != nil }

    /// The waiting changes go on air (a take, the apply button, or "direct live" switched on).
    func applyHeld() {
        // a running AUTO slide must end too, or it keeps the half-blended look on air for good
        if let t = heldAnimation {
            t.invalidate(); heldAnimation = nil
            paramsLock.lock(); airAdjustStore = nil; refreshChromaLocked(); paramsLock.unlock()
        }
        if heldAdjust != nil, heldLUT != nil {      // both at once, so the two setters below change nothing more
            paramsLock.lock()
            airAdjustStore = nil; lutStore = (LUTLook(path: lutPath, strength: lutStrength), nil); refreshChromaLocked()
            paramsLock.unlock()
        }
        if heldAdjust != nil { heldAdjust = nil }
        if heldLUT != nil { heldLUT = nil }
    }

    /// AUTO on an input that is on air as an overlay / layer: the on-air look slides to the new one in
    /// `seconds` (eased), then the change counts as applied. A CUT or new change during it just wins.
    func animateHeld(seconds: Double) {
        guard let from = heldAdjust else { applyHeld(); return }   // nothing to slide (e.g. only a LUT or MultiLayout boxes wait)
        heldAnimation?.invalidate()
        let start = Date()
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] t in
            guard let self, self.heldAdjust != nil else {
                t.invalidate()
                if let self { self.heldAnimation = nil; self.paramsLock.lock(); self.airAdjustStore = nil; self.refreshChromaLocked(); self.paramsLock.unlock() }
                return
            }
            let p = min(1, Date().timeIntervalSince(start) / max(0.05, seconds))
            if p >= 1 { t.invalidate(); self.heldAnimation = nil; self.applyHeld(); return }   // also what a subclass holds (MultiLayout boxes)
            let e = Float(p * p * (3 - 2 * p))     // smoothstep: starts and lands softly
            self.paramsLock.lock(); self.airAdjustStore = from.blend(to: self.adjust, e); self.refreshChromaLocked(); self.paramsLock.unlock()
        }
        RunLoop.main.add(timer, forMode: .common)      // keeps sliding while a slider is dragged or a menu is open
        heldAnimation = timer
    }
    private var heldAnimation: Timer?
    @Published var multiCorder: Bool
    /// Never on air (Input settings › General): Preview / Program / overlays / layers refuse it.
    @Published var neverOnAir: Bool
    @Published var collapsed: Bool = false
    @Published var folded: Bool = false
    @Published var hiddenInInputs: Bool = false
    @Published var lossMode: Int = 2 { didSet { applyLossSubstitute() } }
    @Published var backupInputID: UUID?
    @Published var autoReturn = true
    @Published var lossAlert = true
    @Published var category: Int = 0
    @Published var triggers: [InputTrigger] = []
    /// 3D LUT (.cube) — snapshot read by the render thread
    @Published var lutPath: String = "" { didSet {
        holdLUT(LUTLook(path: oldValue, strength: lutStrength)); syncLUT()
        if !lutPath.isEmpty { LUTCache.shared.preload(lutPath) }
    } }
    @Published var lutStrength: Float = 1 { didSet { holdLUT(LUTLook(path: lutPath, strength: oldValue)); syncLUT() } }
    /// The LUT on air while a change to it waits (as heldAdjust; nil = none waiting).
    @Published private(set) var heldLUT: LUTLook? { didSet { syncLUT(); InputSource.heldChanged?() } }
    private func holdLUT(_ old: LUTLook) {
        guard heldLUT == nil, old.differs(from: LUTLook(path: lutPath, strength: lutStrength)), InputSource.holdOnAir?(self) == true else { return }
        heldLUT = old
    }
    private var lutStore: (air: LUTLook, edit: LUTLook?) = (LUTLook(), nil)
    /// Render thread: the LUT on air, and the new one while it waits (nil = none waiting).
    var lutPair: (air: LUTLook, edit: LUTLook?) {
        paramsLock.lock(); defer { paramsLock.unlock() }
        return lutStore
    }
    private func syncLUT() {
        let now = LUTLook(path: lutPath, strength: lutStrength), held = heldLUT
        paramsLock.lock(); lutStore = (held ?? now, held == nil ? nil : now); paramsLock.unlock()
    }
    /// Alpha / Fill & Key — snapshot read by the render thread
    @Published var alphaKey = AlphaKeySettings() { didSet { paramsLock.lock(); alphaKeyStore = alphaKey; paramsLock.unlock() } }
    private var alphaKeyStore = AlphaKeySettings()
    var alphaKeySnapshot: AlphaKeySettings {
        paramsLock.lock(); defer { paramsLock.unlock() }
        return alphaKeyStore
    }
    /// AI background removal — snapshot read by the render thread
    @Published var bgRemoval = BGRemovalSettings() { didSet { paramsLock.lock(); bgRemovalStore = bgRemoval; paramsLock.unlock() } }
    private var bgRemovalStore = BGRemovalSettings()
    var bgRemovalSnapshot: BGRemovalSettings {
        paramsLock.lock(); defer { paramsLock.unlock() }
        return bgRemovalStore
    }
    /// AI upscaling (super resolution) — snapshot read by the render thread
    @Published var upscale = false { didSet { paramsLock.lock(); upscaleStore = upscale; paramsLock.unlock() } }
    private var upscaleStore = false
    var upscaleSnapshot: Bool {
        paramsLock.lock(); defer { paramsLock.unlock() }
        return upscaleStore
    }
    /// Super-resolution worker (nil while upscaling is off). Set by the render thread, read by the UI
    /// and the API — guarded so a read never races the render thread's write.
    private var upscalerStore: Upscaler?
    var upscaler: Upscaler? {
        get { paramsLock.lock(); defer { paramsLock.unlock() }; return upscalerStore }
        set {
            paramsLock.lock(); let old = upscalerStore; upscalerStore = newValue; paramsLock.unlock()
            // the render thread sets this: ending the model session can take a moment, so it is released elsewhere
            if let old { DispatchQueue.global(qos: .utility).async { withExtendedLifetime(old) {} } }
        }
    }
    /// Vision worker for this input (nil while background removal is off). Set by the render thread, read by the
    /// UI once a second: guarded like `upscaler` (2.9.5: the UI read a remover the render thread had just freed).
    private var bgRemoverStore: BackgroundRemover?
    var bgRemover: BackgroundRemover? {
        get { paramsLock.lock(); defer { paramsLock.unlock() }; return bgRemoverStore }
        set {
            paramsLock.lock(); let old = bgRemoverStore; bgRemoverStore = newValue; paramsLock.unlock()
            if let old, old !== newValue { DispatchQueue.global(qos: .utility).async { withExtendedLifetime(old) {} } }
        }
    }
    /// Render thread: last alpha/key result, reused while fill and key frames don't change.
    var keyCacheFill: CVPixelBuffer?
    var keyCacheKey: CVPixelBuffer?
    var keyCacheOut: CVPixelBuffer?
    /// Advanced chroma key pre-pass: reused while the source frame and the settings stay the same (render thread).
    var chromaCacheSrc: CVPixelBuffer?
    var chromaCacheOut: CVPixelBuffer?
    var chromaCacheSettings: ChromaKeySettings?
    /// The frame before the advanced key (and whether it is premultiplied), for the Input Settings preview: it keys
    /// the look being edited itself, and `composed` is already keyed with the on-air look (paramsLock).
    private var chromaRawStore: (buf: CVPixelBuffer, premul: Bool)?
    var chromaRaw: (buf: CVPixelBuffer, premul: Bool)? {
        get { paramsLock.lock(); defer { paramsLock.unlock() }; return chromaRawStore }
        set { paramsLock.lock(); chromaRawStore = newValue; paramsLock.unlock() }
    }
    /// On take with a waiting change to the advanced key: the frame keyed with the edited look (Preview), set
    /// only while that look differs from the one on air; `chromaEditPremul` = it is a keyed (premultiplied) frame.
    var chromaEditOut: CVPixelBuffer?
    var chromaEditPremul = false
    var chromaEditSettings: ChromaKeySettings?
    var chromaEditSrc: CVPixelBuffer?
    var keyCacheSettings = AlphaKeySettings()
    /// Render thread: what `composed` was drawn from — reused while every layer is unchanged (static graphics).
    var composeKey: [ComposeLayer]?
    /// Render thread: the source frame of the last even tick (#153: an unseen input's effects run on every other tick).
    var heldSource: CVPixelBuffer?
    /// Render thread: last LUT result, reused while the source frame doesn't change.
    var lutCacheSrc: CVPixelBuffer?
    var lutCacheOut: CVPixelBuffer?
    var lutCachePath = ""
    var lutCacheStrength: Float = -1
    var lutCacheLUT: CubeLUT?        // a reloaded file is another one: a still picture is drawn again
    /// Render thread: the same for a LUT that waits for the next take (Preview only).
    var lutEditSrc: CVPixelBuffer?
    var lutEditOut: CVPixelBuffer?
    var lutEditLook = LUTLook()
    var lutEditLUT: CubeLUT?
    /// Engine hook for trigger events (main thread).
    static var eventSink: ((InputSource, TriggerEvent) -> Void)?
    func emit(_ e: TriggerEvent) {
        if Thread.isMainThread { InputSource.eventSink?(self, e) }
        else { DispatchQueue.main.async { InputSource.eventSink?(self, e) } }
    }
    /// Layers (MultiView) — edited on the main thread, read by the render thread via `layersSnapshot`.
    @Published var layers: [InputLayer] = [] { willSet {
        guard let enter = InputSource.layersEnter else { return }
        let new = newValue.compactMap { n in n.visible && !layers.contains { $0.visible && $0.inputID == n.inputID } ? n.inputID : nil }
        if !new.isEmpty { enter(self, new) }
    } didSet { paramsLock.lock(); layersStore = layers; paramsLock.unlock() } }
    private var layersStore: [InputLayer] = []
    var layersSnapshot: [InputLayer] {
        paramsLock.lock(); defer { paramsLock.unlock() }
        return layersStore
    }
    /// Render thread: this input with its layers composed (nil when it has none).
    private var composedStore: CVPixelBuffer?
    var composed: CVPixelBuffer? {
        get { paramsLock.lock(); defer { paramsLock.unlock() }; return composedStore }
        set { paramsLock.lock(); composedStore = newValue; paramsLock.unlock() }
    }
    /// What this input looks like: composed with its layers if it has any, else its own frame.
    func currentFrame() -> CVPixelBuffer? { composed ?? video.latest() }
    /// Lightweight input-grid image. Program and main Preview always use `currentFrame()`.
    func monitorFrame() -> CVPixelBuffer? { composed ?? video.monitorLatest() }
    func setInputTileVisible(_ visible: Bool) { video.setMonitorDemand(visible) }

    /// Publish audio presence once, outside the real-time callback, so silent/no-track inputs
    /// don't reserve a meter in the mixer UI.
    func noteAudioFrame() {
        audioPresenceLock.lock()
        let shouldPublish = !audioPresenceNotified
        audioPresenceNotified = true
        audioPresenceLock.unlock()
        if shouldPublish { DispatchQueue.main.async { self.hasAudioSignal = true } }
    }
    /// FFmpeg reports stream metadata as soon as probing and decoder setup complete, before playback.
    func noteAudioTrack(_ present: Bool) {
        DispatchQueue.main.async { if self.hasAudioTrack != present { self.hasAudioTrack = present } }
    }
    /// Live input stopped delivering frames (or errored) after having had signal.
    @Published private(set) var signalLost = false
    private(set) var lostSince: Date?
    private(set) var hadSignal = false
    private var goodSince: CFTimeInterval = 0

    /// The transport is connected even when no new frames arrive (NDI screen capture sends on change only).
    var linkAlive: Bool { false }
    /// Files: the picture stands because the file has no other one for this moment (freeze watchdog).
    var holdsPicture: Bool { false }

    /// Inputs that carry a live signal (files, titles, colours, images never "lose signal").
    var isLiveSource: Bool { [.stream, .ndi, .omt, .camera, .decklink, .screen].contains(kind) }

    /// Called ~20×/s on the main thread. Returns +1 when the signal was just lost, -1 when it just returned.
    func checkSignal(now: CFTimeInterval) -> Int {
        guard isLiveSource else { return 0 }
        let age = video.age
        let errored = state == Int32(MC_STATE_ERROR)
        let link = hadSignal && linkAlive      // connected sender with a static picture = still a signal
        let ok = (age < 0.8 || link) && !errored
        if ok {
            if !hadSignal { hadSignal = true }
            if signalLost {
                if goodSince == 0 { goodSince = now }
                if now - goodSince > 2.0 {          // stable again for 2 s (jitter buffer settled)
                    signalLost = false
                    lostSince = nil
                    goodSince = 0
                    applyLossSubstitute()
                    return -1
                }
            }
            return 0
        }
        goodSince = 0
        if hadSignal && !signalLost && ((age > 1.0 && !link) || errored) {
            signalLost = true
            lostSince = Date()
            applyLossSubstitute()
            return 1
        }
        return 0
    }

    func applyLossSubstitute() {
        video.substitute = signalLost ? (lossMode == 1 ? Slates.black : (lossMode == 2 ? Slates.noSignal : nil)) : nil
    }

    let video = VideoSlot()
    let audio = AudioRing()
    var config: InputConfig

    private let paramsLock = NSLock()
    private var audioParamsStore = AudioParams()
    private var adjustStore = VideoAdjust()
    private var airAdjustStore: VideoAdjust?

    // Render-thread-only mixer state.
    var mixPrimed = false
    /// 2.9.2 (live): the delay target (frames) the ring was last primed or re-aligned to. A delay change is
    /// measured from here, not from the previous tick: the slider moves 10 ms at a time, so tick-to-tick steps
    /// never reached the re-prime threshold and the whole change crept in through the ±0.5 % resampler
    /// (+500 ms took ~100 s, pitch off meanwhile).
    var mixSettledTarget = 0
    /// 2.8.9: smoothed file sync error (s) over the fresh-frame ticks; nil = no estimate yet. A clip whose rate
    /// differs from the program's sweeps the raw error across a whole tick: only the average says it drifted.
    var mixSyncAvg: Double?
    /// The picture last judged by the file lip sync: when it came, and the tick that showed it first.
    var mixSyncPicture = (shown: 0.0, pick: 0.0)
    var mixSyncOff = 0          // 2.8.9 file lip sync: ticks in a row the sound was off by more than half a frame
    var mixBufferGeneration: UInt64 = 0
    private let audioMixHoldLock = NSLock()
    private var _audioMixHeld = false
    private var audioMixHoldNo = 0
    var audioMixHeld: Bool { audioMixHold != nil }
    /// The number of the hold that is on (nil = none).
    var audioMixHold: Int? {
        audioMixHoldLock.lock(); defer { audioMixHoldLock.unlock() }
        return _audioMixHeld ? audioMixHoldNo : nil
    }
    func setAudioMixHeld(_ held: Bool) {
        audioMixHoldLock.lock(); _audioMixHeld = held; if held { audioMixHoldNo &+= 1 }; audioMixHoldLock.unlock()
    }
    /// The mixer lets go of the hold it looked at, not of one that was set meanwhile.
    func releaseAudioMixHold(_ no: Int) {
        audioMixHoldLock.lock(); if audioMixHoldNo == no { _audioMixHeld = false }; audioMixHoldLock.unlock()
    }
    private let mixDiagnosticsLock = NSLock()
    private var _mixPrimeTransitions: Int64 = 0
    private var _mixUnderflows: Int64 = 0
    func recordMixPrime() { mixDiagnosticsLock.lock(); _mixPrimeTransitions += 1; mixDiagnosticsLock.unlock() }
    func recordMixUnderflow() { mixDiagnosticsLock.lock(); _mixUnderflows += 1; mixDiagnosticsLock.unlock() }
    /// 2.9.6: underflows split once judged (AudioUnderflow.Judge): the source sent no audio / the ring starved.
    private var _mixUnderflowsSilent: Int64 = 0
    private var _mixUnderflowsStarved: Int64 = 0
    private var _jitterExtraMs = 0
    func recordUnderflowVerdict(silent: Int, starved: Int) {
        mixDiagnosticsLock.lock(); _mixUnderflowsSilent += Int64(silent); _mixUnderflowsStarved += Int64(starved); mixDiagnosticsLock.unlock()
    }
    func publishJitterExtra(ms: Int) { mixDiagnosticsLock.lock(); _jitterExtraMs = ms; mixDiagnosticsLock.unlock() }
    /// 2.9.6 (248): sound skipped or held back while audible (lip-sync re-align, safety trim): heard as a short jump
    /// or gap that no underflow counter sees. `skipMaxMs` = the longest single skip.
    private var _audioSkips: Int64 = 0
    private var _audioSkipMaxMs = 0.0
    private var _audioRealignWaits: Int64 = 0
    func recordAudioSkip(frames: Int) {
        mixDiagnosticsLock.lock()
        _audioSkips += 1
        _audioSkipMaxMs = max(_audioSkipMaxMs, Double(frames) / 48)
        mixDiagnosticsLock.unlock()
    }
    func recordAudioRealignWait() { mixDiagnosticsLock.lock(); _audioRealignWaits += 1; mixDiagnosticsLock.unlock() }
    var audioSkipDiagnostics: (skips: Int64, skipMaxMs: Double, waits: Int64) {
        mixDiagnosticsLock.lock(); defer { mixDiagnosticsLock.unlock() }
        return (_audioSkips, _audioSkipMaxMs, _audioRealignWaits)
    }
    /// 2.9.6 (248) live lip sync: the picture delay (48 kHz frames) last given to `video` (mixer thread).
    var mixVideoDelayFrames = 0
    var mixSyncWait = SyncWait()
    var mixFresh = false                // its buffer was emptied: the next sound fades in
    var liveSync = LiveSoundSync()      // network streams: sound by its time stamps (mixer thread)
    /// Mixer thread: the source has sent sound.
    var mixHeardSound = false
    var mixAudioDiagnostics: (primes: Int64, underflows: Int64) {
        mixDiagnosticsLock.lock(); defer { mixDiagnosticsLock.unlock() }
        return (_mixPrimeTransitions, _mixUnderflows)
    }
    /// 2.9.6: `starved` is the one that counts as a HongMix problem; `jitterExtraMs` = the adaptive buffer's extra now.
    var underflowSplit: (silent: Int64, starved: Int64, jitterExtraMs: Int) {
        mixDiagnosticsLock.lock(); defer { mixDiagnosticsLock.unlock() }
        return (_mixUnderflowsSilent, _mixUnderflowsStarved, _jitterExtraMs)
    }
    /// Mixer thread only (AudioUnderflow): judge, concealment history, adaptive jitter target.
    let underflow = UnderflowState()
    func resetAudioDiagnostics() {
        audio.resetDiagnostics()
        (self as? FFmpegInput)?.resetAudioQueueDiagnostics()
        mixDiagnosticsLock.lock(); _mixPrimeTransitions = 0; _mixUnderflows = 0
        _mixUnderflowsSilent = 0; _mixUnderflowsStarved = 0
        _audioSkips = 0; _audioSkipMaxMs = 0; _audioRealignWaits = 0; mixDiagnosticsLock.unlock()
    }
    /// Render thread: trim × balance (left, right) used in the last mixed block (nil = not mixed yet), so a change ramps.
    var mixLastTrim: (Float, Float)? = nil
    var steady = SteadySource()   // render thread: its sound runs already (no hold before a cut)
    var sends = SendMemory()      // render thread: fader and bus sends of the last mixed block (AudioSends.swift)
    let dsp = InputDSPState()
    /// Audio Unit plugins of this input (render thread runs it after `dsp`).
    let auChain = AUChainBox()

    /// Overlay sources with straight alpha (NDI) vs premultiplied (images/titles drawn by CoreGraphics).
    var alphaPremultiplied: Bool { false }
    var supportsTransport: Bool { false }
    /// Full-frame picture drawn above this input's layers (Virtual Set foreground); premultiplied BGRA.
    var topOverlayFrame: CVPixelBuffer? { nil }

    init(config: InputConfig) {
        self.id = config.id
        self.kind = config.kind
        self.name = config.name
        self.volume = config.volume
        self.muted = config.muted
        self.audioFollowsVideo = config.audioFollowsVideo
        self.buses = config.buses
        self.busSends = config.busSends
        self.mutedBuses = config.mutedBuses
        self.gainDB = config.gainDB
        self.balance = config.balance
        self.channel1 = config.channel1
        self.channel2 = config.channel2
        self.audioFX = config.audioFX
        self.looping = config.loop
        self.markIn = config.markIn
        self.markOut = config.markOut
        self.rate = config.rate
        // File inputs are cued on load. goLive() starts them when CUT/transition puts them on air.
        // Keep streams and replay inputs on their existing transport defaults.
        if config.kind == .media { self.playing = false }
        self.autoPlay = config.autoPlay
        self.autoPause = config.autoPause
        self.autoRestart = config.autoRestart
        self.destination = config.destination
        self.returnAfterEnd = config.returnAfterEnd
        self.adjust = config.adjust
        self.multiCorder = config.multiCorder
        self.neverOnAir = config.neverOnAir
        self.collapsed = config.collapsed
        self.folded = config.folded
        self.hiddenInInputs = config.hiddenInInputs
        self.lossMode = config.lossMode
        self.backupInputID = config.backupInputID
        self.autoReturn = config.autoReturn
        self.lossAlert = config.lossAlert
        self.layers = config.layers
        self.category = config.category
        self.triggers = config.triggers
        self.lutPath = config.lutPath
        self.lutStrength = config.lutStrength
        self.alphaKey = config.alphaKey
        self.bgRemoval = config.bgRemoval
        self.upscale = config.upscale
        self.config = config
        layersStore = config.layers          // didSet doesn't run in init
        nameStore = config.name
        lutStore = (LUTLook(path: config.lutPath, strength: config.lutStrength), nil)
        alphaKeyStore = config.alphaKey
        bgRemovalStore = config.bgRemoval
        upscaleStore = config.upscale
        if !config.lutPath.isEmpty { LUTCache.shared.preload(config.lutPath) }
        syncAudioParams()
        syncVideoParams()
        // rendered on demand → reported at the program rate (vMix shows these at the output frame rate)
        video.followsProgramRate = [.color, .image, .title, .browser, .photos, .pdfSlides, .virtualSet, .multiLayout].contains(config.kind)
        video.keepsRecent = [.media, .videoCue, .stream, .ndi, .omt, .decklink].contains(config.kind)
    }

    var busMaster: Bool {
        get { buses.uppercased().contains("M") }
        set { setBus("M", newValue) }
    }

    func onBus(_ bus: String) -> Bool { buses.uppercased().contains(bus.uppercased()) }

    func send(_ bus: String) -> BusSend { busSends[bus.uppercased()] ?? BusSend() }
    func setSend(_ bus: String, _ s: BusSend) { busSends[bus.uppercased()] = s.isDefault ? nil : s }

    /// 2.9.6 (#131): muted on this bus only ("M" = Master). Only counts while the option is on.
    func mutedOn(_ bus: String) -> Bool { mutedBuses.uppercased().contains(bus.uppercased()) }
    /// Mute / unmute this input on one bus only. Routing (`buses`) is never touched.
    func setMutedOn(_ bus: String, _ on: Bool) {
        var set = Set(mutedBuses.uppercased().map { String($0) })
        if on { set.insert(bus.uppercased()) } else { set.remove(bus.uppercased()) }
        mutedBuses = AudioBus.letters(set.joined())
    }
    /// Re-reads the settings the audio snapshot depends on (Settings › "mixerMuteOnly" toggled).
    func refreshAudioParams() { syncAudioParams() }

    func setBus(_ bus: String, _ on: Bool) {
        var set = Set(buses.uppercased().map { String($0) })
        if on { set.insert(bus.uppercased()) } else { set.remove(bus.uppercased()) }
        buses = AudioBus.letters(set.joined())
    }

    var audioParams: AudioParams {
        paramsLock.lock()
        defer { paramsLock.unlock() }
        return audioParamsStore
    }

    var videoAdjust: VideoAdjust {
        paramsLock.lock()
        defer { paramsLock.unlock() }
        return adjustStore
    }

    /// Render thread: the look for Program, overlays and outputs (the held look while changes wait).
    var airAdjust: VideoAdjust {
        paramsLock.lock()
        defer { paramsLock.unlock() }
        return airAdjustStore ?? adjustStore
    }

    /// false: a picture of another Mac's input (MixerMirrorInput). It plays nothing here, so no buffer grows and no plugin is loaded.
    var hostsAudio: Bool { true }

    private func syncAudioParams() {
        let bal = max(-1, min(1, balance))
        let p = AudioParams(gain: volume * volume,
                            trim: powf(10, gainDB / 20),
                            leftGain: channel1 * (bal > 0 ? 1 - bal : 1),
                            rightGain: channel2 * (bal < 0 ? 1 + bal : 1),
                            muted: muted,
                            followsVideo: audioFollowsVideo,
                            busMask: AudioBus.mask(buses),
                            solo: solo,
                            fx: audioFX)
        var p2 = p
        p2.quick = config.shortestDelay && kind == .stream
        for (k, s) in busSends {
            guard let b = AudioBus.index(k), b > 0, b < 8 else { continue }
            p2.sendGain[b] = s.level * s.level
            if !s.followsFader { p2.sendOwn |= UInt8(1 << b) }
        }
        if !mutedBuses.isEmpty && MuteOnly.enabled { p2.busMute = AudioBus.mask(mutedBuses) }
        let hosts = hostsAudio
        if hosts { audio.ensureCapacity(seconds: AudioFX.ringSeconds(forDelayMs: AudioFX.clampedDelayMs(audioFX.delayMs, file: kind == .media))) }
        paramsLock.lock()
        audioParamsStore = p2
        paramsLock.unlock()
        guard hosts else { return }
        let slots = audioFX.au, box = auChain
        if Thread.isMainThread { AUHost.shared.sync(box, slots) } else { DispatchQueue.main.async { AUHost.shared.sync(box, slots) } }
    }

    private func syncVideoParams() {
        paramsLock.lock()
        adjustStore = adjust
        if heldAnimation == nil { airAdjustStore = heldAdjust }   // a running AUTO slide owns the on-air look
        refreshChromaLocked()
        paramsLock.unlock()
    }

    // Advanced chroma key (PR #75), worked out when the look changes, not on every frame.
    private var chromaPairStore: (edit: ChromaKeySettings?, air: ChromaKeySettings?) = (nil, nil)   // paramsLock
    /// Render thread reads it without the lock (a Bool): false = this input's frames skip the advanced-key pass.
    private(set) var usesAdvancedKey = false
    private func refreshChromaLocked() {
        let e = adjustStore.chromaKey, a = (airAdjustStore ?? adjustStore).chromaKey
        chromaPairStore = (e, a)
        usesAdvancedKey = e != nil || a != nil
    }
    /// Render thread: both advanced-key settings with one lock (the edited look and the look on air).
    var chromaPair: (edit: ChromaKeySettings?, air: ChromaKeySettings?) {
        paramsLock.lock(); defer { paramsLock.unlock() }
        return chromaPairStore
    }

    /// Snapshot for saving.
    func currentConfig() -> InputConfig {
        var c = config
        c.name = name
        c.volume = volume
        c.muted = muted
        c.audioFollowsVideo = audioFollowsVideo
        c.buses = buses
        c.busSends = busSends
        c.mutedBuses = mutedBuses
        c.gainDB = gainDB
        c.balance = balance
        c.channel1 = channel1
        c.channel2 = channel2
        c.audioFX = audioFX
        c.loop = looping
        c.markIn = markIn
        c.markOut = markOut
        c.rate = rate
        c.autoPlay = autoPlay
        c.autoPause = autoPause
        c.autoRestart = autoRestart
        c.destination = destination
        c.returnAfterEnd = returnAfterEnd
        c.adjust = adjust
        c.multiCorder = multiCorder
        c.neverOnAir = neverOnAir
        c.collapsed = collapsed
        c.folded = folded
        c.hiddenInInputs = hiddenInInputs
        c.lossMode = lossMode
        c.backupInputID = backupInputID
        c.autoReturn = autoReturn
        c.lossAlert = lossAlert
        c.layers = layers
        c.category = category
        c.triggers = triggers
        c.lutPath = lutPath
        c.lutStrength = lutStrength
        c.alphaKey = alphaKey
        c.bgRemoval = bgRemoval
        c.upscale = upscale
        return c
    }

    // Overridden by subclasses.
    func applyTransport() {}
    /// Files: a negative audio delay makes the decoder hand over sound earlier (FFmpegInput).
    func applyAudioLead() {}
    func pollPosition() {}
    func start() {}
    func stop() {}
    /// Main thread, before `stop` runs in the background.
    func willStop() {}
    func restart() {}
    func seek(seconds: Double) {}
    func setTally(program: Bool, preview: Bool) {}
    /// Called when the input goes to Output (program) or an overlay.
    func didGoLive() {}

    /// 3.0.1: main thread only — which "opening" the slow-open warning belongs to.
    private var openWarnGen = 0

    func postStatus(_ state: Int32, _ message: String) {
        DispatchQueue.main.async {
            // 2.9.1: assign only on change — every write tells the input's views (and the engine) to redraw
            if self.state != state { self.state = state }
            let text = AppLanguage.localizedStatus(message)
            if text != self.status {
                AppLog.write(state == Int32(MC_STATE_ERROR) ? "WARN " : "INFO ", "Input \(self.name): \(text)")
                self.status = text
            }
            // 3.0.1: a file whose open() never returns (a disk that stopped answering, a macOS folder-access
            // question nobody sees) used to sit at "opening" for ever without a word. Say so after 10 s; the
            // decoder keeps waiting and takes over as soon as the file opens.
            if message == "여는 중" {
                self.openWarnGen &+= 1
                let g = self.openWarnGen          // only the newest open may warn (a reopen starts a new 10 s)
                DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
                    guard let self, self.openWarnGen == g, self.state == state, self.status == text else { return }
                    let warn = L("파일이 10초째 열리지 않습니다 — 디스크가 응답하는지, macOS가 폴더 접근을 묻고 있지 않은지 확인하세요")
                    AppLog.warn("Input \(self.name): \(warn)")
                    self.status = warn
                }
            }
        }
    }

    static func make(_ config: InputConfig) -> InputSource {
        if !config.virtualOf.isEmpty { return VirtualInput(config: config) }
        switch config.kind {
        case .camera: return CameraInput(config: config)
        case .media, .stream: return FFmpegInput(config: config)
        case .ndi: return NDIInput(config: config)
        case .omt: return OMTInput(config: config)
        case .decklink: return DeckLinkInput(config: config)
        case .color: return config.testSignal != nil ? TestSignalInput(config: config) : ColorInput(config: config)
        case .image: return ImageInput(config: config)
        case .title: return TitleInput(config: config)
        case .screen: return ScreenCaptureInput(config: config)
        case .browser: return BrowserInput(config: config)
        case .audio: return AudioDeviceInput(config: config)
        case .replay: return ReplayInput(config: config)
        case .videoCue: return VideoCueInput(config: config)
        case .audioPlayer: return AudioPlayerInput(config: config)
        case .telestrator: return TelestratorInput(config: config)
        case .photos: return PhotosInput(config: config)
        case .pdfSlides: return PDFSlidesInput(config: config)
        case .virtualSet: return VirtualSetInput(config: config)
        case .multiLayout: return MultiLayoutInput(config: config)
        case .videoCall:
            // always opens black: a guest's view link saved during a call must not reconnect to VDO.Ninja when the
            // project opens (the call is off then; starting it puts the guests back)
            var c = config
            c.browserURL = GuestCallEngine.blankPage
            return BrowserInput(config: c)
        case .clock: return ClockInput(config: config)
        case .prompter: return PrompterInput(config: config)
        }
    }
}


/// How an input gets its transparency (Input Properties › Key › Alpha / Fill & Key).
struct AlphaKeySettings: Codable, Equatable {
    /// "auto" = the source's own alpha (NDI, PNG, ProRes 4444, browser …), "opaque" = ignore it,
    /// "key" = take the key (matte) from another input — e.g. SDI 1 = fill, SDI 2 = key from a CG system
    var mode: String = "auto"
    var keyInputID: String = ""
    /// key signal: "luma" (brightness of the key input, the usual SDI key) or "alpha" (key input's own alpha)
    var keySignal: String = "luma"
    var invert = false
    /// key clip: key values below `clipLow` → transparent, above `clipHigh` → solid
    var clipLow: Float = 0
    var clipHigh: Float = 1
    /// fill already multiplied by the key (shaped / premultiplied) — most CG systems and ATEM default
    var shaped = true

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AlphaKeySettings()
        mode = c.value(.mode, d.mode)
        keyInputID = c.value(.keyInputID, d.keyInputID)
        keySignal = c.value(.keySignal, d.keySignal)
        invert = c.value(.invert, d.invert)
        clipLow = c.value(.clipLow, d.clipLow)
        clipHigh = c.value(.clipHigh, d.clipHigh)
        shaped = c.value(.shaped, d.shaped)
    }
}
