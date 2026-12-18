import SwiftUI

/// Hardware look of the PTZ controls: a joystick with a rim, a spring-back zoom fader, rotary knobs.

/// PTZ Control › "Control surface look": its own option, off by default (the PTZ window and the PTZ module's
/// joystick keep the look they had), independent of Settings › Hardware look.
enum PTZSurfaceLook {
    static let key = "ptzLookHardware"
}

/// Joystick rim with arrows and a domed knob (PTZ hardware look, also in the main window's PTZ module); the
/// plain ring otherwise.
struct PTZJoystickFace: View {
    let r: CGFloat
    let offset: CGSize
    @AppStorage(PTZSurfaceLook.key) private var hardware = false
    var body: some View {
        if hardware {
            ZStack {
                Circle().fill(LinearGradient(colors: [Color(white: 0.11), Color(white: 0.17)], startPoint: .top, endPoint: .bottom))
                    .overlay(Circle().stroke(Color.black.opacity(0.7), lineWidth: 2))
                    .overlay(Circle().inset(by: 2).stroke(Color.white.opacity(0.07), lineWidth: 1))
                ForEach(0..<4, id: \.self) { k in
                    Image(systemName: "triangle.fill").font(.system(size: r * 0.11))
                        .foregroundColor(Color(white: 0.6))
                        .offset(y: -r * 0.84).rotationEffect(.degrees(Double(k) * 90))
                }
                Circle()
                    .fill(RadialGradient(colors: [Color(white: 0.27), Color(white: 0.13)], center: UnitPoint(x: 0.4, y: 0.3),
                                         startRadius: 0, endRadius: r * 0.45))
                    .overlay(Circle().stroke(Color.black.opacity(0.6), lineWidth: 1))
                    .frame(width: r * 0.84, height: r * 0.84)
                    .hwDrop(Circle(), opacity: 0.6, y: 3)
                    .offset(x: offset.width * 0.5, y: offset.height * 0.5)   // the big knob stays inside the rim
            }
        } else {
            ZStack {
                Circle().stroke(Color.secondary.opacity(0.5), lineWidth: 1)
                Circle().fill(Color.primary.opacity(0.85)).frame(width: r * 0.42, height: r * 0.42).offset(offset)
            }
        }
    }
}

/// Vertical spring-back zoom fader: up = tele (T), down = wide (W), speed by distance from the middle.
struct PTZZoomFader: View {
    let ptz: any PTZDrive          // a camera or (3.0.2) a Virtual PTZ input
    @ViewState private var y: CGFloat = 0
    /// Resets by itself when the drag ends or is cancelled (window lost focus, sheet, …): the keep-alive can never
    /// go on zooming after a drag that never reported its end.
    @GestureState private var dragging = false

    var body: some View {
        VStack(spacing: 6) {
            Text("T").font(.system(size: 13, weight: .bold)).foregroundColor(Color(white: 0.75))
            GeometryReader { g in
                let half = g.size.height / 2, cap: CGFloat = 40
                ZStack {
                    Capsule().fill(Color.black.opacity(0.8)).frame(width: 12)
                        .overlay(Capsule().stroke(Color.white.opacity(0.06), lineWidth: 1))
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(LinearGradient(colors: [Color(white: 0.30), Color(white: 0.16)], startPoint: .top, endPoint: .bottom))
                        .overlay(VStack(spacing: 3) { ForEach(0..<5, id: \.self) { _ in Rectangle().fill(Color.black.opacity(0.45)).frame(height: 1) } }
                            .padding(.horizontal, 8))
                        .frame(width: 34, height: cap)
                        .hwDrop(RoundedRectangle(cornerRadius: 6, style: .continuous), opacity: 0.6, y: 2)
                        .offset(y: y)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($dragging) { _, d, _ in d = true }
                    .onChanged { v in
                        y = max(-half + cap / 2, min(half - cap / 2, v.location.y - half))
                        ptz.zoom(Double(-y / (half - cap / 2)))
                    })
                // ended or cancelled: spring back and stop
                .onChange(of: dragging) { _, on in
                    guard !on else { return }
                    withAnimation(.easeOut(duration: 0.15)) { y = 0 }
                    ptz.zoomStop()
                }
                // 2.9.5: the 200 ms keep-alive runs only while a drag is held (was a timer firing all the time)
            .task(id: dragging) {
                while dragging, !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(200))
                    if dragging, !Task.isCancelled { ptz.zoom(Double(-y / (half - cap / 2))) }
                }
            }
            }
            Text("W").font(.system(size: 13, weight: .bold)).foregroundColor(Color(white: 0.75))
        }
    }
}

/// Knurled rotary knob with a white pointer, -135°…135°.
struct PTZKnobFace: View {
    let turn: Double   // -1 … 1
    var body: some View {
        ZStack {
            Circle().fill(RadialGradient(colors: [Color(white: 0.26), Color(white: 0.11)], center: UnitPoint(x: 0.4, y: 0.3),
                                         startRadius: 0, endRadius: 40))
            Circle().strokeBorder(Color.black.opacity(0.55), style: StrokeStyle(lineWidth: 3, dash: [1.5, 2.5]))
            Capsule().fill(Color(white: 0.92)).frame(width: 3, height: 14).offset(y: -19)
                .rotationEffect(.degrees(turn * 135))
        }
        .frame(width: 64, height: 64)
        .hwDrop(Circle(), opacity: 0.6, y: 3)
    }
}

/// Knob for a value: drag up / down to turn.
struct PTZValueKnob: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    @ViewState private var start: Double?

    var body: some View {
        let span = range.upperBound - range.lowerBound
        PTZKnobFace(turn: (value - range.lowerBound) / span * 2 - 1)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    let s = start ?? value
                    start = s
                    value = min(range.upperBound, max(range.lowerBound, s - Double(v.translation.height) / 150 * span))
                }
                .onEnded { _ in start = nil })
    }
}

/// Focus knob: turn up = far, down = near while held (speed by how far), springs back on release.
struct PTZFocusKnob: View {
    @ObservedObject var ptz: PTZController
    @ViewState private var turn = 0.0
    @ViewState private var sent = 0
    /// Resets by itself when the drag ends or is cancelled: VISCA focus has no dead-man, so a drag that never
    /// reports its end must still stop it.
    @GestureState private var held = false

    var body: some View {
        PTZKnobFace(turn: turn)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($held) { _, h, _ in h = true }
                .onChanged { v in
                    turn = max(-1, min(1, -Double(v.translation.height) / 60))
                    // only on a new direction or a clear speed step: no command spam
                    let step = Int((turn * 4).rounded())
                    guard step != sent else { return }
                    sent = step
                    if step > 0 { ptz.focusFar(speed: abs(turn)) } else if step < 0 { ptz.focusNear(speed: abs(turn)) } else { ptz.focusStop() }
                })
            // ended or cancelled: spring back and stop
            .onChange(of: held) { _, on in
                guard !on else { return }
                withAnimation(.easeOut(duration: 0.15)) { turn = 0 }
                if sent != 0 { ptz.focusStop() }
                sent = 0
            }
    }
}

/// Small caps label above a control.
struct PTZHWLabel: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View {
        Text(text.uppercased()).font(.system(size: 12, weight: .bold)).tracking(1.2).foregroundColor(Color(white: 0.72))
    }
}
