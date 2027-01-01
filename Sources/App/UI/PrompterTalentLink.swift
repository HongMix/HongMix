import Foundation

/// 3.0.8 Mac link: Teleprompter and Talent Cue of this Mac as hosts, their mirrors for the windows.
@MainActor enum PrompterTalentLink {
    private static var hosts: [MacToolHost] = []       // the link holds them; kept here too
    private static var linkCache = (value: "", at: -10.0)

    static func register(_ engine: SwitcherEngine) {
        guard hosts.isEmpty else { return }
        let prompter = PrompterHost(engine: .shared, net: {
            let on = PrompterRemote.enabled
            return PrompterNet(on: on, serverOn: APIAccess.enabled, base: PrompterRemote.link(""), token: on ? PrompterRemote.token : "")
        }, actions: .init(
            addInput: { [weak engine] p in
                var c = InputConfig(kind: .prompter, name: "Teleprompter · \(p.name)")
                c.prompterProfile = p.id
                engine?.addInput(c)
            },
            setNetwork: { UserDefaults.standard.set($0, forKey: PrompterRemote.enabledKey) },
            enableServer: { [weak engine] in APIAccess.enableForLinks(); engine?.applyRemoteControl() },
            newViewLink: { PrompterRemote.newToken() }))
        let talent = TalentHost(cue: .shared, actions: .init(
            web: {
                TalentWeb(serverOn: APIAccess.enabled, localOnly: APIAccess.mode == "local", link: talentLink(),
                          showVideo: UserDefaults.standard.bool(forKey: TalentCue.showVideoKey))
            },
            setShowVideo: { UserDefaults.standard.set($0, forKey: TalentCue.showVideoKey) },
            enableServer: { [weak engine] in APIAccess.enableForLinks(); engine?.applyRemoteControl(); linkCache.at = -10 },
            imageFolder: {
                FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("HongMix/MacLinkImages", isDirectory: true)
            }))
        hosts = [prompter, talent]
        MacLink.shared.add(host: prompter, for: .prompter)
        MacLink.shared.add(host: talent, for: .talent)
        MacLink.shared.add(mirror: PrompterMirror.shared, for: .prompter)
        MacLink.shared.add(mirror: TalentMirror.shared, for: .talent)
    }

    /// The moderator link of this Mac. Asked 10×/s: the address and Backstage's process are looked up every 5 s.
    private static func talentLink() -> String {
        let now = ProcessInfo.processInfo.systemUptime
        if now - linkCache.at > 5 { linkCache = (TalentCueWindow.moderatorLink(""), now) }
        return linkCache.value + TalentCue.shared.token
    }
}
