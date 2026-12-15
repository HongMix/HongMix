// H Title Exporter for After Effects — free, part of HongMix (MIT).
// Exports the active composition as an H Title package (<name>.htitle) that HongMix imports without
// After Effects on the playout Mac:
//   • text layers you tick  → editable HongMix text fields (font, size, color, alignment, keyframes)
//   • plain image layers    → image layers with their keyframes
//   • everything else       → rendered once by AE as a PNG sequence with alpha ("graphics/"), drawn behind
//   • composition markers   → In / Hold / Out (name a marker IN or TAKE where the graphic should hold,
//                             and OUT where it starts to leave)
// Run: File › Scripts › Run Script File… (AE 2020 or later). Nothing in your project is changed for good:
// layers hidden for the render are switched back on, and the render queue item is removed.

(function hTitleExporter() {
    var comp = (typeof $.global.H_TITLE_EXPORT_AUTO === "object" && $.global.H_TITLE_EXPORT_AUTO && $.global.H_TITLE_EXPORT_AUTO.comp) || app.project.activeItem;
    // Automated runs (tests): $.global.H_TITLE_EXPORT_AUTO = { folder: "/path" } → no dialogs, defaults, result in
    // $.global.H_TITLE_EXPORT_RESULT. Designers never set this.
    var auto = (typeof $.global.H_TITLE_EXPORT_AUTO === "object" && $.global.H_TITLE_EXPORT_AUTO) ? $.global.H_TITLE_EXPORT_AUTO : null;
    function say(m) { if (auto) $.global.H_TITLE_EXPORT_RESULT = m; else alert(m); }
    if (!(comp && comp instanceof CompItem)) { say("Select a composition first (open it in the timeline)."); return; }
    var noWrite = "After Effects doesn't let scripts write files yet.\n\nTurn on: Settings › Scripting & Expressions › " +
                  "Allow Scripts to Write Files and Access Network, then run H Title Exporter again.";

    // ---------- tiny JSON writer (ExtendScript has no JSON) ----------
    function q(s) {
        s = String(s);
        var out = '"';
        for (var i = 0; i < s.length; i++) {
            var c = s.charAt(i), n = s.charCodeAt(i);
            if (c === '"' || c === "\\") out += "\\" + c;
            else if (c === "\n") out += "\\n";
            else if (c === "\r") out += "\\n";
            else if (c === "\t") out += "\\t";
            else if (n < 32) out += " ";
            else out += c;
        }
        return out + '"';
    }
    function js(v) {
        if (v === null || v === undefined) return "null";
        if (typeof v === "number") return isFinite(v) ? String(Math.round(v * 10000) / 10000) : "0";
        if (typeof v === "boolean") return v ? "true" : "false";
        if (typeof v === "string") return q(v);
        if (v instanceof Array) { var a = []; for (var i = 0; i < v.length; i++) a.push(js(v[i])); return "[" + a.join(",") + "]"; }
        var parts = [];
        for (var k in v) if (v.hasOwnProperty(k)) parts.push(q(k) + ":" + js(v[k]));
        return "{" + parts.join(",") + "}";
    }

    // ---------- helpers ----------
    var fps = comp.frameRate, warnings = [];
    function tr(layer, name) { return layer.property("ADBE Transform Group").property(name); }
    function dims(v, n) { var o = []; for (var i = 0; i < n; i++) o.push(v instanceof Array ? v[i] : v); return o; }
    // constant → [v…]; keyframes → [[t, v…], …]; expressions are baked one key per frame
    function prop(p, n) {
        if (!p) return null;
        var i, out = [];
        if (p.expressionEnabled && p.expression !== "") {
            for (var f = 0; f <= Math.ceil(comp.duration * fps); f++) {
                var t = f / fps;
                out.push([t].concat(dims(p.valueAtTime(t, false), n)));
            }
            return out;
        }
        if (p.numKeys < 2) return dims(p.numKeys === 1 ? p.keyValue(1) : p.value, n);
        for (i = 1; i <= p.numKeys; i++) out.push([p.keyTime(i)].concat(dims(p.keyValue(i), n)));
        return out;
    }
    function ease(p) {
        var e = [];
        if (!p || p.numKeys < 2) return e;
        for (var i = 1; i < p.numKeys; i++) e.push(p.keyOutInterpolationType(i) === KeyframeInterpolationType.LINEAR ? "linear" : "ease");
        return e;
    }
    // the real AE speed graph between keys, as Lottie bezier handles [outX, outY, inX, inY] (0…1 of time / value)
    function bez(p) {
        var b = [];
        if (!p || p.numKeys < 2 || (p.expressionEnabled && p.expression !== "")) return b;
        for (var i = 1; i < p.numKeys; i++) {
            var oT = p.keyOutInterpolationType(i), iT = p.keyInInterpolationType(i + 1);
            if (oT === KeyframeInterpolationType.HOLD) { b.push("hold"); continue; }
            var dt = p.keyTime(i + 1) - p.keyTime(i);
            var v0 = p.keyValue(i), v1 = p.keyValue(i + 1), dv = 0;
            if (v0 instanceof Array) { for (var k = 0; k < Math.min(v0.length, 2); k++) dv += (v1[k] - v0[k]) * (v1[k] - v0[k]); dv = Math.sqrt(dv); }
            else dv = Math.abs(v1 - v0);
            if (dt <= 0 || dv < 1e-6) { b.push([0.333, 0, 0.667, 1]); continue; }
            var oe = p.keyOutTemporalEase(i)[0], ie = p.keyInTemporalEase(i + 1)[0];
            var ox = oT === KeyframeInterpolationType.LINEAR ? 0 : oe.influence / 100;
            var ix = iT === KeyframeInterpolationType.LINEAR ? 0 : ie.influence / 100;
            var oy = oT === KeyframeInterpolationType.LINEAR ? 0 : oe.speed * ox * dt / dv;
            var iy = iT === KeyframeInterpolationType.LINEAR ? 0 : ie.speed * ix * dt / dv;
            if (oT === KeyframeInterpolationType.LINEAR) { ox = 0; oy = 0; }
            if (iT === KeyframeInterpolationType.LINEAR) { ix = 0; iy = 0; }
            b.push([ox, oy, 1 - ix, 1 - iy]);
        }
        return b;
    }
    // ---------- parenting: the layer's world transform (2D affine), parents included ----------
    function local(layer, t) {
        var a = tr(layer, "ADBE Anchor Point").valueAtTime(t, false), p = tr(layer, "ADBE Position").valueAtTime(t, false);
        var s = tr(layer, "ADBE Scale").valueAtTime(t, false), r = tr(layer, "ADBE Rotate Z").valueAtTime(t, false) * Math.PI / 180;
        var sx = s[0] / 100, sy = s[1] / 100, c = Math.cos(r), n = Math.sin(r);
        // T(p) · R(r) · S(s) · T(-a), as [a b c d tx ty] with x' = a x + c y + tx, y' = b x + d y + ty
        var m = [c * sx, n * sx, -n * sy, c * sy, 0, 0];
        m[4] = p[0] - (m[0] * a[0] + m[2] * a[1]); m[5] = p[1] - (m[1] * a[0] + m[3] * a[1]);
        return m;
    }
    function mul(A, B) { return [A[0] * B[0] + A[2] * B[1], A[1] * B[0] + A[3] * B[1], A[0] * B[2] + A[2] * B[3], A[1] * B[2] + A[3] * B[3],
                                 A[0] * B[4] + A[2] * B[5] + A[4], A[1] * B[4] + A[3] * B[5] + A[5]]; }
    function parentWorld(layer, t) { var m = [1, 0, 0, 1, 0, 0]; for (var q2 = layer.parent; q2; q2 = q2.parent) m = mul(local(q2, t), m); return m; }
    // a parented layer: its position / scale / rotation baked one key per frame in comp space
    function bakeParented(layer, o) {
        var pos = [], sc = [], rot = [], end = Math.ceil(comp.duration * fps);
        for (var f = 0; f <= end; f++) {
            var t = f / fps, W = parentWorld(layer, t);
            var p = tr(layer, "ADBE Position").valueAtTime(t, false), s = tr(layer, "ADBE Scale").valueAtTime(t, false);
            var r = tr(layer, "ADBE Rotate Z").valueAtTime(t, false);
            var psx = Math.sqrt(W[0] * W[0] + W[1] * W[1]), psy = Math.sqrt(W[2] * W[2] + W[3] * W[3]);
            pos.push([t, W[0] * p[0] + W[2] * p[1] + W[4], W[1] * p[0] + W[3] * p[1] + W[5]]);
            sc.push([t, s[0] * psx, s[1] * psy]);
            rot.push([t, r + Math.atan2(W[1], W[0]) * 180 / Math.PI]);
        }
        var lin = []; for (var k = 0; k < end; k++) lin.push("linear");
        o.position = pos; o.positionEase = lin; o.positionBez = [];
        o.scale = sc; o.scaleEase = lin; o.scaleBez = [];
        o.rotation = rot; o.rotationEase = lin; o.rotationBez = [];
        return o;
    }
    // text effects HongMix draws itself (the text stays editable): Drop Shadow → shadow, Glow → glow
    function textStyle(layer) {
        var fx = layer.property("ADBE Effect Parade"), m = layer.property("ADBE Mask Parade"), st = { ok: true };
        if ((m && m.numProperties > 0) || layer.trackMatteType !== TrackMatteType.NO_TRACK_MATTE) { st.ok = false; return st; }
        for (var i = 1; fx && i <= fx.numProperties; i++) {
            var e = fx.property(i);
            if (!e.enabled) continue;
            if (e.matchName === "ADBE Drop Shadow") {
                st.shadow = { color: e.property(1).value, opacity: e.property(2).value / 255, direction: e.property(3).value,
                              distance: e.property(4).value, softness: e.property(5).value };
            } else if (e.matchName === "ADBE Glo2") {
                var radius = 10, intensity = 1;
                try { radius = e.property("ADBE Glo2-0004").value; intensity = e.property("ADBE Glo2-0005").value; } catch (eg) {}
                st.glow = { radius: radius, intensity: intensity };
            } else { st.ok = false; }
        }
        return st;
    }
    function transform(layer, o) {
        var pos = tr(layer, "ADBE Position"), sc = tr(layer, "ADBE Scale"), rot = tr(layer, "ADBE Rotate Z"), op = tr(layer, "ADBE Opacity");
        o.anchor = prop(tr(layer, "ADBE Anchor Point"), 2);
        o.position = prop(pos, 2); o.positionEase = ease(pos); o.positionBez = bez(pos);
        o.scale = prop(sc, 2); o.scaleEase = ease(sc); o.scaleBez = bez(sc);
        o.rotation = prop(rot, 1); o.rotationEase = ease(rot); o.rotationBez = bez(rot);
        o.opacity = prop(op, 1); o.opacityEase = ease(op); o.opacityBez = bez(op);
        o.inPoint = Math.max(0, layer.inPoint); o.outPoint = Math.min(comp.duration, layer.outPoint);
        if (layer.parent) bakeParented(layer, o);   // the parent's motion baked in (one key per frame)
        if (layer.threeDLayer) warnings.push("Layer '" + layer.name + "' is 3D: exported flat (2D).");
        return o;
    }
    function hasEffects(layer) {
        var fx = layer.property("ADBE Effect Parade"), m = layer.property("ADBE Mask Parade");
        return (fx && fx.numProperties > 0) || (m && m.numProperties > 0) || layer.trackMatteType !== TrackMatteType.NO_TRACK_MATTE;
    }
    function isPlainImage(layer) {
        if (!(layer instanceof AVLayer) || !layer.source || !(layer.source instanceof FootageItem)) return false;
        var s = layer.source.mainSource;
        if (!(s instanceof FileSource) || !s.isStill || !s.file) return false;
        return /\.(png|jpe?g)$/i.test(s.file.name) && !hasEffects(layer) && layer.blendingMode === BlendingMode.NORMAL;
    }

    // ---------- dialog ----------
    var texts = [], i;
    for (i = comp.numLayers; i >= 1; i--) { var L = comp.layer(i); if (L instanceof TextLayer && L.enabled) texts.push(L); }
    var w = new Window("dialog", "H Title Exporter — " + comp.name);
    w.alignChildren = "fill";
    w.add("statictext", undefined, "Ticked text layers become editable in HongMix (name, role …):");
    var boxes = [], g = w.add("panel", undefined, "Editable text");
    g.alignChildren = "left";
    for (i = 0; i < texts.length; i++) {
        var cb = g.add("checkbox", undefined, texts[i].name + "  —  \"" + String(texts[i].property("Source Text").value.text).substr(0, 30) + "\"");
        cb.value = textStyle(texts[i]).ok;
        boxes.push(cb);
    }
    if (texts.length === 0) g.add("statictext", undefined, "(no text layers — text can still be added in HongMix)");
    var imgCb = w.add("checkbox", undefined, "Keep plain PNG/JPG image layers as separate layers");
    imgCb.value = true;
    var marks = [];
    var mp = comp.markerProperty;
    for (i = 1; i <= mp.numKeys; i++) marks.push(mp.keyValue(i).comment + " @ " + mp.keyTime(i).toFixed(2) + "s");
    w.add("statictext", undefined, "Markers: " + (marks.length ? marks.join(", ") : "none (add IN and OUT markers for hold and Out)"));
    var bt = w.add("group"); bt.alignment = "right";
    bt.add("button", undefined, "Cancel", { name: "cancel" });
    bt.add("button", undefined, "Export…", { name: "ok" });
    if (!auto && w.show() !== 1) return;

    var parent = auto ? new Folder(auto.folder) : Folder.selectDialog("Where should " + comp.name + ".htitle go?");
    if (!parent) return;
    var safe = comp.name.replace(/[\/\\:*?"<>|]/g, "_");
    var pkg = new Folder(parent.fsName + "/" + safe + ".htitle");
    // can we write here? (AE's "Allow Scripts to Write Files" off, or a read-only folder)
    var probe = new File(parent.fsName + "/.htitle-write-test");
    if (!probe.open("w")) { say(noWrite); return; }
    probe.close(); probe.remove();
    if (pkg.exists && !auto && !confirm(pkg.fsName + " exists. Replace its title.json and render?")) return;
    pkg.create();
    new Folder(pkg.fsName + "/files").create();

    // ---------- markers ----------
    var mIn = 0, mOut = 0;
    for (i = 1; i <= mp.numKeys; i++) {
        var c = String(mp.keyValue(i).comment).toLowerCase();
        if (/^(in|take|hold)/.test(c) && !mIn) mIn = mp.keyTime(i);
        else if (/^out/.test(c) && !mOut) mOut = mp.keyTime(i);
    }
    if (!mIn && !mOut && mp.numKeys >= 2) { mIn = mp.keyTime(1); mOut = mp.keyTime(2); }

    // ---------- layers (file order: back → front) ----------
    var layers = [], hidden = [];
    for (i = comp.numLayers; i >= 1; i--) {
        var layer = comp.layer(i);
        if (!layer.enabled) continue;
        var idx = -1;
        for (var k = 0; k < texts.length; k++) if (texts[k] === layer) idx = k;
        if (idx >= 0 && boxes[idx].value) {
            var d = layer.property("Source Text").value;
            var o = { name: layer.name, type: "text", text: d.text, font: d.font, family: d.fontFamily, style: d.fontStyle,
                      size: d.fontSize, color: d.applyFill ? d.fillColor : [1, 1, 1], tracking: d.tracking,
                      leading: d.autoLeading ? d.fontSize * 1.2 : d.leading,
                      justify: d.justification === ParagraphJustification.RIGHT_JUSTIFY ? "right"
                             : d.justification === ParagraphJustification.CENTER_JUSTIFY ? "center" : "left" };
            if (d.applyStroke) { o.strokeColor = d.strokeColor; o.strokeWidth = d.strokeWidth; }
            var sty = textStyle(layer);
            if (sty.shadow) o.shadow = sty.shadow;
            if (sty.glow) o.glow = sty.glow;
            if (!sty.ok) warnings.push("Text '" + layer.name + "' has effects HongMix can't draw: it is editable, but those effects are left out.");
            if (d.boxText) { try { o.box = [d.boxTextPos[0], d.boxTextPos[1], d.boxTextSize[0], d.boxTextSize[1]]; } catch (e) {} }
            if (layer.property("Source Text").numKeys > 1) warnings.push("Text of '" + layer.name + "' changes over time: only its first value is used.");
            layers.push(transform(layer, o));
            hidden.push(layer);
        } else if (imgCb.value && isPlainImage(layer)) {
            var f = layer.source.mainSource.file, dest = "files/" + f.name;
            f.copy(pkg.fsName + "/" + dest);
            layers.push(transform(layer, { name: layer.name, type: "image", file: dest }));
            hidden.push(layer);
        }
    }

    // ---------- render the rest with alpha ----------
    var bg = null;
    var rest = 0;
    for (i = 1; i <= comp.numLayers; i++) if (comp.layer(i).enabled && comp.layer(i).hasVideo) rest++;
    rest -= hidden.length;
    if (rest > 0) {
        var was = [];
        app.beginUndoGroup("H Title Exporter");
        for (i = 0; i < hidden.length; i++) { was.push(hidden[i].enabled); hidden[i].enabled = false; }
        var seq = new Folder(pkg.fsName + "/graphics");
        if (seq.exists) { var old = seq.getFiles(); for (i = 0; i < old.length; i++) old[i].remove(); } else seq.create();
        // frame by frame with alpha (AE 2022+: saveFrameToPng keeps transparency and doesn't depend on output
        // module template names, which are localized and changed in newer AE)
        var n = Math.max(1, Math.round(comp.duration * fps));
        function pad(k) { var t = String(k); while (t.length < 5) t = "0" + t; return t; }
        if (typeof comp.saveFrameToPng === "function") {
            try {
                for (var fi = 0; fi < n; fi++) comp.saveFrameToPng(fi / fps, new File(seq.fsName + "/frame_" + pad(fi) + ".png"));
                // the writes finish in the background: wait for the last frame (max 2 min)
                var last = new File(seq.fsName + "/frame_" + pad(n - 1) + ".png");
                for (var wt = 0; wt < 1200 && !last.exists; wt++) $.sleep(100);
                $.sleep(300);
                if (last.exists) bg = "graphics"; else warnings.push("Frames were not all written in time: check the graphics folder.");
            } catch (eS) { warnings.push("Frame export failed: " + eS.toString()); }
        }
        if (!bg) {
            var item = app.project.renderQueue.items.add(comp);
            try {
                var om = item.outputModule(1);
                try { om.applyTemplate("PNG Sequence"); } catch (e1) {}
                try { om.setSettings({ "Video Output": { "Format": "PNG Sequence", "Channels": "RGB + Alpha" } }); } catch (e2) {
                    warnings.push("Could not set RGB + Alpha on the output module: check that the render has transparency.");
                }
                om.file = new File(seq.fsName + "/frame_[#####].png");
                app.project.renderQueue.render();
                bg = "graphics";
            } catch (e) {
                warnings.push("Render failed: " + e.toString());
            }
            try { item.remove(); } catch (e3) {}
        }
        for (i = 0; i < hidden.length; i++) hidden[i].enabled = was[i];
        app.endUndoGroup();
    }

    var title = { format: "htitle", version: 1, name: comp.name, width: comp.width, height: comp.height, fps: fps,
                  duration: comp.duration, markers: { "in": mIn, "out": mOut }, layers: layers, warnings: warnings,
                  exporter: "H Title Exporter 1.0", ae: app.version };
    if (bg) title.background = { file: bg };
    var out = new File(pkg.fsName + "/title.json");
    out.encoding = "UTF-8";
    out.open("w"); out.write(js(title)); out.close();
    say("Done: " + pkg.fsName + "\n\nDrop this .htitle folder on HongMix (title gallery, editor or H Title Desk)." +
          (warnings.length ? "\n\nNotes:\n• " + warnings.join("\n• ") : ""));
})();
