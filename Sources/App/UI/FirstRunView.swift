import SwiftUI

/// The first launch, inside the Pre-show Check: a welcome, then the measuring. The switcher behind it works as always.
struct FirstRunView: View {
    let phase: FirstRunTest.Phase
    @ObservedObject private var run = EncoderTestRun.shared
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        VStack(spacing: 10) {
            switch phase {
            case .welcome:
                Text(L("환영합니다")).font(.system(size: 34, weight: .bold))
                line(L("이 맥에 맞게 HongMix를 준비하고 있습니다"))
            case .measuring:
                Text(L("맥의 성능을 재고 있습니다")).font(.system(size: 22, weight: .bold))
                line(L("몇 개까지 안전하게 녹화하고 송출할 수 있는지 확인합니다.") + "\n" + L("처음 한 번만 합니다."))
                ProgressView(value: min(1, max(0, 1 - Double(run.secondsLeft) / EncoderTestRun.seconds)))
                    .frame(width: 420).padding(.top, 18).accessibilityLabel(L("맥의 성능을 재고 있습니다"))
                line(Lf("약 %@초 남음", "\(run.secondsLeft)")).monospacedDigit()
                Button(L("지금 바로 방송해야 합니다")) { FirstRunTest.shared.skip() }
                    .buttonStyle(.link).font(.system(size: 13)).foregroundColor(Color(red: 0.55, green: 0.72, blue: 1)).padding(.top, 14)
                    .help(L("측정을 멈추고 바로 시작합니다. 다음에 켤 때 다시 잽니다."))
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .id(phase)
        .transition(.opacity)
        .animation(still ? nil : .easeInOut(duration: 0.3), value: phase)
    }
    private func line(_ t: String) -> some View {
        Text(t).font(.system(size: 14)).foregroundColor(Color(white: 0.75)).multilineTextAlignment(.center).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
    }
}
