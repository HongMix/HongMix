#!/usr/bin/env python3
"""What the title In/Out test can't compile (the engine itself), read from the source. python3 tests/titleinout/static_check.py"""
import os, re, sys
E = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "Sources", "App", "Engine")
def src(n): return open(os.path.join(E, n), encoding="utf-8").read()
bad = 0
def check(ok, what):
    global bad
    print(("  ok  " if ok else "  FAIL ") + what); bad += not ok
def func(s, head):
    i = s.index(head); j = s.index("\n    }\n", i); return s[i:j]
se = src("SwitcherEngine.swift")
print("Engine (source)")
for f, swap in [("private func performCut(", ".cut(over: over)"), ("private func performCutDirect(", "cutDirect(id, over: over)"), ("func autoTransition(", "startAuto("),
                ("func setTBar(", "manualT = v"), ("func overlayIn(_", ".overlayIn(c, id)"), ("func masterOverlayIn(", "overlays[c].id = id"),
                ("func me2OverlayIn(", "$0.overlayIn(c, id)"), ("func applyME2Cut()", "$0.cut(over: over)"), ("func applyME2CutDirect(", "$0.cutDirect(id, over: over)"),
                ("func applyME2Auto(", "startAuto(")]:
    b = func(se, f)
    check("takeTitles(" in b and b.index("takeTitles(") < b.index(swap), f"{f}…: titles start their In before the picture changes")
for f in ("func overlayOut(", "func me2OverlayOut(", "func masterOverlayOut("):
    check("leaveOverlay(slot)" in func(se, f), f"{f}…: a title may play its Out")
for f in ("func overlayIn(_", "func me2OverlayIn(", "func masterOverlayIn("):
    b = func(se, f); check(b.index("waitsForOut(") < b.index("takeTitles("), f"{f}…: waits for the title before it")
check("\n        for i in inputs where i.hasHeld && !isAirRoot(i.id)" in func(se, "private func syncTitlesOnAir("), "waiting changes are looked at on every media tick")
for f in ("func overlayOut(", "func me2OverlayOut(", "func masterOverlayOut("):
    check(".hold" not in func(se, f) and "overlayOffImmediate" not in func(se, f).replace("(at once: overlayOffImmediate)", ""), f"{f}…: a second OUT changes nothing")
check(se.count("&& !waits(.me1, c) && over(") == 1 and se.count("&& !waits(.master, c) && over(") == 1 and "where !waits(.me2, c) && me2.map" in se, "auto-close leaves a waiting input alone")
check("dataSources.takeHeld(t.id)" in func(se, "fileprivate func takeTitles(") and "dataSources.releaseHeld()" in func(se, "private func syncTitlesOnAir("), "rows held back come in with the next IN")
for f, n in (("fileprivate func leaveOverlay(", 1), ("func autoTransition(", 1), ("fileprivate func applyME2Auto(", 1), ("fileprivate func takeTitlesAtStingerCut(", 1), ("private func syncTitlesOnAir(", 1)):
    check(func(se, f).count("markLeavingTitles()") == n, f"{f}…: text written on the way out waits")
for f in ("private func performCut(", "private func performCutDirect(", "func setTBar(", "fileprivate func applyME2Cut()", "fileprivate func applyME2CutDirect(", "func overlayOffImmediate("):
    b = func(se, f); check(b.index("seenTitles()") < b.index("withState { ", b.index("seenTitles()")) < b.index("cutAway(before)"), f"{f}…: text written right after a cut waits for the frame being drawn")
b = func(se, "func autoTransition("); check(b.index("markLeavingTitles()") < b.index("goLive(incoming)"), "… before the triggers of the incoming input run")
b = func(se, "fileprivate func applyME2Auto("); check(b.index("guard started") < b.index("takeTitles("), "ME 2 AUTO: no In when it can't start")
ti = src("Titles.swift"); check("picture.release()" in func(ti, "private func take(") and "picture.release()" in func(ti, "func rest()") and "picture.release()" in func(ti, "func setOnAir("), "waiting text goes in on every way out")
check("InputSource.layersEnter" in src("InputModel.swift").split("var layers: [InputLayer] = []")[2][:200], "a layer switched on: its title starts first")
check(se.count("stingerTaken = [:]; overlayWaits = [:]") == 1, "a project load forgets running Outs")
check("e.isSeen(t.id)" in src("DataSources.swift") or "seen.contains(t.id)" in src("DataSources.swift") and "lazy var seen = engine.allSeen()" in src("DataSources.swift"), "data waits until the overlay is gone")
check("forMode: .common" in func(src("DataSources.swift"), "Timer(timeInterval: 1"), "data refresh runs while a menu is open")
adj = src("InputModel.swift"); adj = adj[adj.index("struct VideoAdjust"):]; blend = src("VideoAdjustBlend.swift")
colour = [n for n in ("gammaR gammaG gammaB liftR liftG liftB saturation hue exposure contrast highlights shadows blacks temperature tint").split()]
check(all(re.search(rf"\b{n}\b", adj) and f"r.{n} = m(" in blend for n in colour), "every colour setting is blended")
check("HexColor.parse(c) != nil" in src("APIFunctions.swift"), "a wrong colour is refused")
check("s.width > 0, s.height > 0" in src("SlideInputs.swift"), "a 0 x 0 page has no thumbnail")
b = func(se, "fileprivate func takeTitlesAtStingerCut("); check("goLiveAlone(since: w.ins, until: deadline)" in b and "on: .global(" in b and "!now.cutDone" in b, "a stinger's cut starts the In while the main thread is busy")
check("asyncAfter" not in b and "flags: .strict" in func(se, "private static func strictly(") and b.count("Self.strictly(at: cut - ") == 2 and "let cut = sg.start" in b, "… by strict timers counted from the stinger's start")
check("alone: gone" in b and "if alone.contains(t.id)" in func(se, "fileprivate func takeTitles(") and "weak var title" in b, "… once only, and holds no closed title")
check(se.count("union(stingerAlone[0]?.ids") == 1 and se.count("union(stingerAlone[1]?.ids") == 1, "… and it is not started again afterwards")
check("captions.appQuits()" in func(se, "    func shutdown("), "quit: the caption file gets the last sentence")
ca = src("Captions.swift"); check("finishFile(s)" in func(ca, "    func stop()") and "file.write(t" in func(ca, "private func finishFile("), "captions off: the file waits for the last sentence")
mm = src("MetalMixer.swift"); check("TitleInk.paintIfFree" in mm and "TitleInk.paint {" not in mm and "TitleInk.line" not in mm, "the render thread never waits for a title")
check("LabelPlace(view: view" in mm and "renderTiles(tiles, view: mv.id)" in se, "a MultiView never shows another one's label")
check("_ = Slates.noSignal" in se, "both slates are ready at launch")
for n in ("ClockPainter.swift", "TestSignal.swift", "MediaBuffers.swift"):
    check(not re.search(r"^\s*(ctx\.(fill|stroke)|CTLineDraw|\(\w+ as NSString\)\.draw)", src(n), re.M), f"{n}: paints under TitleInk")
td = src("TitleDeskEngine.swift"); b = func(td, "    func effective("); check("rowMissing(card, rows: src?.rows)" in b and "taken[o]?.card == card.id" in b and "map(Self.texts)" in b and "current: now" in b, "Title Desk: UPDATE of a card whose row is gone keeps the text on air")
b = func(td, "    private func finishTake("); check(b.index("rowMissing(") < b.index("keyIn("), "Title Desk: a row that goes while a TAKE waits is not keyed in empty")
b = func(se, "    private func seenIDs("); check("s.mes.enumerated()" in b and "s.master.overlays" in b and "withLayers(roots)" in b, "on air means ME 2, Master Overlays and layers too")
check("seen.union(e.allTakenDirectly())" in src("DataSources.swift") and "seenIDs().union(withLayers(airRoots))" in se and "case .input(let id)" in func(se, "    private func directIDs("), "… and what an output takes directly, but not Preview")
check(func(src("TitleDeskEngine.swift"), "    private func write(").count("dataSources.deskWrote(t.id)") == 1 and src("TitleDeskEngine.swift").count("into: t, e)\n            e.overlayIn") == 1, "a desk card tells the kept plates before its In")
check("keptTitles.contains(title) { apply(force: [title]) }" in src("DataSources.swift"), "a kept name does not come in again")
sys.exit(1 if bad else 0)
