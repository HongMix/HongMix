#!/bin/bash
# The time of day in finished recordings (mc_movie.c): ffprobe and Apple's reader see the same first timecode, at every rate, in .mov
# and .mp4; the pictures and the sound are the ones of the file without it; a kill, a full disk or damage at any point loses nothing.
set -u
cd "$(dirname "$0")/.."
P=${HOMEBREW_PREFIX:-/opt/homebrew}; B=$P/opt/ffmpeg-full/bin; [ -x "$B/ffmpeg" ] || B=$P/opt/ffmpeg/bin
W=$(mktemp -d "${TMPDIR:-/tmp}/hm-tc.XXXX"); trap 'rm -rf "$W"' EXIT
cc -std=gnu11 -O1 -g -fsanitize=address,undefined -ISources/Core tests/movie_index_test.c Sources/Core/mc_movie.c -o "$W/mi" || exit 1
cat > "$W/tc.swift" <<'SWIFT'
import AVFoundation
let a = AVURLAsset(url: URL(fileURLWithPath: CommandLine.arguments[1])), done = DispatchSemaphore(value: 0)
Task.detached {
    do {
        let v = try await a.loadTracks(withMediaType: .video)[0], all = try await a.loadTracks(withMediaType: .timecode)
        let linked = try await v.loadAssociatedTracks(ofType: .timecode)
        guard all.count == 1, linked.count == 1 else { print("tracks", all.count, "linked", linked.count); exit(1) }
        let r = try AVAssetReader(asset: a), o = AVAssetReaderTrackOutput(track: all[0], outputSettings: nil)
        r.add(o); r.startReading()
        var next = o.copyNextSampleBuffer()             // macOS 27 begins (and ends) with buffers that hold no sample, also for files AVAssetWriter made
        while let e = next, CMSampleBufferGetNumSamples(e) == 0, r.status == .reading { next = o.copyNextSampleBuffer() }
        guard let s = next, let b = CMSampleBufferGetDataBuffer(s), let f = CMSampleBufferGetFormatDescription(s) else { print("no sample", r.status.rawValue, r.error as Any); exit(1) }
        var n: UInt32 = 0
        CMBlockBufferCopyDataBytes(b, atOffset: 0, dataLength: 4, destination: &n)
        let len = try await all[0].load(.timeRange).duration.seconds, pic = try await v.load(.timeRange).end.seconds
        print(UInt32(bigEndian: n), CMTimeCodeFormatDescriptionGetFrameQuanta(f), CMTimeCodeFormatDescriptionGetTimeCodeFlags(f) & 1, abs(len - pic) < 0.05 ? "length ok" : "length \(len) picture \(pic)")
    } catch { print("error", error); exit(1) }
    done.signal()
}
done.wait()
SWIFT
swiftc -O -swift-version 5 -o "$W/tc" "$W/tc.swift" || exit 1
fail=0; say() { if [ "$1" = 1 ]; then echo "PASS $2"; else echo "FAIL $2"; fail=1; fi; }
yes() { if "$@"; then echo 1; else echo 0; fi; }
packets() { "$B/ffmpeg" -v error -i "$1" -map 0:v -map 0:a? -c copy -f framemd5 - </dev/null | grep -v '^#' | sed 's/, S=.*//' | md5; }      # content, time and size of every packet; not ffmpeg's own note at the last sound of a finished file (S=)
tag() { "$B/ffprobe" -v error -select_streams v -show_entries stream_tags=timecode -of csv=p=0 "$1" | tr -d ,; }
F=frag_keyframe+empty_moov+delay_moov+default_base_moof
#     rate        first frame  as text       quanta drop
while read -r rate frame text quanta drop; do
  for ext in mov mp4; do
    f="$W/a.$ext"; g="$W/b.$ext"
    "$B/ffmpeg" -v error -y -f lavfi -i "testsrc2=s=320x180:r=$rate" -f lavfi -i sine=r=48000 -t 3 -c:v libx264 -g 30 -bf 0 -pix_fmt yuv420p -c:a aac -movflags $F "$f" </dev/null
    cp "$f" "$g"; "$W/mi" one "$f" > /dev/null; TC=$frame/$rate "$W/mi" one "$g" > "$W/out" 2>&1 || cat "$W/out"
    got=$(tag "$g"); say "$(yes [ "$got" = "$text" ])" "$rate $ext: ffprobe $got (want $text)"
    say "$(yes [ -z "$(tag "$f")" ])" "$rate $ext: none when not asked for"
    ap=$("$W/tc" "$g"); say "$(yes [ "$ap" = "$frame $quanta $drop length ok" ])" "$rate $ext: Apple '$ap' (want $frame $quanta $drop)"
    say "$(yes [ "$(packets "$f")" = "$(packets "$g")" ])" "$rate $ext: same pictures and sound as without"
    say "$(yes [ -z "$("$B/ffmpeg" -v warning -i "$g" -f null - 2>&1 </dev/null)" ])" "$rate $ext: ffmpeg has nothing to say"
  done
done <<'EOF'
30000/1001 1078920 10:00:00;00 30 1
60000/1001 5178815 23:59:59;59 60 1
60000/1001 3600 00:01:00;04 60 1
24000/1001 86400 01:00:00:00 24 0
25/1 90001 01:00:00:01 25 0
50/1 0 00:00:00:00 50 0
60/1 216000 01:00:00:00 60 0
EOF
# numbers nobody can use: the index is made without a timecode, not left out
for bad in -1/30/1 5/0/1 5/30/0 5/100000/1; do
  "$B/ffmpeg" -v error -y -f lavfi -i testsrc2=s=320x180:r=30 -t 2 -c:v libx264 -movflags $F "$W/n.mov" </dev/null; cp "$W/n.mov" "$W/m.mov"
  "$W/mi" one "$W/n.mov" > /dev/null; TC=$bad "$W/mi" one "$W/m.mov" > "$W/out" 2>&1; say "$(yes cmp -s "$W/n.mov" "$W/m.mov")" "TC=$bad: exactly the file without a timecode"
done
# a kill or a full disk at any point of it
export TC=1078920/30000/1001; S="$W/s.mov"
"$B/ffmpeg" -v error -y -f lavfi -i testsrc2=s=320x180:r=30000/1001 -f lavfi -i sine=r=48000 -t 3 -c:v libx264 -g 30 -bf 0 -c:a aac -movflags $F "$S" </dev/null
was=$(packets "$S"); cp "$S" "$W/k.mov"; n=$("$W/mi" one "$W/k.mov" | sed -n 's/.*wrote=\([0-9]*\).*/\1/p')
for mode in cut full; do
  wrong=0
  for c in 0 1 8 $(seq 16 $((n / 24 + 1)) "$n") $((n - 17)) $((n - 16)) $((n - 1)) "$n"; do cp "$S" "$W/k.mov"; "$W/mi" $mode "$W/k.mov" "$c" > /dev/null 2>&1; [ "$(packets "$W/k.mov" 2>/dev/null)" = "$was" ] || wrong=$((wrong + 1)); done
  say "$(yes [ $wrong = 0 ])" "$mode at every point of $n bytes: all pictures and sound there (wrong: $wrong)"
done
"$W/mi" fuzz "$S" 500 7 "$W/z.mov" > "$W/out" 2>&1; r=$?; say "$(yes [ $r = 0 ])" "$(tail -c 300 "$W/out")"
[ $fail = 0 ] && echo PASS || echo FAIL
exit $fail
