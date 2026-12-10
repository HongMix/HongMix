import Foundation

/// RTMP destinations with their recommended settings (Settings › Streaming › 플랫폼). Choosing one fills the
/// server and the picture / bitrate fields; every field stays editable afterwards. Values are starting points
/// taken from each platform's own guidance (or common practice where it publishes none) — `docs` links to the
/// platform's page so the operator can check the current numbers.
struct StreamPlatform: Identifiable, Equatable {
    let id: String
    let name: String
    /// Ingest server ("" = the platform gives one per account / event: copy it from its dashboard).
    let server: String
    /// Only accepts RTMPS (encrypted).
    let rtmpsOnly: Bool
    let aspect: OutputAspect
    /// Picture height it is meant for (1080, 720, or 1280 for a 720×1280 vertical picture).
    let height: Int
    /// Frame rate it is meant for: 60 = the program rate, 30 = half of a 50/60p program.
    let fps: Int
    let videoKbps: Int
    let audioKbps: Int
    /// Takes HEVC (H.265) over Enhanced RTMP.
    let hevc: Bool
    /// Where the stream key (and server, when `server` is empty) is found.
    let keyHint: String
    let docs: String?

    var vertical: Bool { aspect != .original }

    /// "1080p60 · 9 Mbps" / "720×1280 · 4 Mbps" (the list and the info card).
    var spec: String {
        let mbps = Double(videoKbps) / 1000
        let rate = mbps == mbps.rounded() ? String(format: "%.0f", mbps) : String(format: "%.1f", mbps)
        let pic = aspect == .vertical ? "\(height * 9 / 16)×\(height)" : "\(height)p\(fps)"
        return "\(pic) · \(rate) Mbps"
    }

    static func find(_ id: String) -> StreamPlatform? { all.first { $0.id == id } }

    /// The list, in the order the operator sees it.
    static var all: [StreamPlatform] { [
        StreamPlatform(id: "youtube", name: "YouTube", server: "rtmp://a.rtmp.youtube.com/live2", rtmpsOnly: false,
                       aspect: .original, height: 1080, fps: 60, videoKbps: 9000, audioKbps: 160, hevc: true,
                       keyHint: L("YouTube Studio › 라이브 스트리밍 › 스트림 키"),
                       docs: "https://support.google.com/youtube/answer/2853702"),
        StreamPlatform(id: "youtube-shorts", name: "YouTube Shorts", server: "rtmp://a.rtmp.youtube.com/live2", rtmpsOnly: false,
                       aspect: .vertical, height: 1280, fps: 30, videoKbps: 4000, audioKbps: 160, hevc: true,
                       keyHint: L("가로 방송과 다른 스트림 키를 쓰면 가로·세로가 동시에 나갑니다 (YouTube Studio › 라이브 스트리밍)"),
                       docs: "https://support.google.com/youtube/answer/2853702"),
        StreamPlatform(id: "twitch", name: "Twitch", server: "rtmp://live.twitch.tv/app", rtmpsOnly: false,
                       aspect: .original, height: 1080, fps: 60, videoKbps: 6000, audioKbps: 160, hevc: false,
                       keyHint: L("Twitch 크리에이터 대시보드 › 설정 › 스트림 › 기본 스트림 키"),
                       docs: "https://twitch.tv/creatorcamp/en/paths/going-live/broadcast-recommendations"),
        StreamPlatform(id: "facebook", name: "Facebook", server: "rtmps://live-api-s.facebook.com:443/rtmp/", rtmpsOnly: true,
                       aspect: .original, height: 1080, fps: 30, videoKbps: 5000, audioKbps: 128, hevc: false,
                       keyHint: L("Facebook 라이브 방송 만들기 › 스트리밍 소프트웨어 › 스트림 키"),
                       docs: "https://developers.facebook.com/documentation/live-video-api/reference"),
        StreamPlatform(id: "instagram", name: "Instagram", server: "", rtmpsOnly: true,
                       aspect: .vertical, height: 1280, fps: 30, videoKbps: 3500, audioKbps: 128, hevc: false,
                       keyHint: L("Instagram 라이브 프로듀서에서 서버 URL과 스트림 키를 복사하세요"),
                       docs: "https://about.instagram.com/blog/tips-and-tricks/instagram-live-producer/"),
        StreamPlatform(id: "tiktok", name: "TikTok", server: "", rtmpsOnly: false,
                       aspect: .vertical, height: 1280, fps: 30, videoKbps: 4000, audioKbps: 128, hevc: false,
                       keyHint: L("TikTok LIVE에서 서버 URL과 스트림 키를 복사하세요 (방송마다 바뀝니다)"),
                       docs: nil),
        StreamPlatform(id: "kick", name: "Kick", server: "rtmps://fa723fc1b171.global-contribute.live-video.net:443/app/", rtmpsOnly: true,
                       aspect: .original, height: 1080, fps: 60, videoKbps: 7000, audioKbps: 160, hevc: false,
                       keyHint: L("Kick 크리에이터 대시보드 › 설정 › 스트림 (서버가 다르면 대시보드 값으로 바꾸세요)"),
                       docs: "https://help.kick.com/en/articles/14994318-obs-or-streamlabs-not-connecting-to-kick"),
        StreamPlatform(id: "linkedin", name: "LinkedIn", server: "", rtmpsOnly: true,
                       aspect: .original, height: 720, fps: 30, videoKbps: 3500, audioKbps: 128, hevc: false,
                       keyHint: L("LinkedIn 라이브 이벤트 › 스트림 설정에서 URL과 키를 복사하세요"),
                       docs: "https://www.linkedin.com/help/learning/answer/128955"),
        StreamPlatform(id: "x", name: "X", server: "", rtmpsOnly: false,
                       aspect: .original, height: 720, fps: 30, videoKbps: 4000, audioKbps: 128, hevc: false,
                       keyHint: L("X Live Studio에서 서버 URL과 스트림 키를 복사하세요"),
                       docs: "https://help.x.com/en/using-x/live-studio"),
        StreamPlatform(id: "rumble", name: "Rumble", server: "", rtmpsOnly: false,
                       aspect: .original, height: 1080, fps: 60, videoKbps: 5000, audioKbps: 160, hevc: false,
                       keyHint: L("Rumble 라이브 스트림 설정에서 서버 URL과 스트림 키를 복사하세요"),
                       docs: "https://rumble.support/help/livestream-settings"),
        StreamPlatform(id: "vimeo", name: "Vimeo", server: "rtmps://rtmp-global.cloud.vimeo.com:443/live", rtmpsOnly: true,
                       aspect: .original, height: 1080, fps: 30, videoKbps: 5000, audioKbps: 160, hevc: false,
                       keyHint: L("Vimeo 이벤트 › 외부 인코더 › Stream 패널에서 키를 복사하세요"),
                       docs: "https://help.vimeo.com/hc/en-us/articles/12426939452817"),
        StreamPlatform(id: "chzzk", name: L("치지직"), server: "", rtmpsOnly: false,
                       aspect: .original, height: 1080, fps: 60, videoKbps: 8000, audioKbps: 160, hevc: false,
                       keyHint: L("치지직 스튜디오 › 방송 관리에서 스트림 URL과 키를 복사하세요"),
                       docs: nil),
        StreamPlatform(id: "soop", name: "SOOP", server: "", rtmpsOnly: false,
                       aspect: .original, height: 1080, fps: 60, videoKbps: 8000, audioKbps: 160, hevc: false,
                       keyHint: L("SOOP 외부 기기(RTMP) 방송 설정에서 서버 주소와 키를 복사하세요"),
                       docs: "https://sooplive.helpshift.com/hc/en/3-soop/faq/180-how-can-i-stream-on-soop-using-a-mac"),
        StreamPlatform(id: "bilibili", name: "Bilibili", server: "", rtmpsOnly: false,
                       aspect: .original, height: 1080, fps: 30, videoKbps: 4000, audioKbps: 160, hevc: false,
                       keyHint: L("Bilibili 라이브 센터에서 서버 주소와 스트림 키를 복사하세요"),
                       docs: nil),
        StreamPlatform(id: "restream", name: "Restream", server: "rtmp://live.restream.io/live", rtmpsOnly: false,
                       aspect: .original, height: 1080, fps: 30, videoKbps: 6000, audioKbps: 160, hevc: false,
                       keyHint: L("Restream 대시보드 › 스트리밍 설정 › 스트림 키"),
                       docs: "https://support.restream.io/en/articles/73108-best-settings-for-your-streaming-software"),
        StreamPlatform(id: "castr", name: "Castr", server: "", rtmpsOnly: false,
                       aspect: .original, height: 1080, fps: 30, videoKbps: 6000, audioKbps: 160, hevc: false,
                       keyHint: L("Castr 스트림 페이지에서 RTMP URL과 스트림 키를 복사하세요"),
                       docs: nil),
    ] }

    // MARK: recommended values for this program format

    /// Output height to choose for a landscape platform (0 = as the program, never larger than it).
    func recommendedOutHeight(program: VideoFormatLike) -> Int {
        aspect == .original && height < program.height ? height : 0
    }
    /// Vertical / square: the encoder height.
    func recommendedReframeHeight(program: VideoFormatLike) -> Int {
        aspect == .original ? 0 : height
    }
    /// 2 = half the program rate (a 30 fps platform on a 50/60p program).
    func recommendedFPSDivisor(program: VideoFormatLike) -> Int {
        fps <= 30 && program.fps >= 47.9 ? 2 : 1
    }
}

/// The bits of the program format the recommendations need (kept apart so tests don't need the engine).
protocol VideoFormatLike {
    var width: Int { get }
    var height: Int { get }
    var fps: Double { get }
}

extension VideoFormat: VideoFormatLike {}

/// Which fields of an output differ from its platform's recommendation (shown as "변경됨" with a reset).
struct PlatformDeviation: OptionSet {
    let rawValue: Int
    static let aspect = PlatformDeviation(rawValue: 1)
    static let size = PlatformDeviation(rawValue: 2)
    static let fps = PlatformDeviation(rawValue: 4)
    static let videoKbps = PlatformDeviation(rawValue: 8)
    static let audioKbps = PlatformDeviation(rawValue: 16)
}

extension OutputConfig {
    var platform: StreamPlatform? { proto == .rtmp ? StreamPlatform.find(platformID) : nil }

    /// Picks a platform: server (when it has a fixed one, or when the field still holds another platform's server),
    /// picture shape and the recommended picture / bitrate. The key and the codec are left as they are.
    mutating func apply(platform p: StreamPlatform, program: VideoFormatLike) {
        platformID = p.id
        proto = .rtmp
        let knownServers = Set(StreamPlatform.all.map(\.server).filter { !$0.isEmpty })
        if !p.server.isEmpty { rtmpServer = p.server }
        else if knownServers.contains(rtmpServer.trimmingCharacters(in: .whitespaces)) { rtmpServer = "" }
        aspect = p.aspect
        if p.aspect != .original { orientation = OutputOrientation() }
        outHeight = p.recommendedOutHeight(program: program)
        reframeHeight = p.recommendedReframeHeight(program: program)
        fpsDivisor = p.recommendedFPSDivisor(program: program)
        videoKbps = p.videoKbps
        audioKbps = p.audioKbps
        keyintSeconds = 2
        cbr = true
    }

    func deviation(from p: StreamPlatform, program: VideoFormatLike) -> PlatformDeviation {
        var d: PlatformDeviation = []
        if aspect != p.aspect { d.insert(.aspect) }
        let prog = (program.width, program.height)
        if p.aspect == .original ? outHeight != p.recommendedOutHeight(program: program)
            : ReframeGeometry.size(aspect: aspect, program: prog, height: reframeHeight)
                != ReframeGeometry.size(aspect: p.aspect, program: prog, height: p.recommendedReframeHeight(program: program)) {
            d.insert(.size)
        }
        if fpsDivisor != p.recommendedFPSDivisor(program: program) { d.insert(.fps) }
        if videoKbps != p.videoKbps { d.insert(.videoKbps) }
        if audioKbps != p.audioKbps { d.insert(.audioKbps) }
        return d
    }
}
