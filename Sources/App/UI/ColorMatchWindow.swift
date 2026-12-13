import CoreImage
import SwiftUI

/// 2.9.4: Tools › Camera Color Match. Pick a reference camera and the cameras to match, measure, look at the
/// before / after, then apply (on air: over one second). Undo puts the gains back as they were.
struct ColorMatchWindow: View {
    @Environment(SwitcherEngine.self) var engine
    @ViewState private var referenceID: UUID?
    @ViewState private var area = ColorMatch.Area.scene
    @ViewState private var matchBrightness = true
    @ViewState private var targets: Set<UUID> = []
    @ViewState private var rows: [UUID: Row] = [:]
    @ViewState private var refThumb: CGImage?
    @ViewState private var note = ""
    @ViewState private var undoGains: [UUID: ColorMatch.Gains] = [:]
    var snapshot = false

    struct Row {
        var before: CGImage?
        var after: CGImage?
        var gains: ColorMatch.Gains?
        var problem: String?
    }

    private var videoInputs: [InputSource] {
        engine.inputs.filter { [.camera, .ndi, .decklink, .stream, .screen, .media].contains($0.kind) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Picker(L("기준 카메라"), selection: $referenceID) {
                    Text(L("고르세요")).tag(UUID?.none)
                    ForEach(videoInputs) { i in Text("\(engine.number(of: i)). \(i.name)").tag(UUID?.some(i.id)) }
                }
                .frame(width: 300)
                Picker(L("맞출 곳"), selection: $area) {
                    ForEach(ColorMatch.Area.allCases) { Text($0.label).tag($0) }
                }
                .frame(width: 300)
            }
            Toggle(L("밝기도 맞추기"), isOn: $matchBrightness)
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 4) {
                    thumb(refThumb).overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.yellow, lineWidth: 2))
                    Text(L("기준")).font(.caption.weight(.semibold)).foregroundColor(.yellow)
                }
                Text(L("필요한 카메라에 체크하고 측정을 누르세요. 바꾸는 값은 RGB 게인뿐이며, 송출 중인 카메라는 1초에 걸쳐 바뀝니다."))
                    .font(.caption).foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(videoInputs.filter { $0.id != referenceID }) { i in row(i) }
                }
            }
            HStack {
                Button(L("측정")) { measure() }.disabled(referenceID == nil || targets.isEmpty)
                Button(L("적용")) { apply() }
                    .disabled(!targets.contains { rows[$0]?.gains != nil })
                    .keyboardShortcut(.defaultAction)
                Button(L("되돌리기")) { revert() }.disabled(undoGains.isEmpty)
                if !note.isEmpty { Text(note).font(.caption).foregroundColor(.secondary) }
                Spacer()
            }
        }
        .padding(16)
        .frame(minWidth: 760, minHeight: 520)
        .onChange(of: referenceID) { rows = [:]; refThumb = nil; note = "" }
        .onChange(of: area) { rows = [:]; note = "" }
        .onChange(of: matchBrightness) { rows = [:]; note = "" }
        .onAppear {
            if referenceID == nil { referenceID = videoInputs.first(where: { $0.kind == .camera || $0.kind == .decklink || $0.kind == .ndi })?.id }
        }
    }

    @ViewBuilder private func row(_ i: InputSource) -> some View {
        let r = rows[i.id]
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { targets.contains(i.id) }, set: { if $0 { targets.insert(i.id) } else { targets.remove(i.id) } }))
                .labelsHidden()
            VStack(alignment: .leading, spacing: 2) {
                Text("\(engine.number(of: i)). \(i.name)").font(.callout.weight(.semibold)).lineLimit(1)
                if engine.isOnAir(i.id) { Text(L("송출 중")).font(.caption2.weight(.bold)).foregroundColor(.red) }
            }
            .frame(width: 150, alignment: .leading)
            VStack(spacing: 2) { thumb(r?.before); Text(L("지금")).font(.caption2).foregroundColor(.secondary) }
            Image(systemName: "arrow.right").foregroundColor(.secondary)
            VStack(spacing: 2) { thumb(r?.after); Text(L("맞춘 뒤")).font(.caption2).foregroundColor(.secondary) }
            VStack(alignment: .leading, spacing: 2) {
                if let g = r?.gains {
                    Text(String(format: "R %.2f  G %.2f  B %.2f", g.r, g.g, g.b)).font(.caption.monospacedDigit())
                    let now = ColorMatch.Gains(r: i.adjust.gainR, g: i.adjust.gainG, b: i.adjust.gainB)
                    Text(String(format: L("지금 R %.2f  G %.2f  B %.2f"), now.r, now.g, now.b))
                        .font(.caption2.monospacedDigit()).foregroundColor(.secondary)
                    if ColorMatch.hasOtherCorrection(i.adjust) || (referenceID.flatMap { engine.input(withID: $0) }.map { ColorMatch.hasOtherCorrection($0.adjust) } ?? false) {
                        Text(L("다른 색 보정(노출·색온도·리프트)이 있어 결과가 다를 수 있음")).font(.caption2).foregroundColor(.orange)
                    }
                } else if let p = r?.problem {
                    Text(p).font(.caption).foregroundColor(.orange)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func thumb(_ img: CGImage?) -> some View {
        ZStack {
            Color.black
            if let img { Image(decorative: img, scale: 1).resizable().aspectRatio(contentMode: .fit) }
        }
        .frame(width: 128, height: 72)
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    // MARK: measure / apply

    private static let ciContext = CIContext(options: [.cacheIntermediates: false])

    private static func image(_ pb: CVPixelBuffer, gains: (Float, Float, Float)? = nil) -> CGImage? {
        var img = CIImage(cvPixelBuffer: pb)
        let s = 256 / max(1, img.extent.width)
        img = img.transformed(by: CGAffineTransform(scaleX: s, y: s))
        if let g = gains {
            img = img.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: CGFloat(g.0), y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: CGFloat(g.1), z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: CGFloat(g.2), w: 0)])
        }
        return ciContext.createCGImage(img, from: img.extent)
    }

    private func measure() {
        guard let rid = referenceID, let ref = engine.input(withID: rid), let rpb = ref.currentFrame() else {
            note = L("기준 카메라의 화면이 없습니다"); return
        }
        let area = self.area, keep = !matchBrightness
        let refGains = ColorMatch.Gains(r: ref.adjust.gainR, g: ref.adjust.gainG, b: ref.adjust.gainB)
        let ts = videoInputs.filter { targets.contains($0.id) && $0.id != rid }
        let frames = ts.map { ($0.id, $0.currentFrame(), ColorMatch.Gains(r: $0.adjust.gainR, g: $0.adjust.gainG, b: $0.adjust.gainB)) }
        note = L("측정 중…")
        Task.detached(priority: .userInitiated) {
            let refImg = Self.image(rpb, gains: (refGains.r, refGains.g, refGains.b))
            let refAvg = ColorMatch.measure(rpb, area: area)
            var out: [UUID: Row] = [:]
            for (id, pb, now) in frames {
                guard let pb else { out[id] = Row(problem: L("화면 없음")); continue }
                var row = Row(before: Self.image(pb, gains: (now.r, now.g, now.b)))
                if let refAvg, let t = ColorMatch.measure(pb, area: area) {
                    let g = ColorMatch.gains(reference: refAvg, referenceGains: refGains, target: t, keepBrightness: keep, targetGains: now)
                    row.gains = g
                    row.after = Self.image(pb, gains: (g.r, g.g, g.b))
                } else {
                    row.problem = area == .face ? L("얼굴을 찾지 못함") : L("측정할 수 없음 (너무 어두움)")
                }
                out[id] = row
            }
            let result = out
            await MainActor.run {
                refThumb = refImg
                rows = result
                note = refAvg == nil ? (area == .face ? L("기준 카메라에서 얼굴을 찾지 못함") : L("기준 카메라를 측정할 수 없음")) : ""
            }
        }
    }

    private func apply() {
        var undo: [UUID: ColorMatch.Gains] = [:]
        var n = 0
        for id in targets where id != referenceID {
            guard let g = rows[id]?.gains, let i = engine.input(withID: id) else { continue }
            undo[id] = ColorMatchApply.target(of: i)      // the value it is heading to, not a mid-fade one
            ColorMatchApply.apply(g, to: i, fade: true)  // always fade: an AUX output or recording may carry it
            n += 1
        }
        undoGains.merge(undo) { old, _ in old }           // Undo goes back to the first values
        note = Lf("%@대에 적용함", "\(n)")
    }

    private func revert() {
        for (id, g) in undoGains {
            if let i = engine.input(withID: id) { ColorMatchApply.apply(g, to: i, fade: true) }
        }
        undoGains = [:]
        note = L("되돌림")
    }
}
