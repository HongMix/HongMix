// Standalone test of the Title Desk logic: what TAKE does, which card is on air, the next card, the export file.
// Run: bash tests/titledesk/run.sh
import Foundation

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

print("\n\(passes) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
