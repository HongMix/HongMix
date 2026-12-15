import SwiftUI

/// Title editor canvas: the live title with every field's box on top. Drag a box to move it, drag the
/// corner to resize; boxes snap to the centre, 5 % safe-area lines and the frame edges (green guides).
struct TitleCanvas: View {
    @ObservedObject var title: TitleInput
    @Binding var selected: String?
    /// 3.0.0: a click on a box (not a drag): the editor opens that field's data link popover.
    var onTap: ((String) -> Void)? = nil
    /// 3.0.2: local In/Out preview (drawn here only), extra selected fields, files dropped on the picture.
    var player: TitlePreviewPlayer? = nil
    var multi: Set<String> = []
    var onDrop: (([URL]) -> Void)? = nil
    @Environment(\.toolSnapshot) private var snapshot
    @ViewState private var dropTarget = false
    @ViewState private var start: TitleField? = nil
    @ViewState private var guides: [CGFloat] = []

    var body: some View {
        GeometryReader { g in
            let size = g.size
            ZStack(alignment: .topLeading) {
                // checkerboard so transparency is visible
                Canvas { ctx, sz in
                    let cell: CGFloat = 12
                    for y in 0..<Int(sz.height / cell) + 1 {
                        for x in 0..<Int(sz.width / cell) + 1 {
                            ctx.fill(Path(CGRect(x: CGFloat(x) * cell, y: CGFloat(y) * cell, width: cell, height: cell)),
                                     with: .color(Color(white: (x + y) % 2 == 0 ? 0.2 : 0.26)))
                        }
                    }
                }
                if let player, player.playing {
                    // 3.0.2: preview playback — drawn here with its own clock; the input (maybe on air) is untouched
                    TimelineView(.animation(minimumInterval: 1.0 / 30)) { tl in
                        let now = CACurrentMediaTime()
                        if let c = player.clock(now, inHold: 0),
                           let img = Self.rendered(title.document, clock: c, media: player.media) {
                            Image(decorative: img, scale: 1).resizable()
                        }
                    }
                    Text(player.label).font(.system(size: 10, weight: .heavy)).foregroundColor(.black)
                        .padding(.horizontal, 5).padding(.vertical, 1).background(BC.amber)
                        .padding(6).allowsHitTesting(false)
                } else if snapshot {
                    // offscreen screenshots can't capture the live (GPU) preview: draw the document the same way instead
                    if let img = Self.rendered(title.document) { Image(decorative: img, scale: 1).resizable() }
                } else {
                    MonitorView(fps: 30) { title.video.latest() }
                }
                // safe area (90 %)
                Rectangle().stroke(Color.white.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .frame(width: size.width * 0.9, height: size.height * 0.9)
                    .offset(x: size.width * 0.05, y: size.height * 0.05)
                    .allowsHitTesting(false)
                ForEach(title.document.fields.indices, id: \.self) { i in
                    let f = title.document.fields[i]
                    if f.visible && !f.isLottieText {
                        let r = CGRect(x: f.x * size.width, y: f.y * size.height, width: f.w * size.width, height: f.h * size.height)
                        let sel = selected == f.id || multi.contains(f.id)
                        Rectangle()
                            .fill(Color.yellow.opacity(sel ? 0.08 : 0.001))
                            .overlay(Rectangle().stroke(sel ? Color.yellow : Color.white.opacity(0.35),
                                                        style: StrokeStyle(lineWidth: sel ? 1.5 : 1, dash: sel ? [] : [3, 3])))
                            .frame(width: max(6, r.width), height: max(6, r.height))
                            .offset(x: r.minX, y: r.minY)
                            .gesture(move(i, size))
                            .onTapGesture { selected = f.id; onTap?(f.id) }
                            .allowsHitTesting(!f.locked)
                        if sel && !f.locked {
                            Rectangle().fill(Color.yellow).frame(width: 9, height: 9)
                                .offset(x: r.maxX - 4.5, y: r.maxY - 4.5)
                                .gesture(resize(i, size))
                            Text(f.id).font(.system(size: 9, weight: .bold)).foregroundColor(.black)
                                .padding(.horizontal, 3).background(Color.yellow)
                                .offset(x: r.minX, y: max(0, r.minY - 13))
                                .allowsHitTesting(false)
                        }
                    }
                }
                ForEach(Array(guides.enumerated()), id: \.offset) { _, v in
                    if v >= 0 {
                        Rectangle().fill(Color.green).frame(width: 1, height: size.height).offset(x: v * size.width)
                    } else {
                        Rectangle().fill(Color.green).frame(width: size.width, height: 1).offset(y: (-1 - v) * size.height)
                    }
                }
                .allowsHitTesting(false)
            }
            .clipped()
            .overlay {
                if dropTarget {
                    RoundedRectangle(cornerRadius: 4).stroke(BC.amber, style: StrokeStyle(lineWidth: 3, dash: [8, 5]))
                        .background(BC.amber.opacity(0.08))
                        .overlay(Text(L("놓으면 타이틀에 넣기 — vMix GT · PSD · AI · Lottie · MOV · .htitle")).font(.system(size: 12, weight: .bold))
                            .padding(6).background(Color.black.opacity(0.7)).foregroundColor(.white))
                        .allowsHitTesting(false)
                }
            }
            .onDrop(of: TitleImportFlow.dropTypes, isTargeted: Binding(get: { dropTarget }, set: { dropTarget = $0 && onDrop != nil })) { providers in
                guard let onDrop else { return false }
                TitleImportFlow.urls(from: providers) { if !$0.isEmpty { onDrop($0) } }
                return true
            }
        }
        .aspectRatio(16.0 / 9.0, contentMode: .fit)
    }

    /// Screenshot preview: the title document drawn at 960×540 (anim 1 = fully in).
    private static func rendered(_ doc: TitleDocument, clock: TitleClock = .resting, media: TitleMediaCache? = nil) -> CGImage? {
        let w = 960, h = 540
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let cg = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                 space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) else { return nil }
        TitleRenderer.draw(doc, in: cg, width: CGFloat(w), height: CGFloat(h), anim: 1,
                           countdown: TitleInput.formatCountdown(doc.countdownSeconds), tickerTime: 0, images: canvasImages,
                           time: clock, media: media)
        return cg.makeImage()
    }

    private static let canvasImages = TitleImageCache()

    private func snap(_ values: [Double]) -> (Double, [Double]) {
        let targets: [Double] = [0, 0.05, 0.1, 0.5, 0.9, 0.95, 1]
        var best: (Double, Double)? = nil
        for v in values {
            for t in targets where abs(t - v) < 0.008 {
                if best == nil || abs(t - v) < abs(best!.0) { best = (t - v, t) }
            }
        }
        return best.map { ($0.0, [$0.1]) } ?? (0, [])
    }

    private func move(_ i: Int, _ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { v in
                guard title.document.fields.indices.contains(i) else { return }
                if start == nil { start = title.document.fields[i]; selected = title.document.fields[i].id }
                guard let f0 = start else { return }
                var nx = f0.x + Double(v.translation.width / size.width)
                var ny = f0.y + Double(v.translation.height / size.height)
                let (sx, gx) = snap([nx, nx + f0.w / 2, nx + f0.w])
                let (sy, gy) = snap([ny, ny + f0.h / 2, ny + f0.h])
                nx += sx; ny += sy
                guides = gx.map { CGFloat($0) } + gy.map { -1 - CGFloat($0) }
                title.document.fields[i].x = nx
                title.document.fields[i].y = ny
            }
            .onEnded { _ in start = nil; guides = [] }
    }

    private func resize(_ i: Int, _ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { v in
                guard title.document.fields.indices.contains(i) else { return }
                if start == nil { start = title.document.fields[i] }
                guard let f0 = start else { return }
                var w = max(0.005, f0.w + Double(v.translation.width / size.width))
                var h = max(0.004, f0.h + Double(v.translation.height / size.height))
                let (sx, gx) = snap([f0.x + w]); let (sy, gy) = snap([f0.y + h])
                w += sx; h += sy
                guides = gx.map { CGFloat($0) } + gy.map { -1 - CGFloat($0) }
                title.document.fields[i].w = w
                title.document.fields[i].h = h
            }
            .onEnded { _ in start = nil; guides = [] }
    }
}
