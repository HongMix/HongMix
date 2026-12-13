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
let names = TitleDeskGroup(name: "Names", overlay: 2, cards: [emma, tom])
let standings = TitleDeskGroup(name: "Standings", overlay: 2, cards: [finalCard])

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
    let old = try? JSONDecoder().decode(TitleDeskDoc.self, from: Data("{\"groups\":[{\"name\":\"N\",\"overlay\":3}]}".utf8))
    check(old?.groups.first?.cards.isEmpty == true && old?.groups.first?.overlay == 3, "missing keys load with defaults")
    let bad = try? JSONDecoder().decode(TitleDeskDoc.self, from: Data("{\"groups\":[{\"name\":\"N\",\"overlay\":42}]}".utf8))
    check(bad?.groups.first?.overlay == 1, "an overlay out of 1…8 becomes 1")
}

// MARK: import into another project: re-link titles by name
do {
    var card = TitleDeskCard(name: "x", title: UUID(), values: [:]); card.titleName = "Basic Lower Third"
    let other = UUID()
    let desk = TitleDeskDoc(groups: [TitleDeskGroup(name: "N", cards: [card])])
    let linked = TitleDeskPlan.relinked(desk, inputs: [(other, "Basic Lower Third"), (UUID(), "Score")])
    check(linked.groups[0].cards[0].title == other, "an unknown title id is found again by its name")
    let kept = TitleDeskPlan.relinked(linked, inputs: [(other, "Renamed"), (UUID(), "Basic Lower Third")])
    check(kept.groups[0].cards[0].title == other, "a title that exists keeps its link (even if renamed)")
    let none = TitleDeskPlan.relinked(desk, inputs: [(UUID(), "Score")])
    check(none.groups[0].cards[0].title == card.title, "no title with that name: the card stays (shown as missing)")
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
    var g = TitleDeskGroup(name: "Namen", cards: made); g.data = link
    let back = try! JSONDecoder().decode(TitleDeskGroup.self, from: try! JSONEncoder().encode(g))
    check(back == g, "a group with a data link saves and loads")
}

// MARK: AR cards (the title follows a rider) and out on the next cut
do {
    var c = TitleDeskCard(name: "AR", title: lowerThird)
    check(!c.outOnCut, "an ordinary card stays on air after a cut")
    c.ar = TitleDeskAR()
    c.outOnCut = true
    let back = try! JSONDecoder().decode(TitleDeskCard.self, from: try! JSONEncoder().encode(c))
    check(back == c && back.ar?.anchor == "above" && back.ar?.camera == nil, "an AR card saves and loads (camera nil = Program)")
    let old = try! JSONDecoder().decode(TitleDeskCard.self, from: Data("{\"name\":\"x\",\"ar\":{}}".utf8))
    check(old.outOnCut && old.ar != nil, "an AR card without the setting: out on the next cut (the default)")
    let plain = try! JSONDecoder().decode(TitleDeskCard.self, from: Data("{\"name\":\"x\"}".utf8))
    check(!plain.outOnCut && plain.ar == nil, "an ordinary card without the setting: stays")

    // who to follow: the operator's pick (found again as it moves), else the biggest person
    let rider = CGRect(x: 0.40, y: 0.30, width: 0.08, height: 0.25)
    let walker = CGRect(x: 0.10, y: 0.20, width: 0.12, height: 0.40)
    let movedRider = rider.offsetBy(dx: 0.03, dy: 0)
    check(TitleDeskPlan.arTarget(picked: rider, people: [walker, movedRider], other: []) == movedRider,
          "the picked rider, found again after moving")
    check(TitleDeskPlan.arTarget(picked: nil, people: [rider, walker], other: []) == walker, "nothing picked: the biggest person")
    check(TitleDeskPlan.arTarget(picked: rider, people: [walker], other: []) == walker,
          "the pick is gone: the biggest person (never a stale box)")
    let horse = CGRect(x: 0.3, y: 0.3, width: 0.3, height: 0.3)
    check(TitleDeskPlan.arTarget(picked: nil, people: [], other: [horse]) == horse, "no people: the biggest subject")
    check(TitleDeskPlan.arTarget(picked: nil, people: [], other: []) == nil, "nothing found: nil (no TAKE)")
}

// MARK: which cut takes a card out
do {
    let a = UUID(), b = UUID(), cam = UUID()
    var plain = TitleDeskCard(name: "p", title: lowerThird); plain.outOnCut = true
    check(TitleDeskPlan.outOnCut(plain, followed: nil, from: a, to: b), "an ordinary card: any cut takes it out")
    var kept = plain; kept.outOnCut = false
    check(!TitleDeskPlan.outOnCut(kept, followed: nil, from: a, to: b), "the box unticked: it stays")
    var ar = plain; ar.ar = TitleDeskAR()
    check(TitleDeskPlan.outOnCut(ar, followed: cam, from: cam, to: b), "AR: cutting away from the followed camera takes it out")
    check(!TitleDeskPlan.outOnCut(ar, followed: cam, from: a, to: cam),
          "AR taken ready on another camera: cutting to that camera does not take it out")
    check(!TitleDeskPlan.outOnCut(ar, followed: cam, from: a, to: b), "AR: cuts between other cameras don't matter")
}

// MARK: on-air time and on/off groups
do {
    var c = TitleDeskCard(name: "t", title: lowerThird)
    check(c.holdSeconds == 0, "a new card stays until OUT")
    c.holdSeconds = 8
    var g = TitleDeskGroup(name: "Score", overlay: 3, cards: [c]); g.toggle = true
    let back = try! JSONDecoder().decode(TitleDeskGroup.self, from: try! JSONEncoder().encode(g))
    check(back == g && back.toggle && back.cards[0].holdSeconds == 8, "on-air time and on/off group save and load")
    let old = try! JSONDecoder().decode(TitleDeskGroup.self, from: Data("{\"name\":\"x\",\"cards\":[{\"name\":\"y\",\"holdSeconds\":-3}]}".utf8))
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

    var ar = TitleDeskCard(name: "a", title: lowerThird); ar.ar = TitleDeskAR(); ar.ar?.camera = UUID()
    let here = UUID(); var mine = ar; mine.ar?.camera = here
    let d = TitleDeskPlan.relinked({ var d = TitleDeskDoc(); d.groups = [TitleDeskGroup(name: "g", cards: [ar, mine])]; return d }(),
                                   inputs: [(lowerThird, "LT"), (here, "CAM 1")])
    check(d.groups[0].cards[0].ar?.camera == nil, "import: an AR camera this project doesn't have follows Program")
    check(d.groups[0].cards[1].ar?.camera == here, "import: a camera that is here stays")
}

// MARK: a new title from the library gets a name no other input has (import re-links cards by name)
do {
    check(TitleDeskPlan.uniqueName("Lower Third", taken: ["Clock"]) == "Lower Third", "a free name stays")
    check(TitleDeskPlan.uniqueName("Lower Third", taken: ["Lower Third", "Lower Third 2"]) == "Lower Third 3", "taken: the next number")
    check(TitleDeskPlan.uniqueName("  ", taken: []) == "Title", "an empty name becomes Title")
}

print("\n\(passes) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
