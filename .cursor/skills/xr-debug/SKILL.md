---
name: xr-debug
description: >-
  Pull and interpret Loop Segments /xr Quest debug logs (xr_debug.json) when
  AR/VR playback, AV1 blit, HEVC after AV1, exit crashes, or SBS eye orientation
  misbehave. Use when the user reports headset /xr bugs or asks to read XR logs.
---

# `/xr` Quest debug pull

## When

Quest Browser `/xr` issues: blank HEVC after AV1, browser disappear on AR exit, Enter VR eye/SBS discomfort, frozen frames, wrong codec path.

## Pull live evidence

Phone + PC on same Wi‑Fi; Loop Segments LAN on `:8765`.

Both calls need the LAN login (`admin` / the password on the app's Export screen; GET since build 422, POST since 424). Don't print the password.

```powershell
curl.exe -s -u "admin:<password>" "http://<phone-ip>:8765/xr_debug.json" -o xr_debug_live.json
```

Or open `http://<phone-ip>:8765/xr_debug.json` in a browser. Optional file on phone: `pcld_ios_media/scripts/xr_debug.log`.

Clear ring (optional):

```powershell
curl.exe -s -u "admin:<password>" -X POST "http://<phone-ip>:8765/xr_debug.json" -H "Content-Type: application/json" -d "{\"action\":\"clear\"}"
```

An empty ring after a Quest session can mean the `/xr` debug POST was refused (401 without a login prompt): reload `/xr` so the browser logs in again.

## What to read

| Field / line | Meaning |
|--------------|---------|
| `enter-vr` / `exit-vr` | Session boundaries; `sawAv1` on exit |
| `codec` `av1:true/false` | Probe result (real `av01` box only) |
| `sawAv1Tex` | Session already used AV1 GPU blit → later clips use canvas |
| `loadIndex` | Clip change while presenting or not |
| `snapshot.mode` | `av1rt` / `canvasrt` / `native` / `gpu` / … |
| `snapshot.note` | Transport tex note (`post-AV1 canvas`, `AV1 full frame`, …) |
| `exit-vr settled` | Safe to touch materials again after teardown |
| `eye-layers` | Dome layer and visibility: VR and AR left 1 / right 2 (AR since build 444), SBS off and flat 0 |
| `canvas-tex-reset` | Canvas texture released after a size change: `from`, `to`, `presenting` |
| `xr-enabled-fixed` | `xr.enabled` was false in a live session and was repaired. `ticks` = frames into the session; `n` above 1 = something keeps clearing it |
| `playback-waiting` / `playback-stalled` / `playback-resumed` | The `<video>` ran out of data / got no network data for ~3 s / played again (`ms` = how long). Each carries `t`, `dur`, `ahead` (seconds buffered past the playhead), `readyState`, `networkState`, `name` |
| `playback-nudge` / `playback-nudge-ok` | Stall watchdog: no progress for 3 s → `how: pause-play`, 6 s → `how: seek` (same spot, fresh Range request); `-ok` = it moved again (`nudges`, `ms`) |
| `stall-advance` | Still stuck: 6 s within 8 s of the end, or 20 s anywhere, skipped to the next clip (never on the sparse `_working` file or a one-clip playlist) |
| `lists-ok` | `status_lists.json` refresh answered (build 477+): `loop` = loop segments with a size, `files`, `ms` |
| `lists-failed` / `lists-recovered` | Refresh got no answer (`reason`: `timeout 8 s`, `HTTP 401`, …; `from: media-error` = a load error found it). The page kept the last list and retried every 5 s. `-recovered` arrives once the phone answers: `failedMs`, `tries`. The `-failed` lines are usually lost, because the POST cannot reach the phone either |
| `media-error` | `<video>` load error: `code`, `msg`, `wantPlay`. With the phone unreachable the page stays in VR / AR and resumes the clip on recovery |

## Classify

| Symptom | Likely |
|---------|--------|
| HEVC blank in AR after AV1 | Missing canvas path / still on VideoTexture; check `sawAv1Tex` + `mode` |
| Browser dies on AR exit after AV1→HEVC | Exit must pause + avoid VideoTexture on flat; check `exit-vr begin` then silence |
| Enter VR background / both-eye discomfort | SBS / eye layers; expect `eye-layers` left 1, right 2 in VR |
| First VR after AR black, second fine | Expect `xr-enabled-fixed` at `ticks:1`. Still black with it = a new cause; `xr-probe` (build 407 to 416, git history) logged session, dome and blit state to compare sessions |
| Black preview or white dome on a plain clip after Chroma | `post-av1-canvas` size jump; expect `canvas-tex-reset` right after it |
| Wrong codec path | `codec av1:true` on an HEVC file → sniff false positive |
| Silence in the ring for minutes, then `lists-recovered` | Quest could not reach the phone for `failedMs` (Quest off the hotspot, phone busy). Before build 477 this looked like an `exit-vr` without a hand gesture, then nothing until a reload, and op_00 / op_01 listed without sizes |
| Clip freezes mid-play until Pause / Play | `playback-waiting` with `ahead: 0` then `playback-nudge-ok` = the buffer ran dry (Wi-Fi headroom vs. the clip's bitrate). `ahead` well above 0 while stuck = not the network: decoder or render path |

## Fix rules

- `/xr` lives in `ios/LoopSegments/Resources/`: `xr-player.html` (markup, CSS) and `xr-app.js` (page logic) are edited there. The engine, `xr-components.js` (A-Frame components) and the vendored `aframe.min.js` (A-Frame 1.6.0, do not edit it), is a generated copy since build 444: edit `quest_tools/xr/xr-components.js` (shared with 3d_playlist_local's PC XR page), then run `quest_tools/xr/Sync-QuestXrEngine.ps1` and commit the copy (`deploy.ps1` stops on a stale one). Prefer narrow patches. Swift only fills `{{XR_...}}` placeholders and serves `/xr-assets/*.js`.
- Check a change with `node --check` on the edited script before a build.
- A-Frame is locked at 1.6.0 (see `ios/README.md`, "A-Frame version"). An upgrade is not routine: it needs a full `/xr` headset retest, because `xr-enabled-fixed`, the eye layers and the canvas texture reset depend on how 1.6.0 behaves.
- Quest VR uses WebGL layers 1/2 (build 406+). Do not edit the XR cameras' layers.
- Do not set `visible` in `onBeforeRender`: three reads it before the hook, and a hidden mesh never runs the hook again.
- Do not dispose large RTs while `xr.isPresenting`.
- Ship IPA only if the user wants a build (`deploy.ps1 -NoWaitEnter`).
