import SwiftUI

/// Add Input › Test Signal (TestSignal.swift): one test card — bars, sweep / flash sync with L · R, countdown, stamps.
struct TestSignalForm: View {
    @Binding var settings: TestSignalSettings
    /// other inputs (id, name), for "cut to … when the countdown ends"
    let inputs: [(String, String)]

    private typealias S = TestSignalSettings

    var body: some View {
        Section(L("테스트 화면")) {
            Picker(L("패턴"), selection: $settings.pattern) {
                Text(L("SMPTE 컬러바 75%")).tag(S.Pattern.bars75)
                Text(L("SMPTE 컬러바 100%")).tag(S.Pattern.bars100)
                Text(L("그레이스케일")).tag(S.Pattern.grayscale)
                Text(L("검은 화면")).tag(S.Pattern.black)
            }
            Picker(L("싱크 방식"), selection: $settings.sync) {
                Text(L("스윕 + 플래시")).tag(S.Sync.sweepFlash)
                Text(L("스윕만")).tag(S.Sync.sweep)
                Text(L("플래시만")).tag(S.Sync.flash)
                Text(L("없음")).tag(S.Sync.none)
            }
            if settings.sync == .sweepFlash || settings.sync == .sweep {
                Picker(L("스윕 왕복"), selection: $settings.sweepSeconds) {
                    Text(Lf("%@초", "1")).tag(1.0)
                    Text(Lf("%@초", "2")).tag(2.0)
                    Text(Lf("%@초", "4")).tag(4.0)
                }
                .pickerStyle(.segmented)
                Text(L("흰 바가 왼쪽 끝에 닿는 프레임에 L 채널만 삑 하고 L이 초록으로 켜집니다. 오른쪽 끝은 R. 스윕 + 플래시는 같은 프레임에 흰 화면도 나옵니다."))
                    .font(.caption).foregroundColor(.secondary)
            }
            if settings.sync == .flash {
                Picker(L("삑 나는 쪽"), selection: $settings.flashSides) {
                    Text(L("좌우 번갈아")).tag(S.FlashSides.alternate)
                    Text(L("양쪽 동시")).tag(S.FlashSides.both)
                    Text(L("L만")).tag(S.FlashSides.left)
                    Text(L("R만")).tag(S.FlashSides.right)
                }
                Text(L("1초마다 흰 화면 1프레임과 같은 프레임에 삑 소리가 납니다."))
                    .font(.caption).foregroundColor(.secondary)
            }
        }
        Section(L("카운트다운")) {
            Toggle(L("카운트다운"), isOn: $settings.countdown)
            if settings.countdown {
                Stepper(value: $settings.seconds, in: 1...3600, step: 1) {
                    Text(Lf("길이 %@초", "\(Int(settings.seconds))"))
                }
                Picker(L("끝나면"), selection: $settings.end) {
                    Text(L("처음부터 반복")).tag(S.EndAction.loop)
                    Text(L("0에서 멈춤")).tag(S.EndAction.hold)
                    Text(L("검은 화면")).tag(S.EndAction.black)
                    Text(L("다른 입력으로 컷")).tag(S.EndAction.cut)
                }
                if settings.end == .cut {
                    Picker(L("컷할 입력"), selection: $settings.cutTo) {
                        Text(L("없음")).tag("")
                        ForEach(inputs, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    Text(L("이 입력이 Program에 있을 때만 컷합니다. 다시 하려면 입력을 다시 시작하세요."))
                        .font(.caption).foregroundColor(.secondary)
                }
            }
        }
        Section(L("오디오")) {
            Picker(L("소리"), selection: $settings.audio) {
                Text(L("싱크 삑")).tag(S.Audio.beep)
                Text(L("계속 톤")).tag(S.Audio.tone)
                Text(L("끔")).tag(S.Audio.off)
            }
            .pickerStyle(.segmented)
            if settings.audio != .off {
                channel("L", on: $settings.leftOn, hz: $settings.leftHz, db: $settings.leftDB)
                channel("R", on: $settings.rightOn, hz: $settings.rightHz, db: $settings.rightDB)
                Text(L("소리가 나는 프레임에 화면의 L · R 상자가 초록으로 켜집니다. 채널이 바뀌었는지 눈과 귀로 함께 확인하세요."))
                    .font(.caption).foregroundColor(.secondary)
            }
        }
        Section(L("화면 표시")) {
            stamp(L("타임코드"), on: $settings.showTC, place: $settings.tcPlace) {
                Picker(L("형식"), selection: $settings.tcFormat) {
                    Text(L("타임코드")).tag(S.TCFormat.timecode)
                    Text(L("시계 시각")).tag(S.TCFormat.clock)
                    Text(L("경과 시간")).tag(S.TCFormat.elapsed)
                }
                .labelsHidden().frame(width: 120)
            }
            stamp(L("프레임 번호"), on: $settings.showFrame, place: $settings.framePlace) { EmptyView() }
            stamp(L("입력 이름 · 해상도 · fps"), on: $settings.showLabel, place: $settings.labelPlace) { EmptyView() }
            HStack {
                TextField(L("문구 한 줄 (비우면 표시 안 함)"), text: $settings.text)
                placePicker($settings.textPlace)
            }
        }
    }

    private func placePicker(_ place: Binding<S.Place>) -> some View {
        Picker("", selection: place) {
            Text(L("위")).tag(S.Place.top)
            Text(L("가운데")).tag(S.Place.center)
            Text(L("아래 왼쪽")).tag(S.Place.bottomLeft)
            Text(L("아래 오른쪽")).tag(S.Place.bottomRight)
        }
        .labelsHidden().frame(width: 120)
    }

    private func stamp<Extra: View>(_ title: String, on: Binding<Bool>, place: Binding<S.Place>,
                                    @ViewBuilder extra: () -> Extra) -> some View {
        HStack {
            Toggle(title, isOn: on)
            Spacer()
            extra().disabled(!on.wrappedValue)
            placePicker(place).disabled(!on.wrappedValue)
        }
    }

    private func channel(_ name: String, on: Binding<Bool>, hz: Binding<Double>, db: Binding<Double>) -> some View {
        HStack {
            Text(name).font(.headline).frame(width: 16)
            Toggle(name, isOn: on).labelsHidden().toggleStyle(.switch)
            Picker("", selection: hz) {
                ForEach([400.0, 440, 800, 1000, 2000], id: \.self) { Text(TestSignalLogic.hz($0)).tag($0) }
            }
            .labelsHidden().frame(width: 100).disabled(!on.wrappedValue)
            Slider(value: db, in: -60...0, step: 1).disabled(!on.wrappedValue)
            Text(String(format: "%.0f dBFS", db.wrappedValue)).monospacedDigit().frame(width: 70, alignment: .trailing)
        }
    }
}
