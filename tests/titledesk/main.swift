// Standalone test of the Title Desk logic: what TAKE does, which card is on air, the next card, the export file.
// Run: bash tests/titledesk/run.sh
import Foundation
import CoreGraphics

var failures = 0, passes = 0
func check(_ ok: Bool, _ what: String, _ detail: @autoclosure () -> String = "") {
    if ok { passes += 1; print("PASS  \(what)") } else { failures += 1; print("FAIL  \(what) \(detail())") }
}

let lowerThird = UUID(), score = UUID()
let emma = TitleDeskCard(name: "12 Emma", title: lowerThird, values: ["Headline.Text": "12 Emma de Vries", "Description.Text": "Stal A"])
let tom = TitleDeskCard(name: "14 Tom", title: lowerThird, values: ["Headline.Text": "14 Tom Bakker", "Description.Text": "Stal B"])
let finalCard = TitleDeskCard(name: "Final", title: score, values: ["Headline.Text": "Final standings"])
let names = TitleDeskGroup(title: lowerThird, titleName: "LT", overlay: 2, cards: [emma, tom])
let standings = TitleDeskGroup(title: score, titleName: "Score", overlay: 2, cards: [finalCard])

// MARK: the row of a card on air is gone
do {
    let d = TitleDeskData(source: "S", columns: [TitleDeskColumn(field: "Headline.Text", column: "Name"), TitleDeskColumn(field: "Description.Text", column: "City")])
    var c = TitleDeskCard(name: "c", title: lowerThird, values: ["Headline.Text": "OLD", "Description.Text": "OLD", "Note.Text": "note"]); c.row = 2
    let air = ["Headline.Text": "Park", "Description.Text": "Daegu", "Note.Text": "x"], kept = ["Headline.Text": "Park", "Description.Text": "Daegu", "Note.Text": "note"]
    check(TitleDeskPlan.resolved(c, data: d, headers: ["Name", "City"], rows: [["Kim", "Seoul"]], current: air) == kept, "UPDATE, row gone: what is on air stays")
    check(TitleDeskPlan.resolved(c, data: d, headers: [], rows: nil, current: air) == kept, "UPDATE, data source removed: what is on air stays")
    check(TitleDeskPlan.resolved(c, data: d, headers: ["Name", "City"], rows: [[], [], ["Lee", ""]], current: air) == ["Headline.Text": "Lee", "Description.Text": "", "Note.Text": "note"], "the row is there: its text, an emptied cell too")
    c.typed = ["Description.Text"]; check(TitleDeskPlan.resolved(c, data: d, headers: [], rows: nil, current: air)["Description.Text"] == "OLD", "typed by hand: that text")
    check(TitleDeskPlan.resolved(c, data: d, headers: [], rows: nil, current: nil) == c.values, "not on air: the card's own text")
}

// MARK: what TAKE does
do {
    let off = TitleDeskChannel(input: nil, on: false)
    check(TitleDeskPlan.take(emma, channel: off, current: [:]) == .writeAndIn, "channel off: write the text, key in")
    let emmaOn = TitleDeskChannel(input: lowerThird, on: true)
    let emmaText = emma.values
    check(TitleDeskPlan.take(emma, channel: emmaOn, current: emmaText) == .nothing, "the same card already on air: nothing")
    check(TitleDeskPlan.take(tom, channel: emmaOn, current: emmaText) == .outThenIn,
          "next name on the same title: key out, then write and key in (never change text on air)")
    check(TitleDeskPlan.take(finalCard, channel: emmaOn, current: [:]) == .outThenIn,
          "another title on the same overlay: the name goes out, then the standings go in")
    // a field the card doesn't set doesn't count
    var more = emmaText; more["Clock.Text"] = "12:00"
    check(TitleDeskPlan.take(emma, channel: emmaOn, current: more) == .nothing, "fields the card leaves alone don't matter")
    // channel holds the input but is off (taken out earlier)
    check(TitleDeskPlan.take(tom, channel: TitleDeskChannel(input: lowerThird, on: false), current: emmaText) == .writeAndIn,
          "channel off with the same title assigned: write and key in")
}

// MARK: which card is on air
do {
    let ch = TitleDeskChannel(input: lowerThird, on: true)
    check(TitleDeskPlan.isOnAir(emma, channel: ch, current: emma.values), "card on air when its title is keyed with its text")
    check(!TitleDeskPlan.isOnAir(tom, channel: ch, current: emma.values), "another card on the same title: not on air")
    check(!TitleDeskPlan.isOnAir(emma, channel: TitleDeskChannel(input: lowerThird, on: false), current: emma.values),
          "channel off: not on air")
    // text changed by hand (Edit Title, API): the card no longer claims it
    var edited = emma.values; edited["Headline.Text"] = "12 Emma"
    check(!TitleDeskPlan.isOnAir(emma, channel: ch, current: edited), "text changed elsewhere: the card is not on air")
}

// MARK: the next card
do {
    check(names.card(after: emma.id) == tom.id, "after a take: the next card in the group")
    check(names.card(after: tom.id) == nil, "the last card: no next (stays put)")
    check(names.card(before: tom.id) == emma.id && names.card(before: emma.id) == nil, "previous card")
}

// MARK: write the card's text into the title
do {
    let doc = ["Headline.Text": "old", "Description.Text": "old", "Logo.Text": "keep"]
    let out = TitleDeskPlan.merged(tom.values, into: doc)
    check(out == ["Headline.Text": "14 Tom Bakker", "Description.Text": "Stal B", "Logo.Text": "keep"],
          "only the card's fields change", "\(out)")
    let gone = TitleDeskPlan.merged(["Missing.Text": "x"], into: doc)
    check(gone == doc, "a field the title no longer has is skipped")
}

// MARK: the desk file (project + export)
do {
    let desk = TitleDeskDoc(groups: [names, standings])
    let data = try! JSONEncoder().encode(desk)
    let back = try! JSONDecoder().decode(TitleDeskDoc.self, from: data)
    check(back == desk, "save and load give the same desk")
    let old = try? JSONDecoder().decode(TitleDeskDoc.self, from: Data("{\"groups\":[{\"titleName\":\"N\",\"overlay\":3}]}".utf8))
    check(old?.groups.first?.cards.isEmpty == true && old?.groups.first?.overlay == 3, "missing keys load with defaults")
    let bad = try? JSONDecoder().decode(TitleDeskDoc.self, from: Data("{\"groups\":[{\"titleName\":\"N\",\"overlay\":42}]}".utf8))
    check(bad?.groups.first?.overlay == 1, "an overlay out of 1…8 becomes 1")
}

// MARK: one section per title input (2.9.6): sync with the project, import by name, first free overlay
do {
    let lt = UUID(), sc = UUID(), cam = UUID()
    let titles = [TitleDeskTitle(id: lt, name: "Lower Third", texts: ["Headline.Text": "Now"]),
                  TitleDeskTitle(id: sc, name: "Score", texts: [:])]
    let fresh = TitleDeskPlan.synced(TitleDeskDoc(), titles: titles, inputs: [lt, sc], busy: [1])
    check(fresh.groups.map(\.title) == [lt, sc], "a section per title input, in input order")
    check(fresh.groups[0].cards.count == 1 && fresh.groups[0].cards[0].values == ["Headline.Text": "Now"],
          "a new section starts with one card: the title's text now")
    check(fresh.groups.map(\.overlay) == [2, 3], "new sections take the first free overlays (1 is busy)", "\(fresh.groups.map(\.overlay))")
    var d = fresh; d.groups[0].cards.append(TitleDeskCard(name: "p2", title: lt))
    let again = TitleDeskPlan.synced(d, titles: titles.reversed(), inputs: [lt, sc], busy: [])
    check(again.groups.map(\.title) == [sc, lt] && again.groups[1].cards.count == 2 && again.groups[1].overlay == 2,
          "a section keeps its cards and overlay when inputs move")
    let gone = TitleDeskPlan.synced(d, titles: [titles[1]], inputs: [sc], busy: [])
    check(gone.groups.map(\.title) == [sc], "a deleted title input: its section goes")
    // import into another project: found again by name
    let other = UUID()
    let imported = TitleDeskPlan.synced(d, titles: [TitleDeskTitle(id: other, name: "Lower Third", texts: [:])], inputs: [other], busy: [])
    check(imported.groups.count == 1 && imported.groups[0].cards.count == 2 && imported.groups[0].cards.allSatisfy { $0.title == other },
          "import: a section is found again by its title's name, cards re-linked")
    // AR camera from another project follows Program
    var ar = d; ar.groups[0].ar = TitleDeskAR(); ar.groups[0].ar?.camera = UUID(); ar.groups[1].ar = TitleDeskAR(); ar.groups[1].ar?.camera = cam
    let arSynced = TitleDeskPlan.synced(ar, titles: titles, inputs: [lt, sc, cam], busy: [])
    check(arSynced.groups[0].ar?.camera == nil && arSynced.groups[1].ar?.camera == cam,
          "an AR camera this project doesn't have follows Program; one that is here stays")
    check(TitleDeskPlan.freeOverlay(used: Set(1...8), busy: []) == 1, "every overlay used: 1")
    check(TitleDeskPlan.freeOverlay(used: [1], busy: [2, 3]) == 4, "skips used and busy overlays")
    check(TitleDeskPlan.freeOverlay(used: [1, 2, 3, 4, 5, 6, 7], busy: [8]) == 8, "only busy ones left: the first one no section uses")
    // page numbers across the desk
    let n = TitleDeskPlan.numbers(again)
    check(n[again.groups[0].cards[0].id] == 1 && n[again.groups[1].cards[1].id] == 3, "page numbers run across the sections")
    check(TitleDeskPlan.card(number: 3, in: again) == again.groups[1].cards[1].id && TitleDeskPlan.card(number: 9, in: again) == nil
          && TitleDeskPlan.card(number: 0, in: again) == nil, "a card by its number")
}

// MARK: data (a start list or standings sheet)
do {
    let headers = ["Nr", "Naam", "Stal"]
    let rows = [["12", "Emma de Vries", "De Heuvel"], ["14", "Tom Bakker", ""], ["21", "Lisa Jansen", "Maarsbergen"]]
    let link = TitleDeskData(source: "Startlijst", columns: [TitleDeskColumn(field: "Headline.Text", column: "Naam"),
                                                            TitleDeskColumn(field: "Description.Text", column: "Stal")])
    var c = TitleDeskCard(name: "r", title: lowerThird, values: ["Headline.Text": "old", "Logo.Text": "HMT"])
    c.row = 0
    let v = TitleDeskPlan.resolved(c, data: link, headers: headers, rows: rows)
    check(v == ["Headline.Text": "Emma de Vries", "Description.Text": "De Heuvel", "Logo.Text": "HMT"],
          "a data card: its row fills the linked fields, the rest stays", "\(v)")
    c.row = 2
    check(TitleDeskPlan.resolved(c, data: link, headers: headers, rows: rows)["Headline.Text"] == "Lisa Jansen", "another row")
    // typed by hand: the operator's text wins over the data for that field
    c.typed = ["Headline.Text"]; c.values["Headline.Text"] = "Lisa J. (NED)"
    let t = TitleDeskPlan.resolved(c, data: link, headers: headers, rows: rows)
    check(t["Headline.Text"] == "Lisa J. (NED)" && t["Description.Text"] == "Maarsbergen", "a field typed by hand keeps its text")
    // empty in the data, a missing row, a missing column: warn, never fill with something wrong
    var e = TitleDeskCard(name: "e", title: lowerThird); e.row = 1
    check(TitleDeskPlan.emptyFields(e, data: link, headers: headers, rows: rows) == ["Description.Text"], "an empty cell is reported")
    e.row = 9
    check(TitleDeskPlan.emptyFields(e, data: link, headers: headers, rows: rows) == ["Description.Text", "Headline.Text"],
          "a row that no longer exists: all linked fields reported")
    check(TitleDeskPlan.resolved(e, data: link, headers: headers, rows: rows)["Headline.Text"] == nil,
          "a row that no longer exists: the card's own text stays (here none)")
    let renamed = TitleDeskData(source: "S", columns: [TitleDeskColumn(field: "Headline.Text", column: "Rider")])
    var r = TitleDeskCard(name: "x", title: lowerThird); r.row = 0
    check(TitleDeskPlan.emptyFields(r, data: renamed, headers: headers, rows: rows) == ["Headline.Text"], "a column that no longer exists is reported")
    // a card without a row is an ordinary card
    let plain = TitleDeskCard(name: "p", title: lowerThird, values: ["Headline.Text": "Hi"])
    check(TitleDeskPlan.resolved(plain, data: link, headers: headers, rows: rows) == plain.values
          && TitleDeskPlan.emptyFields(plain, data: link, headers: headers, rows: rows).isEmpty, "a card without a row ignores the data")
    // a card per row, named after the first linked column
    let made = TitleDeskPlan.cardsFromData(link, title: lowerThird, titleName: "LT", headers: headers, rows: rows)
    check(made.map(\.name) == ["Emma de Vries", "Tom Bakker", "Lisa Jansen"] && made.map(\.row) == [0, 1, 2]
          && made.allSatisfy { $0.title == lowerThird && $0.titleName == "LT" }, "a card for every row", "\(made.map(\.name))")
    // saved and loaded
    var g = TitleDeskGroup(title: lowerThird, titleName: "LT", cards: made); g.data = link
    let back = try! JSONDecoder().decode(TitleDeskGroup.self, from: try! JSONEncoder().encode(g))
    check(back == g, "a group with a data link saves and loads")
}

// MARK: AR (experimental, on the title input) and out on the next cut
do {
    var g = TitleDeskGroup(title: lowerThird)
    g.ar = TitleDeskAR()
    let back = try! JSONDecoder().decode(TitleDeskGroup.self, from: try! JSONEncoder().encode(g))
    check(back == g && back.ar?.anchor == "above" && back.ar?.camera == nil, "an AR section saves and loads (camera nil = Program)")
    let plain = try! JSONDecoder().decode(TitleDeskCard.self, from: Data("{\"name\":\"x\"}".utf8))
    check(!plain.outOnCut, "a card without the setting: stays after a cut")

    // who to follow: the operator's pick (found again as it moves), else the biggest person
    let again: (CGRect, [CGRect]) -> CGRect? = { last, boxes in
        boxes.first { abs($0.midX - last.midX) < 0.05 && abs($0.midY - last.midY) < 0.05 }
    }
    let rider = CGRect(x: 0.40, y: 0.30, width: 0.08, height: 0.25)
    let walker = CGRect(x: 0.10, y: 0.20, width: 0.12, height: 0.40)
    let movedRider = rider.offsetBy(dx: 0.03, dy: 0)
    check(TitleDeskPlan.arTarget(picked: rider, people: [walker, movedRider], other: [], again: again) == movedRider,
          "the picked rider, found again after moving")
    check(TitleDeskPlan.arTarget(picked: nil, people: [rider, walker], other: [], again: again) == walker, "nothing picked: the biggest person")
    check(TitleDeskPlan.arTarget(picked: rider, people: [walker], other: [], again: again) == walker,
          "the pick is gone: the biggest person (never a stale box)")
    let horse = CGRect(x: 0.3, y: 0.3, width: 0.3, height: 0.3)
    check(TitleDeskPlan.arTarget(picked: nil, people: [], other: [horse], again: again) == horse, "no people: the biggest subject")
    check(TitleDeskPlan.arTarget(picked: nil, people: [], other: [], again: again) == nil, "nothing found: nil (no TAKE)")
}

// MARK: which cut takes a card out
do {
    let a = UUID(), b = UUID(), cam = UUID()
    var plain = TitleDeskCard(name: "p", title: lowerThird); plain.outOnCut = true
    check(TitleDeskPlan.outOnCut(plain, ar: false, followed: nil, from: a, to: b), "an ordinary card: any cut takes it out")
    var kept = plain; kept.outOnCut = false
    check(!TitleDeskPlan.outOnCut(kept, ar: false, followed: nil, from: a, to: b), "the box unticked: it stays")
    let ar = plain
    check(TitleDeskPlan.outOnCut(ar, ar: true, followed: cam, from: cam, to: b), "AR: cutting away from the followed camera takes it out")
    check(!TitleDeskPlan.outOnCut(ar, ar: true, followed: cam, from: a, to: cam),
          "AR taken ready on another camera: cutting to that camera does not take it out")
    check(!TitleDeskPlan.outOnCut(ar, ar: true, followed: cam, from: a, to: b), "AR: cuts between other cameras don't matter")
}

// MARK: on-air time and on/off groups
do {
    var c = TitleDeskCard(name: "t", title: lowerThird)
    check(c.holdSeconds == 0, "a new card stays until OUT")
    c.holdSeconds = 8
    var g = TitleDeskGroup(title: score, titleName: "Score", overlay: 3, cards: [c]); g.toggle = true
    let back = try! JSONDecoder().decode(TitleDeskGroup.self, from: try! JSONEncoder().encode(g))
    check(back == g && back.toggle && back.cards[0].holdSeconds == 8, "on-air time and on/off group save and load")
    let old = try! JSONDecoder().decode(TitleDeskGroup.self, from: Data("{\"titleName\":\"x\",\"cards\":[{\"name\":\"y\",\"holdSeconds\":-3}]}".utf8))
    check(!old.toggle && old.cards[0].holdSeconds == 0, "older files: a list group; a negative time becomes 'until OUT'")
}

// MARK: review fixes
do {
    var c = TitleDeskCard(name: "r", title: lowerThird); c.row = 4
    check(TitleDeskPlan.rowMissing(c, rows: [["a"], ["b"]]), "the card's row is gone from the data: TAKE refuses")
    check(!TitleDeskPlan.rowMissing(c, rows: Array(repeating: ["x"], count: 5)), "the row is there")
    check(TitleDeskPlan.rowMissing(c, rows: nil), "the data source itself is gone")
    var plain = c; plain.row = nil
    check(!TitleDeskPlan.rowMissing(plain, rows: nil), "a card without data never misses a row")

}

// MARK: a new title from the library gets a name no other input has (import re-links cards by name)
do {
    check(TitleDeskPlan.uniqueName("Lower Third", taken: ["Clock"]) == "Lower Third", "a free name stays")
    check(TitleDeskPlan.uniqueName("Lower Third", taken: ["Lower Third", "Lower Third 2"]) == "Lower Third 3", "taken: the next number")
    check(TitleDeskPlan.uniqueName("  ", taken: []) == "Title", "an empty name becomes Title")
}

// MARK: ALL OUT, option "only titles the desk put up"
do {
    let desk = UUID(), logo = UUID()
    let ch: [Int: TitleDeskChannel] = [0: .init(input: desk, on: true), 1: .init(input: logo, on: true), 2: .init(input: logo, on: false)]
    func all(_ mine: Bool, _ put: [Int: UUID]) -> (out: [Int], stays: [Int]) {
        TitleDeskPlan.allOut(overlays: [0, 1, 2], mineOnly: mine, put: put, channel: { ch[$0]! })
    }
    let off = all(false, [0: desk])
    check(off.out == [0, 1, 2] && off.stays.isEmpty, "option off: every overlay of the desk, as before")
    let on = all(true, [0: desk])
    check(on.out == [0, 2] && on.stays == [1], "option on: a logo the desk did not put up stays")
    let swapped = all(true, [0: desk, 1: desk])
    let page = TitleDeskCard(name: "A", title: desk, values: [:])
    let groups = [TitleDeskGroup(title: desk, overlay: 1, cards: [page]), TitleDeskGroup(title: logo, overlay: 3)]
    check(TitleDeskPlan.recovered([1: desk, 2: logo, 4: UUID()], groups: groups) == [1: desk], "after a crash: the section's own title on its overlay is the desk's, a logo elsewhere is not")
    check(swapped.stays == [1], "someone else put another title on the desk's overlay: it stays")
}

print("\n\(passes) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
