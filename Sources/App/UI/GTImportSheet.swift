import SwiftUI
import AppKit

/// 3.0.0 (experimental): the import report for a vMix GT file. Shows our rendering next to the file's own
/// thumbnail, an estimated fidelity, and what was kept / approximated / left out. Nothing is saved until the
/// operator presses the import button.
struct GTImportSheet: View {
    let result: GTImportResult
    let existingNames: [String]
    let save: (String) -> Void
    let cancel: () -> Void
    @ViewState private var name: String

    private static let orange = Color(red: 0.91, green: 0.525, blue: 0.165)

    init(result: GTImportResult, existingNames: [String] = [], save: @escaping (String) -> Void, cancel: @escaping () -> Void) {
        self.result = result
        self.existingNames = existingNames
        self.save = save
        self.cancel = cancel
        var n = result.document.name.isEmpty ? "GT" : result.document.name
        var k = 2
        while existingNames.contains(n) { n = result.document.name + " (\(k))"; k += 1 }
        _name = ViewState(wrappedValue: n)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(L("vMix GT 타이틀 가져오기")).font(.headline)
                Text(L("실험적").uppercased())
                    .font(.system(size: 10, weight: .heavy)).foregroundColor(.black)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(Self.orange))
                Spacer()
            }
            HStack(alignment: .top, spacing: 14) {
                preview(title: L("HongMix 변환 결과"), image: Self.rendered(result.document))
                preview(title: L("원본 미리보기"), image: result.thumbnail.flatMap { NSImage(data: $0) },
                        empty: L("원본 파일에 미리보기 이미지가 없습니다"))
            }
            HStack(spacing: 10) {
                Text(Lf("예상 재현도 %@% (정지 화면 기준)", "\(result.report.fidelity)"))
                    .font(.system(size: 12, weight: .semibold))
                ProgressView(value: Double(result.report.fidelity), total: 100)
                    .tint(result.report.fidelity >= 80 ? BC.ok : (result.report.fidelity >= 50 ? BC.amber : BC.onAir))
                    .frame(maxWidth: 220)
                Spacer()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    section(L("그대로 가져옴"), .exact, "checkmark.circle.fill", BC.ok)
                    section(L("비슷하게 바꿈"), .approx, "equal.circle.fill", BC.amber)
                    section(L("빠짐"), .missing, "xmark.circle.fill", BC.onAir)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            }
            .frame(minHeight: 150)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(BC.line))
            Text(L("실험 기능입니다. 정지 화면과 텍스트 필드를 가져오며, 요소별 애니메이션·티커 방향·마스크는 아직 지원하지 않습니다."))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            Text(L("vMix·GT Title Designer는 StudioCoast의 이름이며 HongMix는 제휴 관계가 아닙니다. 직접 만들었거나 사용 권한이 있는 파일만 가져오세요. 디자인의 저작권은 만든 사람에게 있습니다."))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text(L("이름")).foregroundColor(.secondary)
                TextField(L("이름"), text: $name).textFieldStyle(.roundedBorder).frame(maxWidth: 280)
                Spacer()
                Button(L("취소"), action: cancel).keyboardShortcut(.cancelAction)
                Button(L("내 템플릿으로 가져오기")) { save(name.trimmingCharacters(in: .whitespaces)) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 800, height: 700)
    }

    private func preview(title: String, image: NSImage?, empty: String = "") -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary)
            ZStack {
                Color.black
                if let image {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                } else {
                    Text(empty).font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center).padding(8)
                }
            }
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.white.opacity(0.15)))
        }
        .frame(maxWidth: .infinity)
    }

    private func section(_ title: String, _ level: GTReportItem.Level, _ icon: String, _ color: Color) -> some View {
        let list = result.report.items(level)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundColor(color)
                Text("\(title) (\(list.count))").font(.system(size: 12, weight: .bold))
            }
            if list.isEmpty {
                Text(L("없음")).font(.caption).foregroundColor(.secondary).padding(.leading, 22)
            }
            ForEach(Array(list.enumerated()), id: \.offset) { _, it in
                Text(it.text).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true).padding(.leading, 22)
            }
        }
    }

    /// Our rendering of the imported title on the gallery's checker background.
    static func rendered(_ doc: TitleDocument) -> NSImage? {
        let images = TitleImageCache()
        images.waitForWeb = true
        guard let cg = TitleRenderer.thumbnail(doc, width: 640, height: 360, images: images) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: 640, height: 360))
    }
}

/// Reading a GT file and showing its report (used by the title gallery's import button).
enum GTImportFlow {
    static func errorText(_ e: Error) -> String {
        switch e as? GTImportError {
        case .notAnArchive?: return L("GT 파일이 아니거나 손상되었습니다 (ZIP이 아님)")
        case .noDocument?: return L("파일 안에 document.xml이 없습니다")
        case .badXML(let m)?: return Lf("XML을 읽지 못했습니다: %@", m)
        case .unsafe(let m)?: return Lf("안전하지 않은 파일이라 거부했습니다 (%@)", m)
        case .empty?: return L("파일 안에 그릴 수 있는 요소가 없습니다")
        case nil: return e.localizedDescription
        }
    }

    /// Reads the file off the main thread; `done` runs on the main thread.
    static func read(_ url: URL, done: @escaping (Result<GTImportResult, Error>) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let r = Result { try GTImporter.load(url: url) }
            DispatchQueue.main.async { done(r) }
        }
    }

    /// Removes the images written for an import that was cancelled.
    static func discard(_ r: GTImportResult) {
        for u in r.imageFiles { try? FileManager.default.removeItem(at: u) }
    }
}

/// A small made-up GT document (written for HongMix, not taken from anyone's title): the snapshot hook
/// "gtimport" and the standalone tests show the report sheet with it.
enum GTImportSample {
    static let documentXML = """
    <?xml version="1.0" encoding="utf-16"?>
    <Composition Width="1920" Height="1080">
      <Layer Name="Bar Group" Dimensions="1100,190,0" Location="120,760,0">
        <Layer.Composition><Composition Width="1100" Height="190">
          <Rectangle Name="Bar" Dimensions="1100,190,0">
            <Rectangle.Fill><Brush Type="LinearGradient" StartPoint="0,0" EndPoint="1,0" Color="#FF123456">
              <Brush.Stops><GradientStop Color="#FF0B1F3A"/><GradientStop Position="0.6" Color="#FF1E5AA8"/><GradientStop Position="1" Color="#00FFFFFF"/></Brush.Stops>
            </Brush></Rectangle.Fill>
          </Rectangle>
          <Rectangle Name="Accent" Dimensions="14,190,0"><Rectangle.Fill><Brush Color="#FFE8862A"/></Rectangle.Fill></Rectangle>
          <TextBlock Name="Name" Dimensions="980,96,0" Location="50,10,0" Text="Han Seo-jun" FontFamily="Source Sans 3" FontSize="72" FontWeight="Bold" VerticalAlign="Center" TextWordWrapping="NoWrap">
            <TextBlock.Fill><Brush Color="#FFFFFFFF"/></TextBlock.Fill>
          </TextBlock>
          <TextBlock Name="Title" Dimensions="980,76,0" Location="50,106,0" Text="Lead commentator&#xD;&#xA;World Poker Series" FontFamily="Helvetica Neue" FontSize="30" FontWeight="Light" LineSpacing="1.1" VerticalAlign="Top" TextAlign="Left">
            <TextBlock.Fill><Brush Color="#FFD7E3F4"/></TextBlock.Fill>
            <TextBlock.Effects><Shadow/></TextBlock.Effects>
          </TextBlock>
        </Composition></Layer.Composition>
      </Layer>
      <Ellipse Name="Live Dot" Dimensions="34,34,0" Location="1740,60,0" StrokeThickness="3">
        <Ellipse.Fill><Brush Color="#FFE5372E"/></Ellipse.Fill>
        <Ellipse.Stroke><Brush Color="#FFFFFFFF"/></Ellipse.Stroke>
      </Ellipse>
      <Rectangle Name="Spotlight" Dimensions="400,300,0" Location="1400,400,0">
        <Rectangle.Fill><Brush Type="RadialGradient" Color="#FFFFFFFF"><Brush.Stops><GradientStop Color="#FFFFFFFF"/><GradientStop Position="1" Color="#00FFFFFF"/></Brush.Stops></Brush></Rectangle.Fill>
        <Rectangle.Mask><Mask Object="Name"/></Rectangle.Mask>
      </Rectangle>
      <Storyboard><Storyboard.Animations>
        <Fade Object="Bar Group" Duration="0.5"/><Expand Object="Bar" Delay="0.2" Duration="0.6" Direction="Left"/>
      </Storyboard.Animations></Storyboard>
      <Storyboard Type="TransitionOut"><Storyboard.Animations><Fade Object="Bar Group"/></Storyboard.Animations></Storyboard>
      <Storyboard Type="Page1"><Storyboard.Animations><Zoom Object="Live Dot"/></Storyboard.Animations></Storyboard>
      <Storyboard Type="Continuous"><Storyboard.Animations><Blink Object="Live Dot" Speed="0.5"/></Storyboard.Animations></Storyboard>
    </Composition>
    """

    static func result() -> GTImportResult? {
        guard let pkg = try? GTArchive.readXML(Data(documentXML.utf8), title: "Sample GT title"),
              var res = try? GTImporter.convert(pkg, imageFolder: FileManager.default.temporaryDirectory) else { return nil }
        if let cg = TitleRenderer.thumbnail(res.document, width: 640, height: 360, images: TitleImageCache()) {
            let rep = NSBitmapImageRep(cgImage: cg)
            res.thumbnail = rep.representation(using: .png, properties: [:])    // stands in for the file's own thumbnail
        }
        return res
    }
}
