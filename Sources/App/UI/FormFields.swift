import SwiftUI

/// Number entry that looks like a normal text box (instead of a Stepper you have to click 9000 times).
/// Every number row in the app uses this one shape: `Label …… [ 123 ] unit [⌃⌄]` (arrows only when `step` > 0).
struct NumberField: View {
    let title: String
    @Binding var value: Int
    var range: ClosedRange<Int> = 0...Int.max
    var unit: String = ""
    var step: Int = 0
    var width: CGFloat = 90

    init(_ title: String, value: Binding<Int>, in range: ClosedRange<Int> = 0...Int.max, unit: String = "",
         step: Int = 0, width: CGFloat = 90) {
        self.title = title
        self._value = value
        self.range = range
        self.unit = unit
        self.step = step
        self.width = width
    }

    private var clamped: Binding<Int> {
        Binding(get: { value }, set: { value = min(range.upperBound, max(range.lowerBound, $0)) })
    }

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                TextField("", value: clamped, format: .number.grouping(.never))
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: width)
                if !unit.isEmpty {
                    Text(unit).foregroundColor(.secondary).lineLimit(1).fixedSize()
                }
                if step > 0 {
                    Stepper("", value: clamped, in: range, step: step).labelsHidden()
                }
            }
        }
    }
}

/// Same row shape as `NumberField` for fractional values (seconds etc.).
struct DecimalField: View {
    let title: String
    @Binding var value: Double
    var range: ClosedRange<Double>
    var unit: String = ""
    var step: Double = 0
    var digits: Int = 0
    var width: CGFloat = 90

    init(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, unit: String = "",
         step: Double = 0, digits: Int = 0, width: CGFloat = 90) {
        self.title = title
        self._value = value
        self.range = range
        self.unit = unit
        self.step = step
        self.digits = digits
        self.width = width
    }

    private var clamped: Binding<Double> {
        Binding(get: { value }, set: { value = min(range.upperBound, max(range.lowerBound, $0)) })
    }

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                TextField("", value: clamped, format: .number.grouping(.never).precision(.fractionLength(0...max(0, digits))))
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: width)
                if !unit.isEmpty {
                    Text(unit).foregroundColor(.secondary).lineLimit(1).fixedSize()
                }
                if step > 0 {
                    Stepper("", value: clamped, in: range, step: step).labelsHidden()
                }
            }
        }
    }
}

/// 2.8.10 per-input audio delay: + plays the sound later (every input), − earlier (file inputs only: live
/// sound cannot be played before it arrives). One shape for the input's Audio settings and the mixer strip.
struct AudioDelayField: View {
    @ObservedObject var input: InputSource
    /// the mixer strip's small field (no label row, no nudge buttons)
    var compact = false

    private var isFile: Bool { input.kind == .media }
    private var range: ClosedRange<Int> { (isFile ? -AudioFX.maxAdvanceMs : 0)...AudioFX.maxDelayMs }
    private var value: Binding<Int> {
        Binding(get: { AudioFX.clampedDelayMs(input.audioFX.delayMs, file: isFile) },
                set: { v in
                    let c = min(range.upperBound, max(range.lowerBound, v))
                    if c != input.audioFX.delayMs { input.audioFX.delayMs = c }
                })
    }
    /// one program frame in ms (≈ 33 at 29.97, 17 at 59.94)
    private var frameMs: Int { max(1, Int((1000 / max(1, VideoSlot.programFPS)).rounded())) }
    private var help: String {
        isFile ? L("+ 소리를 늦춤 · − 소리를 앞당김 (파일 입력만)") : L("+ 소리를 늦춤 · 실시간 입력은 0 이상만 가능")
    }

    var body: some View {
        if compact {
            HStack(spacing: 2) {
                Text(AppLanguage.current == .en ? "Delay" : "지연")   // not L("지연"): that key is "Latency" elsewhere
                   .font(.system(size: 9)).foregroundColor(.secondary).lineLimit(1).fixedSize()
                TextField("", value: value, format: .number.grouping(.never))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 10).monospacedDigit())
                    .multilineTextAlignment(.trailing)
                    .controlSize(.mini)
                    .frame(maxWidth: .infinity)
                Text("ms").font(.system(size: 9)).foregroundColor(.secondary).fixedSize()
            }
            .help(help)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                LabeledContent(L("오디오 지연 (ms)")) {
                    HStack(spacing: 6) {
                        Button { value.wrappedValue -= frameMs } label: { Image(systemName: "minus") }
                            .help(Lf("1프레임 (%@ ms) 앞당김", "\(frameMs)"))
                            .disabled(value.wrappedValue <= range.lowerBound)
                        TextField("", value: value, format: .number.grouping(.never))
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 70)
                        Button { value.wrappedValue += frameMs } label: { Image(systemName: "plus") }
                            .help(Lf("1프레임 (%@ ms) 늦춤", "\(frameMs)"))
                            .disabled(value.wrappedValue >= range.upperBound)
                        Stepper("", value: value, in: range, step: 1).labelsHidden()
                    }
                }
                HStack(spacing: 8) {
                    Text(help).font(.caption).foregroundColor(.secondary)
                    Spacer(minLength: 4)
                    // 2.9.0: open A/V sync measure for this input (flash+beep / face check)
                    Button(L("자동 측정…")) { AVSyncModel.open(input: input.id, face: isFile) }
                        .controlSize(.small)
                }
            }
        }
    }
}
