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
                    .accessibilityLabel(Text(title))
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: width)
                if !unit.isEmpty {
                    Text(unit).foregroundColor(.secondary).lineLimit(1).fixedSize()
                }
                if step > 0 {
                    Stepper("", value: clamped, in: range, step: step).labelsHidden()
                        .accessibilityLabel(Text(title))   // 3.0.1: VoiceOver names the arrows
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
                    .accessibilityLabel(Text(title))
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: width)
                if !unit.isEmpty {
                    Text(unit).foregroundColor(.secondary).lineLimit(1).fixedSize()
                }
                if step > 0 {
                    Stepper("", value: clamped, in: range, step: step).labelsHidden()
                        .accessibilityLabel(Text(title))   // 3.0.1: VoiceOver names the arrows
                }
            }
        }
    }
}

/// 2.8.10 per-input audio delay: + plays the sound later (every input), − earlier (file inputs only: live
/// sound cannot be played before it arrives). One shape for the input's Audio settings and the mixer strip.
struct AudioDelayField: View {
    @ObservedObject var input: InputSource
    @Environment(\.mixerMirror) private var mirror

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
    private var frameMs: Int { max(1, Int((1000 / max(1, mirror?.fps ?? VideoSlot.programFPS)).rounded())) }
    private var help: String {
        isFile ? L("+ 소리를 늦춤 · − 소리를 앞당김 (파일 입력만)") : L("+ 소리를 늦춤 · 실시간 입력은 0 이상만 가능")
    }

    /// slider value in 10 ms steps (typing in the field still sets any ms)
    private var sliderValue: Binding<Double> {
        Binding(get: { Double(value.wrappedValue) },
                set: { value.wrappedValue = Int(($0 / 10).rounded()) * 10 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // row 1: label · field · −/+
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
                }
            }
            // row 2: full-width slider (10 ms steps, applies while dragging — the delay change fades, no click)
            VStack(spacing: 2) {
                Slider(value: sliderValue, in: Double(range.lowerBound)...Double(range.upperBound), step: 10)
                    .controlSize(.small)
                    .labelsHidden()          // in a grouped Form an (empty) label pushed the slider into the right column
                    .help(L("끌어서 오디오 지연을 바꿉니다 (10 ms 단위)"))
                GeometryReader { g in
                    let lo = Double(range.lowerBound), hi = Double(range.upperBound)
                    // the knob centre runs from inset to width - inset (small slider knob), so the "0" tick sits under it
                    let inset: CGFloat = 7
                    let zeroX = inset + (g.size.width - 2 * inset) * CGFloat((0 - lo) / (hi - lo))
                    ZStack(alignment: .topLeading) {
                        if range.lowerBound < 0 {
                            Text("\(range.lowerBound)").position(x: 18, y: 6)
                            Text("0").position(x: zeroX, y: 6)
                        } else {
                            Text("0").position(x: 6, y: 6)
                        }
                        Text("+\(range.upperBound)").position(x: g.size.width - 18, y: 6)
                    }
                    .font(.system(size: 9).monospacedDigit())
                    .foregroundStyle(.secondary)
                }
                .frame(height: 12)
            }
            // row 3: hint · Reset · Measure…
            HStack(spacing: 8) {
                Text(help).font(.caption).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button(L("0으로")) { value.wrappedValue = 0 }
                    .controlSize(.small)
                    .disabled(value.wrappedValue == 0)
                    .help(L("오디오 지연을 0 ms로 되돌립니다"))
                // 2.9.0: open A/V sync measure for this input (flash+beep / face check)
                Button(L("자동 측정…")) { AVSyncModel.open(input: input.id, face: isFile) }
                    .controlSize(.small)
            }
        }
    }
}
