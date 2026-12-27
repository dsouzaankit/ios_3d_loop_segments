# Loop Segments (iOS)

**Cellular → pCloud WebDAV → segment export → LAN (or USB) → PC DLNA.** See [../WORKFLOW.md](../WORKFLOW.md).

**Quick notes:** LAN below Mbps cutoff → preload/full file only; at/above → `op_*.mp4` when codec allows. **`_working.mp4`** full-timeline play is reliable at seek **0:00** (seek &gt; 0 → see below). AV1 not supported — prefer H.265. **Keep Alive** defaults **on** (build **272+**) — see **Background / lock screen**. Companion **multi-select** → phone **pending FIFO** (build **273+**). **App tabs (285+):** **Browse** · **Queued** (pending FIFO) · **Paused** (checkpoints). Optional: Settings → Display & Brightness → Auto-Lock → Never.

**IPA / install (no Mac):** from repo root run **`.\deploy.ps1`** (triggers [ios-build](https://github.com/dsouzaankit/ios_3d_loop_segments/actions/workflows/ios-build.yml), downloads the IPA, then runs **`.\copy-to-icloud.ps1`**). No arm64 Mac at GitHub within 30 s: an **Intel Mac builds it too** and the first to succeed is used ([details](BUILD-WITHOUT-MAC.md#intel-fallback)). Paste-only: **`.\copy-to-icloud.ps1`**. Newest already-built IPA again, with no GitHub build: **`.\reinstall-latest.ps1`** (`deploy.ps1 -UseLatest -ForceUsbInstall`: installs it when its build is the same as or newer than the phone's). New build number with no app changes (e.g. to test the USB install): **`.\bump-build.ps1`** (bumps, commits, pushes, then runs `deploy.ps1`; if a built IPA is newer than the USB phone's build, it installs that one with `-UseLatest` instead; `-DryRun` to preview, `-ForceBump` to always build). AltServer tray prep is **skipped by default** (`-EnsureAltStorePrep` for AltStore). After it triggers the build, if the iPhone is on **USB**, it connects **LocalDevVPN** if it is not (Loop Segments stays open during the build; the USB install relaunches it for the handover; with `-SkipUsbInstall` the phone is left alone): it launches LocalDevVPN over USB, whose **Auto-connect on launch** setting (switch it on once) connects it, then goes back to the Home Screen (`windows\usb\Prepare-PhoneForSideStoreViaUsb.ps1`; `-SkipPhonePrep` turns it off). It skips LocalDevVPN when the **PC-signed USB install** is ready (below). No router is touched. **PC-signed USB install (tried first):** once set up on this PC (`windows\setup\Set-LoopSegmentsSigning.ps1`: zsign, SideStore's exported certificate in `..\env_setup\zsign\`, its password), the PC signs the IPA and installs it over USB in about 5 s: no tap, no Wi‑Fi moves, no LocalDevVPN ([windows/README.md → PC-signed USB install](../windows/README.md#pc-signed-usb-install-zsign-no-install-tap)). Not set up or failed: the SideStore install below. **USB install via SideStore (build 428+ on the phone):** after the download, with the iPhone on USB, `deploy.ps1` first moves the **phone and this PC off the phone LAN** (the `phoneLanHost` /24 from the config): if the phone is on it, it bounces that AP so the phone hops to another saved Wi‑Fi, and the PC joins the phone's new network, because SideStore needs www over Wi‑Fi to sign and the phone LAN Wi‑Fi has no gateway (LAN only; the app prefers 5G for internet). This is the opposite of the web companion, which needs both **on** the phone LAN; nothing moves them back after the install: the phone usually rejoins the phone LAN by itself once that AP's Wi‑Fi is back (iOS auto-join prefers it, typically when the phone wakes), and the companion's start-up network check moves the PC, and the phone if still needed. Pin the network with `ipaInstallWifiProfile` (empty = each saved profile off that subnet, those in range first: Windows' in-range list is often stale). It then serves the IPA once on that network (`http://<PC IP>:8766/<random>/LoopSegments.ipa`, plain TCP listener, no admin) and launches Loop Segments over USB with `-openURL sidestore://install?url=…`. The app opens that link and quits, SideStore shows **Install**: **tap it** (the only manual step). The script waits until the phone reports the new build, then switches **LocalDevVPN back off if this deploy switched it on** (left on if the install is not confirmed). `windows\usb\Install-LoopSegmentsIpaViaUsb.ps1`; Each try first quits SideStore and restarts LocalDevVPN (tunnel and app, about 12 s), so SideStore starts fresh with a new tunnel. Only the handover launches Loop Segments, so with a Face ID lock on it you confirm once per try. A failed install is retried once, then (unless `-NoPhoneRestart`) the phone is restarted over USB — the best fix for SideStore errors other than an offline LocalDevVPN — and after you unlock it, tried a last time. `-SkipUsbInstall` turns it off. The iCloud copy is still made as a fallback. Prefer **SideStore nightly** (LocalDevVPN on) or **AltStore**; details: [BUILD-WITHOUT-MAC.md](BUILD-WITHOUT-MAC.md). **SideStore update hang:** if **My Apps → +** spins forever over an existing install, **force-quit Loop Segments** first (swipe away from App Switcher), then retry **+**. If it still hangs, **delete** the app and install again (wipes on-device app data). **`NSURLErrorDomain -1001`** on install: **restart the iPhone**, reconnect LocalDevVPN, retry **+** (see [BUILD-WITHOUT-MAC.md](BUILD-WITHOUT-MAC.md)). Companion/USB/setup skip AltServer unless **`-EnsureAltServer`**. PC notes: [../windows/README.md](../windows/README.md).

**PC tools:** [../windows/README.md](../windows/README.md) — companion, USB launch/Home, rclone, LAN probe. Companion requests exports through the pCloud inbox (below) while the phone uses **cellular** to pCloud. Re-running companion USB-launches with DVT **`--no-kill-existing`** (skips if already foreground) so a lock-screen Keep Alive export is only brought forward — a **new** pCloud Download still soft-pauses the live run (`startFirst`).

<a id="pcloud-webdav-404"></a>**pCloud WebDAV 404 (account/service):** Phone Sign-in and vanilla/export **need** pCloud WebDAV. If **authenticated** PROPFIND/GET returns **HTTP 404** even on a folder that listed yesterday (e.g. `/p_cld_media/`), while **unauthenticated** still gets **401**, the host is up and this is usually a **pCloud WebDAV outage** — same 404 in a browser GET on `webdav.pcloud.com`, Cyberduck, VLC. Not Depth-0, VPN, 2FA, or spaces in filenames. Confirm on the PC first; wait for pCloud (paid WebDAV, US host, login-confirm email). Builds **305–306** still open **Browse** when the REST API accepts the password, but **new downloads/exports stay blocked** until WebDAV lists again. LAN of already-exported files still works. Europe API **1022 Please provide 'code'** is the **wrong datacenter**, not 2FA (306 retries US).

**App icon:** [LoopSegments/Assets.xcassets/AppIcon.appiconset](LoopSegments/Assets.xcassets/AppIcon.appiconset) (1024×1024 dual-segment loop + play). Wired via `ASSETCATALOG_COMPILER_APPICON_NAME` + `CFBundleIconName` in [project.yml](project.yml) / [Info.plist](LoopSegments/Resources/Info.plist). CI fails the IPA if `Assets.car` / `CFBundleIconName` is missing. After install, delete the old app first if the home screen / App Library **Hidden** tile stays blank (iOS caches the previous blank icon).

Build **1.0.6+** uses **AVFoundation** stream copy to `op_00.mp4` / `op_01.mp4` (no embedded ffmpeg). Required on **iOS 26.x** (ffmpeg-kit crashes at launch).

**Build 510 (1.3.1):** Direct-link (CDN) exports, **Export from URL** included, run without a pCloud sign-in, so also while pCloud WebDAV is down and the app is signed out. An export whose link does not work stays queued until you sign in. Companion 1.7.77 sends such requests straight to the phone.

**Build 509 (1.3.1):** A clip that is both paused and queued again (a direct-link export interrupted by a new request) shows only under **Queued**, in the app and on the LAN page; removing it from the queue puts it back on **Paused** with its checkpoint. **Move to queued** / **Queue selected** no longer queue such a clip twice. Quest /xr: **voice**, in 2D (while the page is the one in use) and in VR / AR: say `torch` (this iPhone's torch), `screen on` or `screen off` (the PC's screen as a lamp). Tap **Allow voice** on the 2D page once. The PC carries it out, so it needs a running session (PC companion) with the headset on adb. The 2D page shows the result as text; in VR / AR the ring flashes white, then green (done) or red (not done). Details: [quest_tools, Room light](https://github.com/dsouzaankit/quest_tools#room-light).

**Build 508 (1.3.1):** Exports from the middle of a large video (log: `Passthrough reader: hybrid`) keep their data reader until the minute is written; before, it was closed too early. Archive names keep their `_3D_<nK>` tag when an export is stopped. On iPad the app turns to all four orientations. Also 96 compiler warnings fixed.

**Build 507 (1.3.1):** The LAN pages refresh by themselves: export source, Queued exports, last request and progress update about every 15 s, also during an export. A new **pCloud inbox:** line shows when the phone is still looking for a companion request, or why it could not read one.

**Build 506 (1.3.1):** Opening a paused **Export from URL** row no longer hangs. The app tries the link first, then checks the same file name in the pCloud folders the phone knows, and otherwise says to send the file again. Before, it looked for a piece of the link as if it were a folder. While a paused row opens, the page shows which folders are being checked.

**Build 505 (1.3.1):** Browse search shows matching paused exports at the top at once, without waiting for pCloud. This includes direct-link (CDN) exports from the PC companion and **Export from URL** ones, which search could not find before. Search results also show the paused / resume time, and starting an export puts its folder first in the search folder cache.

**Build 504 (1.3.1):** No app changes: a new build number to test the deploy and the USB install.

**Build 503 (1.3.1):** Export → **Storage** has a free-space target (**Keep free**, 1 GB or more, default **5 GB**) and **Clear oldest exports automatically** (default on). Free space is checked at start, at resume and every 5 seconds while an export runs. Below the target, the oldest archived or partly downloaded exports are deleted until enough is free, and each one is listed in `export_latest.txt`. With clearing off, or when old exports would not free enough, the export pauses at its checkpoint, the queue waits, and a pop-up (plus a notification on a locked phone, if allowed) says how to avoid it. Replaces the 384 MB margin and the build 502 pop-up.

**Build 501 (1.3.1):** Storage checks match what an export will download. Full downloads (`_vanilla_download.*`) and LAN preloads need room for every byte still missing plus 384 MB, and a resume does not count what is already on disk. 60s-segment exports still need up to 700 MB plus 384 MB. While running, an export stops before free storage drops below 128 MB, shows the storage message and keeps its checkpoint and partial file; it no longer skips minutes, tries HLS or drops a direct link when storage is full. The pCloud HLS route has no check.

**Build 500 (1.3.1):** Paused direct-link exports are no longer marked unavailable (amber “Redo search and re-export”) because of a pCloud folder miss, and rows already marked that way are repaired when the **Paused** tab opens, as long as their link is still stored. These rows now keep the file's real pCloud folder instead of the link's URL path. **Browse:** after signing in it opens the first bookmark, or without bookmarks a recent folder, and that had no **↑ Up**; now it does. Up and the bookmarks also stay usable while a folder is loading. If a folder (or the top `/`) can't be listed, Browse shows its subfolders known from bookmarks, recent folders and earlier exports.

**Build 499 (1.3.1):** A direct-link export opened from the **Paused** tab resumes through its link without listing the pCloud folder, so it works while WebDAV is down. When a link stops working, the pCloud path export starts at the link export's checkpoint instead of 0:00.

**pCloud inbox (build 498, companion 1.7.66):** the PC companion leaves export requests as small files in pCloud (`…/ios_3d_loop_segments/phone_inbox/`). The app reads them over WebDAV at each foreground, and on `POST /inbox_nudge.json` (`{ files, folderPath }`) while its LAN server is up; it queues the items, then deletes the file. A new request goes to the front and preempts the running export. When an item starts, its direct link is used if it has not expired, was signed for the phone's current internet IP (pCloud `getip`) and pCloud still serves it; otherwise, or if the link export fails part-way, the pCloud path is exported from the link export's checkpoint (0:00 if it had none; the media already fetched through the link is not reused). Opening a link export on the **Paused** tab uses the link too, without a WebDAV folder listing, so it can resume while WebDAV is down. A preempted link export is queued again right behind the new request; while it waits it is listed only on **Queued**, not on **Paused** too (app and LAN page), and **Move to queued** / **Queue selected** / **Clear paused** leave it alone. Removing it from Queued puts it back on Paused with its checkpoint. `status.json` → `pcloudInbox` has the state: `outage` means WebDAV timed out, refused or answered 5xx (rechecked every 2 min while the app may run), `login` means sign in again. The Queued tab shows both. Inbox items share the **Queued** tab with all other queued exports; nothing marks where they came from. The first file of a new request starts right away, so a single-file Download may never appear there. The app does not list requests still waiting in pCloud and has no manual check button: to force a check, switch away from the app and back, at least 15 s after the last one. Links are kept in the app's own settings, not in the LAN-served queue file.

**Build 497 (1.3.1):** **Export from URL** (the PC companion's pCloud direct link on the iPhone hotspot) now tries 60 s segments first. A 1-byte Range check on the link (response cancelled after the headers) decides: HTTP **206** → the same header/index prefetch, sparse probe, `_working.mp4` and `loop/op_00|01.mp4` path as a WebDAV export; no byte ranges, a failed header/index prefetch, or a failed sparse probe (e.g. AV1, which cannot pass through to MP4) → the full vanilla download as before. WMV / MKV / WebM / TS still download whole. No pCloud HLS fallback for links (no fileid). Runtime log: `External HTTP(S) supports byte ranges — trying sparse 60 s segments …` or `External HTTP(S) without byte ranges — vanilla download only`; the trigger ack now reads `from URL (60 s segments if the link allows byte ranges, else vanilla → segments)`. A re-sent link is a new signed URL, so it does not resume a paused sparse `_working.mp4` from an earlier link.

**Build 496 (1.3.1):** `POST /wan_throughput.json` takes an optional direct link: `{ "url": "https://…", "displayName", "contentLength", "label" }`. The WAN speed test then times its ~30 s of Range GETs on that link with no WebDAV listing or login, so it works while pCloud WebDAV is down. The PC companion sends one at startup on the iPhone hotspot (a fresh `getfilelink` for a random ≥ **375 MB** video under `wanSeedFolder`, size-checked on the content server). The LAN page shows the folder as `direct link: <seed>`; runtime log `WAN probe: direct link from the PC companion — <name> (<host>, no WebDAV)`. Without `url` the test is unchanged.

**Build 495 (1.3.1):** An export's start-of-run file check (`Verifying file access (HEAD)…`) gives up after **60 s** when pCloud WebDAV does not answer: the log says `Export not started — pCloud WebDAV is not responding (no answer to the file check in 60 s); checkpoint and pcld_ios_media media kept` and the export shows as paused. Before, the export network session could wait up to an hour per try, silently, and every later start (including **Export from URL**) queued behind it. Pause / Stop and a new request's handoff now also end that check at once (`Export paused during the file check — …`). A request that is rejected because WebDAV is not responding no longer resumes the export it paused (that export would hit the same outage); it stays paused at its checkpoint. Build 494's resume still applies when the new request's file is not found.

**Build 494 (1.3.1):** A companion / LAN export request that cannot start (pCloud WebDAV not responding, or the file not found) no longer leaves the export it paused stopped: that export resumes from its checkpoint (runtime log `Export handoff: resuming … — new request not started (…)`). A request kept in **Queued exports** for a WebDAV outage then waits until the resumed export finishes or is paused, as queued exports always do. Paused exports also go into the WAN speed test's pool of recent downloads (≥ **375 MB**, pCloud files), not only finished ones.

**Build 493 (1.3.1):** WAN speed test falls back to the in-app search cache (`pcld_ios_media/logs/search_cache.json`) too. When the folder listing fails or has no answer after **8 s**, it tries the recent-downloads pool first, then the search cache's videos of at least **375 MB**, each list shuffled. The search cache comes from folder listings, not downloads, so a file can be gone: one that answers HTTP 404 / 410 is dropped from both lists and the next one is tried. The page shows the folder as *recent downloads* or *search cache*; the runtime log says `WAN probe: no listing after 8 s, using N recent download(s) and M search-cache video(s)`.

**Build 492 (1.3.1):** Quest /xr: the gun shape also switches the headset's Wi-Fi off. New inverted gun (hand rolled over, index side down, any thumb) held 2 s leaves VR / AR and closes our tabs; proximity sensor and Wi-Fi unchanged. Volume poses: the other fingers wrapped, thumb folded over them.

**Build 491 (1.3.1):** Quest /xr: volume poses (two fingers down, Spider-Man up) now need the other fingers wrapped tight and the thumb folded, so relaxed hands no longer show the cyan volume ring. The inverted gun (thumb down) leaves VR / AR and closes our pages only.

**Build 490 (1.3.1):** Quest /xr: volume up = Spider-Man pose (index and little finger out, middle and ring curled, thumb folded); volume down stays two fingers out (index, middle).

**Build 489 (1.3.1):** A single PC companion click that hits a pCloud WebDAV outage (*pCloud WebDAV is not responding*) now joins the front of the **Queued exports** list and starts by itself once pCloud answers, tried again every **2 min** like a queued batch video (before, it was dropped and had to be clicked again; clicking the same file again while it waits does not queue it twice). Remove it from Queued exports to stop the retries. The LAN pages (`/` and `/browse`) show the phone's answer to the last export request above Queued exports, in red when it did not start (for example *Last export request … at 13:28: NOT started (pCloud WebDAV is not responding …)*); **Refresh status** updates it. `export_trigger.ack.json` now also carries `displayName`.

**Build 488 (1.3.1):** Quest /xr: volume up = three fingers out (index, middle, ring), volume down = two fingers out (index, middle).

**Build 487 (1.3.1):** Exports fill the WAN speed test's pool of recent downloads too: when an export finishes without an error, its video goes into the pool if it is at least **375 MB** and on pCloud (not *Export from URL*). Exports started from the PC companion now fill it in normal use, so the speed test can skip a stalled folder listing without first having succeeded through one.

**Build 486 (1.3.1):** WAN speed test remembers the last **10** videos it downloaded successfully (per account, newest first) and uses them when the folder listing fails or has no answer after **8 s**: it downloads one of them at random, and drops one that is gone (HTTP 404 / 410) for the next. pCloud's WebDAV host can sit on a listing for a minute while it still serves file reads. The page then shows the folder as *recent downloads*; the runtime log says `WAN probe: no listing after 8 s, using N recent download(s)`. The list fills from successful tests, so the first test after installing still needs a listing. Replaces build 485's pCloud API listing fallback, which needed an API token this account does not get.

**Build 485 (1.3.1):** WAN speed test lists its folder through pCloud's JSON API when WebDAV is slow. pCloud's WebDAV host could sit on a folder listing for a minute (every try timed out: *The request timed out. (while listing bookmark 1/1)*) while `api.pcloud.com` answered in about 1 s. Now, when the WebDAV listing has no answer after **8 s**, a `listfolder` call on the API starts beside it and the first answer wins; the download still goes over WebDAV. The runtime log shows `WAN probe: listed via pCloud API (N videos)`.

**Build 484 (1.3.1):** Quest /xr: the gun shape no longer puts the headset to sleep. It leaves VR / AR, closes our tabs and turns the proximity sensor on, so the headset sleeps when taken off; the sensor goes off again when the headset wakes. The PC companion does the work (restart it to get the change); only the Gestures help differs on the phone.

**Build 483 (1.3.1):** Quest /xr: a gun shape (index and middle finger forward, thumb up) held 2 s in VR / AR leaves VR / AR, closes our Quest Browser tabs (history kept) and puts the headset to sleep. It needs the PC companion running with the headset on adb (quest_tools' `Watch-QuestXrLock.ps1` does the work); the ring flashes red when the PC is not listening. The Gestures help lists it.

**Build 482 (1.3.1):** An export from the PC companion starts without listing the folder. pCloud takes 10-40 s to list a folder over WebDAV (sometimes no answer in 45 s) but about 1 s to answer for one file, and the companion already sends the exact folder and filename, so the phone now checks that file directly (limit **10 s**). It lists the folder only if that doesn't find the file (renamed, different upper/lower case, `%` or `?` in the path). Opening a Paused row does the same. `search_debug.txt` logs `File check: found after 0.9s`. Browse and search still list folders.

**Build 481 (1.3.1):** Folder listings for exports, Browse and search get the overlapping tries that build 480 gave the WAN speed test. Each try was dropped at 20 s, so an export could fail with *pCloud WebDAV is not responding* although pCloud was only slow (a listing took 36 s once). Now a second and third try start 8 s apart while the first stays open, the first answer wins, and the listing gives up after **45 s** (was about 63 s). Slow listings log `Folder listing: listing try 1: dns … answer …` in `search_debug.txt`.

**Build 480 (1.3.1):** WAN speed test no longer fails on a slow pCloud folder listing. A listing often takes 10-13 s over cellular and each try was dropped at 15 s, so retries started from zero and all 3 could fail before the download began. Now a second and third try start 8 s apart on their own connections **while the first stays open**, the first answer wins (listing limit **45 s**), and the download goes on over that connection. Whole-run limit **90 s** (was 60 s). `search_debug.txt` shows where each try spent its time (`WAN probe: listing try 1: dns … connect … tls … answer …`).

**Build 479 (1.3.1):** An export no longer hangs on **Starting…** while pCloud's WebDAV is down. Folder listings give up after about 1 minute (3 tries of 20 s); before, each try could wait up to an hour. The companion then shows *pCloud WebDAV is not responding*, and the video is not marked as missing. A video from a queued batch goes back to the front of the queue and is tried again after 2 min; a single download has to be clicked again.

**Build 478 (1.3.1):** Quest /xr hand gestures: in VR / AR, the **index finger pointing up / down** (other fingers curled), held, turns the volume up / down by 10%, again every 0.4 s while held; the ring shows the level in cyan (full red = muted), and the level is saved like the volume slider. Off in pinch-only. The launch screen has a new collapsed **Gestures** section beside **Help** listing every hand gesture and what the ring colours mean. Engine change in `quest_tools/xr` (synced copy).

**Build 477 (1.3.1):** `status.json` `lanLive` (during an export) adds `totalBytes` and `remainingBytes` (source bytes not yet on the phone; left out for a pCloud transcoded working file). The PC companion pauses a running export at quit only when `remainingBytes` is over 4 GB. Quest /xr rides out a short phone outage (Quest briefly unable to reach the phone). A failed **Refresh list** (no answer within 8 s, or an HTTP error) keeps the last good file list instead of swapping in size-less `op_00` / `op_01` placeholders that looked like both segments were gone, and retries every 5 s for up to 10 min ("Phone not answering … — kept the last file list"). A load error while playing no longer drops you out of VR / AR: the page asks the phone first, and if it does not answer it stays in the session and restarts the clip once the phone is back (the stall watchdog does not skip clips meanwhile). A real bad file still shows the start screen as before. New `xr_debug` lines: `lists-ok` (loop segment count), `lists-failed`, `lists-recovered` (how long the phone was gone and why; lines posted during the outage are lost), `media-error`.

**Build 476 (1.3.1):** Quest /xr launch screen: **Launch Engine** is always centred, on its own line with the playlist status under it (a short status such as `[Loop] 1/12: op_001.mp4` used to sit beside the button and push it off centre).

**Build 475 (1.3.1):** Quest /xr launch screen fits without scrolling: **Launch Engine** and the playlist status sit right under the title, the long intro, secure-context and chroma notes are folded into a collapsed **Help** section, and the file list is a little shorter.

**Build 474 (1.3.1):** Quest /xr hand gestures: double pinch = Enter AR and triple pinch = Enter VR **inside VR / AR too**, so a double pinch in VR switches to AR and a triple pinch in AR switches to VR (the mode you are in does nothing). Hand pinches in VR / AR now play / pause 600 ms late, as on the 2D page; controller triggers and pinch-only are unchanged (instant). Engine change in `quest_tools/xr` (a3a8e39).

**Build 473 (1.3.1):** Quest /xr launch screen scrolls when it is taller than the window. It was centred with no scrolling, so in the Quest browser its top was cut off (title and intro gone, the page seemed to start mid-line) and could not be scrolled back into view. It now starts at the title and scrolls; it is still centred when it fits.

**Build 472 (1.3.1):** Quest /xr hand gestures: on the 2D page, double pinch enters AR and triple pinch enters VR; a single pinch plays / pauses after 600 ms.

**Build 471 (1.3.1):** Quest /xr hand gestures: a thumbs down leaves VR / AR; a fist does nothing (fist exit and both-fists toggle removed).

**Build 470 (1.3.1):** Hotspot On / Off from the PC (`"thenHome"`): the shortcut opens through `x-callback-url` with `loopsegments://home` as the callback, and when it ends the app sends itself to the Home Screen, so the phone no longer stays on All Shortcuts when the Hotspot change drops it off USB. Not while Loop Segments is hidden with Face ID: Shortcuts cannot open a hidden app, so end both shortcuts with **Go to Home Screen** instead ([../windows/README.md](../windows/README.md#iphone-usb-tethering-personal-hotspot-over-usb)).

**Build 469 (1.3.1):** WAN speed test retries a dropped pCloud request: up to **3** tries (1 s, then 2 s apart) on timeouts / TLS failures / lost connections, still inside its 60 s cap. pCloud's US WebDAV host (`webdav.pcloud.com`) was dropping most TLS handshakes while its API (`api.pcloud.com`) was fine, so build 468 failed the test on the first drop. Retries show in the export runtime log as `WAN probe: pCloud retry …`.

**Build 468 (1.3.1):** WAN speed test can no longer hang. It used the export's pCloud connection pool (180 s requests that wait for a network, 8 retries) with no overall limit, so one stuck request left it "running" for many minutes and every later test only got "already running". It now has its own fast-fail pool (15 s per request, no retries, no waiting for connectivity), a hard **60 s** limit on the whole run (listing + download) that ends with an error naming the step, and logs its steps to the export runtime log (`WAN probe: …`). A POST that outlives its wait answers the live `running: true` state instead of a blank one. Chunks are 8 MiB (was 2 MiB) so fast links read closer to their speed. Also: `status.json` no longer shows a paused export as **Exporting** after the app was killed mid-export (the stored running flag is only trusted when this launch set it).

**Build 467 (1.3.1):** `POST /open_url.json` (LAN login): the running app opens a `shortcuts://run-shortcut?name=Hotspot…` link (only shortcut names starting with "Hotspot"), waiting up to `waitSeconds` (default 10, max 30) to be the front app. The PC's Hotspot shortcuts (`Hotspot On` / `Hotspot Off` / `Hotspot Screen On`) now bring Loop Segments to the front over USB **without a restart** and post the link over the USB cable (usbmux to the phone's own `:8765`), so a running export carries on and the app keeps running. Older builds answer 405, and the PC falls back to the relaunch with `-openURL`, skipped while an export runs.

**Build 466 (1.3.1):** Quest /xr: a single held fist leaves AR / VR again. Build 464 took a fist whose thumb lies across the fingers (sideways) as neither fist nor thumbs-up; now only a thumb pointing up with its tip well above the index knuckle is a thumbs-up, and any other curled hand is a fist.

**Build 465 (1.3.1):** LAN page **Resume export (…)** (Paused exports list and top **Start export**) refreshes the page by itself: waits for the phone's ack, then runs **Refresh status** a few times while the source switches (`/` still has no timers otherwise). `/browse` also refreshes the export source line and the Paused / Queued lists after a trigger. A browser PUT of `export_trigger.json` now wakes the phone's trigger poller at once (it used to sit until the next poll, so an old Resume click could start an older paused clip right after **Queue selected**). A trigger left unconsumed for more than 5 min is dropped (ack `expired`, runtime log "LAN trigger expired") instead of started.

**Build 464 (1.3.1):** Quest /xr hand gestures: **both thumbs up** held 1 s switch **pinch-only** on / off: pinches keep playing / pausing, a fist no longer leaves AR / VR (ring fills amber, flashes amber = pinch-only, green = all gestures). From gestures off (both fists) it turns pinches back on, pinch-only. A thumbs-up no longer counts as a fist. Engine change in `quest_tools/xr` (3d_playlist_local's XR page gets it too).

**Build 463 (1.3.1):** Drops the Export tab's **Copy localhost URL** button (use **Open LAN page in app**); the localhost URL stays as selectable text. **Copy password** stays for LAN clients (Skybox, PC, rclone).

**Build 462 (1.3.1):** Export tab **Open LAN page in app**: the localhost LAN page in an in-app web view (non-persistent: nothing in Safari history or iCloud tabs), and the app stays in the foreground so the server keeps running. If the server still asks for the login, the view answers with the app's LAN login (localhost only). Replaces build 459's tap-to-Safari link; **Copy localhost URL** stays.

**Build 461 (1.3.1):** Safari on the phone itself (`http://localhost:8765/`) opens the LAN pages with **no login**. Only for loopback connections whose request Safari marks `Sec-Fetch-Site: same-origin` or `none` (typed or tapped link); a web page poking localhost (`cross-site` / `same-site`), clients without that header, and every LAN peer (PC, Quest, the PC's Cloudflare tunnel) still need the login.

**Build 460 (1.3.1):** The Export tab shows **Export complete** (with when) after an export reaches the end of the file, also after leaving and reopening the tab. Starting a new export or Stop clears it.

**Build 459 (1.3.1):** The Export tab's **On this phone** `http://localhost:8765/` is a tappable link (opens Safari); **Copy localhost URL** stays.

**Build 458 (1.3.1):** Drops build 457's Safari Private-tab hint; the **Copy localhost URL** button stays.

**Build 457 (1.3.1):** **Copy localhost URL** button under the Export tab's **On this phone** row, plus a hint to paste it into a Safari **Private** tab (iOS offers apps no way to open one directly).

**Build 456 (1.3.1):** Export tab shows **On this phone** `http://localhost:8765/` while the LAN server is on (also with no Wi‑Fi IP), for checking a running export from Safari on the phone itself. The post-export `Logs:` line mentions localhost too.

**Build 455 (1.3.1):** LAN `:8765` works over **iOS tethering** (Personal Hotspot via Wi‑Fi or USB, phone at `172.20.10.1`). The listener no longer requires a Wi‑Fi‑typed interface (hotspot clients arrive on `bridge100`, so they were refused); it only keeps off cellular. The shown LAN IP falls back to the hotspot address when there is no Wi‑Fi LAN IP. On the PC, `lan-recover` sees the phone as the PC's gateway and skips the pcapd subnet check and off-subnet router reboots.

**Build 454 (1.3.1):** Paused tab **Select** (top right): tick individual paused rows, then **Queue N selected** moves just those onto **Queued** as fresh jobs (same as **Move to queued** — checkpoints / parked media dropped, Pause hold released, auto-start when idle). **Select all** / **Deselect all**; **Unavailable** rows can't be picked. Tap a row outside Select mode still opens it. LAN page **Paused exports** gets the same: a checkbox per row and **Queue selected (N)** (ticks survive the status refresh); `POST /paused_exports.json` `{ "action": "queue_selected", "fileKeys": [...] }`.

**Build 453 (1.3.1):** Resuming a parked export no longer archives the previous title's finished `_working.mp4` a second time under the resumed title's name (e.g. `archive/<resumed>_<time>.mp4` holding the prior video). The resume now restores the park before it saves its own retention catalog, so the leftover root copy keeps the prior name and, when the finish already copied it to `archive/`, is just removed (`already retained in archive/ (not duplicated)`).

**Build 452 (1.3.1):** Keep Alive renews only while the PC's rclone **L:** mount reads video (3d_playlist_local reading `L:\archive`): a media GET with `User-Agent: rclone/…` resets the non-export session to **60 min** at most every **10 min** (log: `Keep Alive: L: (rclone) reading video — continuing 60 min …`). Direct HTTP playback from the phone (Quest `/xr`, Skybox, Safari) no longer extends it, and the `/xr` once-a-minute `playing` heartbeat (449–451) is removed; `POST /keep_alive.json` `{"action":"playing"}` is now a no-op so a page still open from those builds does not reset the timer. The `/xr` countdown badge (450) stays. The PC companion's own 10-min reset while 3d_playlist_local's XR page plays now also needs one of its workflows running from **L:** (windows/quest README, *Keep Alive while the Quest plays*). Same rules as before: never starts a stopped Keep Alive, undoes a lock-screen pause, shortens a longer session or touches an export-owned one.

**Build 451 (1.3.1):** Quest /xr hand gestures: both fists switch them off / on; VR entered after AR gets hand tracking.

**Build 450 (1.3.1):** The `/xr` page shows the Keep Alive countdown (same line as the LAN monitor: time left, end time, off / stopped / export states) as a small badge in the top-left corner, over both the launch screen and the 2D player. It polls `keep_alive.json` every 15 s and refreshes right after each once-a-minute "playing" heartbeat, so a renewal shows at once. Not drawn inside Enter AR / Enter VR (the browser shows no page elements there).

**Build 449 (1.3.1):** Keep Alive keeps renewing while a clip plays on the phone's own `/xr` page in Quest Browser. Build 447 renewed only on video GETs, but a looping clip is buffered after its first pass, so the requests stopped and Keep Alive counted down mid-playback. Now `/xr` posts `{"action":"playing"}` to `/keep_alive.json` once a minute while its video plays (not paused or ended), and the phone applies the same rule: reset to **60 min** at most every **10 min**. It still never starts a stopped Keep Alive, undoes a lock-screen pause, shortens a longer session or touches an export-owned one.

**Build 448 (1.3.1):** Quest /xr hand tracking: a pinch plays / pauses, a held fist leaves AR (a pinch no longer counts as a fist).

**Build 447 (1.3.1):** Video served over LAN keeps Keep Alive going: while the phone serves a video (Quest Browser on the phone's own `/xr` page, Skybox, rclone `L:` playback), it resets its non-export Keep Alive session to **60 min** at most every **10 min** (log once per playback stretch: `Keep Alive: LAN media playing — continuing 60 min …`). Before, only the companion's reset counted, and the companion cannot see `/xr` playing straight from the phone, so the session ran out mid-clip (seen 2026-11-26: under 50 min while a clip played). Never starts a stopped Keep Alive, undoes a lock-screen pause, shortens a longer session, or touches an export-owned one.

**Build 446 (1.3.1):** LAN monitor `/` and `/browse` show a live **Keep Alive** countdown under the export source bar (time left + end time, ticks every second, re-reads `keep_alive.json` every 15 s, also during export). `GET /keep_alive.json` adds `exportTimeoutEndsAt` / `exportTimeoutRemainingSeconds` while an export runs with a Keep Alive timeout set.

**Build 445 (1.3.1):** `/xr` drops the **3D in AR** box from build 444: Enter AR is always 3D when **SBS 3D** is on (tested on Quest 3 with build 444's `/xr`: AR, VR right after AR, Chroma off, Fullscreen).

**Build 444 (1.3.1):** `/xr` **Enter AR** is 3D: each eye gets its own SBS half (eye layers 1/2, as in Enter VR); the page's **3D in AR** box off = the old mono AR. The `/xr` engine (`xr-components.js`, `aframe.min.js` + license) now comes from the shared **quest_tools** repo (`quest_tools\xr`, also used by 3d_playlist_local's PC XR page): the files in `Resources` are a generated copy (`quest_tools\xr\Sync-QuestXrEngine.ps1`; `deploy.ps1` stops on a stale or uncommitted copy). The engine also handles fisheye 180 / flat projections (unused here) and Matroska AV1.

**Build 443 (1.3.1):** LAN requests need an IP, localhost, .local or single-label Host, or the saved tunnel host (blocks DNS rebinding; else 421). Vanilla download path escaped on the LAN page.

**Build 442 (1.3.1):** GET /export_queue.json and /paused_exports.json need the LAN login (they list queued / paused clip names).

**Build 441 (1.3.1):** Keep Alive sessions capped at 24 h (a huge /keep_alive.json extend crashed the app); GET /wan_throughput.json and /lan_throughput.json need the LAN login.

**Build 440 (1.3.1):** `GET`/`POST /keep_alive.json` — companion quit **resets** Keep Alive to **60 min**; successful **Open on Quest** **adds** **60 min** to the remaining session (`action=extend`). Skips the timer while export owns Keep Alive.

**Build 439 (1.3.1):** LAN **WAN speed test** / `POST /wan_throughput.json`: random pCloud video ≥**375 MB**, ~**30 s** WebDAV Range → Mbps on the page; companion POSTs it at startup. While export is **running**, system screen timeout / Auto-Lock is allowed (Keep Alive after lock). Replaces the build-438 pCloud iframe embed.

**Build 438 (1.3.1):** LAN pages embedded pCloud **WAN speed test** (`my.pcloud.com/#/speedtest`). LAN speed test cut to **5×** Range downloads (was 10×). Companion started on that speedtest URL.

**Build 437 (1.3.1):** No app changes: a new build number to test the deploy and the USB install.

**Build 436 (1.3.1):** No app changes: a new build number to test the deploy and the USB install.

**Build 435 (1.3.1):** No app changes: a new build number to test the deploy and the USB install.

**Build 434 (1.3.1):** No app changes: a new build number to test the deploy and the USB install.

**Build 433 (1.3.1):** No app changes: a new build number to test the deploy and the USB install.

**Build 432 (1.3.1):** No app changes: a new build number to test the deploy and the USB install.

**Build 431 (1.3.1):** No app changes: a new build number to test the deploy and the USB install.

**Build 430 (1.3.1):** No app changes: a new build number to test the deploy and the USB install.

**Build 429 (1.3.1):** No app changes: a new build number to test the deploy and the USB install.

**Build 428 (1.3.1):** The PC can now start a SideStore install over USB. `deploy.ps1` launches the app with `-openURL sidestore://install?url=http://<PC>:8766/LoopSegments.ipa`; the app opens that link (SideStore then shows its Install dialog: one tap) and quits itself 1.5 s later, so SideStore never installs over a running copy. After the install the deploy switches LocalDevVPN back off when it had switched it on, so the VPN ends as it started (since then by quitting the VPN's tunnel extension over USB, so Loop Segments is not launched for it). Only `sidestore://`, `shortcuts://` and `localdevvpn://` links are accepted, only a USB-trusted PC can pass launch arguments, and the app stays open while an export runs. Tapping the icon launches as before. Install this build the old way once; later builds can use the USB path.

**Build 427 (1.3.1):** LAN **`/xr`** and the loop player on **`/`** + **`/browse`**: the **Speed** list adds **0.85×** (between 0.8× and 0.9×). A saved speed now snaps to 0.05 steps, so 0.85× is kept across reloads.

**Build 426 (1.3.1):** If the LAN password could not be read from or saved to the Keychain, the Export screen now says so in orange: it only lasts until the app quits, so don't put it in Skybox, rclone or the PC json (audit A9). Quit and reopen the app to try again. Normally the usual "Kept in this phone's Keychain" note shows.

**Build 425 (1.3.1):** Fixes 423's Keychain handling. Only the "phone still locked after a restart" error makes the server refuse logins and read again. Any other read error (a Keychain the app can't use at all) now uses a password kept in memory for this launch, as before 423, so logins still work; it is never saved, so a stored password is not replaced. 423 and 424 had refused every login in that case, which failed 7 unit tests on CI's simulator, which has no Keychain.

**Build 424 (1.3.1):** The `/xr` debug POST (`xr_debug.json`) now needs the LAN login too (audit S9), so other devices on the Wi-Fi can no longer write to the debug log. The Quest browser already sends the login it gave `/xr`. If it doesn't, the 401 leaves out `WWW-Authenticate`, so no login sheet pops up (the AR-exit problem build 392 worked around) and those debug lines are dropped. Scripts that clear the ring need `-u admin:<password>`.

**Build 423 (1.3.1):** The LAN password only changes when you change it (audit A8). Before, any Keychain read error, not just "no password yet", made the app create and save a new one, so Skybox, rclone and the PC stopped working. Now a read error refuses logins until the Keychain can be read, and the stored password is kept. Saves update the existing item in place, and a failed save keeps the old password and says so on the Export screen. Restarting the phone keeps the password; until the first unlock after a restart iOS blocks Keychain reads, and that is the read error this fixes. A new password is made only on first launch, when you ask for one on the Export screen, or when the app is re-signed under a different Apple ID or team (iOS then gives it a separate Keychain). In that last case, put the new password in Skybox, the rclone remote and `windows/loop-segments-windows.json`.

**Build 422 (1.3.1):** The Quest player (`/xr`, `/chroma`), `status.json`, `status_lists.json`, `xr_tunnel.json`, `xr_debug.json` (GET) and the export logs (`pcld_ios_media/logs/…` and legacy `/export_latest.txt` etc.) now need the WebDAV login too (audit #6). On Quest, `/xr` asks once per browser session when the page opens, before entering VR; let the browser save it. Media files, `/xr-assets/` scripts and the `/xr` debug POST stay open, so Skybox playback is unchanged. PC scripts send the login from `windows/loop-segments-windows.json`; their "is the phone up?" probes count a 401 as reachable. With several iPhones, add `webdavPassword` per entry in `phoneLanHosts` when a phone's password differs.

**Build 421 (1.3.1):** No behaviour change. `SegmentExporter.swift` (3,672 lines) is split by topic: the core (`run`, cancel) plus extensions `+AlternateRoutes` (pCloud HLS, vanilla duration, recovery), `+VanillaDownload`, `+Segments` (disk checks, per-minute export), `+Prefetch` (LAN prefetch, passthrough assets), `+Rules` (decision rules) and `+Metadata` (probes), with `SegmentWriterContext.swift` and `SegmentExporterError.swift` (also `CodecSupport`) beside them. Members that were `private` are now internal so the extensions can reach them (audit #11).

**Build 420 (1.3.1):** The LAN pages (`/`, `/browse`) now ask for the WebDAV login in every browser, and no page, 401 reply or usage help contains the password any more (audit S3). The page scripts rely on the browser resending the login it was given once per session. `/xr`, media, `status.json` and `status_lists.json` stay open, so Skybox and the Quest player need no login. The PC companion extension (1.7.28) answers the login prompt itself from `lan_config.json`; reload the extension after updating. The old fixed password is gone (audit #4): each install makes a random password on first launch and keeps it in the Keychain (this device only, not in backups), so it stays the same across launches and SideStore updates. A password you set yourself is kept the same way: installing a new IPA does not replace it. The Export screen shows it, copies it, lets you set your own (8–64 characters) or make a new one. After updating, put it once in `windows/loop-segments-windows.json` (`webdavPassword`), Skybox's WebDAV entry and the rclone remote. PC scripts no longer fall back to a built-in password.

**Build 419 (1.3.1):** `/xr` loads A-Frame 1.6.0 from the phone (`/xr-assets/aframe.min.js`) instead of `aframe.io`, so the player works without internet and no longer depends on that site. The bundled file is the one `aframe.io` serves (identical code to the npm package); licenses are in `Resources/aframe-LICENSE.txt`. Export and sign-in logs now drop user info, query strings and fragments from URLs (`URL.redactedForLog`), since logs are served on the LAN without a login and a pasted link can carry a token.

**Build 418 (1.3.1):** The LAN server now recognises a WebDAV client by its `Depth:` header, not only by its user agent. The old check searched the headers for a newline followed by `depth:`, which never matched, because Swift treats a CRLF line break as one character. Found by the new unit tests.

**Build 417 (1.3.1):** `/xr` drops the `xr-probe` diagnostic added in build 407. It found the first-VR-after-AR fault, which build 408 fixed. `xr-enabled-fixed` stays, so the debug log still shows when that repair runs. The probe's one cost, a GPU pixel read twice per session, is gone.

**Build 416 (1.3.1):** No behaviour change. `ExportLANServer.swift` (6,167 lines) is split into four files of the same type: the core server, `+Files` (file index, PROPFIND, WebDAV writes), `+Pages` (LAN page HTML/JS and the `/xr` loader) and `+API` (JSON endpoints). Members shared across files lost `private`.

**Build 415 (1.3.1):** LAN **`/browse`** (and **`/`** after a refresh) has a **Delete** button on each `archive/` file. It asks to confirm, then removes that one file with WebDAV `DELETE`. Before this, archived files could only be removed all at once (**Clear media**, **Trim media**), since the Files app cannot see `pcld_ios_media/`. Also removes about 150 lines of unused `/xr` code: the custom video shader path (`wantsShader` was always false), `rebuildLiveVideoMaterial`, `xrReleaseLiveVideoTexture`, `sphereComponent` and fields that were never read. The `xr-chroma` shader used by PC Chroma stays. `pcld_ios_media/` (media and logs) is now excluded from iCloud and computer backups, since it can run to several GB and is re-downloadable from pCloud.

**Build 414 (1.3.1):** The `/xr` player moved out of `ExportLANServer.swift` into bundled files: `Resources/xr-player.html` (markup and CSS), `xr-components.js` (A-Frame components) and `xr-app.js` (page logic). The page is unchanged: the files were checked to rebuild it byte for byte. Scripts load from `/xr-assets/` with `?v=<build>`, and CI checks they parse and are in the IPA.

**Build 413 (1.3.1):** `/xr` **Fullscreen** on a PC browser now hides the WebGL plane and stops video uploads too, as on Quest, so the preview is not updated behind the fullscreen video.

**Build 412 (1.3.1):** `/xr` **Fullscreen** always uses the browser video player, even with Chroma on, so a green-screen clip shows its green there. The keyed preview pauses until you exit. AR and VR still key.

**Build 411 (1.3.1):** `/xr` playback bar adds **Fullscreen**. With Chroma on it shows the keyed canvas. With Chroma off it uses the browser video player, with its screen size, brightness and 180/3D controls.

**Build 410 (1.3.1):** `/xr` **Chroma** is on by default. Untick it for a plain clip; the choice is not saved across page loads.

**Build 409 (1.3.1):** A plain clip after Chroma could show a black preview and a white AR/VR dome until you opened it again. The shared canvas grows from 1280 to 4096, and three keeps a canvas texture at its first size. `/xr` now releases the texture when the canvas size changes and logs `canvas-tex-reset`.

**Build 408 (1.3.1):** The first Enter VR after AR was black because `renderer.xr.enabled` stayed false for that session, so nothing drew through the headset cameras. It happened with AV1 and HEVC, with Chroma on and off, and with no blit. `/xr` now turns the flag back on while a session is live and logs `xr-enabled-fixed`. What leaves it off is still unknown.

**Build 407 (1.3.1):** Diagnostic build, not a fix. The first Enter VR after AR is still black; the second shows the picture. `/xr` debug adds `xr-probe` at 1.5s and 4s into each session (session, layer masks, dome state, video, one blit pixel) so the two sessions can be compared.

**Build 406 (1.3.1):** Quest VR SBS now uses three.js eye layers: left dome on layer 1, right dome on layer 2. The `onBeforeRender` eye hook and its per-pass cache are gone. Setting `visible` inside that hook never stopped the current draw, so each eye drew both domes and the result depended on state left from the previous frame (and from AR). `syncEyeLayers` no longer edits the XR cameras or runs every tick. AR and mono still show the left dome on layer 0.

**Build 405 (1.3.1):** The first Enter VR after AR was giving both eyes the left dome. A second pass that matches the left view again takes the right dome.

**Build 404 (1.3.1):** The first Enter VR after AR picks each eye from the WebXR view, not from the previous session's camera. If the eye is still unknown, only the left dome shows, so the session is not black and not wall-eyed.

**Build 403 (1.3.1):** Quest flat preview no longer leaves the WebGL plane visible under the picture. Chroma keeps the full preview until the keyed canvas is actually sized. Enter VR after AR waits for the stereo pose before locking the dome, and an unidentified eye hides its dome instead of showing both.

**Build 402 (1.3.1):** The seek bar takes the leftover width on the playback row. FOV and Zoom sit on the row under it.

**Build 401 (1.3.1):** The playback bar stays on the bottom row and stops short of Enter AR, so AR and VR have a clear column on the right.

**Build 400 (1.3.1):** Quest flat preview is one picture. The WebGL plane no longer repeats it in the bottom gap, and the control bar sits above Enter AR instead of on it. Chroma stays on that full preview instead of collapsing to a tiny player. Enter VR after AR locks the dome to the headset heading.

**Build 399 (1.3.1):** Enter AR stays visible on the playback page. The transport bar and the full-screen AV1 preview were covering it (the AR control sits just left of Enter VR). Flat preview with chroma on is a keyed canvas: AV1 is blitted on the GPU into that canvas, and HEVC uses the same blit.

**Build 398 (1.3.1):** Enter VR after AR keeps the last blit instead of seeding a canvas. Quest chroma in AR/VR is the blit shader for HEVC and AV1 (no per-frame canvas readback). Flat AV1 preview is the video element; flat HEVC chroma stays on a smaller canvas.

**Build 397 (1.3.1):** Enter VR keeps the current blit until a new one is ready, and an unrecognized eye camera shows the left dome instead of hiding both. HEVC after AV1 punches chroma into the canvas (capped at 2048) so the key is not AV1-only.

**Build 396 (1.3.1):** `/xr` debug logs `post-av1-canvas` once per role, eye, size, and clip. The per-frame trace was filling the 500-line ring and dropping `enter-vr`.

**Build 395 (1.3.1):** Enter VR was showing a frozen frame from the previous attempt. The dome keeps its own canvas, separate from the live preview, and a failed copy during session start left the old picture in place. Clip changes clear that canvas. Enter VR copies the current preview frame in first.

**Build 394 (1.3.1):** `/xr` preview and AR stayed black on PC and Quest while the video element kept playing. Eye-cull cleanup set `mesh.onBeforeRender = null`; Three.js still calls it, the frame throws, and the render loop stops. Restore the prototype hook instead of null.

**Build 393 (1.3.1):** Fix PC `/xr` stuck on **Checking WebXR…** / **Loading playlists…** (no Launch preview). Homepage init called `__xrDs` from another script scope and aborted before probes. Shared XR helpers are on `window`; WebXR probe has a 2.5s timeout.

**Build 392 (1.3.1):** `/xr_debug.json` POST no longer requires Basic auth. Build 390’s debug beacon was getting **401** → Quest login sheet (often on AR exit) and an empty log ring. Includes 391’s black preview/AR fix after AV1 texture dispose.

**Build 391 (1.3.1):** Fix black flat preview + AR after AV1 (and after Files). Do not dispose the blit `VideoTexture` mid-session (Quest was poisoning A-Frame’s video map). Post-AV1 frames use an A-Frame **canvas** material; `sawAv1Tex` stays for the page load. Hard-refresh `/xr` still resets fully. (IPA may not have been copied — folded into 392.)

**Build 390 (1.3.1):** `/xr` posts a debug ring to **`xr_debug.json`** (GET to pull). After AV1, exit pauses and keeps flat on the canvas path so Quest Browser does not die on a poisoned VideoTexture. Quest **Enter VR** SBS uses per-eye `onBeforeRender` culling (layers 1/2 stay unused).

**Build 389 (1.3.1):** After an AV1 clip, Quest AR shows the next HEVC clip from a canvas copy. A new video texture (388) still stayed black in that session. Codec sniff now requires an `av01` MP4 box so HEVC media data is not treated as AV1.

**Build 388 (1.3.1):** HEVC in AR after AV1 creates a new video texture. Quest only feeds one WebGL consumer per `<video>`, so the old AV1 texture was still taking the frame and the dome stayed blank. Build 387 rebound that same texture.

**Build 387 (1.3.1):** HEVC (and any non-AV1) in AR after an AV1 clip binds A-Frame’s video material again. The AV1 blit shader was left on the dome, so the next clip stayed blank.

**Build 386 (1.3.1):** In AR/VR, Quest controller **trigger** (WebXR `select`, not gaze) toggles play/pause — same as the Play/Pause control on the page bar under the flat player, or a scene tap.

**Build 385 (1.3.1):** Quest AV1 blit long-edge cap is **6144** again (was 2048 in 384) for sharper mesh AR/VR; expect more GPU load than the lighter blit.

**Build 384 (1.3.1):** AV1 AR keeps the last good frame while the next clip probes (no black/passthrough hole). Blits run only when the video clock advances and at 2048 max, so Quest AR is less sluggish vs HEVC. Includes the **Zoom In**/**Out** label.

**Build 383 (1.3.1):** Distance control reads **Zoom In** ← slider → **Out** so the control name stays visible. (IPA may not have been copied — folded into 384.)

**Build 382 (1.3.1):** Distance zoom control is labeled **In** ← → **Out** (left = closer / zoom in, right = farther / zoom out). Build 381’s AV1 exit-safe teardown is included; 381 was cancelled into this build.

**Build 381 (1.3.1):** Cancelled before an IPA was copied. Exiting AR/VR during AV1 no longer disposes the blit render target while WebXR is still presenting. Shipped in 382.

**Build 380 (1.3.1):** `/xr` clears the AV1 blit / video-texture pipeline when the clip changes or you open Files. That stops AR from freezing on the previous frame and reduces Enter VR garbled leftovers. Transport labels are **FOV** / **Zoom** (was Arc / Dist).

**Build 379 (1.3.1):** `/xr` **Working** lists any playable file in the media root next to `_working.mp4` (not only `_working*`). `status_lists.json` / the LAN index include those root media files too.

**Build 378 (1.3.1):** Transport bar has two size controls in parallel (**FOV** + **Zoom**) — see **`/xr` zoom** below.

**Build 377 (1.3.1):** Quest immersive chroma can key AV1. The full-frame blit runs first, then the GPU key samples that frame instead of the tile atlas.

**Build 376 (1.3.1):** Zoom scales the whole frame onto a smaller hemisphere. The slider no longer crops the edges and leaves the center the same size. Zoom 1 is still 180° wide and tall.

**Build 375 (1.3.1):** Zooming out pulls the vertical arc in by an extra 14°, matching the headset’s shorter view. Width stays 180° at zoom 1. Build 374 was cancelled; its GPU chroma and forward-facing VR hemisphere are in this build.

**Build 374 (1.3.1):** Cancelled before an IPA was copied. Chroma keys on the GPU, and Enter VR keeps the hemisphere facing session forward. Those changes shipped in 375.

**Build 372 (1.3.1):** The chroma key color comes from the Key picker on the page and the playback bar. The choice is remembered.

**Build 371 (1.3.1):** Chroma keys the flat preview and AR on separate frames, both up to 3840 wide. Enter AR clears the sky again so the keyed area shows the room.

**Build 370 (1.3.1):** A flat-player downscale no longer becomes the AR picture. Chroma on the page keeps the full video there. AR keys its own frame, up to 3840 wide.

**Build 369 (1.3.1):** Enter VR no longer pins a green Passthrough button to the gaze. The hemisphere stays centered on the head. AV1 detection retries instead of sticking on the tiled picture until a new tab.

**Build 368 (1.3.1):** Enter VR no longer rewrites the dome coordinates while each eye draws. That swap was tearing the picture.

**Build 367 (1.3.1):** Quest AR chroma key stays up to 3840 wide. The 1600×800 cap is only used outside AR.

**Build 366 (1.3.1):** Removed the in-headset +/− marks. The zoom slider stays on the bar under the flat player. AV1 is no longer flipped. VR180 uses Quest’s hemisphere: a full 180° maps the frame to the poles, and a lower zoom crops the center instead of stretching the top and bottom.

**Build 365 (1.3.1):** Enter VR keeps the video on the same layer as Enter AR. Quest was drawing the VR domes on eye layers it never shows, so playback was a black sky.

**Build 364 (1.3.1):** Zoom slider stays on the file page only. It is no longer drawn on the playback bar over the AR view.

**Build 363 (1.3.1):** Zoom scales the horizontal and vertical arcs by the same amount. The AV1 resolve keeps the frame up to 6144 wide and copies the video colors unchanged.

**Build 362 (1.3.1):** Quest AR AV1 is resolved with a full-frame GPU pass. Copying that video into a 2D canvas was showing the decoder’s tile atlas (one block on top, two splitting the bottom). Minute-segment canvas updates run on every new frame again. Volume is on the page and on a − / + control in the headset.

**Build 361 (1.3.1):** Quest AR no longer re-uploads the downscale canvas every headset frame. High-bitrate minute segments stay on a GPU canvas at about 30 fps so decode does not stall.

**Build 360 (1.3.1):** Quest AR AV1 is copied to a full-frame canvas before display, so the dome edges are not filled in only after you turn your head.

**Build 359 (1.3.1):** PC flat screen updates its video texture every frame again. The Quest-only canvas throttle had left the desktop picture black.

**Build 358 (1.3.1):** Removed the in-headset zoom bar. Range stays on the page Zoom slider (90°–180° on both axes as of 363). Canvas upload throttle from 357 remains.

**Build 357 (1.3.1):** AR zoom bar hides during playback (trigger shows it for a few seconds). Canvas chroma/8K uploads are throttled so Quest playback is less choppy.

**Build 356 (1.3.1):** AR zoom changes vertical coverage only (90°–180°). Horizontal stays a full 180°.

**Build 355 (1.3.1):** PC chroma key stays up to 3840 wide. The 1600×800 cap is Quest-only.

**Build 354 (1.3.1):** AR zoom bar hides unless you look down, point a controller at it, or just changed a step. It shows for a few seconds when you enter AR.

**Build 353 (1.3.1):** Quest AR zoom steps — − / + on the headset (50–100% in 10% steps). Page slider uses the same steps.

**Build 352 (1.3.1):** Quest AR — dome zoom defaults to 65% so the picture is less tall (slider on the transport bar); chroma keys green on the canvas instead of the shader that stayed black.

**Build 351 (1.3.1):** Quest AR — dome material color was `#000`, which multiplied the video to a black hemisphere; 180° sweep now faces the camera instead of one side.

**Build 350 (1.3.1):** Quest 3 — 6K stays a native video texture (no 1536 downscale); 8K uses an A-Frame canvas at 4096 so AR can show it; 180° dome seats on the headset.

**Build 349 (1.3.1):** XR Quest — real THREE 180° hemisphere (stops 6K spherical stretch); shared canvas downscale capped ~1536/1024 so 8K shows in WebXR.

**Build 348 (1.3.1):** XR — VR180 hemisphere attempt; hide Passthrough HUD in AR; Quest 8K canvas cap; PC flat `a-video` restored (domes defer video material until immersive).

**Build 347 (1.3.1):** XR PC — hide 180° dome outside immersive so it no longer overlays the flat `a-video` (spherical noise); 8K canvas downscale unchanged.

**Build 346 (1.3.1):** XR HUD — short **Passthrough** / **VR Void** labels (long “Switch to Passthrough” clipped to “Switchthrough” in Enter VR).

**Build 345 (1.3.1):** Quest AR — keep video on WebGL layer 0 (eye layers 1/2 were blanking both clips); SBS eye-split layers only in VR; re-bind materials after Enter AR.

**Build 344 (1.3.1):** XR 8K on PC — when frame exceeds WebGL `MAX_TEXTURE_SIZE`, downscale via canvas texture (yellow note in transport); HTML PIP if drawImage fails.

**Build 343 (1.3.1):** XR video — native A-Frame material everywhere (custom shader was black on PC+Quest); SBS via UV crop + eye layers; flat `a-video` for magic-window; left dome always on.

**Build 342 (1.3.1):** XR PC playback — native flat `a-video` outside immersive (fixes black custom VideoTexture); dual 180° domes only in VR/AR.

**Build 341 (1.3.1):** LAN page — Quest flags labeled required for WebXR over LAN HTTP; Cloudflare Advanced tunnel moved to true page bottom (monitor + browse).

**Build 340 (1.3.1):** XR video decode fix (tiny opacity, not 0); SBS eye-layers only while `isPresenting`; archive floater on Launch Engine page only; click scene to play/pause.

**Build 339 (1.3.1):** XR seek bar always scrubs on `input` (PC + Quest); clamp to `seekable`; end-drag on window pointerup so the thumb no longer snaps back.

**Build 338 (1.3.1):** LAN loop player opens directly under **Show loop player**; Quest AR keeps video visible until stereo eye cams are ready (SBS layers).

**Build 337 (1.3.1):** LAN **`/xr`** — hide passthrough HUD on PC (immersive-only); desktop seek uses live scrub + `seekable` duration; SBS eye-layers only while immersive so PC keeps video.

**Build 336 (1.3.0):** LAN **`/xr`** — **Files** hard-stops playback (clear `src` + `load`, exit VR/AR); pause alone left Quest decoding/audio under the overlay.

**Build 335 (1.2.99):** LAN **`/xr`** — **Files** (reopen home) pauses video/audio so streaming does not keep playing under the overlay.

**Build 334 (1.2.98):** LAN page — collapse **Quest Browser — LAN HTTP as secure** behind a `<details>` summary (same pattern as Cloudflare Advanced).

**Build 333 (1.2.97):** LAN **`/xr`** archive mode — current file is a chip; tap opens a centered top dropdown (stays usable after Launch via a top float chip).

**Build 332 (1.2.96):** LAN **`/xr`** — aggressively strip gaze **cursor** reticle (center donut); drop hand-tracking/anchors from WebXR optional features that re-inject it.

**Build 331 (1.2.95):** LAN page — Cloudflare tunnel UI moved to a collapsed **Advanced** section at the bottom (Quest flags + local XR links stay primary).

**Build 330 (1.2.94):** LAN **`/xr`** — restore VR180 **dual hemisphere** + WebXR **eye layers** for real SBS (no more mono stretch); remove center gaze **cursor** halo; passthrough control on camera HUD with working laser click.

**Build 329 (1.2.93):** LAN bind harden — wait for `NWListener` cancel before rebind; more EADDRINUSE retries; Bonjour-off + Wi‑Fi-only fallback when `:8765` stays busy after a wedged listener.

**Build 328 (1.2.92):** LAN HTTP fix — set `NWConnection` ready handler **before** `start` on per-connection queues (327 raced and left TCP up with no HTTP bytes).

**Build 327 (1.2.91):** LAN HTTP harden — per-connection queues (one hung request no longer wedges all clients); sparse `_working` metrics refresh off the request path; smaller index-tail probe. Cloudflare tunnel script stops prior `cloudflared` processes.

**Build 326 (1.2.90):** LAN **`/`** / **`/browse`** — Quest **chrome://flags** helper (insecure-origin flag link, copyable LAN origin for `unsafely-treat-insecure-origin-as-secure`).

**Build 325 (1.2.89):** LAN **`/xr`** — A-Frame **1.6** with **Enter AR** + **Enter VR** (`XRMode: xr`); Quest passthrough needs **Enter AR** (`immersive-ar`). WebXR capability line on the overlay.

**Build 324 (1.2.88):** LAN **Update links** writes Cloudflare tunnel host to phone **`xr_tunnel.json`** (GET/POST `/xr_tunnel.json`) so Quest refresh picks up the same HTTPS XR links.

**Build 323 (1.2.87):** LAN **`/xr`** transport bar after Launch — Play/Pause, ±10s, seek scrubber (HTML5 `<video>` stays hidden as texture source).

**Build 322 (1.2.86):** LAN **`/xr`** HTTPS / Enter VR gate dialog — high-contrast text + clearer tunnel hint (was near-invisible white-on-light).

**Build 321 (1.2.85):** LAN **`/`** + **`/browse`** — Cloudflare tunnel textbox + **Update links** rewrites the XR chroma buttons to `https://&lt;host&gt;/xr…` (stored in `localStorage`).

**Build 320 (1.2.84):** LAN **`/xr`** hides the HTML5 `<video>` (texture source only) so the A-Frame plane is the only foreground picture on PC.

**Build 319 (1.2.83):** LAN **`/xr`** XR links use `#working` / `#archive` (no query 404); Working mode seeks to export start (sparse `_working.mp4` from 0:00 is often black).

**Build 318 (1.2.82):** LAN **`/xr?mode=…`** no longer 404s — strip query before route match (`/xr?mode=working` works).

**Build 317 (1.2.81):** LAN monitor XR chroma controls are button-styled on a row under **Show loop player**.

**Build 316 (1.2.80):** LAN **`/xr`** uses a front **`a-video`** plane + native material when Chroma/SBS off (PC-visible); green PIP preview after Launch; Chroma and SBS both off by default.

**Build 315 (1.2.79):** LAN **`/xr`** **Chroma** off by default (enable for green-screen); SBS still on.

**Build 314 (1.2.78):** LAN **`/xr`** video fix — own `THREE.VideoTexture` + per-frame update (was audio-only / black sphere); Chroma / SBS toggles on the overlay.

**Build 313 (1.2.77):** LAN **`/xr`** splits **Working** (root `_working*.mp4`, outside archive) and **Archive folder** into separate playlists/modes (`?mode=working` / `?mode=archive`).

**Build 312 (1.2.76):** LAN **`/xr`** listed working + archive for tap-to-open (later split in **313**); **Refresh list**; **Files** reopen after Launch.

**Build 311 (1.2.75):** LAN **`/xr`** keeps **Loop** and **Working / archive** as separate playlists (toggle on the overlay; choice stored in `localStorage`).

**Build 310 (1.2.74):** LAN **`/xr`** also lists **`_working*.mp4`** and top-level **`archive/`** videos (later split into a separate playlist in **311**).

**Build 309 (1.2.73):** LAN **`/xr`** (alias **`/chroma`**) — Quest Browser WebXR 180° SBS + green-screen chroma player; link **Open XR chroma player** next to **Show loop player** on `/` + `/browse`. WebXR usually needs HTTPS (plain `:8765` HTTP often cannot enter immersive mode).

**Build 308 (1.2.72):** LAN probe notice/button say **Phone Wi‑Fi → www** (was bare Wi‑Fi → www).

**Build 307 (1.2.71):** LAN **Phone Wi‑Fi → www** probe (`POST /wifi_www_probe.json`, `allowsCellularAccess = false`) + monitor button; `status.json` includes `wifiWwwProbe`. Companion quit runs the probe before USB Home and bounces the phone LAN AP on fail.

**Build 306 (1.2.70):** Europe API **1022 Please provide 'code'** is the **wrong datacenter**, not 2FA. Sign-in no longer lets that EU error replace a US result; Europe 1022 retries United States. US API fail still tries WebDAV and can open Browse on 404.

**Build 305 (1.2.69):** Sign-in succeeds when **pCloud API accepts the password** even if WebDAV PROPFIND 404s (same Apache “Not Found” a browser GET gets on `webdav.pcloud.com`). Opens Browse on a bookmark folder, not `/`. No EU wait.

**Build 304 (1.2.68):** Sign-in uses **PROPFIND Depth 1** (same as Browse/export). Depth 0 404’d every path on this account, including `/p_cld_media/` that listed yesterday. Not VPN/2FA — wrong WebDAV depth.

**Build 303 (1.2.67):** Sign-in **404 on `/` is expected** on this account — yesterday’s working session listed `/p_cld_media/…`, not the WebDAV root. After `/` 404s, probe **bookmarks + recent search folders** (same paths export used).

**Build 302 (1.2.66):** Sign-in logs showed **US WebDAV HTTP 404 in ~1s**, then **EU timed out (~15s)** and that timeout was shown as the failure. Restore `/remote.php/dav/` (+ files root) probes; if both regions fail, keep the HTTP error instead of the timeout.

**Build 301 (1.2.65):** pCloud **Sign in** is **WebDAV-only again** (US+EU in parallel). Build 300 waited on REST `userinfo` (plain+digest retries) before WebDAV, so login could hang even when WebDAV was fine. API token still loads in the background after a successful WebDAV login.

**Build 300 (1.2.64):** pCloud **Sign in** tries **REST API login first** (US+EU parallel, 10s) to find the right datacenter, then one WebDAV check — falls back to parallel WebDAV if API is blocked (2FA). Clearer timeout errors name build + VPN.

**Build 299 (1.2.63):** pCloud **Sign in** probes **US and EU in parallel** (not sequential), drops the extra `/remote.php/dav/` hop, removes the 75s UI watchdog, and uses a 12s WebDAV request timeout — login should finish in a few seconds or show a real network/401 error.

**Build 298 (1.2.62):** pCloud **Sign in** uses a fast WebDAV session (15s request timeout, no connectivity wait, no export retries) so login fails quickly on bad networks instead of hitting the 45s UI timeout; outer limit raised to 75s for US/EU probes.

**Build 297 (1.2.61):** WebDAV **HTTP 404** messages are **context-specific** — Paused folder miss no longer mentions `_vanilla_download.*`; sparse export (`_working.mp4`) vs vanilla resume vs Sign in each get their own text.

**Build 296 (1.2.60):** Harden pCloud **Sign in** when WebDAV returns **HTTP 404** — probe `/` and `/remote.php/dav/`, fall back to root list, try both US/Europe datacenters, 45s timeout, clearer 404 text (vs stale export resume).

**Build 295 (1.2.59):** No vanilla remux — keep `_vanilla_download.*` (no `_vanilla_faststart.mp4`, no silent `*_appFast_*` archive). Faststart remux stays on `loop/op_*.mp4` only. Re-export after this build to replace an existing silent `_appFast_` file.

**Build 294 (1.2.58):** Companion multi-select no longer starts the next queued file while the first is still resolving its pCloud folder (that race put #2 on **Paused** and needed a manual Export). Orange banner shows **Starting…** during resolve so it does not wait for the export run to begin.

**Build 293 (1.2.57):** Leaving Browse (Queued / Paused) clears the search field and results so a `Search in Browse` query does not come back when you return.

**Build 292 (1.2.56):** WebDAV walk search cap is **22 s** (`min(10 + 2.5×(roots−1), 22)`). **Unavailable** rows stay that way — opening them does not re-check the saved folder; a later companion export is a new job and does not heal the old row (Remove to drop it). Hits already found still stay on screen if search times out.

**Build 291 (1.2.55):** Unavailable screen uses a grouped list (title, redo-search note, Copy name / Search in Browse / Remove) instead of a tight empty-state stack in the middle of the screen.

**Build 290 (1.2.54):** Browse search **keeps hits already found** when the WebDAV walk times out (previously returned an empty list). Status still notes that not every folder was scanned.

**Build 289 (1.2.53):** If a queued / companion file is missing from its saved pCloud folder, skip it — **no** WebDAV walk and **no** auto-resume from that stale path. The skip stays on **Paused** as **Unavailable** (opens instead of Export): *Redo search and re-export using web companion*. **Copy name** and **Search in Browse** still work (stale exact-name cache is dropped so a move can match). **Move to queued** leaves unavailable rows on Paused. Companion desktop toast on the first rejected ack: `Loop Segments: skipped <name>` (later FIFO skips are Paused-only).

**Build 288 (1.2.52):** Kick LAN export consume on POST so a **202** queue write is not left waiting while the poller is stopped.

**Build 287 (1.2.51):** Clamp resume/checkpoint seeks (duration + 3h sanity) so LAN **Resume export** cannot show bogus 5h+ times from corrupt checkpoints.

**Build 286 (1.2.50):** LAN **Move to queued** no longer shows a confirm dialog.

**Build 285 (1.2.49):** App root tabs split: **Queued** (pending FIFO, own badge) and **Paused** (checkpoints, own badge) — no longer two sections on one tab. **Move to queued** stays on Paused. Shared orange Exporting banner on Browse / Queued / Paused.

**Build 284 (1.2.48):** Paused tab + LAN: **Move to queued** moves all paused rows onto the pending FIFO as **fresh** jobs (drops checkpoints / parked media; releases Pause hold so they auto-start when idle). LAN `POST /paused_exports.json` `{ "action": "queue_all" }`.

**Build 283 (1.2.47):** Ship **AppIcon** (orange dual-segment loop). Packaging hardened in follow-up (`Assets.xcassets` under the app target, not under excluded `Resources/`).

**Build 282 (1.2.46):** LAN WebDAV **`MOVE`** (local rename/relocate under writable `pcld_ios_media/` paths; pipeline slots stay read-only). **Clear media** removes all browsable videos under `archive/` (stamped + unstamped) and leftover root videos — stamp-stripped keeps are no longer immortal. Non-media in `archive/` (e.g. `.ps1` robocopy helpers) is kept.

**Build 281 (1.2.45):** Stronger tap haptics (medium/rigid) and coverage for Browse folder/video rows + toolbar; Export Start/Pause use bordered haptic.

**Build 280 (1.2.44):** Paused tab + LAN: **Clear queue** at top of Queued; **Clear paused** at top of Paused (keeps live export; LAN `POST /paused_exports.json` `{ "action": "clear" }`). LAN Paused is its own collapsed section (not mixed into the playback file list).

**Build 279 (1.2.43):** LAN **Queued exports** (`/` + `/browse`) is collapsed by default (`<details>`); summary still shows the count.

**Build 278 (1.2.42):** Soft-pause for REST/queue resolve no longer holds the pending FIFO — only explicit user/auto Pause does. Failed name resolve **pops that item and drains the next** (expected). **No** phone alert, LAN banner, or companion desktop notify on skip — only `export_trigger.ack.json` (`rejected`) + `search_debug.txt`.

**Build 277 (1.2.41):** LAN `/` and `/browse` show **Queued exports** with per-item **Remove** and **Clear queue** (`POST /export_queue.json` `action=remove|clear`). Stop retries pending-FIFO drain after coordinator cleanup (was a one-shot no-op while still busy). Companion docs: my.pcloud.com **`v`** type filter (5 types, including **Video**) before multi-select Download.

**Build 276 (1.2.40):** Haptic feedback on app button taps (later strengthened in **281**).

**Build 275 (1.2.39):** Fix pending FIFO drain stuck after the first item — soft-paused checkpoints no longer block the queue (only user/auto Pause does). Also avoid draining in the same poll tick that just started an export.

**Build 274 (1.2.38):** Paused tab always shows **Queued** / **Paused** sections (empty state text when none). LAN monitor/browse quick links include **`export_queue.json`** and **`export_pending_queue.json`**.

**Build 273 (1.2.37):** **Pending export FIFO** on the phone (`pcld_ios_media/scripts/export_pending_queue.json`). Companion multi-select archive Download is cancelled → selected `fileid`s resolved → `POST /export_queue.json` (`mode=prepend`, `startFirst=true`). Paused tab shows **Queued** (not started) above **Paused** (checkpoints). Drain on finish/Stop; **user Pause holds** the queue. Interrupt prepends; old pending stays. A **live** export interrupted by `startFirst` / another Download is **soft-paused → Paused** (parked); FIFO keeps draining and does **not** auto-resume that checkpoint — Resume from Paused tab / LAN. Cap **50** pending / **10** paused slots.

**Build 272 (1.2.36):** **Keep Alive** defaults **on** (fresh install / unset preference).

**Build 271 (1.2.35):** Night mode toggle on Export → Appearance (default **on**) and on LAN `/` + `/browse` (Day/Night button; seeds from the app preference, PC can override via `localStorage`).

**Build 270 (1.2.35):** On LAN/WebDAV access, rename legacy `parked/<sha256-fileKey>/` folders to `parked/<filename>/` (from `_parked_meta.json`) so hrefs and PROPFIND match the source name.

**Build 269 (1.2.34):** Stop hiding root `_working.mp4` on LAN/WebDAV while vanilla or transcode is active — list and serve it whenever the file exists on disk. (`loop/op_*.mp4` were never gated by that filter; only missing when not written or cleared.)

**Build 268 (1.2.33):** Park folders use the **source filename** on disk/WebDAV (`parked/MyClip.mp4/`); `fileKey` stays in `_parked_meta.json`. Name collisions get a short `__suffix`. Legacy UUID park folders still restore.

**Build 267 (1.2.32):** LAN paused rows are just **filename link + Resume button** (no repeated name / “paused at” / “(paused)” text). Also included in this ship with 268–269.

**Build 266 (1.2.31):** LAN playback list shows **all** paused exports (same queue as the phone Paused tab), not only clips that have a `parked/` folder — soft-paused root media included.

**Build 265 (1.2.30):** LAN parked playback links show the **source filename** (from `_parked_meta.json`); `href` still points at `parked/<fileKey>/…` on disk.

**Build 264 (1.2.29):** LAN parked links stay visible while idle (not only during export). (Build **269** later stopped hiding root `_working.mp4` during vanilla.)

**Build 263 (1.2.28):** Clear media **deletes** paused/in-progress resume rows (not only flags) and dismisses a stale Paused detail so Resume cannot restart a wiped export; empty display names fall back to the href leaf.

**Build 262 (1.2.27):** LAN playback list shows **Resume export** beside each `parked/` partial (same `start_export` trigger as Browse; uses stored href/folderPath + checkpoint seek).

**Build 261 (1.2.26):** Handoff **parks** root media under **`pcld_ios_media/parked/`** (keeps sparse map; LAN/WebDAV playable) instead of only timestamp-archiving. Resume restores park → root before sparse adopt. Parks prune with the paused queue / Clear media (not archive’s 10-batch prune). (Build **268+** uses source **filename** folders; older builds used `fileKey`/UUID folder names.)

**Build 260 (1.2.25):** Document paused-queue cap: **10** `exportInProgress` slots include the live run, so the Paused tab usually shows **≤9** while exporting (brief flash to 10 on handoff, then oldest dropped).

**Build 259 (1.2.24):** Paused Export screen shows **Resume export** while another file is running (was wrongly treated as “Exporting…”). `isExportActive` matches only the live run, not other paused rows.

**Build 258 (1.2.23):** LAN Browse **Export 0:00** uses `href` again (displayName no longer forces a WebDAV walk). Also sends `folderPath` as backup.

**Build 257 (1.2.22):** Paused rows store **`folderPath`** (one-level PROPFIND before WebDAV walk on resume). Paused queue capped at **10** `exportInProgress` rows (includes the live export → Paused tab typically **≤9** while a run is active; oldest dropped when over cap).

**Build 256 (1.2.21):** Browse keeps only the **latest finished** export pin. All paused / interrupted exports move to a **Paused** tab (badge count). Sparse reconcile no longer wipes other paused rows.

**Build 255 (1.2.20):** In-app **Start export** stays enabled when another file is exporting (label: “pauses current”); random/choose-other-file too. Only disabled for the file that is already running.

**Build 254 (1.2.19):** Fix REST handoff — soft-pause while resolving; archive only after the new target is known. Failed folder/walk no longer destroys the current export (252 regression).

**Build 253 (1.2.18):** LAN monitor + browse pages link **`status.json`**, **`export_trigger.ack.json`**, and **`export_from_folder.json`** (with export logs).

**Build 252 (1.2.17):** Starting a new export (LAN REST or in-app **Start**) **pauses** the current run (checkpoint kept) and **archives** root media to `archive/` before the new job — no longer hard-stops. Prior paused rows stay resumable.

**Build 251 (1.2.16):** **`/export_from_folder.json`** accepts **filename only** (`displayName` / `saveName` without `folderPath`) — phone runs WebDAV walk. Companion should POST `{ "saveName": "…" }` when folder resolve fails (do not require folderPath).

**Build 250 (1.2.15):** If `folderPath` list/match fails on **`/export_from_folder.json`** / `start_export`, the phone falls back to a **filename WebDAV walk** (bookmarks + recent folders — same as Browse search). Prefer a clean `folderPath`; walk is slower and can still miss deep paths.

**Build 249 (1.2.14):** LAN **Export logs** no longer lists `export_latest.txt` / `export_progress.txt` twice (history filter was including the live pointers).

**Build 248 (1.2.13):** **`POST /export_from_folder.json`** — queue export with pCloud **`folderPath` + `displayName`** (phone one-level WebDAV list, no CDN URL). Prefer this over **`/export_from_url.json`** for my.pcloud.com captures (CDN links are IP-bound → often **HTTP 410** on the phone).

## Open in Xcode (requires macOS or cloud CI)

**Option A — XcodeGen**

```bash
cd ios
brew install xcodegen   # on macOS
xcodegen generate
open LoopSegments.xcodeproj
```

No ffmpeg SPM dependency in [project.yml](project.yml).

**Option B — manual**

1. New iOS App (SwiftUI, iOS 17+).
2. Add all files under `LoopSegments/`.
3. Merge [LoopSegments/Resources/Info.plist](LoopSegments/Resources/Info.plist) keys.

## Export (AVFoundation)

- WebDAV: `WebDAVResourceLoader` + Basic auth on `AVURLAsset`
- Passthrough to MP4 when supported: H.264, HEVC (hvc1/hev1) + **AAC audio** when the source has aac/mp4a (manual path was video-only before build 133; export session kept both tracks)
- 60s segments when source is **at/above** the Mbps cutoff (and codec allows); phone alternates **`pcld_ios_media/loop/op_00.mp4`** / **`pcld_ios_media/loop/op_01.mp4`**; sparse in-progress copy **`pcld_ios_media/_working.mp4`**. Below cutoff: LAN preload to EOF only (no segments). **LAN:** **`http://<phone-ip>:8765/`** serves **HTTP** (files, index, Range) **and WebDAV** (PROPFIND for Skybox and other clients). **Quest Skybox:** WebDAV **`admin`** / the app's password (Export screen). PC sync/mount: [../windows/README.md](../windows/README.md). **Dense fill** per minute when segments run.

### On-disk layout (Files app vs LAN)

| Location on phone | Visible in **Files** / **USB** | Served on **LAN :8765** |
|-------------------|--------------------------------|-------------------------|
| **`Documents/Exports/`** | Empty after upgrade (safe to delete in Files) | — |
| **`Library/Application Support/pcld_ios_media/`** — media, **`logs/`** (export logs + `loop_segments_ok.txt` probe) | **No** (sandbox) | Yes as **`/pcld_ios_media/...`** (legacy **`/export_latest.txt`**, **`/logs/export_*.txt`**, **`/loop_segments_ok.txt`**) |

### Export logs (live vs history)

| File | Purpose |
|------|---------|
| **`pcld_ios_media/logs/export_latest.txt`** | **Current run only** — full live log (LAN). Cleared when the next export starts. |
| **`pcld_ios_media/logs/export_progress.txt`** | Last ~12 lines of the current run (small file for PC polling). |
| **`pcld_ios_media/logs/export_<basename>_<local-time>_<status>.txt`** | **Saved history** when a run ends (`completed`, `interrupted`, `paused`, …). Kept across exports (last **40** runs; oldest pruned). |
| **`pcld_ios_media/logs/loop_segments_ok.txt`** | Launch probe (app version + timestamp); refreshed each launch. |

On disk under **Application Support** (not in the Files app). LAN also accepts legacy URLs **`/export_latest.txt`**, **`/export_progress.txt`**, and **`/logs/export_…txt`** (same files).

While a run is active there are **two** live copies (`export_latest.txt` + a temporary `export_<unix>.txt` in the same folder); when the run finishes the unix copy is **renamed** to the descriptive name above. There is **no** `.log` duplicate (legacy `export_latest.log` / `export_session_*` are removed on upgrade). After **pause** (including **2h auto-pause**), the LAN log list hides duplicate `*_paused.txt` rows that match `export_latest.txt` byte-for-byte.

**Start export** archives any finished live log, clears live pointers, and **keeps** history. **Resume** after pause keeps history and on-disk media (no log wipe); checkpoint seek is used even if the Export screen seek UI drifted. **Clear logs** (Export tab) deletes all log files. Copy from LAN **`http://<ip>:8765/pcld_ios_media/logs/…`** (or legacy **`/export_latest.txt`**). On upgrade, logs move automatically out of **Documents/Exports/**.

On first launch after upgrade, existing **`Documents/Exports/pcld_ios_media/`** is moved into Application Support automatically. LAN/WebDAV paths stay **`/pcld_ios_media/...`**. Copy segments over LAN (not Apple Devices USB).
- **Recovery when sparse probe fails:** probes **via pCloud before** creating `_working.mp4` when not resuming a paused sparse export; abandons any stale sparse shell when vanilla/HLS starts. **WMV/MKV/WebM/TS/etc.** skip sparse probe entirely (**HEAD + vanilla fast path**). (1) **Vanilla WebDAV download** first if enabled (default on; **no API token** — works when `gethlslink` fails) → **`_vanilla_download.<ext>`**; (2) **pCloud HLS** only if vanilla is off or failed and estimated bitrate is above the **HLS cutoff** → **`_working_pcloud_transcode.mp4`** (**needs REST token** — see limitation section). Browser shows **WMV** and **TS** in the file list.
- Real-time read pacing (like ffmpeg `-re`); segments cut at **keyframes** (~60s target, not strict wall-clock grid)
- Runs until end of file, **Pause** (checkpoint + files kept), or **Stop** (clears paused state, removes `op_*.mp4`); **per-minute failsafe** skips a failed minute and continues dense-filling **`_working.mp4`**
- **In-app while exporting:** orange **Exporting** bar pinned at the top of **Browse**, **Queued**, **Paused**, and **Export** (export keeps running if you leave Export); **Starting…** while a companion/LAN file is still resolving; row badge **Exporting** on the active file. Paused mid-run files are listed on the **Paused** tab (not in Browse).
- **Keep Alive (default on):** Export tab → **Keep Alive** (above **Exports folder**) → **Keep Alive (lock screen)**. Loops **`KeepAlive_silence.mp3`** from [anars/blank-audio](https://github.com/anars/blank-audio) (see **`KeepAlive_silence-credits.txt`**). **Mix mode** (default) or **Prefer lock screen controls** (exclusive). **Build 225+:** **60-minute** sessions when foregrounded and after export stops; LAN stays up while the loop runs. See **Keep Alive: mix vs lock screen** and **Background / lock screen** below. Not reliable in Low Power Mode.
  - **LAN auth note:** The pCloud LAN proxy endpoints **`/pcloud_list.json`** and **`/pcloud_bookmarks.json`** now require the same Basic auth as WebDAV (**`admin`** / the app's password (Export screen)), since they expose pCloud folder/file names.

### Keep Alive: mix vs lock screen

**Settings scope:** **Keep Alive (lock screen)**, **Prefer lock screen controls**, and **Keep Alive duration** are **app-wide** (`UserDefaults`) — not per export file. Changing them on any Export screen applies to the next foreground session, export, and post-export wind-down.

Both modes run the **same silent MP3 loop** (export, **60-minute** foreground sessions, post-export wind-down). The **Prefer lock screen controls** toggle changes how the app shares iOS audio / Now Playing.

| Setting | Audio session | Lock screen / Control Center | Other music apps |
|---------|---------------|------------------------------|------------------|
| **Keep Alive on** (default, **mix mode**) | `.playback` + **mix with others** | Usually **no** Keep Alive card; Play/Pause may **not** control our loop until reclaimed | Can play **alongside** export/LAN |
| **Prefer lock screen controls** **on** | `.playback` **exclusive** | **Keep Alive** card; Play/Pause stop/start the silence loop | May **stop or duck** other audio; better for unattended locked export |

**Mix mode is not “background only.”** After another app **stops** playing, the app **resumes the loop** and may **reclaim** the Keep Alive card once (`Keep Alive: reclaimed lock screen Now Playing` in **`export_latest.txt`**).

**Long other-app playback (mix mode):** if our loop stays interrupted, export/LAN can drop after ~15–30+ minutes. For long locked exports, enable **Prefer lock screen controls** or avoid long playback in other music apps.

**Lock screen Now Playing text:** **Title** `Keep Alive`, **Artist** `Loop Segments`, short subtitle (`App open` / `Export running` / `Paused` / `Export finished`) — not the pCloud file name.

**Remote control logs in `export_latest.txt`:** `pause from lock screen — loop stopped`, `play — already looping`, `play from lock screen`, `resuming after interruption`, `reclaimed lock screen Now Playing`.

### Background / lock screen (iOS limits)

**Screen timeout while exporting:** with an export **running**, the app clears `isIdleTimerDisabled` so **system Auto-Lock / screen dim** can fire (`ExportAutoLockCoordinator`). Idle browsing (no export) still keeps the screen on in the foreground. After the screen locks, **Keep Alive** is what keeps export + LAN alive — not a forced-on display.

**Do not confuse “export finished” with “iOS killed the app.”** When export **reaches end of file** (or finishes the run), the orange **Exporting** bar goes away and finished root media is moved under **`pcld_ios_media/archive/`**. With **Keep Alive** on, silent audio starts for **60 minutes** whenever the app is **foregrounded** (timer resets each return), and for another **60 minutes** after export leaves the running state (`Keep Alive: session ended (60 min)` in **`export_latest.txt`**). Companion graceful quit **POSTs `/keep_alive.json`** (`action=reset`, build **440+**) to reset that timer to **60 minutes** again before Home / Wi‑Fi probe. A successful **Open on Quest** **POSTs** `action=extend` to **add 60 minutes** to the remaining session. A run of **~34 minutes** that **plays fully from archive** on LAN is consistent with **success**, not background preemption.

**How to tell in `export_latest.txt`:**

| Log / status | Meaning |
|--------------|---------|
| **`completed (end of file)`** / **Reached end of file** | Normal finish — audio stopping afterward is expected. |
| **`Export interrupted`** / status **`interrupted`** | Reader cancelled mid-run (Wi‑Fi drop, app killed, etc.) — resume with **Start export**. |
| **`Auto-pause: … reached`** | In-app cap (Export → **Auto-pause**, default **2 hours**; options 3–150 min). |
| **`Keep Alive: failed`** / missing MP3 | Bundling bug (fixed **build 190+**), not iOS. |
| **`Keep Alive: pause from lock screen`** | Lock-screen Pause reached the app; loop should stop. |
| **`Keep Alive: play — already looping`** | Lock-screen Play while loop already running (normal). |
| **`Keep Alive: resuming after interruption`** | Another app released audio; loop retrying. |
| **`Keep Alive: reclaimed lock screen Now Playing`** | Mix mode: card shown again after other app stopped. |

**Locked-screen risk (still real, but unproven at exactly ~30 min):** iOS *can* suspend apps that are not playing background audio. Early tests *looked* like a ~30 min cutoff when Keep Alive was broken (MP3 not in the bundle) or logs were read as **interrupted** without checking archive playback. Treat **~30 min** as a rough watchpoint, not a confirmed iOS timer.

| Mechanism | What it does | Multi-hour locked export? |
|-----------|----------------|---------------------------|
| **`beginBackgroundTask` / renewal** (`BackgroundTaskKeeper`) | Short grace when the app moves to background (~**tens of seconds** per task; Apple discourages chaining). Used so export can finish a slice of work after lock, **not** to extend runtime by 30+ minutes. | **No** — do not rely on this past a brief transition. |
| **`UIBackgroundModes` → `audio`** + **Keep Alive** | While the app is **actually playing audio** (muted silence loop) with an active **playback** audio session, iOS treats the app like a music player and may keep it running **much longer** than an idle background app. **Keep Alive** starts a **60-minute** loop when the app is foregrounded (toggle on). The **LAN server** (`:8765`) and **export trigger** polling stay up while that loop is playing (including after lock until the timer ends). | **Best effort** — this is the intended path for lock-screen export; still not a guarantee (Low Power Mode, memory pressure, audio interrupted by another app, system kill). |
| **Export auto-pause** (in-app) | Deliberate cap: pauses at checkpoint after the chosen duration (default **2 h**; Export screen picker: 3, 5, 15, 30, 60, 90, 120, 150 min). Log: **`Auto-pause: … reached`** in **`export_latest.txt`**. | N/A (by design). |

**There is no API to request “another 30 minutes” of generic background time.** iOS does not grant stacked 30-minute extensions via `beginBackgroundTask`. Long runs depend on **Keep Alive audio** (and stable Wi‑Fi for WebDAV reads), not on background-task renewal.

**Practical guidance:** **Keep Alive** is **on by default** (build **272+**; Export → Keep Alive to toggle). Use **build 190+** so **`KeepAlive_silence.mp3`** is in the IPA; stay on **Wi‑Fi**; avoid **Low Power Mode**. After a long locked run, confirm **`completed (end of file)`** and archive playback before assuming iOS preemption. If truly interrupted, **Start export** resumes from the checkpoint.

Implementation: `LoopSegments/Services/Export/SegmentExporter.swift`

### Running alongside the iPhone SOCKS server

Loop Segments and the SOCKS server ([iOS-SOCKS-Server](../../iOS-SOCKS-Server/README.md), run in Pythonista) can serve at the same time. Ports: Loop Segments **8765**; SOCKS **9876**, **9877**, **8088**, and its debug page **8766** (copies from before 2026-12-22 used 8765, so update those).

1. **Open Loop Segments first**, with **Keep Alive** and the LAN server on.
2. **Then start `socks5.py` and leave Pythonista in front.** By default it quits when you switch apps or lock the screen, so Loop Segments has to be the one in the background.
3. **Watch the 60 minutes.** Outside an export, Keep Alive stops 60 min after Loop Segments was last in front, and iOS can then suspend it. Opening the app resets the timer but quits SOCKS, so add time from the PC instead (cap 24 h):

```powershell
curl.exe -u "admin:<password>" -X POST "http://<phone-ip>:8765/keep_alive.json" -H "Content-Type: application/json" -d '{"action":"extend","addSeconds":10800}'
```

4. **Start the PC companion before SOCKS.** With the iPhone on USB, the companion (when the LAN page is down or pCloud is not signed in), LAN recovery and `deploy.ps1` can bring Loop Segments to the front, which quits SOCKS. Start SOCKS again afterwards.
5. **Avoid Low Power Mode** and other audio apps; either can end Keep Alive.

**Check:** `http://<phone-ip>:8765/` shows Loop Segments and `http://<phone-ip>:8766/` shows "SOCKS Proxy Debug". If Loop Segments does get suspended, companion Downloads wait in the [pCloud inbox](../DESIGN.md#pcloud-inbox-companion--phone) until you next open it.

## PC sync (LAN — HTTP + WebDAV)

1. On the phone: **LAN server on Wi‑Fi** (export screen; app open on LAN). **Switch file:** **Export random file** / **Choose file…** (Export tab → **Export another file**, above **Exports folder**) — picks another pCloud video at **0:00** from **this folder** (parent of current file) or **bookmarked folders**; starts a **new** export (not an in-run playlist).
2. **URLs:** **`http://<phone-ip>:8765/`** — **light monitor** (playback, logs, resume when paused; status refreshes by itself since build 507, file list by button). **`http://<phone-ip>:8765/browse`** — full page with pCloud folder browser (auto-refresh **60 s** / **120 s** when idle). Also **`status.json`**, **`status_lists.json`**, **GET**/**HEAD** with **Range**, plus **WebDAV** (PROPFIND, PUT/MKCOL/DELETE/**MOVE** under writable `pcld_ios_media/` paths, LOCK, etc.). Use monitor **`/`** during large exports; open **`/browse`** only when you need LAN export-from-folder. Direct **`/export_latest.txt`** is always safe. mDNS: **`http://<iphone-name>.local:8765/`** (Bonjour **`loopsegments._http._tcp`**).
3. **Skybox on Quest:** WebDAV root above, Basic auth **`admin`** / the per-install password shown on the app's Export screen. PC DLNA/copy/mount options: [../windows/README.md](../windows/README.md).

Unattended **pCloud → PC** (no phone LAN): **`Run-SegmentCopy.ps1`** in the sibling **`3d_loop_segments`** repo.

LAN serves **`pcld_ios_media/**`** automatically (all video extensions on disk — `op_*.mp4`, `_working*.mp4`, `_vanilla_*`, WMV/MKV, etc.). **Excluded:** `*.staging.*`, `*.sparse.json`, hidden/temp remux files. **`_vanilla_download.<ext>`** is listed and served **while the WebDAV download runs** (growing file). Export logs live in **`pcld_ios_media/logs/`** (`export_latest.txt`, history, **`search_debug.txt`** when search has run); the LAN index lists **`search_debug.txt`** when on disk (legacy **`/search_debug.txt`** URL still works). Legacy root **`/export_latest.txt`** URLs still resolve. Port **8765**. **Browser / Pigasus / Skybox WebDAV:** same tree (WebDAV hrefs are path-only). On the HTML index, each vanilla / `_working` row has a **plain** link (WebDAV, PotPlayer) and, when export seek **> 0**, a separate **browser #t=** link for Quest-style resume — do not copy the `#t=` URL into PotPlayer or other WebDAV clients.

**PC scripts under `pcld_ios_media/` (WebDAV write):** authenticated **PUT** / **MKCOL** / **DELETE** / **MOVE** (Basic auth **`admin`** / the app's password (Export screen)) can create nested folders, small files (≤ 2 MB per PUT), and rename/relocate on the phone (local **`MOVE`** — no download). Typical homes: **`scripts/`** or **`archive/*.ps1`** (robocopy helpers that use `$PSScriptRoot` next to retained videos). **No server `COPY` yet** — same-folder Explorer paste still GET+PUT over LAN. **Read-only:** `_working.mp4`, `_working.sparse.json`, `_vanilla_*`, `_working_pcloud_transcode*`, everything under **`pcld_ios_media/loop/`**, **`parked/`**, staging/hidden artifacts, and the **`pcld_ios_media`** / **`loop`** folder roots. Example (PowerShell, replace IP):

```powershell
$base = "http://10.0.0.42:8765/pcld_ios_media"
$cred = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes("admin:<password from the app's Export screen>"))
$hdr = @{ Authorization = "Basic $cred" }
Invoke-WebRequest -Method MKCOL -Uri "$base/scripts" -Headers $hdr
Invoke-WebRequest -Method PUT -Uri "$base/scripts/ping.ps1" -Headers $hdr `
  -Body 'Write-Host "from PC"' -ContentType "text/plain"
# Rename on phone (build 282+); Destination must be absolute or path on the same host
Invoke-WebRequest -Method MOVE -Uri "$base/archive/clip_2026-08-01_12-00-00.mp4" -Headers ($hdr + @{
  Destination = "$base/archive/clip.mp4"
  Overwrite = "T"
})
```

### LAN HTTP page (browser control)

Open **`http://<phone-ip>:8765/`** (monitor) or **`/browse`** (full UI) on the same Wi‑Fi. Uses the phone’s pCloud sign-in (not the PC’s). **Keep Alive** (default **on**) → **60-minute** audio session when the app is open (and after export ends); lock the phone to keep LAN + trigger polling for the rest of that timer. If you turn Keep Alive off, keep the app in the foreground for reliable LAN while locked.

#### Page layout

| Page | Contents |
|------|----------|
| **`/` (monitor)** | Export source + resume when paused, static playback/log links, **Refresh status** / **Refresh file list** / **LAN speed test** / **WAN speed test** (~30 s phone↔pCloud) / **Show loop player** / **Open XR chroma player**. Export source, status, queue and pCloud inbox refresh by themselves (build 507+, [below](#lan-auto-refresh)); the file list does not. Link to **`/browse`**. Browsers always get this HTML at **`GET /`** — not an in-page WebDAV folder tree. |
| **`/browse`** | Same middle section as monitor when refreshed, plus **Export random in folder**, **Trim media**, **Clear media**, **LAN speed test**, **WAN speed test**, **Show loop player**, **Open XR chroma player**, **Export from URL**, pCloud folder browser (JSON APIs, not browser WebDAV). File list auto-refresh only when the page was opened with no export running; status refreshes by itself either way (build 507+). |
| **`/xr`** (alias **`/chroma`**) | Separate **WebXR / A-Frame** page: 180° hemisphere + SBS eye split + YUV green-screen chroma (`chroma-stereo-sbs`). **Three playlists** (toggle): **Loop** / **Working** / **Archive** — listing rules below. Tap to open, Refresh list; `?mode=working` / `?mode=archive` / `?mode=loop`. Passthrough toggle clears the sky / canvas alpha. **Does not** replace the 2D loop player. Quest immersive mode typically needs **HTTPS** (not plain `http://phone:8765`). A-Frame CDN load needs internet on the headset once. Transport **FOV** / **In↔Out** zoom — see below. Play/pause: transport button, scene tap, or Quest controller **trigger** in AR/VR (WebXR `select`). |

**`/xr` playlists (build 379+):** lists come from **`status_lists.json`** (`files[]`). The page then filters by mode. If that request fails (build 477+), the page keeps the last good list and retries; only a page that never got a list shows the `op_00` / `op_01` placeholders, without sizes. Shared `/xr` extensions: **`mp4`**, **`m4v`**, **`mov`**, **`webm`**, **`mkv`**. LAN/WebDAV may still list **`wmv`**, **`avi`**, **`ts`**, etc.; those do **not** appear on `/xr`. Quest Browser officially plays **MP4 / WebM / Ogg** (not MKV) — prefer remux to **MP4** for AR.

| Mode | Path | Must meet to show on `/xr` | Sort / cap |
|------|------|----------------------------|------------|
| **Loop** | `pcld_ios_media/loop/` | Direct child `op_<digits>.mp4` / `.m4v` / `.mov` only (not `staging`) | Name order; if none listed, UI still offers `op_00` / `op_01` URLs |
| **Working** (media root) | `pcld_ios_media/` (file next to `_working.mp4`) | Direct child only (no subfolders). Size &gt; 0 on the index. Extension in the shared `/xr` set above. Not `*staging*`, not `*.sparse.json`. **Not** under `loop/` or `archive/`. | `_working.mp4` first, then other `_working*`, then other root videos by name |
| **Archive** | `pcld_ios_media/archive/` | Direct child only (no nested folders). Same `/xr` extensions. Not `*staging*`. Retention stamp (`_yyyy-MM-dd_HH-mm-ss`) is **not** required to list. | Newest first; index caps **32** idle / **8** during export — older archive files stay on disk but stay off the XR list until newer ones age out |

Sparse export seek (start time from `status.json`) applies only to **`_working*`** names, not to other root or archive files.

**`/xr` zoom (build 378+; **In**/**Out** labels in 382+):** both sliders sit on the transport bar under the flat player and can be used together.

| Control | What it changes | Mapping | Closest to |
|---------|-----------------|---------|------------|
| **FOV** | Hemisphere `phi`/`theta` = `180° × value` (0.5–1 → 90°–180°). Full frame remapped onto that shorter arc (not a UV crop). | Degree span of the shell | Angular FOV / arc shrink |
| **Zoom In** ← → **Out** | Pushes the dome along session forward (`−Z`), 0–12. **Left (In)** = closer / larger face. **Right (Out)** = farther / smaller face. Geometry stays a true 180° shell. | Distance between head and shell | **Skybox** / **PLAY’A** Zoom; **not** Gemini’s uniform `object3D.scale` |

Earlier builds labeled these **Arc** / **Dist**, then **Zoom**. Gemini-style uniform mesh scale is **not** used: it fights the inward `scale -1 1 1`, and with the eye at the sphere center it does not match Skybox’s distance zoom.

**`/xr` troubleshooting — left/right out of orientation:** If **Enter VR** shows the SBS eyes wrong (left/right frames out of orientation, swapped, or similarly garbled), leave immersive mode, open the LAN **homepage** (`/` or use **Files** on `/xr`), then open the XR/AR page again and retry **Enter VR**. A full homepage → `/xr` round trip resets the WebXR / texture pipeline better than switching clips alone.

**`/xr` vs Quest Browser fullscreen vs Skybox (AV1):** these are different pipelines.

| Path | What plays the picture | AV1 on Quest 3 |
|------|------------------------|----------------|
| **Skybox** (native app) | Hardware decode → Skybox’s own immersive compositor | Smooth / sharp when the app supports it — no browser WebGL copy |
| **Quest Browser fullscreen → immersive display mode** (manual 180/360 / SBS on the video) | Hardware decode → **browser/OS reprojection** | Also **no** `/xr` blit — closer to native than WebXR mesh |
| **`/xr` Enter VR / Enter AR** (A-Frame + Three mesh dome) | WebGL samples a video texture on a hemisphere (chroma, FOV, Zoom, SBS UVs) | Quest often exposes AV1 as a **gaze tile atlas** to WebGL, so `/xr` runs a **full-frame GPU blit** into a render target, then the dome samples that. Extra copy → can feel softer/heavier than HEVC on the same page or than Skybox / fullscreen display mode |

**AV1 blit long-edge tradeoff (Quest `/xr`):** the blit RT is capped on the long edge (current **6144**; build **384** tried **2048**). Higher = sharper mesh AR/VR when the source is 4K–6K+, more GPU fill/bandwidth and more chance of sluggishness vs HEVC. Lower = smoother but softer. Opaque AV1 without chroma is still better in browser immersive display mode / Skybox (no blit).

`/xr` does **not** use **WebXR Media Layers** (`XRMediaBinding` equirect/cylinder layers) yet. Meta recommends those for efficient immersive video in the browser (compositor path, closer to fullscreen display mode). We stayed on the mesh stack for PC + chroma + custom zoom; Media Layers would be a separate Quest immersive path (chroma would still need the mesh/blit unless redesigned).

**Why chroma needs `/xr` (not browser immersive display mode):** fullscreen immersive display mode and Skybox/Media Layers–style compositors feed the decode into an **opaque** equirect/hemisphere layer — no per-pixel fragment shader — so a keyed color cannot be dropped to transparency (passthrough). Chroma keying needs a mesh (or equivalent) that samples each frame in a shader and discards/blends the key color; that is the `/xr` WebGL path (including the Quest AV1 blit when the browser exposes a tile atlas).

**Fullscreen vs Chroma:** the playback bar **Fullscreen** button always uses the `<video>` in the browser player, even with Chroma on, so keying does not apply there and a green-screen clip shows its green. While fullscreen, the WebGL plane is hidden, and the keyed preview and video uploads to WebGL stop, on Quest and PC. The A-Frame render loop keeps running. Exiting rebinds the preview at the current position. Chroma still applies to the flat preview, AR and VR.

**A-Frame version (locked at 1.6.0):** (since build 444 the editable copy is `quest_tools\xr\aframe.min.js`; replace it there and run `Sync-QuestXrEngine.ps1`) `/xr` runs the A-Frame file bundled in the app, `Resources/aframe.min.js` (build 419+), served from `/xr-assets/aframe.min.js`. Rebuilding never changes it, and a new A-Frame release does not reach the app until someone replaces that file, so it stays on 1.6.0 on purpose. Several fixes depend on how 1.6.0 and its three.js (super-three 0.164) behave: the first-VR-after-AR repair (`xr-enabled-fixed`, build 408), the Quest eye layers (406) and the canvas texture reset (409). To upgrade: download the new `aframe.min.js` from `aframe.io` and the npm package, check the code matches, replace the file, update the version and checksum in `aframe-LICENSE.txt`, then retest `/xr` on the headset (AR then VR, Chroma on and off, Fullscreen) before shipping.

**AR/VR exit vs flat playback:** immersive and the flat player share one `#chroma-stream` `<video>`. Leaving AR/VR suspends the AV1 blit and defers RT dispose. After an AV1 blit in the session (`sawAv1Tex`), exit **pauses** and keeps flat on the **canvas** path — a poisoned VideoTexture was killing Quest Browser on exit. Otherwise exit does not pause, so flat keeps playing. **Files** (home overlay) hard-stops (`pause` + clear `src`). Tip: pause in AR before exit on heavy AV1 when you can.

**Quest VR SBS:** **Enter VR** puts the left dome on layer 1 and the right dome on layer 2 (build 406+). **Enter AR** does the same since build 444 (**SBS 3D** off = one picture to both eyes, in VR and AR). Build 345 had kept AR mono because layers 1/2 blanked Quest AR video while the code still edited the XR cameras by hand; build 406 stopped that, and 3D AR was tested on Quest 3 (2026-11-22: 3d_playlist_local's PC XR page and this app's build 444 `/xr`).

**`/xr` debug:** the page POSTs a ring buffer to **`/xr_debug.json`** (LAN login, build 424+) (also under monitor quick links). `GET /xr_debug.json` returns `{ lines, snapshot }`. Skill: `.cursor/skills/xr-debug/`.

**Why no pCloud browser on `/`?** **`/`** is kept lightweight during export (only the small `keep_alive.json` / `status.json` polls, no `pcloud_list.json` traffic). Media rows use normal **`href`** links (new tab during export) for **HTTP GET** of files on the phone. **WebDAV folder browsing** in a **browser** is not implemented at **`/`** — use **`/browse`** for pick-export-from-folder, or point **PotPlayer / Skybox** at **`http://<ip>:8765/`** (those clients send WebDAV headers and get **PROPFIND** XML at **`GET /`**, not the monitor HTML).

| Area | Contents |
|------|----------|
| **Top** | Export source bar — *Exporting* / *Paused export* / *Last export* + filename. **Start export** while paused (resume). Pause/stop are in-app only — not on the LAN page. |
| **Keep Alive line** (build 446+) | Under the export source bar on `/` and `/browse`: `59:00 left (ends 02:56 AM)` (orange under **10 min**), `export running — auto-stops in …` or `on until the export ends`, `off` / `stopped` in red, `· paused from lock screen`. Has its own poller (`keep_alive.json` every **15 s**, 1 s local tick), so it stays live on `/` during export. Since build 507 the same poll also triggers the status refresh (next row). The end time is computed on the viewing device's clock, so phone/PC clock skew does not matter. If the phone stops answering, the countdown keeps running with `· last update … ago`. |
| <a id="lan-auto-refresh"></a>**Automatic status refresh** (build 507+) | `/` and `/browse` run **Refresh status** by themselves when the 15 s Keep Alive poll shows a change (export source, queue, last request, pCloud inbox), at every poll while an export runs, and when the tab comes back into view. Nothing is fetched while the tab is hidden, and only the Keep Alive poll while nothing changes. A **pCloud inbox:** line above **Queued exports** shows a request still being looked for, or why it could not be read (WebDAV outage, not in pCloud yet, sign-in); it is hidden when the inbox is fine. |
| **Pending banner** | Shown while a trigger is in flight (switching source, resume, random, trim, clear). Export buttons disabled until the phone acks. **Trim media** / **Clear media** disabled while `exportSource.phase` is **running** (same as in-app; phone rejects those until export stops). **LAN speed test** stays available during export (pCloud fetch is cellular; the probe is Wi‑Fi LAN). |
| **Middle** | Playback status + **Show loop player** (hidden by default) + **On phone (playback)** — **media links first** (`pcld_ios_media/…`, `loop/`, capped `archive/`), then **Export logs (newest first)** in a scroll panel (~5 rows). Lists come from **`status_lists.json`** (manual on `/`, auto on idle `/browse`). Legacy URLs `/export_latest.txt` and `/logs/export_*.txt` still work. |
| **Loop player** | Toggle **Show / Hide loop player**. Single HTML5 `<video>` cycles `pcld_ios_media/loop/op_*.mp4` (skips `*.staging.*`; playlist from `status_lists.json`). **Speed** steps **0.7×–1.3×** in **0.1** increments, plus **0.85×**, apply to every segment; stored in `localStorage`. No autoplay — Play starts pull; **Hide** pauses and clears `src` (stops LAN bandwidth). Brief gap between minutes (not dual-buffer gapless). Separate link **Open XR chroma player** → **`/xr`**. |
| **XR chroma player** | **`/xr`**: WebXR theater for green-screen VR180 SBS. **Loop** / **Working** / **Archive** — see **`/xr` playlists** above. Prefer Quest **chrome://flags** insecure-origin + LAN `http://` XR buttons. Optional Cloudflare quick-tunnel lives in a collapsed **Advanced** section at the bottom of **`/`** / **`/browse`** (POST **`/xr_tunnel.json`**). While it runs, the tunnel exposes the whole phone server at a public URL, so close it when done. The PC script is deprecated and asks for confirmation. |
| **Bottom** (`/browse` only) | **Export random in folder**, **Trim media**, **Clear media**, **LAN speed test**, trigger status — then **↑ Up** / path / **Refresh** / bookmark; bookmarked folders, folder grid, file list, sort by **name / size / date**. Below that: **Export from URL** (HTTP(S) URL + save name → same vanilla → segments pipeline as browse Export). |

#### JSON APIs (GET unless noted)

| Path | Purpose |
|------|---------|
| **`/status.json`** | Live state: `exportSource`, optional `lanLive` (slim during export), `playbackStatusHTML` when idle. File lists deferred to **`status_lists.json`**. |
| **`/status_lists.json`** | `playbackListHTML`, `exportLogsListHTML`, capped `files[]` (active + recent archive + logs). |
| **`/pcloud_list.json?path=/Folder/`** | pCloud folder listing (directories + video files). |
| **`/pcloud_bookmarks.json`** | Bookmarked folders — **same set as Browse bookmarks in the app**. |
| **`/pcloud_bookmarks.json`** (PUT, Basic auth) | Toggle bookmark: `{ "action": "toggle", "listingPath": "/…/", "displayName": "…" }`. |
| **`/export_from_url.json`** (PUT or POST, Basic auth) | Queue **Export from URL**: `{ "url": "https://…", "saveName": "clip.mp4", "id": "<optional uuid>" }`. Returns **202** `{ status: "queued", … }`. Phone picks it up like other triggers (~2s). For pCloud files prefer **`/export_from_folder.json`** (avoids CDN IP binding). |
| **`/export_from_folder.json`** (PUT or POST, Basic auth) | Queue **Export from folder/filename**: `{ "folderPath"?: "/Videos/MyFolder/", "displayName": "clip.mp4", "seekMs"?: 0, "id"?: "…" }`. Returns **202**. With `folderPath`: checks that exact file (482+), then a one-level PROPFIND only if needed — miss → **Unavailable** on Paused, ack `rejected` (no walk, 289+). **Without `folderPath`:** WebDAV filename walk only. `saveName` / `name` alias `displayName`. Used by [`windows/pcloud_web_companion`](../windows/pcloud_web_companion) — when folder resolve fails, POST `{ "saveName": "…" }` (omit folderPath). |
| **`/export_queue.json`** (GET, PUT or POST, Basic auth) | **Pending FIFO** (not Paused): enqueue `{ "mode"?: "append\|prepend\|replace", "startFirst"?: true, "items": [{ "folderPath"?, "displayName", "seekMs"?, "id"? }] }` → **202**. Or manage `{ "action": "remove", "id" }` / `{ "action": "clear" }` → **200**. LAN `/` + `/browse` list the queue with **Clear queue** at the top + per-item **Remove**. `status.json` always includes `pendingExportQueue`. **`startFirst` while busy:** soft-pauses the live run → **Paused** (parked); new items prepend; drain continues. That interrupted clip is **not** auto-resumed when the FIFO empties — Resume manually. Drain waits while the first item is still resolving its folder (294+) so a 2-file batch cannot start #2 early and then park it on Paused. **Resolve miss (289+):** item popped → ack `rejected` → next drains; skip appears on **Paused** as **Unavailable** (not vanished). Companion toast on the **first** batch ack: `Loop Segments: skipped <name>`. |
| **`/paused_exports.json`** (GET or POST, Basic auth) | **Paused checkpoints** (not Queued). GET lists count + HTML. POST `{ "action": "clear" }` → **200** clears paused rows / parked media (keeps a live export). POST `{ "action": "queue_all" }` → **200** moves available paused → Queued as fresh jobs (no `seekMs`; drops checkpoints / parked; releases Pause hold; live export kept; **Unavailable** rows stay on Paused). POST `{ "action": "queue_selected", "fileKeys": ["…"] }` → **200** same as `queue_all` but only those rows (**400** if `fileKeys` empty). LAN **Clear paused** / **Move to queued** / **Queue selected** use these. |
| **`/lan_throughput.json`** (GET or POST, Basic auth) | **LAN speed test** sidecars (`loopsegments-lan-throughput/v1`). **GET** returns the last written recommendation (or **404** help JSON). **POST** `{ measuredMbps }` or `{ transferredBytes, elapsedSeconds }` (+ optional `sourceUrl` / `sourcePath` / `note`) → phone writes the same three files as PC Measure under `pcld_ios_media/` (`scripts/lan_throughput.json`, `archive/lan_recommended_segment_bitrate.json`, root `lan_recommended_segment_bitrate.json`). Recommendation = floor(Mbps × 0.8) clamped 5–100. **`measureMethod`: `http-lan-page`**. Monitor **`/`** and **`/browse`** **LAN speed test** buttons: **5×** streamed browser Range GET (up to **64 MB** each ≈ **320 MB** total; same file, prefer `archive/` ≥ **8 MB**) → **median** Mbps → POST (needs ≥3 successes). HTTP-only — **no** rclone mount leg and **no** other-router reboot (use companion / `Measure-LoopSegmentsLanThroughput.ps1` for those). **`/wan_throughput.json`** (GET/POST): phone WAN probe — random pCloud video ≥**375 MB** (30 s × 100 Mbps), ~30 s Range GETs → Mbps on the LAN page; companion POSTs at startup. |
| **`/wan_throughput.json`** (GET or POST, Basic auth) | **WAN speed test** (build 439+). **GET** returns the last result (Mbps, and the clip it used: `displayName` / `sourcePath` / `folderPath`). **POST** `{ "folderPath"?: "/…/" }` runs one ~30 s pCloud Range test (**409** while one is running). When the folder listing fails or stalls 8 s, it reuses one of the last 10 successfully downloaded videos and `folderPath` reads `recent downloads` (build 486+), else a big video from the search cache, `folderPath` `search cache` (build 493+). |
| **`/keep_alive.json`** (GET or POST, Basic auth) | **Keep Alive** state (build 440+). **GET** `{ enabled, active, loopPlaying, exportSession, sessionDurationSeconds, sessionEndsAt?, sessionRemainingSeconds?, exportTimeoutEndsAt?, exportTimeoutRemainingSeconds?, lastStartError?, pageState, exportActive }` (`pageState`, 507+: an opaque text that changes when the LAN page's status would). `session*` = the non-export auto-stop (60 min after foreground / export end / reset). `exportTimeout*` (446+) = only while an export runs and Export → Keep Alive timeout is not *Until export ends*. **POST** `{ "action": "reset" }` (default) → fresh **60 min**; `{ "action": "extend", "addSeconds"?: 3600 }` → adds to the time left (cap **24 h**). Both skip the timer while an export owns Keep Alive. The LAN page's Keep Alive line reads this. |
| **`/xr_tunnel.json`** (GET; PUT/POST with Basic auth) | Optional Cloudflare quick-tunnel host (LAN page **Advanced** section). **GET** `{ host, httpsBase, xrUrl }`. **POST/PUT** `{ "host": "…" }` (empty clears). Prefer Quest flags + plain LAN HTTP when possible. **Build 443+:** the phone refuses (**421**) any DNS host name in `Host` except this saved one, so save the tunnel host before using the tunnel URL. |
| **`/pcld_ios_media/scripts/export_trigger.json`** (PUT, Basic auth) | Export control command (see below). Parent `scripts/` folder is **auto-created**. |
| **`/pcld_ios_media/scripts/export_trigger.ack.json`** (GET) | Last trigger result. |

**Why run LAN speed test from Quest (phone → Quest HTTP)?** Hybrid / `3d_playlist_local` encode bitrate is meant for **headset play** (phone or PC → Quest), not for phone→PC sync. A **PC browser** probe measures the easier phone→PC hop and often **over-recommends** Mbps that Skybox/AirScreen still cannot sustain. Opening **`http://<phone-ip>:8765/`** in the **Quest browser** and tapping **LAN speed test** times **phone → Quest** Wi‑Fi (usually the stricter hop when both ends are wireless STAs). The button runs **5×64 MB** transfers (~**320 MB** total) and POSTs the **median** (single-shot Wi‑Fi samples swing a lot). Use that (+ 80% headroom sidecar) as a **conservative encode ceiling** for Quest-bound segments. Still bulk Range, not Skybox WebDAV/AirScreen streaming — capacity headroom, not a perfect playback mimic. Prefer a PC Measure run when you need mount timing or other-router reboot recovery.

**`status.json` — notable fields:**

- **`exportSource`** — `{ "phase": "running"|"paused"|"finished", "displayName", "label" }` (matches the top bar in the app and on the page).
- **`playbackStatusHTML`**, **`playbackListHTML`**, **`exportLogsListHTML`** — on **`status_lists.json`** (or manual refresh on `/`). **`playbackListHTML`** = media + capped **`archive/`** (newest first; **8** rows during export, **32** when idle). During export, media/archive rows use **real `href`** with **`target="_blank"`** (copy link, middle-click; monitor page stays open). Browser **prefetch** and full GET of large media without **Range** are still blocked server-side during export; **`_working.mp4`** can also return **503** if the requested **Range** is not dense on disk yet — use **`loop/op_*.mp4`** or wait. WebDAV (PotPlayer) is unchanged.
- **`lanLive`** — while export is active: `playableStatusLine` + **`dashboardLines`** (duration, elapsed, bitrate, WAN Mbps, dense-fill %, …). Updated about every 15 s on **`/`** (build 507+), or at once with **Refresh status**. Idle **`/browse`** includes the same metrics inside **`playbackStatusHTML`**.
- **`listsDeferred`** — `true` on **`status.json`**; fetch lists via **`status_lists.json`**.
- **`workingSourcePlayback`** \| **`vanillaDownloadPlayback`** \| **`pcloudTranscodedPlayback`** — mode-specific sparse/vanilla/HLS hints.
- **`files`** — servable export paths with `bytes` / `modified`.

#### Export trigger protocol

**PUT** `pcld_ios_media/scripts/export_trigger.json` with Basic auth **`admin`** / the app's password (Export screen). The phone deletes the file after reading it and writes an ack. The PUT wakes the phone's trigger poller right away; a trigger still unread after 5 min is dropped (ack status `expired`) rather than started late.

```json
{
  "version": 1,
  "command": "start_export",
  "folderPath": "/Videos/",
  "displayName": "example.mp4",
  "seekMs": 0,
  "id": "550e8400-e29b-41d4-a716-446655440000"
}
```

Or with a known WebDAV path `href` (phone-relative path, not a PC/CDN URL):

```json
{
  "version": 1,
  "command": "start_export",
  "href": "/Videos/example.mp4",
  "displayName": "example.mp4",
  "seekMs": 0,
  "id": "550e8400-e29b-41d4-a716-446655440000"
}
```

| `command` | Behavior |
|-----------|----------|
| **`start_export`** | Export from `seekMs`. Prefer **`folderPath` + `displayName`** (or `saveName`): phone checks that exact file (482+), else lists that folder once and matches the filename. If that one-level list/match fails, **do not walk** (289+) — mark **Unavailable** on Paused, ack `rejected`. **Without `folderPath`:** filename WebDAV walk (bookmarks + recent folders). Or pass **`href` + `displayName`**. If both folder and `href` are present, **folder resolve wins**. If an export is running: **soft-pause** immediately (media kept), resolve the new target, then **park + start** only on success — a failed resolve leaves the previous export paused. Soft-paused title stays on **Paused** until **Resume** / **`resume_export`** — FIFO drain does **not** auto-resume it. Same handoff as in-app Start when the new job actually begins. |
| **`start_export_random`** | Random video in `folderPath` or `pool` (`same_folder` \| `bookmarks`). **Auto-pauses** + archives any running export first. LAN **Export random in folder** uses the **current browse path only** (one WebDAV `PROPFIND` level — videos in that folder, not subfolders). Bookmarks pool lists each bookmarked folder the same way (non-recursive). |
| **`resume_export`** | Resume the most recent **paused** export from its checkpoint (`href` / `displayName` optional). LAN page **Start export** button only. |
| **`trim_media`** | Same as **Trim media (keep last 2)** (rejected while export running). |
| **`clear_media`** | Same as **Clear media** — deletes active root videos, all **videos** under `archive/` (stamped + unstamped), `parked/`, `downloads/`, `loop/` (rejected while export running). Keeps non-media in `archive/` (e.g. `.ps1`). |
| **`download_url`** | Starts a full export from HTTP(S) `url` using `saveName` as display name (same pipeline as browse Export: vanilla download → 60s segments → archive). **Auto-pauses** + archives any running export first. For **pCloud CDN / publink** URLs (often IP-bound → **HTTP 410**), prefer **`/export_from_folder.json`** / `start_export` with `folderPath` instead. |

Triggers are polled while the app is **foreground**, **exporting**, or **Keep Alive** is playing (~2s). Optional fields: **`pool`**, **`folderPath`** (for random / folder resolve), **`url`** / **`saveName`** (for download; `saveName` also aliases `displayName` for folder resolve), **`id`** (UUID — duplicate ids are ignored).

**Ack** (`export_trigger.ack.json`): `{ "receivedAt", "command", "status", "message", "triggerId" }` where **`status`** is `accepted` \| `rejected` \| `ignored`. Phone-side folder resolve misses (single **`/export_from_folder.json`** / `start_export` **or** a FIFO item with `folderPath`) write **`rejected`** and park an **Unavailable** row on **Paused** (289+; no alert/banner). Queue: item already popped → next drains. Single request: nothing starts (if an export was running, soft-pause leaves it paused). Companion toast on the **first** rejected ack: `Loop Segments: skipped <name>`. Later FIFO skips are Paused-only — poll ack or `search_debug.txt`. LAN Export buttons that poll ack can show `rejected` in the page status line.

Example (PowerShell) — **Export from folder** via REST (preferred for pCloud):

```powershell
$base = "http://10.0.0.42:8765"
$cred = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes("admin:<password from the app's Export screen>"))
$body = @{
  folderPath = "/Videos/MyFolder/"
  displayName = "clip.mp4"
  seekMs = 0
  id = [guid]::NewGuid().ToString()
} | ConvertTo-Json
Invoke-WebRequest -Method POST -Uri "$base/export_from_folder.json" `
  -Headers @{ Authorization = "Basic $cred"; "Content-Type" = "application/json" } -Body $body
Invoke-RestMethod -Uri "$base/pcld_ios_media/scripts/export_trigger.ack.json" `
  -Headers @{ Authorization = "Basic $cred" }
```

Example (PowerShell) — **Export from URL** via REST:

```powershell
$base = "http://10.0.0.42:8765"
$cred = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes("admin:<password from the app's Export screen>"))
$body = @{
  url = "https://example.com/clip.mp4"
  saveName = "clip.mp4"
  id = [guid]::NewGuid().ToString()
} | ConvertTo-Json
Invoke-WebRequest -Method POST -Uri "$base/export_from_url.json" `
  -Headers @{ Authorization = "Basic $cred"; "Content-Type" = "application/json" } -Body $body
# Optional: poll ack
Invoke-RestMethod -Uri "$base/pcld_ios_media/scripts/export_trigger.ack.json" `
  -Headers @{ Authorization = "Basic $cred" }
```

Example (PowerShell) — pCloud **start_export** via trigger file:

```powershell
$base = "http://10.0.0.42:8765"
$cred = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes("admin:<password from the app's Export screen>"))
$body = @{
  version = 1
  command = "start_export"
  folderPath = "/Videos/"
  displayName = "example.mp4"
  seekMs = 0
  id = [guid]::NewGuid().ToString()
} | ConvertTo-Json
Invoke-WebRequest -Method PUT -Uri "$base/pcld_ios_media/scripts/export_trigger.json" `
  -Headers @{ Authorization = "Basic $cred"; "Content-Type" = "application/json" } -Body $body
```

**Hostnames:** Use the **LAN IP** from Export (`http://<phone-ip>:8765/`, e.g. `10.0.100.10` on the MR5100). The IP depends on the app setup, so don't hard-code it. On the PC it's `phoneLanHost` in `loop-segments-windows.json`; `windows\setup\Set-LoopSegmentsLANHost.ps1` reads it from the phone over USB ([../windows/README.md](../windows/README.md)). A DNS name for the phone only works on a router that gives it its address.

A router can only learn the phone's name from the phone's DHCP request (option 12, the hostname). A pktmon capture on the MR6500 (2026-11-22) shows what iOS sends:

| Private Wi-Fi Address | DHCP hostname iOS sends |
|---|---|
| On (random hardware address) | `iPhone` |
| Off (real hardware address) | short form of Settings → About → Name (e.g. `dsouzaatsiPhone`) |

Both Netgear routers answer DNS under the domain `routerlogin.net` and register DHCP names (the PC shows up as `Ankit-S5406S` on both):

| Router | Phone's Wi-Fi config | Name lookup |
|---|---|---|
| **MR6500** `192.168.2.1`, SSID `ATT-WIFI-3pKe` | DHCP | **Works**: `http://iphone:8765/` (private address on) |
| **MR5100** `10.0.100.2`, SSID `ATT-WIFI-5pmY_5GHz` | **Manual IP (e.g. `10.0.100.10`, set by the app setup), no gateway** (cellular-first: LAN over Wi-Fi, internet over cellular) | **Impossible**: with a manual IP there's no DHCP request, so no name. Use the IP. |

- **`iphone:8765` (MR6500 only):** a bare name skips Clash fake-IP and passes the server's Host check. Caveats:
  - A second iPhone with Private Wi-Fi Address on sends the same `iPhone`, so the two clash.
  - Old leases leave stale entries. For example, `dsouzaatsiPhone` kept pointing at a dead `192.168.2.29` after the phone switched back to a private address.
- **On the MR5100,** devices only resolve the router's names if the router hands out itself as DNS. Its LAN DNS was a custom `8.8.8.8` and is now auto. The MR5100 also passes lookups it can't answer to the MR6500, so it can return the MR6500's (possibly stale) entries.
- **PC Wi-Fi profiles with a manual DNS** (`8.8.8.8`, shown as `ProfileNameServer` in the registry) ignore the router's DNS. Set DNS server assignment to Automatic (DHCP) for names to work.
- **With Clash TUN on,** even DNS sent straight to the router, and LAN traffic, can go into Mihomo (`198.18.x.x` answers). Check `Find-NetRoute <router-ip>` before trusting a probe from the PC.
- **`.local` (Bonjour) doesn't work:**
  - Quest OS (Android) can't look up `.local` names in the browser.
  - On the PC, Clash/Mihomo TUN takes multicast (`224.0.0.0/4`), so Bonjour lookups fail; see [../../env_setup/Clash/README.md](../../env_setup/Clash/README.md).
  - The app can't show the right `.local` name: since iOS 16, `UIDevice.current.name` returns "iPhone" without Apple's device-name entitlement, while the phone announces `<name>-iPhone.local`. The Export screen therefore shows only the LAN IP (its old "About → Name" and "Optional .local URL" rows were removed).
- **`iphone.routerlogin.net` doesn't work:**
  - Clash fake-IP answers names with a dot with a `198.18.x.x` address.
  - `isAllowedRequestHost` (DNS-rebinding guard) refuses that name with **421 Misdirected Request**. It accepts only IP addresses, `localhost`, `.local`, names without a dot, and the saved tunnel host.

PC mount/probe scripts: [../windows/README.md](../windows/README.md).

### `_working.mp4`: browser scrubber vs export logs

`_working.mp4` is **sparse**: the file size and MP4 index at EOF make the browser **scrubber show the full movie duration** (you can drag near the end) even when most of the middle is still empty. **Only dense byte spans** play on LAN — not the scrubber position alone. **Mbps cutoff** (Export UI, default ~35): at or below → **no** `op_*.mp4` (LAN preload on `_working.mp4` or vanilla download only). **At or above** → 60s segments to `loop/op_*.mp4` when codec allows — **LAN server can stay on** (`http://&lt;phone-ip&gt;:8765/`). High-bitrate segment mode uses minimal `_working` prefetch (export cursor only). Each dense fill pauses prefetch briefly. **Seek &gt; 0:** export cursor and **`loop/op_*.mp4`** start at the seek (e.g. **10:00** → first segment ~10:00–11:00; **not** 0:00–9:59 as `op_*.mp4`). **`_working.mp4`:** dense fill from the seek forward first; wall clock **before** seek is separate:

| Mbps vs cutoff | 0:00 → seek (e.g. 0:00–9:59 before 10:00) on `_working` |
|----------------|--------------------------------------------------------|
| **Below cutoff** (preload only) | **Filled first** from pCloud, then toward EOF (no `op_*.mp4`). |
| **At/above cutoff** (60s segments, typical high-bitrate HEVC) | **Background “LAN prefix”** while segment export is idle (minute windows pause it). **Best-effort** — may lag or not finish before export ends. ~**45s preroll** before seek is filled for decode at the start point. |

Resume/checkpoint track from the seek forward only. Export logs and **`http://&lt;phone-ip&gt;:8765/`** show **`LAN playable till 12:34, exported 11:00, started 10:00`** (also in `status.json`).

Export logs with **`@ X Mbps`** mean a **pCloud** range read (dense fill or, for mid-file minutes, passthrough while the window is not dense yet). After a minute is dense on `_working.mp4`, the app uses **disk passthrough** for that segment (no second pCloud read for the same window). **Pause** keeps checkpoint + `_working.mp4` + `loop/op_*.mp4`. **Stop** clears paused state, removes `loop/op_*.mp4`, archives root copies to `archive/`. **Export completes** copies root media into `archive/` but **keeps** the same paths on LAN (`_working.mp4`, `_vanilla_download.*`, etc.) so WebDAV players are not broken mid-playback.

**Media retention:** Only **playable video** at `pcld_ios_media/` root is archived. Sidecars (`_working.sparse.json`, `_vanilla_download.meta.json`, `_export_retention_source.json`) stay unstamped and are **deleted** when media is **moved** off root (new export / Stop). Finished copies go under **`archive/`** as **`<pCloud-basename>[_3D_<nK>]<local-time>.<ext>`** (device timezone; legacy `*_appFast_*` names still prune as one batch), not pipeline slot names like `_working.mp4`. **`loop/`** is not archived. A **fresh** Start export archives any existing root media first; **LAN resume** (`continueLANExport`) does not.

**Vanilla MP4/MOV/M4V:** WebDAV fills `_vanilla_download.*` while bytes arrive. LAN and segments use that file. The app does **not** remux a `_vanilla_faststart.mp4` sidecar (older builds did; leftover sidecars are deleted on the next vanilla start).

**Multiple root media files (same export):** Usually **one** playable file at root after a path finishes (sparse → `_working.mp4`; transcode → `_working_pcloud_transcode.mp4`; vanilla → `_vanilla_download.*`). You can still get **2+** archivable root videos when:

| # | Scenario | What’s on disk | Notes |
|---|----------|----------------|-------|
| **1** | Vanilla download **in progress** | `_vanilla_download.*` | Growing file; LAN serves it as bytes arrive. |
| **2** | **Stop** / handoff during **(1)** | Partial `_vanilla_download.*` | One archive timestamp batch. |
| **4** | **Sparse + kept vanilla** (below) | `_working.mp4` + `_vanilla_download.*` | Rare; see **Sparse + vanilla overlap**. |

**Fresh export vs LAN resume:** Any **new** Start export (not `continueLANExport`) **moves** existing root media into `archive/` first (including leftovers from a **paused** or **interrupted** run), then starts the new job. **Handoff** to another title **parks** the prior root set under **`pcld_ios_media/parked/<filename>/`** (media + sparse sidecars; LAN/WebDAV; `fileKey` in `_parked_meta.json`) instead of only a timestamped `archive/` copy — resume of that paused title **restores** park → root then sparse-adopts. **LAN resume** (`continueLANExport` — same title paused: checkpoint &gt; ~0.25 s **or** partial `_vanilla_download.*` for that file) keeps `_working` / `loop/` / vanilla on disk (or restores from `parked/`) and does **not** archive first; WebDAV vanilla fill still resumes from the last byte via `_vanilla_download.meta.json`.

**Sparse + vanilla overlap (case 4):** At the start of **every** export, `syncVanillaDownloadWithExportItem` runs. If a partial or complete `_vanilla_download.<ext>` already exists for the **same** pCloud `fileKey` + size (e.g. an earlier vanilla attempt or interrupted vanilla download), that file is **kept** so WebDAV download can resume (`_vanilla_download.meta.json` is never pruned as a “stale copy”). After auto-pause, use **Start export** / **`resume_export`** (not a fresh **`start_export`** on another title) so `continueLANExport` keeps partial bytes. A **sparse** export on the same title does **not** delete that vanilla copy (`abandonSparseWorkingForRecovery` only runs on the vanilla/HLS recovery path, not on a successful sparse probe). So you can have **`_working.mp4`** (sparse mirror) and **`_vanilla_download.*`** (dense partial/full copy) at the same root. Both stay listed/served on LAN and WebDAV when present. **Finish** can **copy both** into `archive/` (same timestamp batch, two filenames from the pCloud basename). To avoid overlap: **Stop** or start a **fresh** export (archives first), or **Clear media**.

**`loop/op_*.mp4`** are separate and never counted as root retention media.

| Step | What happens |
|------|----------------|
| **New export** | Prior active root files **moved** into `archive/`; auto-prune keeps **10** newest batches |
| **Export finished** | **Copy** to `archive/` (root `_working*` / `_vanilla_*` / transcode **stay on LAN**); `loop/` unchanged. Same root slot is **not** copied again on Stop or fresh Start — only removed from root if already retained. |
| **Stop** (in-app only) | `loop/` removed (+ Photos when enabled); active root files **moved** into `archive/` |
| **Trim media (keep last 2)** | Deletes older `archive/` batches; active unstamped root slot + `loop/` unchanged |
| **Clear media** / **`clear_media`** | Removes active root videos, **all browsable videos** under `archive/` (stamped + unstamped — stamp-stripped keeps are not immortal), `parked/`, `downloads/`, `loop/` segments, and **deletes** paused/in-progress resume rows (Paused tab empties). **Keeps** non-media under `archive/` (e.g. location-dependent `.ps1` robocopy helpers) and does not touch `scripts/` or logs |

**Filename pattern:** `<pCloud-basename>[_3D_<nK>]yyyy-MM-dd_HH-mm-ss.<ext>` under **`pcld_ios_media/archive/`**. Example: `archive/MyMovie_3D_4K_2026-05-22_14-30-52.mp4`. Legacy `*_appFast_*` / `_working_*` / `_vanilla_*` archive names are kept if already on disk. Prune/trim batches still key on the timestamp only (`_appFast_` does not split batches).

**`_3D_<nK>` tier** (only when **n > 2**): inferred from video dimensions before archive (probes active root media). Full **side-by-side** uses **coded width**; flat/other uses the **longer** edge.

| Reference width (px) | Label |
|----------------------|--------|
| 7680+ | 8K |
| 7168-7679 | 7K |
| 6144-7167 | 6K |
| 5120-6143 | 5K |
| 3200-5119 | 4K |
| 2560-3199 | 3K |

Implementation: `ExportMediaArchive.swift`, `ExportRetentionSourceCatalog.swift`, `ExportVideoDimensions.swift`. CI: [ios-build workflow](https://github.com/dsouzaankit/ios_3d_loop_segments/actions/workflows/ios-build.yml) on pushes under `ios/`.

### SMB vs HTTP / WebDAV on the phone

**True SMB** is not available. The app serves **HTTP + WebDAV** on **8765** (not a Windows file share). Mapped-drive / PROPFIND clients use **WebDAV**; browsers use **GET** on file URLs and the HTML index. Legacy **`net use`** notes and **PC rclone** script live under [`../windows/archive/`](../windows/archive/).

| File | HTTP/WebDAV URL | Skybox via PC DLNA |
|------|--------------------------------------|---------------------|
| `pcld_ios_media/loop/op_00.mp4`, `pcld_ios_media/loop/op_01.mp4` | Yes | Usually OK |
| `pcld_ios_media/_working.mp4` | Yes | May work (like VLC); sparse holes can break some servers |
| `pcld_ios_media/_working_pcloud_transcode.mp4` | Yes | HLS transcode in progress (not original WMV/MKV) |
| `pcld_ios_media/_vanilla_download.*` | Yes | Full dense copy (e.g. `.wmv`); **USB copy to PC** or full LAN GET when download complete (PotPlayer/VLC). iOS does not segment WMV. |
| `pcld_ios_media/_vanilla_faststart.mp4` | Yes | Leftover sidecar from older builds only (not written anymore) |

### Quest LAN playback (Skybox vs Pigasus)

**pCloud WebDAV in Skybox** = full **HTTPS** files on pCloud’s server (what already works for you).

**Phone LAN** (`http://<ip>:8765`) = **HTTP + WebDAV** (same export tree). Players differ:

| Player | `pcld_ios_media/_working.mp4` (sparse) | `pcld_ios_media/loop/op_00.mp4` (segment) |
|--------|----------------------------------------|------------------------|
| **Pigasus** (direct URL / network file) | **Works** — uses HTTP **Range** | Should work |
| **Skybox (WebDAV to phone)** | Often **works** for LAN export (app serves WebDAV + Basic auth) | **5K+ HEVC** may still show “too large to decode”; try segments or Pigasus |
| **PotPlayer (WebDAV / open URL)** | Use **`http://<ip>:8765/pcld_ios_media/_working.mp4`** (not `/_working.mp4` alone on older builds). WebDAV root **`http://<ip>:8765/`** · **`admin`** / the app's password (Export screen). Ignore **`?WithCaption`** (player-added). Sparse holes may still break decode — prefer **`loop/op_00.mp4`**. |
| **Quest browser** (index **browser #t=** link when seek > 0) | Works for dense-filled regions | Works (**build 173+** — skip broken faststart remux from 171–172) |

**In-progress export on Quest:** **Skybox** → Add WebDAV server → `http://<ip>:8765/` · **`admin`** / the app's password (Export screen), or **Pigasus** / browser with direct URLs. With the PC companion running, **Push** on its Quest control page adds this server (**Loop Segments**, signed in), and the companion removes it on quit: [../windows/quest/README.md](../windows/quest/README.md#skybox-phone-as-a-webdav-server-from-the-control-page).

### Skybox (Quest) and the phone LAN

**pCloud** in Skybox uses **pCloud WebDAV** (unchanged).

**Phone** in Skybox: add **WebDAV** with base URL **`http://<ip>:8765/`** and **`admin`** / the app's password (Export screen). That uses the app’s **LAN WebDAV** implementation (not plain SMB). The PC companion can do this for you over adb: **Push** / **Update** on its Quest control page, using the current phone address and LAN login (`questSkyboxWebDav`).

**Reliable paths:**

- **Full movie on pCloud** — pCloud WebDAV in Skybox.
- **Phone export** — Skybox WebDAV to the phone, **Pigasus** / browser HTTP URLs, or copy to a PC folder for DLNA.

**PC probe / mount:** [../windows/README.md](../windows/README.md) (`rclone\Mount-LoopSegmentsRclone.ps1 -TestOnly`). Expect **GET** **`status.json`** and index **`/`** OK. rclone drive mapping is optional and may be slow.

### Download modes by scenario

Every export starts with **WebDAV HEAD + prefetch** (size + container header/index). The app then picks **one primary pipeline** and, within sparse/vanilla/HLS, **one transport per ~60s window**. Check `export_latest.txt` for the path that ran.

#### Settings that gate behavior

| Setting | Default | Effect |
|---------|---------|--------|
| **LAN server on Wi‑Fi** | On | `:8765` HTTP/WebDAV; enables `_working.mp4` sequential preload when export runs. Off → no background prefetch (on-demand dense fill per minute only). |
| **60s segments when at/above** | 35 Mbps (default) | Below → **no** `op_*.mp4` (LAN preload and/or full-file WebDAV download only). At/above → try `op_00`/`op_01` when codec allows. |
| **Full WebDAV download** | On | When sparse export cannot start: full file copy to `_vanilla_download.<ext>` (reliable for WMV/MKV; visible on LAN while downloading). |
| **Advanced → pCloud HLS threshold** | 2.5 Mbps (1×) | Optional last resort if WebDAV probe fails and full download is off; needs REST API token — often unavailable (see [pCloud REST API token limitation](#pcloud-rest-api-token-limitation-search-hls-media-metadata)). |

#### Primary pipeline (first branch)

```mermaid
flowchart TD
  start[Export start] --> head[HEAD + prefetch size/header]
  head --> resume{Paused sparse resume?}
  resume -->|yes| adopt[Reuse _working.mp4 + manifest]
  resume -->|no| probe[Probe stream via pCloud]
  adopt --> probeOk{Probe OK?}
  probe --> probeOk
  probeOk -->|yes| sparse[Sparse _working.mp4 path]
  probeOk -->|no| recovery[Recovery path]
  recovery --> vanilla{Vanilla on?}
  vanilla -->|yes| van[Full WebDAV → _vanilla_download.*]
  vanilla -->|no / failed| hls{Est. Mbps ≥ HLS cutoff?}
  hls -->|yes + token| trans[pCloud HLS → _working_pcloud_transcode.mp4]
  hls -->|no| fail[Export fails with probe error]
  van --> vanDone[Vanilla complete → segments? see below]
  trans --> hlsSeg[Segments from transcode MP4 if allowed]
  sparse --> mbps{Est. Mbps vs segment cutoff?}
  mbps -->|below| preload[LAN preload only on _working]
  mbps -->|at/above| seg[60s segments + sparse _working]
```

| Scenario | When chosen | On-disk output | WAN download pattern |
|----------|-------------|----------------|----------------------|
| **Sparse `_working.mp4` (normal)** | pCloud probe succeeds (typical MP4/MOV/M4V/MKV with readable track) | Sparse shell + dense spans | Per-minute windows + optional LAN preload (see below) |
| **LAN preload only** | Sparse path + est. bitrate **below** segment Mbps cutoff | `_working.mp4` filled toward EOF | **8 parallel** WebDAV chunks, sequential from playback start (or 0→seek prefix when seek > 0) |
| **Sparse + 60s segments** | Sparse path + est. bitrate **at/above** cutoff + H.264/HEVC + AAC | `_working.mp4` + `loop/op_*.mp4` | One dense window per minute (+ minimal prefetch at export cursor when LAN on) |
| **Vanilla full download** | Sparse probe fails **or** resume probe fails; toggle **on** (default) | `_vanilla_download.<ext>` | **2 MB** sequential WebDAV from byte 0; **resumes** partial via `_vanilla_download.meta.json` |
| **pCloud HLS transcode** | Vanilla off/failed; probe error is container/no-track; est. Mbps ≥ HLS cutoff; API token | `_working_pcloud_transcode.mp4` (growing MP4) | HTTPS HLS playlist + progressive transcode (not WebDAV range mirror) |
| **Probe failure (terminal)** | Recovery exhausted (vanilla off, HLS ineligible or failed) | None new | — |

**Recovery notes:** Fresh export probes pCloud **before** creating `_working.mp4` (avoids a useless sparse shell). Starting vanilla/HLS **removes** stale sparse `_working.mp4` when abandoning sparse for recovery. If both remain on disk, LAN/WebDAV list both. Full storage does not start recovery or HLS: the export stops and can be resumed.

#### Per-minute transport (sparse path, segments enabled)

After the primary pipeline is sparse + segments, each ~60s window uses **one** of these (in order tried):

| Mode | Scenario | Behavior |
|------|----------|----------|
| **Dense fill + local passthrough** | Minute at **seek 0**, or window already **dense** on `_working.mp4` | WebDAV fills that byte range → **`file://`** passthrough on temp → `op_*.mp4` |
| **Mid-file dense + `file://`** | Window dense after fill, byte offset **> 0** (incl. large HEVC after ~1 GB window fill) | Passthrough from disk on `_working.mp4` (no second pCloud read for that window) |
| **Dense fill + export session** | Full source dense on disk, **dense HEVC window ≥ ~256 MB**, or manual writer stall | `AVAssetExportSession` passthrough on temp (avoids manual writer backpressure on high-bitrate minutes) |
| **Remote capped hybrid** | Mid-file, window **not** dense, **above** segment cutoff, file **< ~1.5 GB** or non‑large‑HEVC | Capped pCloud reads (head + minute window + index) → hybrid reader → passthrough; falls back to HTTPS / export session |
| **Large HEVC mid-file** | **≥ ~1.5 GB** file, HEVC, minute **not** at byte 0 | Dense-fill window → **`AVAssetExportSession`** when window **≥ ~256 MB** (proactive; skips manual writer stall) |
| **Below cutoff mid-file** | Same as hybrid but **LAN preload to EOF** is active | Prefer **dense fill on `_working.mp4`** first (no remote passthrough) so LAN contiguous playback grows |
| **Minute failsafe** | Passthrough error on one minute | Log, **skip** minute, continue dense-filling `_working.mp4` (full storage **stops** the export instead) |

**Timeline mapping:** Byte ranges use reported duration; if index duration differs, logs show both. Keyframe-aligned boundaries when enabled (~60s target, not strict wall-clock grid).

#### After vanilla download completes

| Scenario | Then |
|----------|------|
| **WMV/ASF, MKV, AVI, …** (`supportsIOSegmentExport` false) | Stops after full file on disk — play **`_vanilla_download.*`** on PC/LAN; **no** `op_*.mp4` on phone |
| **MP4/MOV/M4V, est. Mbps below cutoff** | Full file kept; **no** segments (`finishVanillaWithout60sSegments`) |
| **MP4/MOV/M4V, at/above cutoff, H.264/HEVC + AAC** | ~60s segments from **local** `_vanilla_download.*` |
| **AV1 or unsupported codec** | Vanilla file kept; segment export fails with codec message |
| **Probe fails on completed vanilla** | File kept for LAN/USB; no segments |

#### After pCloud HLS transcode

| Scenario | Then |
|----------|------|
| **Est. Mbps below segment cutoff** | Transcode MP4 grows on disk for LAN; **no** `op_*.mp4` |
| **At/above cutoff** | Segments cut from **`_working_pcloud_transcode.mp4`** as it grows (same minute loop as sparse) |

#### LAN serving vs download (not a download mode)

| File | Served while… | Range / seek |
|------|---------------|--------------|
| `_working.mp4` | Sparse export or preload | Contiguous dense bytes only; **32 MB cap** on sparse in-progress responses (Quest OOM) |
| `_vanilla_download.*` | Vanilla download or complete | Full file Range/seek when dense/complete (**no** 32 MB cap) |
| `_working_pcloud_transcode.mp4` | HLS transcode export | Growing MP4 |
| `loop/op_*.mp4` | After publish | Full segment files |

#### Codec / container gates (segment export)

| Source | Sparse probe | 60s `op_*.mp4` |
|--------|--------------|----------------|
| **MP4/MOV/M4V** H.264/HEVC + AAC | Usually yes | Yes (if Mbps cutoff met) |
| **AV1** | May probe | **No** — re-encode source |
| **WMV/ASF** | Usually fails → vanilla | **No** on device |
| **MKV/WebM/AVI/TS** | Often fails or no sparse MP4 shell | **No** unless vanilla MP4 + codec OK |

#### Disk / size thresholds (code constants)

| Threshold | Value | Effect |
|-----------|-------|--------|
| **Large file** | ~**1.5 GB** | Sparse temp only (not full copy); large HEVC mid-file uses dense-window export session |
| **Mid-file byte offset** | **> 32 MB** | Treated as mid-file for prefetch / remote passthrough decisions |
| **Free space target** | **5 GB** default, 1 GB minimum (Export → **Storage**) | Checked at start, at resume and every 5 s on every route; below it, the oldest exports are cleared or the export pauses |
| **Free space: 60s segments** | Missing bytes, up to **700 MB**, + the target | Checked at start and resume; the export fetches minute by minute |
| **Free space: LAN preload only** | **All** missing bytes + the target | Checked at start and resume, from any start point |
| **Free space: vanilla** | **All** missing bytes + the target | Checked at start and resume; not possible when the server reports no file size |
| **Free space floor** | **128 MB** | Last resort before each download write; the export pauses, checkpoint and partial file kept |

Bytes already on disk do not count as missing. The pCloud HLS route only has the target check. Automatic clearing takes `archive/` and `parked/` files, oldest first, and deletes nothing when all of them would not be enough. It keeps the running export and files played over LAN in the last 10 minutes. A paused export whose partial file was cleared stays on Paused and downloads again from its checkpoint. The rules are in `ExportDiskSpace.swift` and `ExportAutoClear.swift`.

**Why every 5 s:** the check is one cheap free-space query, and old exports are only listed when space is low. At 50 MB/s a download uses about 250 MB between checks, so even the 1 GB minimum target leaves time to clear or pause before the 128 MB floor.

**"Played over LAN"** means the phone's LAN server is sending the file, or finished sending it less than 10 minutes ago (`LANFileUse`); a file copy to the PC counts too. Not protected: a video the player has fully buffered and not requested for 10 minutes, playback on the phone itself, and anything sent before the app last restarted.

#### How to read logs

- **`@ X Mbps`** on a line → pCloud WebDAV range read (dense fill or capped hybrid).
- **`Vanilla download`** → sequential 2 MB chunks; retries in log when cellular drops.
- **`LAN preload only`** → below Mbps cutoff; no `op_*.mp4`.
- **`LAN playable till`** on `:8765` → furthest contiguous playable timeline; vanilla uses download % × duration (from pCloud index, partial moov probe, or size-based guess until moov is readable).

#### Core test scenarios

Manual QA checklist for export + LAN playback. Defaults unless noted: **LAN server on**, **60s segments at/above 35 Mbps**, **vanilla download first on**, seek **0:00**, phone **unlocked / foreground / screen on**.

**How to verify LAN:** open **`http://<phone-ip>:8765/`** (or Skybox WebDAV **`admin`** / the app's password (Export screen)). Watch **`LAN playable till`**, **`status.json`**, and **`export_latest.txt`**. “Near-instant” = playback starts within **~10–30 s** of export start (after HEAD + prefetch + first dense bytes), not after the full file is on disk.

##### A. Regular bitrate (~10–25 Mbps est.), seek **0:00**

| # | Source | Primary path | What to play on LAN | Expected timing | Expected outcome |
|---|--------|--------------|---------------------|-----------------|------------------|
| **A1** | **H.264** MP4/MOV/M4V + AAC | Sparse **`_working.mp4`**, LAN preload only (below cutoff) | **`pcld_ios_media/_working.mp4`** (index or direct URL) | **Near-instant** — head + index + sequential preload from 0:00 | **`LAN playable till`** advances steadily; **no** `loop/op_*.mp4`; log: *60s segments skipped — source ~X Mbps is below 35 Mbps cutoff* |
| **A2** | **HEVC** (hvc1/hev1) + AAC, same bitrate band | Same as A1 | **`_working.mp4`** | Same as A1 | Same as A1 |
| **A3** | **AV1** (av01) MP4 | Sparse probe fails → **vanilla** **`_vanilla_download.mp4`** | **`_vanilla_download.mp4`** while downloading (growing file) | **Near-instant** for LAN — playable as bytes arrive; duration line may update after ~16 MB probe | **No** `op_*.mp4`; below cutoff → export finishes after full file (LAN-only); **Stop** during download → **`--- cancelled ---`**, not AV1 ERROR |
| **A4** | **WMV/ASF** | Probe fails → **vanilla** **`_vanilla_download.wmv`** | **`_vanilla_download.wmv`** | **Near-instant** relative to download start (2 MB chunks from 0) | Full file on disk for PC/VLC; **no** iOS segments; no sparse `_working.mp4` shell |

**A1–A2 pass signals:** index shows `_working.mp4`; no `op_00` yet; WAN Mbps lines during preload; playable till > 0:00 within ~30 s on good Wi‑Fi.

**A3–A4 pass signals:** log *WebDAV probe failed* or *unsupportedCodec* → *vanilla WebDAV download*; stale `_working.mp4` removed on recovery abandon; LAN lists `_vanilla_download.*` (and `_working.mp4` if still on disk).

##### B. High bitrate (≥ **35 Mbps** est., typically **50–150+ Mbps**), seek **0:00**

| # | Source | Primary path | What to play on LAN | Expected timing | Expected outcome |
|---|--------|--------------|---------------------|-----------------|------------------|
| **B1** | **HEVC** (hvc1/hev1) + AAC | Sparse + **60s segments** | **`loop/op_00.mp4`** first, then **`op_01.mp4`** (alternating) | **First segment: ~1–3 min** (dense-fill minute 0 + passthrough/export session, WAN-limited); **next segment ~every 60 s** media time (+ export wall time) | Log: *Publishing ~60s segments*; **`op_00`** appears on LAN; **`_working.mp4`** sparse with **`LAN playable till`**; dense HEVC windows ≥ ~256 MB use **export session** (no long manual-writer stall) |
| **B2** | **H.264** + AAC, high bitrate | Same as B1 | **`op_00` / `op_01`** | Same as B1 (often faster passthrough than HEVC) | Same as B1 |
| **B3** | **AV1** MP4, high bitrate | Vanilla download → segment attempt on local copy | **`_vanilla_download.mp4`** during download; then failure if segments run | Download + LAN play while copying; segment phase **fails** after full file | Log ends with **AV1 not supported** only if export **completes** vanilla; **Stop** mid-download → **cancelled**, not AV1 |
| **B4** | **WMV/ASF**, high bitrate | Vanilla (no segments on device) | **`_vanilla_download.wmv`** | Full-file download time to LAN-complete | Optional **pCloud HLS** if vanilla off/failed, est. ≥ **2.5 Mbps** HLS cutoff, API token → **`_working_pcloud_transcode.mp4`** |

**B1 pass signals:** `op_00.mp4` published within ~3 min at ~100 Mbps WAN; second segment within ~60–120 s after first; index **`exported`** line advances.

##### C. Seek **> 0:00** (same files, different timeline anchor)

| # | Scenario | Seek | Expected path | Expected LAN behavior |
|---|----------|------|---------------|------------------------|
| **C1** | Regular H.264/HEVC | e.g. **10:00** | Sparse preload from **byte offset** of seek (plus preroll) | **`LAN playable till`** anchored near seek; segments (if above cutoff) start at seek media time |
| **C2** | High HEVC, large file (≥ ~1.5 GB) | e.g. **30:00** | Mid-file **dense window** + **`AVAssetExportSession`** when window ≥ ~256 MB | First **`op_*`** at seek; log: *Dense HEVC mid-file window* or *export session*; no ~30 s manual-writer stall per minute |
| **C3** | AV1 / WMV | any | Vanilla from 0 (download always byte 0); **segments** from seek only after local file + probe | Index seek note + log; LAN timeline uses seek for display |

**Note:** sparse **`_working.mp4`** is only reliable for “play from beginning” at **seek 0:00**. **Vanilla** always downloads from byte 0; **segment export** starts at the seek position once the local file is ready.

##### D. Control / recovery (any bitrate)

| # | Action | Setup | Expected |
|---|--------|-------|----------|
| **D1** | **Stop** during vanilla download | AV1 or WMV recovery | **`--- cancelled ---`**; partial **`_vanilla_download.*`** kept; **no** stale probe ERROR (AV1) |
| **D2** | **Pause** during sparse segment export | HEVC high, minute 2+ | Checkpoint saved; **`op_*.mp4`** + **`_working.mp4`** kept; resume continues from cursor |
| **D3** | **Resume** partial vanilla | Pause / kill app mid-vanilla, **Start export** again | **`_vanilla_download.meta.json`** → download continues from last byte (even at **Start at 0:00**; build **213+**) |
| **D4** | **Stop** during sparse segments | B1 in progress | **`op_*.mp4`** removed; **`_working.mp4`** kept |
| **D5** | Per-minute failsafe | Simulated passthrough error one minute | Log *skip*; export **continues**; later minutes still publish |

##### E. Quick matrix (seek 0:00 only)

| Codec | ~15 Mbps | ~100 Mbps |
|-------|----------|-----------|
| **H.264** | `_working.mp4` preload, near-instant | `op_00`/`op_01` ~1–3 min to first, then ~60 s cadence |
| **HEVC** | Same | Same (+ export session on large dense windows) |
| **AV1** | Vanilla LAN grow; no segments | Vanilla grow; still **no** `op_*` (duration from index or guess; see REST limitation) |
| **WMV** | Vanilla `.wmv` **fast path** (HEAD + size guess); no segments | Same; **HLS only if REST token** |

Use **`export_latest.txt`** to confirm which row ran (sparse vs vanilla vs HLS; preload-only vs segments).

### Faststart (on phone)

**Faststart** = MP4 with **`moov` at the file head**. **Vanilla downloads are not remuxed** — LAN keeps `_vanilla_download.*` even when `moov` is at EOF (Skybox may need the file complete). **`loop/op_00.mp4`** / **`op_01.mp4`** are not remuxed afterwards either (tried in builds 171–172, reverted in 173 because it broke LAN playback): the segment writer asks for `moov` at the head (`shouldOptimizeForNetworkUse`), the export-session fallback does not.

**Pre-faststarting files on pCloud** (ffmpeg before upload) is optional for “play full movie from pCloud WebDAV”; it does **not** fix WMV probe failures and invalidates in-progress sparse resume if you replace the cloud object. The app keeps cloud originals untouched.

### Export screen settings (LAN section)

Same toggles as **Settings that gate behavior** (above). **Full WebDAV download** is the primary recovery path when sparse export cannot start. **pCloud HLS threshold** lives under **Advanced fallback** (0.25× / 0.5× / 1× / 2× / 4× of the **2.5 Mbps** base — `PCloudHLSLink.transcodeMinSourceMbps`). The Export screen also shows the LAN page URL (PC mount helpers are documented under [../windows/README.md](../windows/README.md)).

## Photos library (deactivated in app)

The Photos import sub-workflow is **off** (`PhotosSegmentPublisher.workflowEnabled = false` in source). Re-enable there to restore the export UI and library sync.

## Browse search (build 206–210)

All **find-by-name** flows use **`PCloudSearchService`** with the same rules:

| Entry point | Behavior |
|-------------|----------|
| **Browse** search bar (`.searchable`) | Primary UI; optional **pCloud REST search (account-wide)** toggle (off by default). |
| **Paused** tab | Link-only rows: see **Paused link rows** below. Others: saved **`folderPath`** → checks that exact file (482+), then a one-level PROPFIND if needed; then `searchMatchingResumeEntry` (cache / walk) if needed. If that folder no longer has the file → **Unavailable** (no walk, no Resume). That flag is **sticky**: opening the row does not re-list the folder; companion re-export does not clear it — **Remove** (or a new export on the **same** `href`/`fileKey`). Cap **10** in-progress slots (**includes** the live export); list hides the live file → usually **≤9** visible while exporting. Handoff may briefly show 10 then drop the oldest. Overflow drops oldest unavailable first. |
| **Pinned completed** (Browse sidebar, latest only) | Same resolve path — locates the pCloud source for Export settings while segment media stays on disk. |
| **Search in Browse** / **Copy name** | Failed resume **and** **Unavailable**: copy the filename, or fill the Browse search bar and run the same pipeline. Leaving Browse clears that query so it does not persist when you return. That starts a **new** job if you export a hit; it does not un-mark the old Unavailable row. Unavailable drops the stale exact-name cache first so a move can still match. |

**Unfinished exports (build 505+):** names and folders on the **Paused** list are matched on the phone first and shown at the top at once, with REST on or off and even if pCloud does not answer. Rows marked **Unavailable** are left out. A direct-link export opens through its link, so it keeps its checkpoint; one started with **Export from URL** is matched by name only. Starting an export also puts its folder first in the folder cache.

**Paused link rows without a pCloud folder (build 506+):** an **Export from URL** row has only its link, so there is no folder to look in. Opening it from **Paused** or from a search result tries the link first and resumes from it if pCloud still serves it. If not, the same file name is checked in up to **40** folders the phone knows (bookmarks, folders of earlier exports, recent search folders), four at a time and without listing them. A file found this way is a new export: the link export's checkpoint and partial media are not used, and its row stays until you remove it. If nothing is found, the page says to send the file again from the web companion and remove the row. Before, the app looked for a piece of the link as if it were a folder, and could wait about 45 s only to say that pCloud was not responding.

**When a paused export needs pCloud WebDAV:** finding it in Browse search never does (505+). Resuming it depends on how it was started. Rows marked **Unavailable** cannot be resumed.

| Started from | Resuming |
|--------------|----------|
| pCloud path | Needs WebDAV: the rest of the file is downloaded over it, from the saved folder and filename. No folder listing unless the check of that file fails (**Paused** tab only; a Browse search hit opens without the check). While WebDAV is down, the checkpoint and partial file are kept. |
| PC companion direct link | No WebDAV while the link works. When it has expired, or the phone's internet IP has changed, the pCloud path is exported over WebDAV from the same checkpoint time; media fetched through the link is not reused. |
| **Export from URL** (link only) | No WebDAV while the link works. When it does not, WebDAV is used to look for the filename in known folders, and a file found there is a new export (506+). |

**Folders shown while a paused row opens (build 506+):** the saved folder being checked, or for a dead link the folders being checked now and how many are done.

**Default path (REST toggle off or `tokenSaved=false`):** **File cache** (last **200** hits: full `href` + filename) is checked locally first — full-path or exact-name matches return in Browse immediately; **folder cache** (last **100** parent paths) is used for PROPFIND only when file cache is not a strong match. Then WebDAV walk on **current Browse folder** + **bookmarks** (deduped), always **excluding `/`**. Cached/bookmark roots are visited **before** the pCloud user-files tree (build **232+**). **Paused/pinned resume** tries **file cache** (no network), then one PROPFIND per cached folder, then full search. Timeout scales with root count: `min(10 + 2.5×(roots−1), 22)` seconds. Cap **80 folders** visited per search. If search starts from `/`, UI + `search_debug.txt` note that root is excluded (bookmarks-only scan unless recent-hit cache has paths).

**With REST on + token:** `search` API (~20 s) → shallow **folder index** (~15 s) → WebDAV fallback as above.

**Live UI while WebDAV runs:** current folder (short path), `folders visited / 80`, queue depth, hit count, ETA (rate-based, capped by timeout). Same line is written periodically to **`pcld_ios_media/logs/search_debug.txt`** (append-only like **`export_latest.txt`**; capped at **64 KB** on disk; listed on LAN `:8765` when the file exists; legacy **`/search_debug.txt`** URL works). **File-cache** hits (saved full paths/names) show in Browse first; repeat searches skip cached-folder PROPFIND when file cache already has hits. Search from **`/`** uses **bookmarks + cache paths only** (no `remote.php/dav/files/…` tree expansion). The current cache snapshot is available on LAN as **`pcld_ios_media/logs/search_cache.json`** (also linked from the monitor page when present).

**Timeout / empty results:** if the walk times out with hits, Browse **keeps those rows** and notes that not every folder was scanned. Distinct empty messages for **WebDAV timeout** (no hits yet), **no matches**, and **missing API token** (optional REST). Do not treat a 10 s timeout across many bookmarks as “login missing.”

**Not global filename search:** Browse folder refresh (`reconcileWithBrowseListing`), export **404 rename repair** (re-list parent folder), **Alternate export** / LAN **random** pick (list videos in one folder or bookmark roots only), LAN **`/browse`** folder browser (no search box).

Setting: **`PCloudSearchSettings.restAPISearchEnabled`** (`UserDefaults`, default `false`). With REST off, **search/resume does not call** `userinfo` / token fetch (no `search prepare: fetching pCloud API token` delay); sign-in may still try once in the background for HLS.

## pCloud REST API token limitation (Search, HLS, media metadata)

The app uses **two different pCloud interfaces**:

| Interface | Auth | Used for |
|-----------|------|----------|
| **WebDAV** | Email + password (Basic) | Folder browse, export, vanilla full-file download, sparse `_working.mp4`, LAN `:8765` |
| **REST JSON API** | `auth` token from `userinfo?getauth=1` (`api.pcloud.com` / `eapi.pcloud.com`) | Features below — **not** used for ordinary export |

**WebDAV does not expose video duration or bitrate** in PROPFIND/HEAD — only **file size** (`getcontentlength`). Duration and Mbps on the LAN dashboard come from **AVFoundation** (MP4 index over WebDAV) or **file-size estimates**, unless REST metadata is available.

### Works without REST token

- Browse folders (WebDAV PROPFIND)
- Start export from a picked file (WebDAV)
- Vanilla recovery download (`_vanilla_download.*`)
- Sparse export + LAN preload/segments (when codec/Mbps rules allow)
- LAN HTTP/WebDAV on `:8765`

You can run the full export → LAN → PC workflow **without ever getting an API token**.

### Requires REST token (often missing)

If sign-in does not save `apiAuthToken` (logs: `tokenSaved=false`, `result=0 but no auth` in `search_debug.txt`), these are **limited or unavailable**:

| Feature | REST methods | Impact when no token |
|---------|--------------|----------------------|
| **Search** | `search`, `listfolder`, `getpath` | **Browse search defaults to WebDAV only** (bookmarks + current folder, excluding `/`; timeout scales with root count, up to 22 s). While WebDAV runs, Browse shows **live folder path**, **folders visited / cap**, **queue depth**, **hit count**, and **ETA** (rate-based, capped by timeout). Turn on **pCloud REST search** for account-wide API search + folder index when a token is saved. Trace: **`pcld_ios_media/logs/search_debug.txt`** (periodic progress lines + LAN index when present) |
| **HLS transcode fallback** | `gethlslink` | **Unavailable** — WMV/ASF (and failed sparse probe) cannot fall back to `_working_pcloud_transcode.mp4`; rely on **vanilla WebDAV download** or re-encode source to MP4 on PC |
| **Media metadata (duration / bitrate)** | `stat` (not wired yet) / search hit fields `duration`, `videobitrate` | **Not available via REST** — LAN **Media duration** and **Media bitrate (est.)** for vanilla WMV/ASF use **AVFoundation on partial file** (often fails) then **Mbps guess from file size**; timeline can be wrong until probe succeeds |

**HLS** is under **Advanced fallback** on the Export screen but still needs the same token as search. **Full WebDAV download** does **not** need it.

**WMV example (no token):** a ~300 MB / ~10 min / ~4 Mbps file may show **~4:09** and **~10 Mbps** on LAN if the app uses a **10–15 Mbps size guess**; timeline may stay approximate until a mid-download probe succeeds. ffprobe on a PC copy is the ground truth.

### Vanilla-only containers — playback start (WMV, MKV, WebM, TS, …)

Containers that **cannot** produce `op_00`/`op_01` on device (`usesVanillaOnlyOnDevice`) use a **fast path**:

| Step (old) | Step (fast path) |
|------------|------------------|
| 8 MB+ header prefetch + up to ~60s sparse probe over pCloud | **HEAD only** for file size, then straight to vanilla download |
| Up to ~45s remote duration probe before download | **Skipped** — size-based Mbps guess immediately; optional **4×0.5s** partial-file probe when resuming `_vanilla_download.*` |
| LAN bytes after long waits | **`_vanilla_download.*`** grows within seconds of export start |

**MP4 with unsupported codecs (e.g. AV1)** still runs the normal sparse probe first (duration from moov often works); only **container** vanilla-only types skip the waits above.

Wrong **LAN playable till** / Mbps on the fast path does **not** block Range playback — only the dashboard timeline until download probes refine duration.

**Vanilla resume / HTTP 404:** if an old `_vanilla_download.*` resume used a **larger** expected size than pCloud now has, the next range can return **404**. The app re-HEADs pCloud and treats a matching partial as complete. If download still fails but **≥ 4 MB** is on disk (e.g. AV1), export **stops cleanly** with LAN playback of the partial — not a misleading sparse-probe error.

**pCloud rename / move:** `fileKey` is derived from WebDAV `href`, so renaming on pCloud changes the key. Folder **refresh** reconciles resume rows and `_vanilla_download.meta.json` / `_working.sparse.json` (match by folder + file size + name). Export **HEAD** on 404 re-lists the parent folder and picks the renamed file — no sign-out required unless auth failed (401).

**Seek after full export:** completing a file resets **Start at** to **0:00** (store + UI). **Current position** during export tracks the checkpoint only — it no longer overwrites **Start at** or the LAN “started” anchor with EOF.

### MP4 vs WMV without REST

| Container | Typical LAN duration source without REST |
|-----------|------------------------------------------|
| **MP4 / MOV / M4V** | Often correct early via **pCloud byte-range index** (moov) over WebDAV |
| **WMV / ASF** | Frequently **wrong or late** — AVFoundation rarely reads ASF duration from growing/partial files; size guess dominates |

### Troubleshooting token (`tokenSaved=false`)

**Search** and **HLS** need `userinfo?getauth=1` to return an `auth` field. If pCloud returns `result=0` but no `auth`, the account was recognized but **no third-party token was issued**:

| Check | Action |
|-------|--------|
| Wrong datacenter | Sign out → match **US** vs **Europe** to [my.pcloud](https://my.pcloud.com) (Settings → Data regions) |
| **2FA enabled** | pCloud often blocks API tokens while **WebDAV still works** — try app-specific password under Security, or test without 2FA |
| Stale API session | Sign out and sign in again (build **88+** uses a cookieless login session) |
| Timeout | Search prepare allows **45s** for token fetch across regional API hosts |

Until a token is saved, treat **Search**, **HLS transcode**, and **REST-backed metadata** as optional; **export over WebDAV remains the supported path**.

## No Mac on your desk

[BUILD-WITHOUT-MAC.md](BUILD-WITHOUT-MAC.md) — GitHub Actions / Codemagic.

**Unit tests:** `ios/LoopSegmentsTests/` (target `LoopSegmentsTests`) covers pure logic: LAN auth rules, Basic auth parsing, `Range` and query parsing, and which `pcld_ios_media/` paths WebDAV may write or delete; also the `_3D_<n>K` archive-name tag, read from small generated videos. CI runs them on the newest iPhone simulator after each push, in the **ios-tests** run (step **Unit tests (simulator)**; [Intel fallback](BUILD-WITHOUT-MAC.md#intel-fallback) as for the IPA); deploy runs skip them ([push build or IPA build](BUILD-WITHOUT-MAC.md#push-vs-ipa)). Two tests pin known gaps on purpose: a missing `Authorization` header passes the basic check, and a name containing `..` cannot be written. Expected values use `ExportLANServer.lanWebDAVUsername` / `lanWebDAVPassword` and `ExportPaths.mediaExportFolderName`, so they survive a password change.

## Getting media off the phone

On-device paths stay under Application Support; clients use LAN:

| What | URL / note |
|------|------------|
| Media | **`http://<ip>:8765/pcld_ios_media/`** (`loop/op_*.mp4`, `_working.mp4`, archive, …) |
| Logs | **`http://<ip>:8765/pcld_ios_media/logs/export_latest.txt`** (or legacy **`/export_latest.txt`**) — not in the Files app |

PC copy/mount/companion: [../windows/README.md](../windows/README.md). End-to-end flow: [../WORKFLOW.md](../WORKFLOW.md).

## Hiding the app from Search

The app itself never adds anything to Spotlight or Siri: it donates no `NSUserActivity`, Spotlight items, App Shortcuts or App Intents. When it shows up in Search, iOS put it there.

| How it was hidden | In Search? | Fix |
|-------------------|------------|-----|
| **Remove from Home Screen** (App Library only) | **Yes.** Moving it off the Home Screen doesn't hide it | **Settings → Apps → Loop Segments → Siri** (older iOS: **Settings → Siri & Search → Loop Segments**): turn off **Show App in Search**, **Show Content in Search** and **Suggest App** |
| **Hide and Require Face ID** (iOS 18+) | Should not be | Check **App Library → Hidden**. A zsign/USB deploy reinstalls the app and may drop it from Hidden, so hide it again after the deploy. A leftover **Siri Suggestions** entry from recent use goes away when **Suggest App** is off |
