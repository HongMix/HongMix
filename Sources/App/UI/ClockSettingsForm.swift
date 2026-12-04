import SwiftUI
import AppKit

/// Settings of a Clock input (Add Input › Clock and Input settings › Clock).
struct ClockSettingsForm: View {
    @Binding var settings: ClockSettings
    @ViewState private var colorValue = Color.red
    @ViewState private var countdownText = ""

    private var countdownShown: String { ClockFace.duration(settings.countdownSeconds, tenths: false, roundUp: false) }

    private static let fonts = ["", ClockSettings.ledFont, "Helvetica Neue", "Avenir Next", "Menlo", "SF Pro Rounded", "DIN Alternate", "Futura", "Courier New"]

    var body: some View {
        Section(L("시계")) {
            Picker(L("종류"), selection: $settings.mode) {
                Text(L("시계")).tag(ClockSettings.Mode.clock)
                Text(L("카운트다운")).tag(ClockSettings.Mode.countdown)
                Text(L("카운트업")).tag(ClockSettings.Mode.countup)
                Text(L("스톱워치")).tag(ClockSettings.Mode.stopwatch)
            }
            Picker(L("모양"), selection: $settings.style) {
                Text(L("숫자")).tag(ClockSettings.Style.digital)
                Text(L("방송용 시계 (초 점 60개)")).tag(ClockSettings.Style.studio)
            }
            .pickerStyle(.segmented)
            if settings.mode == .clock {
                Picker(L("표시"), selection: $settings.hour24) {
                    Text(L("24시간")).tag(true)
                    Text("AM / PM").tag(false)
                }
                .pickerStyle(.segmented)
                Toggle(L("초 표시"), isOn: $settings.showSeconds)
            } else {
                Toggle(L("0.1초 표시"), isOn: $settings.showTenths)
            }
            if settings.mode == .countdown {
                HStack {
                    Text(L("시간"))
                    Spacer()
                    // what is typed stays as typed (it was reformatted on every key); it is tidied on Return / when shown
                    TextField("mm:ss", text: Binding(get: { countdownText },
                                                     set: { countdownText = $0
                                                            if let v = ClockSettingsForm.seconds($0), v >= 0 { settings.countdownSeconds = v } }))
                        .frame(width: 90).multilineTextAlignment(.trailing)
                        .onAppear { countdownText = countdownShown }
                        .onSubmit { countdownText = countdownShown }
                }
                TextField(L("또는 이 시각까지 (HH:mm, 비우면 위 시간)"), text: $settings.countdownTo)
                Text(L("0이 지나면 + 를 붙여 초과 시간을 셉니다."))
                    .font(.caption).foregroundColor(.secondary)
            }
        }
        Section(L("모양 설정")) {
            ColorPicker(L("색"), selection: Binding(get: { Color(nsColor: ClockPainter.color(settings.color, fallback: .red)) },
                                                    set: { if let c = NSColor($0).usingColorSpace(.sRGB) {
                                                        settings.color = String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
                                                    } }), supportsOpacity: false)
            if settings.style == .studio {
                ColorPicker(L("5초 점 색"), selection: Binding(get: { Color(nsColor: ClockPainter.color(settings.markColor, fallback: .green)) },
                                                            set: { if let c = NSColor($0).usingColorSpace(.sRGB) {
                                                                settings.markColor = String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
                                                            } }), supportsOpacity: false)
            }
            Picker(L("글꼴"), selection: $settings.font) {
                ForEach(Self.fonts, id: \.self) { f in
                    Text(f.isEmpty ? L("기본 (고정폭 숫자)") : f == ClockSettings.ledFont ? L("LED (7세그먼트)") : f).tag(f)
                }
            }
            HStack {
                Text(L("크기"))
                Slider(value: $settings.size, in: 0.2...1)
                Text("\(Int((settings.size * 100).rounded()))%").monospacedDigit().frame(width: 44)
            }
            Picker(L("배경"), selection: $settings.background) {
                Text(L("검정")).tag("#000000")
                Text(L("투명")).tag("transparent")
            }
            .pickerStyle(.segmented)
            Toggle(L("날짜 표시"), isOn: $settings.showDate)
            if settings.showDate {
                Picker(L("날짜 형식"), selection: $settings.dateFormat) {
                    ForEach(ClockSettings.dateFormats, id: \.self) { f in Text(ClockSettingsForm.sample(f)).tag(f) }
                }
            }
        }
    }

    /// "5:00", "1:02:05" or "300" → seconds.
    static func seconds(_ s: String) -> Double? {
        let p = s.split(separator: ":").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        let r: Double
        switch p.count {
        case 1: r = p[0]
        case 2: r = p[0] * 60 + p[1]
        case 3: r = p[0] * 3600 + p[1] * 60 + p[2]
        default: return nil
        }
        // inf / nan / 1e20 from the API would crash the clock's Int conversion on the next frame
        guard r.isFinite, r >= 0, r < 360_000 else { return nil }
        return r
    }

    static func sample(_ format: String) -> String {
        let f = DateFormatter(); f.dateFormat = format
        return f.string(from: Date())
    }
}

/// Start / stop / reset of a clock's timer (countdown, count up, stopwatch).
struct ClockTimerKeys: View {
    @ObservedObject var clock: ClockInput

    var body: some View {
        // a timer to start / stop: not the time of day, not a countdown to a time of day
        if clock.settings.mode != .clock && !(clock.settings.mode == .countdown && !clock.settings.countdownTo.isEmpty) {
            HStack {
                Button(clock.running ? L("정지") : L("시작")) { clock.toggleTimer() }
                Button(L("리셋")) { clock.resetTimer() }
            }
        }
    }
}
