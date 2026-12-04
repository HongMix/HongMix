# HongMix 2.6.4 (build 221)

HongMix 2.6.4 was contributed by [@otiumvisuals](https://github.com/otiumvisuals) in four pull requests — thank you!

## New options (off by default)

- **Audio Unit plugins (experimental):** macOS AU effects on inputs, buses and Master. Plugins run in a separate process; a slow, stopped or crashed plugin is skipped and the channel continues with dry sound.
- **Lighten unseen inputs:** unseen web pages run at 5 fps and AI background removal processes one frame in six.

## Faster

- The main window is no longer re-laid out 60 times per second.
- NDI output with no receiver skips video and audio work, and stopped Video Cue/Talent timers do not redraw.

## Fixed

- A control-API request ending in a bare `?` could crash HongMix; anyone with network API access could trigger it.
- Invalid clock countdown and huge scoreboard values could crash the app; scoreboard clocks could pause during menu or fader tracking.
- Advanced chroma key was applied twice in Input Settings preview, and a waiting key change could hide layers/background removal in Preview.
- An NDI receiver could get old audio when connecting; `CloseWindow` did not accept ids such as `videocue`.

## Verification

Build 221 passed 24 tests, 12 launch checks, eight bare-`?` request variants, Audio Unit crash/freeze recovery and two five-minute stability runs with zero Program drops or crashes. Nothing new is installed by HongMix; optional AU effects must already be installed on the Mac.
