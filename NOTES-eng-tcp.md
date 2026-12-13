# eng/tcp — TCP 8099 sign-in + scoped tokens (UI/strings handoff)

Engine side is done (ControlAPI.swift, APIRules.swift, tests/apirules). The UI session adds the controls below.

## Defaults keys
| Key | Type | Default | Meaning |
|---|---|---|---|
| `apiTCPRequirePassword` | Bool | false | TCP clients must send `AUTH <password or token>` first. Off = as before. |
| `apiTCPTokens` | [[String: String]] | none | `[{name, token, scope}]`, scope `"switch"` or `"full"`. Tokens < 16 chars are ignored; unknown scope = `switch`. |

Engine API for the UI (all in `APIAccess`, ControlAPI.swift):
- `APIAccess.tcpRequirePassword` / `tcpRequirePasswordKey`
- `APIAccess.tcpTokens` (get/set `[APIRules.TCPToken]`), `addTCPToken(name:scope:) -> TCPToken` (generates a 32-char random token and stores it), `removeTCPToken(_ token:)`
- `APIAccess.tcpAuthRequired` (option on AND a password or a token exists)
- After changing the option, the password or the tokens, call `tcpServer.applyAuthSettings()` (closes connections that did not sign in / whose token was removed; Companion reconnects). Without it, already-connected clients keep their rights until they reconnect.
- `tcpOpenWithPassword` (the top-bar warning) is now false when sign-in is required.

## Behaviour
- Option on + password or token set: first line must be `AUTH <secret>` → `AUTH OK`; wrong → `AUTH ER Wrong password` and close. Any other command first → `<CMD> ER Send AUTH <password> first` and close. No AUTH within 10 s → closed. This Mac (127.0.0.1) is NOT exempt.
- Lockout: 5 wrong AUTH in a minute from one device → that device gets `AUTH ER Too many wrong passwords, wait a minute` for a minute (even with the right secret).
- Password = full rights. Token = its scope. Scope `switch`: cut/transitions/stingers 1-4, preview, FTB, T-bar, overlays 1-4 (in/out/off/last), overlay all off, input/master/bus volume and mute, balance, rundown next/previous. Everything else (files, settings, outputs start/stop, streaming/recording, scripts, replay, HyperDeck/Videohub, test hooks, unknown functions) needs `full` → `FUNCTION ER Not allowed with this token`. Table: `APIRules.tcpSwitchFunctions` + `tcpRequiredScope`.
- Option off (default): no sign-in, full rights, as today. A client may still send `AUTH <token>` to narrow itself to the token's scope.
- Read commands (XML, XMLTEXT, TALLY, ACTS, SUBSCRIBE, VERSION, QUIT) work in both scopes after sign-in.
- Tokens are never logged; the UI should show a token once in full (copy button) and then masked (first 4 chars + "…").

## Settings › Network — place
Under the existing TCP 8099 block (below "apiTCPPasswordRule" / the TCP allow list), in this order:
1. Toggle — key `apiTCPRequirePassword`
2. Help text under it
3. "TCP tokens" list: name · scope (picker Switch/Full) · masked token · Copy · Delete; button "Add token"
4. A warning line when the toggle is on but no password and no token exists (sign-in then does nothing)

## Strings (append to the end of en.json; KO / US-EN)
| Korean | English |
|---|---|
| TCP에도 비밀번호 요구 | Require password on TCP too |
| 켜면 TCP 8099 클라이언트는 먼저 AUTH <비밀번호 또는 토큰>을 보내야 합니다. 이 Mac에서 접속해도 마찬가지입니다. Companion vMix 모듈은 AUTH를 보내지 않으니, 켜기 전에 Companion 쪽 설정을 확인하세요. | When on, TCP 8099 clients must first send AUTH <password or token>, also from this Mac. The Companion vMix module doesn't send AUTH, so check your Companion setup before turning this on. |
| 비밀번호나 토큰이 없어서 TCP 로그인이 적용되지 않습니다. | No password or token is set, so TCP sign-in isn't applied. |
| TCP 토큰 | TCP tokens |
| 토큰 추가 | Add token |
| 이름 | Name |
| 권한 | Scope |
| 전환만 | Switch only |
| 전체 | Full |
| 전환만: 컷·전환·스팅어·오버레이·볼륨·음소거·런다운 다음/이전. 파일, 설정, 출력 시작/정지는 안 됩니다. | Switch only: cut, transitions, stingers, overlays, volume, mute, rundown next/previous. No files, settings, or output start/stop. |
| 토큰 복사 | Copy token |
| 토큰 삭제 | Delete token |
| 이 토큰은 지금만 전체가 보입니다. 복사해 두세요. | This token is shown in full only now. Copy it. |
| 바꾼 내용은 TCP에 바로 적용됩니다. 로그인하지 않은 연결은 끊깁니다. | Changes apply to TCP at once. Connections that haven't signed in are closed. |

## Manual text (KO / EN)
KO: **TCP 로그인 (8099).** 설정 › 네트워크 › "TCP에도 비밀번호 요구"를 켜면, TCP 클라이언트는 첫 줄에 `AUTH <비밀번호>`를 보내야 합니다 (응답 `AUTH OK` / `AUTH ER`). 1분에 5번 틀리면 그 장치는 1분 기다립니다. 비밀번호 대신 토큰을 쓸 수 있습니다. "전환만" 토큰은 컷·전환·오버레이·볼륨·런다운 다음만 되고, 파일·설정·출력 시작/정지는 거절됩니다 (`FUNCTION ER Not allowed with this token`). 끄면 예전처럼 로그인 없이 됩니다.

EN: **TCP sign-in (8099).** Turn on Settings › Network › "Require password on TCP too" and TCP clients must send `AUTH <password>` as their first line (reply `AUTH OK` / `AUTH ER`). After 5 wrong tries in a minute, that device waits a minute. A token can be used instead of the password. A "Switch only" token can cut, run transitions and overlays, set volume and go to the next rundown item; files, settings and output start/stop are refused (`FUNCTION ER Not allowed with this token`). Off = as before, no sign-in.

## CHANGELOG line (for the owning session)
- TCP 8099: option "Require password on TCP too" (AUTH line, lockout, this Mac not exempt) and scoped TCP tokens (Switch only / Full). Off by default.
