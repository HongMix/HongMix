import Foundation

/// File › New Project (and the first launch): the choices of the New Project window — name, format, the tools
/// that are off until turned on, and the most used settings. Pure: tested by tests/newproject. Nothing here goes on air or starts an output.
struct NewProjectChoices: Equatable {
    var name = ""
    var formatID: String
    /// Tools shown as module columns at the bottom (the modules layout turns on when one is picked).
    var modules: Set<ModuleKind> = []
    var toolsMenu = false
    /// ME 2 in the new project (a project setting: it starts empty, nothing shows it until set up).
    var me2 = false
    var remoteGuests = false
    var hyperdeck = false
    var videohub = false
    /// Backstage + "resume outputs after a restart" (Settings › Crash safety net).
    var safetyNet = false
    var prompterNeverOnAir = false

    /// The tools offered as module columns, in the window's order.
    static let toolModules: [ModuleKind] = [.replay, .ptz, .videoCue, .audioPlayer, .prompter]

    // Same keys as the settings that own them (ToolsMenu, GuestCallEngine, Backstage, RecoverySettings,
    // InputConfig, ModulesLayout); plain strings so this file builds on its own for the test.
    static let toolsMenuKey = "toolsMenu"
    static let remoteGuestsKey = "remoteGuestsEnabled"
    static let hyperdeckKey = "hyperdeckEnabled"
    static let videohubKey = "videohubEnabled"
    static let backstageKey = "backstageEnabled"
    static let resumeKey = "recoveryResume"
    static let prompterNeverOnAirKey = "prompterNeverOnAir"
    static let modulesLayoutKey = "modulesLayout"
    /// Settings › General: open this window for a new project (default on).
    static let showKey = "newProjectWindow"
    /// The first-launch window was shown once.
    static let seenKey = "newProjectWindowSeen"

    /// Start values: what is set now, so a returning operator sees their own choices (and the format of the
    /// project they have open).
    static func current(formatID: String, layout: BottomLayout, modulesOn: Bool, me2: Bool = false,
                        _ d: UserDefaults = .standard) -> NewProjectChoices {
        var c = NewProjectChoices(formatID: formatID)
        c.me2 = me2
        if modulesOn { c.modules = Set(layout.modules.map(\.kind)).intersection(toolModules) }
        c.toolsMenu = d.bool(forKey: toolsMenuKey)
        c.remoteGuests = d.bool(forKey: remoteGuestsKey)
        c.hyperdeck = d.bool(forKey: hyperdeckKey)
        c.videohub = d.bool(forKey: videohubKey)
        c.safetyNet = d.bool(forKey: backstageKey) && d.bool(forKey: resumeKey)
        c.prompterNeverOnAir = d.bool(forKey: prompterNeverOnAirKey)
        return c
    }

    /// The bottom row of the new project: `base` (the saved default layout) without the tool modules that were
    /// unticked, plus the ticked ones that are missing, in the window's order. Other modules stay as they were.
    func layout(from base: BottomLayout) -> BottomLayout {
        var l = base
        for m in l.modules where Self.toolModules.contains(m.kind) && !modules.contains(m.kind) { l.remove(m.id) }
        for k in Self.toolModules where modules.contains(k) && !l.modules.contains(where: { $0.kind == k }) { l.add(k) }
        return l
    }

    /// Writes the settings. Only turns the modules layout on (never off: someone using it keeps it).
    func apply(_ d: UserDefaults = .standard) {
        if !modules.isEmpty { d.set(true, forKey: Self.modulesLayoutKey) }
        d.set(toolsMenu, forKey: Self.toolsMenuKey)
        d.set(remoteGuests, forKey: Self.remoteGuestsKey)
        d.set(hyperdeck, forKey: Self.hyperdeckKey)
        d.set(videohub, forKey: Self.videohubKey)
        d.set(safetyNet, forKey: Self.resumeKey)
        if safetyNet { d.set(true, forKey: Self.backstageKey) }    // off leaves Backstage as it was (it has more uses)
        d.set(prompterNeverOnAir, forKey: Self.prompterNeverOnAirKey)
    }

    /// The name as a file name for Save (empty = the usual default).
    var fileName: String? {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return t.isEmpty ? nil : t + ".bmix"
    }
}
