# Loop Segments — Windows (portable)

Scripts work on **any Windows PC** after you copy or clone this repo (plus [ios_env_setup](https://github.com/dsouzaankit/ios_env_setup) cloned **next to** the repo as **`env_setup`**). Machine-specific paths live in **`loop-segments-windows.json`** (gitignored) in this folder. Shared helpers live in **`lib\`**; entry-point scripts are grouped by role under subfolders.

**IPA → iCloud:** from the **repo root** (parent of this folder), run **`..\deploy.ps1`** (build/fetch, then calls **`copy-to-icloud.ps1`**) or **`..\copy-to-icloud.ps1`** alone (stamped `LoopSegments-b{build}-{time}.ipa`, like web_auto_parking). See [../ios/BUILD-WITHOUT-MAC.md](../ios/BUILD-WITHOUT-MAC.md).

**PowerShell:** use **PowerShell 7** (`pwsh`) — install: https://aka.ms/powershell. Open a **pwsh** prompt (not the blue Windows PowerShell 5.1 console) before running `.ps1` files. If you do start one under 5.1, a helper **re-runs that same script under `pwsh`** and exits 5.1 with the child’s code. Prefer a 7 prompt; the bounce is a fallback (path spaces like `iOS apps` used to break it). `.cmd` launchers already call `pwsh`. The repo-root scripts (`deploy.ps1`, `bump-build.ps1`, `copy-to-icloud.ps1`, `reinstall-latest.ps1`) do the same; they and `sideload\Register-*.ps1` warn and carry on under 5.1 when `pwsh` is not installed, the others stop with an install message. Scripts marked `#Requires -Version 7.0` do not bounce: 5.1 refuses to start them. **New entry scripts:** dot-source `lib\Get-LoopSegmentsPwsh.ps1` and call `Ensure-LoopSegmentsPwshHost` right after `param()`, and save the file as **UTF-8 with BOM** if it has any non-ASCII text (5.1 parses the whole file first, so without the BOM it can fail before the bounce).

Companion: `pcloud_web_companion\Run-PCloudWebCompanion.ps1`. Mount: `rclone\Mount-LoopSegmentsRclone.ps1` (or `Mount-PhoneL.cmd`). Quest DLNA: `rclone\Serve-LoopSegmentsRcloneDlna.ps1` (or `Serve-PhoneDlna.cmd`).

## Layout

| Folder | Role |
|--------|------|
| *(this folder)* | `README.md`, `loop-segments-windows.json` (+ example) |
| `lib/` | Shared helpers: `LoopSegments-Windows.ps1`, Python picker, AltServer wrappers (sibling `..\env_setup`) |
| `setup/` | New-PC bootstrap + edit per-PC json / LAN IP |
| `usb/` | Force-open / Home over USB (`pymobiledevice3`) |
| `sideload/` | AltServer logon task; Sideloadly fallback |
| `lan/` | Multi-phone unified listing / PC index on `:8766`; gateway Wi‑Fi reboot (wrong-subnet / other-router / off-subnet); LAN throughput |
| `rclone/` | Optional WinFsp `L:` mount + `rclone serve dlna` for Quest |
| `quest/` | Quest Browser over adb: **Open on Quest** (signed-in normal tab), insecure-origin flag checked through `isSecureContext` in the opened tab, keep the headset awake during the session, the **Quest control page** on this PC's LAN address (SKYBOX WebDAV server Push / Update / Clear, PC ↔ phone LAN bandwidth test, **Session Control** for Space / End session on 3d_playlist_local and the PC companion, opened on the Quest with Open on Quest), deletion of the Loop Segments history entries on companion close. Setup: [quest/README.md](quest/README.md) |
| `pcloud_web_companion/` | **PC companion** (Chromium MV3 + Quest/rclone session hooks) + `Run-PCloudWebCompanion.ps1` |
| `archive/` | Legacy `net use` / sync scripts |

## Typical `.ps1` run sequence (`windows\`)

```powershell
cd <repo>\windows

# 1) Once per PC (Python 3.12, pymobiledevice3, companion venv/Chromium, portable json,
#    PC-signed USB install: zsign + SideStore .p12 + its password, via setup\Set-LoopSegmentsSigning.ps1)
#    Any iPhone: with it on USB (unlocked, on Wi-Fi) setup reads and saves its LAN IP; or pass -PhoneHost <phone-ip>
.\setup\Setup-LoopSegmentsWindows.ps1

# 2) Once (optional, AltStore only): AltServer at logon — ~7-day sideload refresh
.\sideload\Register-AltServerAtLogon.ps1
# SideStore: do not register. If it (or UsbWatch) was already registered, unregister:
#   .\sideload\Register-AltServerAtLogon.ps1 -Unregister
#   pwsh -File ..\..\env_setup\altserver_refresh\usb\Register-IphoneUsbAltServer.ps1 -Unregister
#   (UsbWatch -Unregister also stops leftover Watch wscript/pwsh; old unregister left orphans that still started AltServer on USB plug-in.)
# Why: SideStore refreshes on Wi‑Fi with LocalDevVPN; no AltServer / USB watch.

# 3) Day-to-day: pCloud companion (gateway check → LAN status; USB-foregrounds app unless -SkipUsbLaunch)
.\pcloud_web_companion\Run-PCloudWebCompanion.ps1
#    Quit: close Chromium, Ctrl+C, or console X - kills Chromium, stops rclone mount+DLNA, syncs profile,
#    then USB Home only if the app is still foreground (Keep Alive default on — see ../ios/README.md; -SkipGoHome to never press)

# Optional helpers
.\setup\Set-LoopSegmentsWindows.ps1 -Show          # show/edit per-PC json
.\setup\Set-LoopSegmentsLANHost.ps1               # USB (phone network monitor) → phoneLanHost (or pass <phone-ip>)
.\lan\Discover-LoopSegmentsLanHost.ps1            # same USB read; -Force re-reads even if :8765 up
.\usb\Launch-LoopSegmentsViaUsb.ps1 -SkipMount    # open app over USB only
.\rclone\Mount-LoopSegmentsRclone.ps1 -TestOnly   # probe phone LAN / WebDAV
.\rclone\Mount-LoopSegmentsRclone.ps1             # mount L: (optional; WinFsp)
.\rclone\Serve-LoopSegmentsRcloneDlna.ps1         # Quest DLNA over phone WebDAV
.\lan\Start-LoopSegmentsCloudflareTunnel.ps1      # quick tunnel → phoneLanHost:8765 (deprecated: prefer the Quest flag; public URL, close when done)
```

If Loop Segments won’t open after ~7 days: **SideStore** (LocalDevVPN → Refresh; optional daily/weekly **Shortcuts → Refresh All Apps** Automation — caveats in [../env_setup/sidestore](../../env_setup/sidestore/README.md#sidestore-shortcuts-auto-refresh-optional)) or start **AltServer** → USB + unlock → AltStore **Refresh All** (works even when phone and PC are on different gateways) → **Settings → General → VPN & Device Management → DEVELOPER APP → iPhone Developer: \<email\> → Trust** (entry may appear only after a failed open) → open app once → retry.

**SideStore errors** (ping unreachable, pairing file not found, “data isn’t in the correct format”, sign-in 503): [../env_setup/sidestore](../../env_setup/sidestore/README.md#troubleshooting). AltStore “correct format”: [BUILD-WITHOUT-MAC.md](../ios/BUILD-WITHOUT-MAC.md) (iTunes authorize / anisette).

**SideStore install hangs on update:** installing a new `LoopSegments*.ipa` **over** the existing app often never finishes. **Force-quit Loop Segments** first, then retry **My Apps → +**. If it still hangs, **delete** the app and install again (LocalDevVPN on; IPA fully synced; delete wipes on-device data) — see [BUILD-WITHOUT-MAC.md](../ios/BUILD-WITHOUT-MAC.md).

**AltStore “could not determine this device's UDID” (error 1006):** AltStore was not installed (or was corrupted) by AltServer — UDID is embedded only when AltServer installs AltStore. Update AltServer → USB + unlock → tray **Install AltStore** (not Sideloadly / random IPA) → Trust developer if prompted → open AltStore → **Refresh All**. If Loop Segments then says **“not available”** (or is missing from My Apps): no new build required — **My Apps → +** → same `LoopSegments.ipa` (or delete the home-screen icon and install again). Details: [../ios/BUILD-WITHOUT-MAC.md](../ios/BUILD-WITHOUT-MAC.md).

## First time on a PC

```powershell
cd <repo>\windows   # e.g. where this README lives

# One shot: Python 3.12 + pymobiledevice3 + companion venv/Chromium + portable json
# + PC-signed USB install (zsign, SideStore .p12, password prompt; -SkipSigning to skip)
# + phoneLanHost from whichever iPhone is on USB (no built-in IP; -PhoneHost <phone-ip> to set it yourself)
.\setup\Setup-LoopSegmentsWindows.ps1

# PC-signed USB install only (re-check, new .p12 export, or a new PC's password)
.\setup\Set-LoopSegmentsSigning.ps1 [-P12 <SideStore export .p12>]

.\setup\Set-LoopSegmentsWindows.ps1 -Show
.\rclone\Mount-LoopSegmentsRclone.ps1 -TestOnly
.\rclone\Mount-LoopSegmentsRclone.ps1          # rclone mount -> drive letter (WinFsp)
```

Or step by step: copy `loop-segments-windows.example.json` → `loop-segments-windows.json`, then `.\setup\Set-LoopSegmentsWindows.ps1`.

**`phoneLanHostSource` (super-config, before companion):** `"config"` (default) = force saved `phoneLanHost` (PC may be aligned to that subnet); `"usb"` = keep the phone’s **current** Wi‑Fi IPv4 read over USB (its network monitor: its own address on `en0`; then its Wi‑Fi hardware address looked up in this PC's ARP table after one ping sweep of its own /24s (exact when they share a network); pcapd sniffing as the last fallback) for `lan_config` + gateway/recover — **does not overwrite** saved `phoneLanHost`. Set with `.\setup\Set-LoopSegmentsPhoneLanHostSource.ps1` (bare run / double-click **toggles**; or `-Usb` / `-Config` / `-Show`) or edit json. **`phoneLanHost`** itself is the saved IP (`.\setup\Set-LoopSegmentsLANHost.ps1` / discover). **No TCP subnet scan**. Phone + PC same subnet: `lan\Invoke-LoopSegmentsPhoneLanRecoverIfNeeded.ps1`.

Phone LAN is **HTTP + WebDAV** on `:8765` (Basic auth **`admin`** / the app's password (Export screen) — same as Skybox). Writable paths support **PUT** (≤ 2 MB), **MKCOL**, **DELETE**, and **MOVE** (build **282+**; Explorer rename stays on-phone). No server **COPY** yet. **rclone mount** (`L:`) is optional for Explorer; **`rclone serve dlna`** can expose phone WebDAV to Quest, but the companion starts it only with **`-EnableRcloneDlna`** (off by default: DLNA has no password) — see **[rclone/RCLONE-PHONE-MOUNT.md](rclone/RCLONE-PHONE-MOUNT.md)**. **AirScreen of `L:` never played in Skybox VR** (do not map it). If **rclone DLNA stutters**, prefer **[3d_playlist_local](https://github.com/dsouzaankit/3d_playlist_local)** → play in its Quest Browser XR page, or Quest WebDAV straight to the phone.

## App LAN vs primary router

The **app LAN gateway** (the AP whose subnet is `phoneLanHost` / AltServer — e.g. `10.0.100.0/24`) is **tethered to a primary router** (upstream WAN / another SSID, e.g. `192.168.2.x`). Phone and PC should associate to the **app LAN** AP, not the primary.

> **Quest users:** do not use the `EDNA` router (`192.168.10.x`). The Quest could not reach the phone on it although the PC could, so **Open on Quest** fails with exit 3: [quest/README.md](quest/README.md#do-not-use-the-edna-router-with-the-quest).

Because that gateway is tethered, its **Wi‑Fi channel must match the primary router’s Wi‑Fi channel**. After changing the primary’s channel, set the same channel on the app LAN gateway (or reboot its Wi‑Fi so it re-locks).

Low Mbps on the **right** subnet is **suspected to be Wi‑Fi channel congestion from neighboring routers** (other APs on or near that channel). Recovery (`Measure-LoopSegmentsLanThroughput.ps1` / companion) therefore **reboots other known routers** (including the primary) and **leaves the current app-LAN gateway up**, so Chromium/pCloud stay connected. It then waits ~20s and re-measures, up to **2** retries, until Mbps ≥ `minLanThroughputMbps` (default **40**).

## pCloud web helper (integrated)

Chromium + MV3 extension lives in **`windows\pcloud_web_companion\`**. On start it syncs `lan_config.json` from `loop-segments-windows.json`, and if `phoneLanHost` is empty it looks for the phone on the network this PC is on, then over USB (`phoneLanHostSource=usb`: the address read over USB, see above). Before Chromium starts it checks whether the PC default gateway shares a subnet with `phoneLanHost` (app LAN page); if not, it first **switches this PC's Wi‑Fi to a saved network on that subnet** (`netsh`, about 5 s, no router reboot; also correct under Clash's TUN, which owns the default route). It asks Windows for a fresh Wi‑Fi scan first: `netsh wlan connect` refuses a network missing from Windows' list of recently seen networks ("not available to connect", nothing attempted), and that list goes stale while the PC is connected elsewhere, so the 5 GHz phone LAN can be skipped although it is in range. A refused connect is rescanned and retried; saved networks in range get 25 s each, the rest 8 s, and the log shows netsh's reason when one is given up. Only when no saved network reaches it does it **reboot Wi‑Fi on the current gateway**, **wait for this PC to get a new LAN IP**, and **retry up to 3 rounds** until the gateway is on the app LAN subnet (via `P:\all_scripts\5g_router_reboot`), then **starts Chromium** so you can browse pCloud while USB-launch / phone-LAN recover / rclone continue. If `:8765` is down, downloads **wait in the pCloud inbox** (desktop notification) until you next open the phone app. If that file cannot be written either, a notification says the download was not sent (Download again). **Click a toast** to bring the companion PowerShell window to the front. After Chromium is up it **starts Virtual Desktop Streamer** if idle and **hides it to the tray** (`-SkipVirtualDesktop` to skip). USB-launches Loop Segments only when needed: **skips** if the LAN page is up **and** the phone is signed in to pCloud; otherwise **foregrounds briefly**, waits until `:8765` responds (skipped when the phone's Wi-Fi address, read over USB, is off the phone LAN's /24: it cannot answer there, so LAN recover runs right away and moves it back), then **Homes** the app again (locked phone no longer blocks Chromium; DVT **`--no-kill-existing`**), **attempts an rclone mount** in a separate window (then maps phone **`pcld_ios_media`** in Skybox Add-folders), then **probes LAN Mbps** (HTTP + mount when the letter is up, **HTTP-only** if it is not; skipped when `phoneLanHost` is empty and the phone was not found). If that is below `minLanThroughputMbps` (default **40**), it **reboots other routers** (not this PC’s app-LAN gateway), waits, and re-checks — up to **2** retries. The app LAN gateway is tethered to a primary router; those two APs must use the **same Wi‑Fi channel**.

**Multi-select tip:** in my.pcloud.com, click the **`v`** control to filter the folder by one of **five** types (including **Video**), then multi-select → Download — the companion cancels the zip and queues videos on the phone FIFO. **Folder right-click → Download is not supported** (zip cancelled, no `fileid`s → “no selection ids”); open the folder, select the videos, then Download instead. **Open this folder in pCloud Drive** (Shift+right-click for the Chrome menu — my.pcloud.com blocks a normal right-click — toolbar popup, or **Ctrl+E**) resolves the tree/`folder=` URL and opens the matching path in Explorer in the foreground; the drive letter comes from pCloud `SyncDrive` / the **pCloud Drive** volume, not a hardcoded `P:`. The companion pins the extension on the Chromium toolbar each launch. **CDN view tabs stay open** (Open Original / inline play); the downloads shelf is still cancelled. **Same full href** is not posted again this Chromium session. Details: [`pcloud_web_companion\README.md`](pcloud_web_companion/README.md).

```powershell
.\pcloud_web_companion\Run-PCloudWebCompanion.ps1
# gateway vs phoneLanHost subnet check (saved-Wi-Fi switch, else reboot current gateway Wi-Fi),
# then starts Chromium; Virtual Desktop / USB-launch / LAN recover / rclone continue in this window
# (downloads wait in the pCloud inbox if :8765 is down).
# Virtual Desktop Streamer is started if idle (service started if stopped) and hidden to the tray (-SkipVirtualDesktop to skip).
# locked phone no longer blocks Chromium. Low throughput reboots other APs (not this PC's gateway) and re-checks (up to 2 retries).
# .\pcloud_web_companion\Run-PCloudWebCompanion.ps1 -SkipGatewayReboot  # skip Wi-Fi reboot check
# .\pcloud_web_companion\Run-PCloudWebCompanion.ps1 -SkipUsbLaunch   # Chromium only (still tries rclone if LAN up)
# .\pcloud_web_companion\Run-PCloudWebCompanion.ps1 -EnsureAltServer # AltStore path: start AltServer if idle (default skips)
# .\pcloud_web_companion\Run-PCloudWebCompanion.ps1 -SkipRcloneMount # no drive-letter mount window
# .\pcloud_web_companion\Run-PCloudWebCompanion.ps1 -EnableRcloneDlna # also start rclone serve dlna for Quest Skybox (off by default: no password)
# .\pcloud_web_companion\Run-PCloudWebCompanion.ps1 -SkipLanThroughput # no media copy Mbps probe
# .\pcloud_web_companion\Run-PCloudWebCompanion.ps1 -SkipLowThroughputGatewayReboot # keep going even if below minLanThroughputMbps
# Profile: full sync to P:; local AppData cleared after companion finishes (gitignored)
# Quit: close Chromium, or Ctrl+C / console X — syncs profile, then USB Home only if the app is still foreground
# On finish: USB Home backgrounds the app when it is still frontmost (needs Keep Alive for export — see ios README).
#   Already backgrounded / locked / no USB → Home skipped. -SkipGoHome never presses Home
```

**Machine-local** (not synced via pCloud): companion venv, Playwright Chromium, and the unpacked extension under `%LOCALAPPDATA%\pcloud_web_companion\`. The repo `.venv` is removed if present — do not recreate it on `P:`.

Details: [`pcloud_web_companion\README.md`](pcloud_web_companion/README.md).

## PC-signed USB install (zsign, no Install tap)

`deploy.ps1`'s USB install (`usb\Install-LoopSegmentsIpaViaUsb.ps1`) first tries to **sign the IPA on this PC with SideStore's own certificate** and install it over USB (the shared kit in [`..\env_setup\zsign`](../../env_setup/zsign/README.md): `sidestore_sign.py`, called for `com.loopsegments.app`). That takes about 5 s, with **no Install tap, no Wi‑Fi moves and no LocalDevVPN**. Right before it, Loop Segments is **killed over USB** (`LoopSegments-UsbInfo.py quit-loopsegments`, foreground and background Keep Alive), so installd never has to tear down a running app; a running export ends (the install would end it anyway), and a failed kill only warns. iOS does not reopen an app it updated, so its LAN page (`:8765`) would stay down: when the kill found Loop Segments **running**, the confirmed install reopens the new build over USB (`usb\Launch-LoopSegmentsViaUsb.ps1 -SkipMount`), then Home. It keeps serving in the background on Keep Alive. Not running before: it stays closed. A failed launch (phone locked, no USB) only warns; open the app by hand. The deploy's phone prep (`usb\Prepare-PhoneForSideStoreViaUsb.ps1`) runs the signing check first and leaves LocalDevVPN alone when it is `READY`. Only a fallback to SideStore connects it, and then it is switched off again after the install. LocalDevVPN is still needed for **SideStore refreshes**, which renew the 7-day profile. If it isn't set up or fails, it goes on to the SideStore link flow ([BUILD-WITHOUT-MAC.md](../ios/BUILD-WITHOUT-MAC.md)). `-NoSignedInstall` skips it.

**How it works** (bundle id, profile choice, SideStore's Info.plist markers, zsign flags, the 120 s install limit): [../env_setup/zsign](../../env_setup/zsign/README.md#how-it-works). The new build is confirmed the same way as the SideStore path; app data is kept. If Loop Segments is missing from SideStore's My Apps, add it back once with **My Apps → +** and the IPA.

**SideStore markers:** before signing, it adds the Info.plist keys SideStore adds when it signs an app: the URL scheme `sidestore-<bundle id>`, the exported type `io.sidestore.Installed.<bundle id>` (`UTExportedTypeDeclarations`), `ALTBundleIdentifier` (the original ID), `ALTAppGroups` and `ALTPairingFile`. SideStore uses the URL scheme and the exported type to tell whether its apps are still installed. Without them, SideStore treats the app as deleted and **drops it from My Apps**, which the first PC-signed builds did. If Loop Segments is missing from My Apps, add it back once with **My Apps → +** and the IPA (data is kept). Later PC installs keep it listed.

**Stuck installer:** the phone's installer once stopped answering USB installs: the upload finished but the install never did, until the phone was restarted. The helper now gives up after 120 s (`INSTALL_FAILED … restart the phone`) and the deploy falls back to SideStore. Fix: restart the phone (`<python> -m pymobiledevice3 diagnostics restart`, with the Python that Setup set up, e.g. `py -3.12`), unlock it, then run `.\reinstall-latest.ps1`. Seen again on 2026-11-26 (twice in a row, right after a hung install). A restart fixed it, and the next install took seconds. Right after a restart, unlock the phone before installing: while it is locked, the install reports `phone has no Loop Segments`. To retry without the SideStore fallback's AP bounce, run `usb\Install-LoopSegmentsIpaViaUsb.ps1 -IpaPath "ios\build artifacts\ipa\LoopSegments.ipa" -NoBounce`. Seen again on 2026-11-28: the install timed out, and right after it LocalDevVPN and Loop Segments would not launch over USB either (`Failed to launch process`), so the SideStore fallback could not hand over the link; half an hour later, with no restart, the install took 3 s. Why it hangs is not known yet: before restarting, read `%TEMP%\sidestore-sign-install-trace.log` (each install step with its time, and the phone's own installer log; the `INSTALL_FAILED` line names the last step reached; [env_setup/zsign README](../../env_setup/zsign/README.md#usb-install-times-out)) and note whether the phone was locked.

**Silent hang after `phone has <build>` (pCloud):** if the install prints `[usb-install] IPA build N; phone has M.` and then nothing at all, pCloud Drive is stuck on `..\env_setup\zsign\zsign.exe`: **restart pCloud Drive**, then retry (check + details: [../env_setup/zsign](../../env_setup/zsign/README.md#pcloud-hang); a local copy goes in `zsignExe`). To find the line a silent hang is stuck on: `pwsh -Command "Set-PSDebug -Trace 1; & '.\windows\usb\Install-LoopSegmentsIpaViaUsb.ps1' -IpaPath '...'"`. Seen 2026-11-26: a deploy sat for over 10 min in the 5 s step. **After the pCloud restart, check `quest_tools`:** that night the restart left `P:\all_scripts\quest_tools` without its two newest files (`QuestTools.ps1`, `lib\QuestMediaActivity.ps1`, committed shortly before pCloud got stuck and probably never uploaded). pCloud deleted them again seconds after a `git checkout` restored them. Without `QuestTools.ps1` the next companion start cannot load quest_tools (a companion already running keeps working). Check with `git --git-dir="<git_repos>\quest_tools\.git" --work-tree="P:\all_scripts\quest_tools" status --short` (` D` = deleted on disk). The content is safe in git; clear the deletion on the pCloud side (web Trash / pending sync) before restoring, or it comes back.

**Setup (any Windows PC):** `.\setup\Set-LoopSegmentsSigning.ps1` does steps 2-5 and skips what is already done. `Setup-LoopSegmentsWindows.ps1` runs it too (`-SkipSigning` to skip). What lives where:

| What | Where | Per PC? |
|---|---|---|
| Certificate | `..\env_setup\zsign\signing.p12` next to the repo (gitignored there) | No: syncs with that folder (e.g. pCloud) |
| zsign | `zsignExe` in `loop-segments-windows.json`, else `..\env_setup\zsign\zsign.exe`, else `PATH` | No when in a synced folder |
| Password | Credential Manager, generic credential `SideStore-signing` (older setups: `LoopSegments-signing`, still found) | **Yes**: set it on each PC |
| Code | `..\env_setup\zsign\SideStoreSigning.ps1` + `sidestore_sign.py`, wrapped by `lib\Get-LoopSegmentsSigning.ps1` | No: in git ([ios_env_setup](https://github.com/dsouzaankit/ios_env_setup)) |
| Work files | `%USERPROFILE%\.loopsegments-sign-work` (deleted after each install) | Yes |

1. **Export the certificate** from SideStore as a **Full (.p12)** to iCloud Drive → Downloads: [steps](../../env_setup/zsign/README.md#set-up-a-pc).
2. **Run the setup with the export** (copies it to `..\env_setup\zsign\signing.p12`, asks for the password, downloads zsign if missing, runs the check):
   ```powershell
   .\setup\Set-LoopSegmentsSigning.ps1 -P12 "<path to the exported .p12>"
   ```
   Then **delete the export in iCloud Drive**: it's your signing key.
3. **Password:** the setup asks for it (`cmdkey`'s own prompt). Per PC: on another PC, just run `.\setup\Set-LoopSegmentsSigning.ps1` (no `-P12` if the folder synced). `-ResetPassword` asks again.
4. **zsign:** when none is found, the setup downloads the pinned version (SHA-256 checked) into `..\env_setup\zsign\`. No `env_setup` next to the repo: the setup stops and says to clone it. Elsewhere: set `zsignExe`, or put `zsign` on `PATH`.
5. **Check:** the setup ends with `READY <bundle id>; profile valid until …; certificate until …` (needs the iPhone on USB; without it, it only says everything is set up). Run `.\setup\Set-LoopSegmentsSigning.ps1` again any time to re-check.

**Check results** (`NO_P12`, `BAD_P12`, `NO_PROFILE …`, `NOT_INSTALLED`) and the 7-day profile vs 1-year certificate: [../env_setup/zsign](../../env_setup/zsign/README.md#check-results). For Loop Segments the fix for `NO_P12` / `NO_PASSWORD` / `BAD_P12` is `.\setup\Set-LoopSegmentsSigning.ps1` (`-P12 <file>`, `-ResetPassword`); on `NO_PROFILE … expired` the deploy uses the SideStore path until you refresh in SideStore.

**iCloud sync is slow (export not on the PC yet):** iCloud for Windows has no sync command. Restarting its Drive process makes it check again. This works for Apple's installer and the Microsoft Store version, since it restarts whatever is running:
```powershell
$p = (Get-Process iCloudDrive -ErrorAction Stop).Path; Stop-Process -Name iCloudDrive -Force; Start-Process $p
```
If it doesn't come back (the Store version may refuse a direct start), open **iCloud** from the Start menu. Or right-click the file in File Explorer → **Always keep on this device**. On the phone, the Files app must show the upload as finished (no cloud-arrow icon) first.

## Open Loop Segments over USB (pymobiledevice3)

Force-launch the app from the PC when the iPhone is **USB-connected** and trusted (iTunes / Apple Mobile Device Support). Used standalone or by `Run-PCloudWebCompanion.ps1` after Chromium. Scripts: `usb\Launch-LoopSegmentsViaUsb.ps1`, `usb\Kill-LoopSegmentsViaUsb.ps1`, `usb\Resolve-LoopSegmentsBundleId.py`, `usb\Probe-IphoneUnlock.py`, `usb\Probe-LoopSegmentsForeground.py`. Skips relaunch when USB DVT already reports the app **foreground** (`-ForceRelaunch` to always launch and allow a process restart). Otherwise DVT uses **`--no-kill-existing`** so a Keep Alive / lock-screen export is only brought forward (not killed). Launch order is **DVT `--userspace` first**; `core-device launch-application --userspace` often times out on the RSD handshake (iOS 26) and is only a fallback — a `TimeoutError` traceback there is not a failed launch if DVT then prints `Process launched with pid`. **Kill** (not Home): `usb\Kill-LoopSegmentsViaUsb.ps1` DVT-kills the process whether foreground or background — that is what stops Keep Alive and the `:8765` LAN page from the PC (Home only backgrounds).

```powershell
# Prefer Setup (installs 3.12 tooling). Manual:
py install 3.12
py -3.12 -m pip install -U pymobiledevice3
# Phone: Settings → Privacy & Security → Developer Mode → On
# Unlock phone, then:
.\usb\Launch-LoopSegmentsViaUsb.ps1
# If Developer Disk Image is already mounted:
.\usb\Launch-LoopSegmentsViaUsb.ps1 -SkipMount
```

| Topic | Notes |
|-------|--------|
| Bundle id | Usually `com.loopsegments.app`; AltStore may resign as `com.loopsegments.app.<suffix>`. **USB launch lookup is independent of that suffix** (and of whatever alphanumeric suffix AltStore shows in App IDs / the app name): each run re-resolves on the phone (`Resolve-LoopSegmentsBundleId.py` — prefix `com.loopsegments.app.*` or display name **Loop Segments**). LAN companion talks `:8765` only (ignores bundle id). |
| App ID renew vs suffix | AltStore **Renew App IDs** extends the same Apple slot — it does **not** change the resigned suffix. A new suffix appears only if AltStore **registers a new** App ID (e.g. delete + reinstall after the old slot expired). USB launch still finds the app either way. |
| Unlock | Needed only when companion actually USB-launches. Exit **3** if locked during launch — companion **warns** and Chromium stays open. Companion probes LAN (prints UP/DOWN); **skips USB launch** when LAN is up **and** `pcloud_list.json` reports **signedIn**; otherwise **foregrounds briefly**, waits for `:8765` (up to ~60 s (skipped when the phone's Wi-Fi address, read over USB, is off the phone LAN's /24: it cannot answer there, so LAN recover runs right away and moves it back)), then **USB Home** backgrounds again (unless `-SkipUsbLaunch` / `-SkipGoHome`). Skips relaunch when USB DVT already sees Loop Segments **foreground**; otherwise **`--no-kill-existing`**. If USB is missing but LAN is UP, warns and continues. Finish-time Home is skipped when the phone is locked (treated as already backgrounded) |
| Home on quit | Companion finish **POSTs `/keep_alive.json`** first (build **440+**) to **reset Keep Alive to 60 min**, then backgrounds Loop Segments over USB (`usb\Go-IphoneHomeViaUsb.ps1`) **in-process** (**only if it is still the foreground app**). Lock screen or already-backgrounded → skip (`HOME_USB_EXIT:0`). Prefers **DVT `--userspace`** (SpringBoard, then Settings) — the same path as USB launch. **`core-device hid --userspace`** is skipped by default (iOS 26 RSD `TimeoutError` typer dump); pass `-TryUserspaceHid` to try it anyway. No USB → skip. Each attempt times out (~25s); **Files first:** finish opens the **Files** app for 6 s, also when Loop Segments is already backgrounded, so iOS fetches the ended hotspot hold (`hotspot_hold.txt`) from iCloud before you unplug, and then returns to the app that was in front. While the companion runs, each change of that file (at the start, then about every 20 min) does the same by itself ([windows_tools](https://github.com/dsouzaankit/windows_tools) `Set-HotspotHold.ps1 -RefreshPhone`; needs USB; a locked phone gets it once unlocked, while the cable stays in). `-SkipGoHome` never presses Home, and skips Files too. A failed Home press does **not** fail the companion session (still exit 0), but the window **waits for Enter** so the dump stays readable. Direct runs of the Home script also wait on error unless `-NoWaitEnter` (throws `HOME_USB_EXIT:<code>` so the companion host is not killed). Finish also stops the phone rclone mount and runs Wi‑Fi→www AP bounce **in-process** so a dead WinFsp `L:` cannot hang a nested `pwsh` on `InitializeDefaultDrives`. The bounce restores the phone's internet over Wi‑Fi, which SideStore needs for its daily app refresh. Side effect: while the phone-LAN router restarts, the PC (and a Quest headset) join their other saved Wi‑Fi and stay there until the next companion start ([quest/README.md](quest/README.md#5-how-the-pc-finds-the-headset)). Export continues in background only if the app’s **Keep Alive** is on (default since build 272 — details in [../ios/README.md](../ios/README.md)) |
| Trust / 7-day cert | Free/Personal Team installs **stop opening after ~7 days** without refresh. **SideStore:** LocalDevVPN → Refresh. **AltStore:** start AltServer → USB + unlock → **Refresh All** → Trust → open once. Scripts **skip AltServer by default**; pass `-EnsureAltServer` / `-EnsureAltStorePrep` for AltStore |
| AltStore UDID (1006) | **“could not determine this device's UDID”** — reinstall AltStore from AltServer (USB). Then **Refresh All**. If Loop Segments is **“not available”**, reinstall the **same** IPA via My Apps → **+** (new GitHub build not required). See tip above / [BUILD-WITHOUT-MAC.md](../ios/BUILD-WITHOUT-MAC.md) |
| AltServer | **Skipped by default** everywhere. Opt-in: companion/USB/setup `-EnsureAltServer`; deploy/copy-to-icloud `-EnsureAltStorePrep`. Optional logon start: `.\sideload\Register-AltServerAtLogon.ps1` |
| “already mounted” | Harmless — DDI is up; script skips remount (or use `-SkipMount`) |
| Background launch | **Not supported** — USB launch opens/foregrounds the app (DVT **`--no-kill-existing`** unless `-ForceRelaunch`); lock only after Keep Alive is running (app setting) |
| Kill / stop LAN | USB Home leaves Keep Alive (and `:8765`) running. To stop the LAN page from the PC: `usb\Kill-LoopSegmentsViaUsb.ps1` (DVT kill). Foreground-only kill remains in `Probe-LoopSegmentsForeground.py --kill` (SideStore prep) |
| iOS 17+ / 26 launch | Tries **`dvt launch --userspace --no-kill-existing`** first (no admin). `core-device --userspace` RSD handshake timeouts are collapsed to one line and the next method is tried. If DVT also fails: elevated `py -3.12 -m pymobiledevice3 remote tunneld`, then `.\usb\Launch-LoopSegmentsViaUsb.ps1 -UseTunneld -SkipMount` |

<a id="iphone-usb-tethering-personal-hotspot-over-usb"></a>

## iPhone Personal Hotspot (PC on its Wi-Fi; shortcuts over USB)

The PC uses the iPhone's Personal Hotspot **over its own Wi-Fi**, not over the USB tether ("Apple Mobile Device Ethernet"): after the iPhone re-enumerates (a re-Trust prompt, a replug) that USB link often stays "Disconnected" even with Hotspot on, while the hotspot over Wi-Fi works (seen: Quest at `172.20.10.2`, PC Wi-Fi at `172.20.10.11`). The iPhone is `172.20.10.1` either way, so `phoneLanHost` does not change. The USB cable is still needed: it carries the shortcuts below (Hotspot on, the Hotspot screen), the Loop Segments launch and Home.

The hotspot's Wi-Fi name (SSID) is the iPhone's name, so its saved Windows profile has that name too, e.g. `Name’s iPhone` with iOS's curly apostrophe (U+2019). `lib\Get-LoopSegmentsWifi.ps1` (`Connect-LoopSegmentsPcWifiToIphone`) picks the profile named like the USB iPhone (`usbmux list` DeviceName; `'` and `’` count as the same), else one whose name contains `pcWifiIphoneHotspot` (`"iPhone"`). A locked or untrusted phone makes `usbmux list` empty, so only the name match is left then. It joins only once that SSID is **in range** (Wi-Fi scan): that is the proof Hotspot really is on, since a carrier may block it. **Join the iPhone's hotspot once by hand** in Windows Wi-Fi so the profile is saved; with no saved profile the companion start reports it and carries on.

pymobiledevice3 has no Personal Hotspot switch, and over USB the PC can bring an app to the front but not open a link. So the scripts have Loop Segments open `shortcuts://run-shortcut?name=Hotspot%20Screen%20On`, through `usb\LoopSegmentsShortcutLink.ps1`:

| Loop Segments | How the link is opened |
|---|---|
| Build 467+ | Loop Segments is brought to the front over USB **without a restart** (DVT launch, `--no-kill-existing`; not running = a plain start), and the PC posts the link to the running app's `POST /open_url.json` over the USB cable itself (usbmux to the phone's own `:8765`, so it works with the tether down). A running export carries on; Keep Alive and `:8765` stay up. `usb\Open-LinkInRunningLoopSegments.py` |
| Build 470+, going Home | The tether script also sends `"thenHome": true` (`--then-home`; not with `-NoGoHome`, never for the Hotspot screen). The app opens the shortcut as `shortcuts://x-callback-url/run-shortcut?name=…&x-success=loopsegments://home` (also `x-cancel` / `x-error`). When the shortcut ends, Shortcuts reopens Loop Segments, which sends itself to the Home Screen (`ReturnHomeLink.swift`): no USB step, so it works when the Hotspot change leaves `usbmux list` empty. The reply says so (`OPENED: then-home`) and the script's USB Home is skipped (`Home: Loop Segments goes to the Home Screen itself…`). No confirmation (older build, or `OPENED_UNCONFIRMED`) = the USB Home below as before. **Loop Segments hidden with Face ID** (App Library > Hidden): iOS does not let Shortcuts open a hidden app, so the callback fails (phone log: `IntentsErrorDomain Code=2005 "No applications are available to handle the loopsegments scheme"`) and the phone stays on All Shortcuts |
| Older (or `:8765` not answering over USB) | Fallback: Loop Segments is relaunched with `-openURL <link>` (`LaunchURLOpener.swift`), opens it and quits itself 1.5 s later: Keep Alive and `:8765` stop, and a running export would be killed. So the fallback is **skipped while the phone's `status.json` says an export is running** (exit 4). `usb\Open-LinkViaLoopSegments.py` |

The app only opens `shortcuts://run-shortcut` links whose shortcut name starts with `Hotspot` this way: custom names (`-ShortcutName`) must start with `Hotspot` too.

**Why not a built-in iOS app instead of Loop Segments.** Over USB the PC can only start an app (DVT launch, with launch arguments); it cannot make iOS open a URL. Loop Segments is the piece that turns that into a link: it reads `-openURL <link>` at launch, and build 467+ also takes the link from the PC over `POST /open_url.json`. Shortcuts, Safari and the other built-in apps ignore launch arguments and have no such route, so none of them can be told to run a shortcut. What does work without Loop Segments, if it is ever needed:

| Way | How | Catch |
|---|---|---|
| "App is Opened" automation | iPhone Shortcuts > Automation > App: an app you never use (Tips, Measure) > Is Opened > Run Immediately > Set Personal Hotspot On (+ Open URLs `prefs:root=INTERNET_TETHERING` for the screen). The PC then starts that app over USB (`launch('com.apple.tips')`) | Fires whenever you open that app yourself too; the phone must still be unlocked. Not wired into these scripts |
| "Charger is Connected" automation | Automation > Charger > Is Connected > Run Immediately > Set Personal Hotspot On | No PC step at all, but it also fires on any wall charger, and the PC does not decide when |
| Leave Personal Hotspot on | "Allow Others to Join" stays on; at companion start its SSID is in range, so the PC joins it with no shortcut | The unplug automation below turns it off again, and the Wi-Fi name still stops being advertised with no client joined (the Hotspot screen is still needed for the Quest) |

**Once, on the iPhone: create the `Hotspot Screen On` and `Hotspot Off Unless Held` shortcuts**

1. Open **Shortcuts** > **Shortcuts** tab > **+** (new shortcut).
2. Search actions for **Personal Hotspot** and add **Set Personal Hotspot**. Leave it as *Turn Personal Hotspot **On***.
3. Add **Open URLs** after it, URL `prefs:root=INTERNET_TETHERING` (the Personal Hotspot screen). No **Go to Home Screen** here: the screen has to stay open (below); the PC sends the phone Home itself once a client has joined.
4. Tap the name at the top and rename it to exactly **`Hotspot Screen On`** (the scripts open `shortcuts://run-shortcut?name=Hotspot%20Screen%20On`; the name must match, spaces included). Tap **Done**.
5. Add `Hotspot Off Unless Held` (iCloud link in [env_setup/ios_3d_loop_segments](../../env_setup/ios_3d_loop_segments/README.md) > **Add Shortcut**; steps to build it by hand: [windows_tools](https://github.com/dsouzaankit/windows_tools) README, *Set-HotspotHold.ps1*), named exactly **`Hotspot Off Unless Held`**. It turns Hotspot off unless `hotspot_hold.txt` says a session on the PC still uses it. Only the unplug automation below runs it; nothing on the PC does.
6. Run each once by hand, and allow anything iOS asks for, so the USB runs don't stop on a prompt.
7. Make sure **Settings > Personal Hotspot** works on your carrier plan.

**Or import `Hotspot Screen On`** instead of steps 1–4: signed export and iCloud link in [env_setup/ios_3d_loop_segments](../../env_setup/ios_3d_loop_segments/README.md) (keep the name; still do steps 5–7). Re-exports go there too.

Another name for `Hotspot Screen On`: pass `-ShortcutName`. A `Hotspot On` shortcut (Set Personal Hotspot On, no screen) from an older setup is no longer run by anything: delete it if you like. The same goes for the plain `Hotspot Off`, once the unplug automation below runs `Hotspot Off Unless Held`.

**Why `Hotspot Screen On` opens the screen: so a Wi-Fi client (the PC, the Quest) can find the hotspot.** With no Wi-Fi client joined, iOS stops advertising the hotspot's Wi-Fi name a short while after Hotspot turns on, so the Quest's Wi-Fi scan (and the PC's) does not list it. The Personal Hotspot screen in Settings makes iOS advertise it again; once a client (the PC's Wi-Fi, the Quest) has joined, it stays advertised. Turning Hotspot on first means it also works when Hotspot is off, so it is the one shortcut that turns Hotspot on: the companion start, the playlist workflows, **Open on Quest** and the plain tether run all use it. `Hotspot Off Unless Held` turns it off (unplug automation). Then, when the Quest cannot find the hotspot (phone unlocked; switch the Quest's Wi-Fi on while it waits):

```powershell
.\usb\Open-IphoneHotspotScreen.ps1                  # open the screen, wait up to 90 s for the Quest on adb, then Home (or Home as soon as this PC's Wi-Fi joins the hotspot)
.\usb\Open-IphoneHotspotScreen.ps1 -QuestWaitSec 0  # open the screen, no wait
```

| Point | Detail |
|-------|--------|
| Quest already there | The Quest on adb over the hotspot (`172.20.10.x`) means nothing is run (`-Force` runs anyway) |
| PC already there | This PC's Wi-Fi on the hotspot (`172.20.10.0/28`) means nothing is run either (`PC Wi-Fi is on the iPhone hotspot … Hotspot screen not needed`; `-Force` runs anyway): a joined client keeps iOS advertising the Wi-Fi name, so the Quest finds it without the screen. A Quest on another network is still named (exit 5): it does not move by itself. The USB tether does not count (it does not keep the name advertised). So once the companion start (or a playlist workflow) has the PC on the hotspot, `Hotspot Screen On` only matters when the PC drops off it (asleep, Windows moved it back to a router); keep the shortcut for that |
| Export running | Build 467+: runs as usual, the export carries on. Older builds: skipped (exit 4), even with `-Force`, since the fallback relaunch kills the running app, export included. Open Settings > Personal Hotspot on the phone by hand instead |
| Loop Segments | Build 467+ keeps running (no restart), so the Settings screen stays in front while the script waits. Older builds (fallback): Loop Segments quits itself 1.5 s after opening the link, and the script relaunches it over USB after the wait (`-NoRelaunch` skips that); relaunching takes the Settings screen away, but once joined, the Quest keeps the hotspot awake |
| Waiting | The Quest counts as joined when it shows on adb over the hotspot: `adb devices`, `adb connect` to its last address, then to every hotspot address that answers a ping, on each known adb port (the last address's, the port it has on another network, `questAdbPort`). Without adb on the Quest, the wait runs its full `-QuestWaitSec` and exits 3, though the Quest may have joined |
| Home after the Quest joins | As soon as the Quest shows on adb over the hotspot, or this PC's Wi-Fi joins the hotspot during the wait (the playlist workflow's hotspot step joins it; the wait for the Quest then goes on with the phone at Home), the phone is sent to the Home Screen (SpringBoard launch over USB), closing Settings > Personal Hotspot: a joined client keeps the hotspot advertised. Neither, or `-QuestWaitSec 0`: the screen stays open. `-NoGoHome` keeps it open anyway. Open on Quest gets this too (it runs the script with the full wait). The PC does this itself, with no Shortcuts callback and no `loopsegments://home`, so it works when Loop Segments is hidden with Face ID. Needs the phone unlocked: a locked phone refuses the launch, the script retries once after 3 s, then logs "Home Screen step failed (ignored)" (the Quest still counts as joined) |
| Quest on another network | When the Quest is on adb over another network (seen: it moved to a saved Wi-Fi while Hotspot was off), the script names that Wi-Fi: Android does not leave a working network for another saved one, so pick the iPhone in the headset's Wi-Fi list while the script waits. Still there at the end: exit 5 |
| Stuck USB | The shortcut step is stopped after `-LaunchTimeoutSec` (60 s; exit 1) and the fallback's relaunch after `-RelaunchTimeoutSec` (180 s). Seen: turning Hotspot on dropped the phone from usbmux (`usbmux list` = `[]`) and the launch hung. Fix: restart *Apple Mobile Device Service* (admin), then replug the iPhone |
| Companion start | When the hotspot's SSID is not in range, the companion start runs it hidden in the background to turn Hotspot on (`-QuestWaitSec 90 -NoRelaunch`; output in `%TEMP%\loopsegments-hotspot-screen-start.log` and its errors in `…start.log.err`, both echoed under the `[net]` lines), joins the SSID once the screen makes iOS advertise it, and the script sends the phone Home as soon as the PC's Wi-Fi is on (after an old-build fallback, the companion's own USB launch opens Loop Segments again just after). PC already on the hotspot, or SSID in range: not run. `"hotspotScreenOnTetherStart": false` = no shortcut at start-up (only a hotspot that is already on is joined) |
| Open on Quest | When the LAN page is on the iPhone hotspot (`172.20.10.x`), the button runs it first (full Quest wait, Home once the Quest or this PC's Wi-Fi joins; an old-build fallback also relaunches Loop Segments), then opens the page on the Quest. Quest already on the hotspot: no shortcut, the page opens at once. Otherwise the button reports *queued* until the page opens. Keep the phone unlocked. `"hotspotScreenOnQuestOpen": false` turns it off. Log: `%TEMP%\loopsegments-quest-lantab.log` (`Hotspot screen:` lines) |
| 3d_playlist_local workflows | At a playlist workflow start, when the PC has a `172.20.10.x` address (USB tether or Wi-Fi) or an iPhone is on USB with Hotspot still off, and the PC's Wi-Fi is not on a whitelisted router (quest_tools' `wifiWhitelist`, `["5pmY", "3pKe"]`; on one, the Quest stays on that router), 3d_playlist_local's Quest session (`individual_transcode\quest\Start-PlaylistLocalQuestSession.ps1`) runs this script in the background (Quest wait up to its `hotspotScreenQuestWaitSec`, 600 s; Home once the Quest joins, or as soon as the PC's Wi-Fi joins the hotspot; stopped when the workflow ends). Nothing runs when the Quest is already on the hotspot or another run is going. Once the iPhone's SSID is in range (proof the carrier allows Hotspot), the workflow joins the PC's Wi-Fi to it (its `pcWifiIphoneHotspot`, `"iPhone"`) so the Quest and the PC share the hotspot; not in range = it stays on that Wi-Fi. Keep the phone unlocked. Its own `"hotspotScreen": false` in `playlist-quest.json` turns it off (the keys here do not). Log: `Playlist session: hotspot screen - ...` lines |

Loop Segments cannot open the `prefs:` link itself (iOS does not let apps open Settings pages), so it goes through Shortcuts.

**Hotspot off on unplug (recommended).** Shortcuts > **Automation** > **+** > **Charger** > **Is Disconnected** > **Run Immediately**, and turn off **Notify When Run** so no "Running your automation" banner shows > action **Run Shortcut** `Hotspot Off Unless Held`. This turns Hotspot off when the USB cable comes out, unless the companion (only when its phone address is `172.20.x.x`) or a playlist workflow is still using it; the PC's Wi-Fi then drops off the hotspot and Windows joins another saved network by itself. This is the only thing that turns Hotspot off: the companion leaves it on at quit (below). The shortcut reads `hotspot_hold.txt`, which the PC keeps up to date in iCloud's Shortcuts folder; a session that ends sets it back first, before the rest of its cleanup, so iCloud has time to bring it to the phone. Steps: [windows_tools](https://github.com/dsouzaankit/windows_tools) README, *Set-HotspotHold.ps1*.

`usb\Enable-IphoneTetheringViaUsb.ps1` turns on the USB tether (shortcut `Hotspot Screen On`), for a PC that uses it by hand; the companion does not use it.

```powershell
.\usb\Enable-IphoneTetheringViaUsb.ps1               # USB tether: DONE/FAILED summary, saves phoneLanHost (172.20.10.1), Enter
.\usb\Enable-IphoneTetheringViaUsb.ps1 -Watch        # USB tether, every time an iPhone is plugged in
```

| Point | Detail |
|-------|--------|
| Stuck USB | Each pymobiledevice3 step (shortcut launch, Home, USB check) is stopped after `-LaunchTimeoutSec` (60 s); a stopped shortcut launch fails the run (exit 1). Seen: the phone dropped from usbmux (`usbmux list` = `[]`) and the launch hung for good. Fix: restart *Apple Mobile Device Service* (admin), then replug the iPhone |
| Home after the shortcut | Build 470+: Loop Segments goes Home by itself when the shortcut ends (table above), so none of this runs. Older builds: turning Hotspot on drops the iPhone off USB for a few seconds. Before pressing Home (which clears the Shortcuts app left in front) the script waits up to `-UsbBackSec` (30 s) for it to be back on USB (`[tether] iPhone dropped off USB … waiting`), and retries a failed press every 3 s until that time runs out, waiting for USB again before each try (`Home Screen step failed (try N) ... retrying`): the drop can start only after the shortcut returns, so the first check still sees the iPhone and the press then fails (seen 2026-12-03). Often it does not come back at all: Windows still lists the iPhone, but `usbmux list` stays `[]` until *Apple Mobile Device Service* is restarted and the phone replugged, so the phone stays on All Shortcuts, and its screen then auto-locks (Loop Segments keeps the screen on only while it is in front) and asks for Face ID. Not back in time = `Home skipped (Shortcuts stays in front)`. Before this wait, Home failed with `NoDeviceConnectedError` and the phone stayed on All Shortcuts. |
| When a shortcut runs | Companion start: `Hotspot Screen On` (through `usb\Open-IphoneHotspotScreen.ps1`) runs only when the PC is not on the hotspot already and its SSID is not in range. Plain run: `Hotspot Screen On` only if no tether ("Apple Mobile Device Ethernet") is up after `-GraceSec` (8 s). `Hotspot Off Unless Held`: only by the unplug automation |
| Loop Segments | Build 467+: brought to the front and keeps running; a running export carries on. Older builds (fallback): restarted, and it quits itself 1.5 s later (Keep Alive and `:8765` stop), so the fallback is skipped while an export runs (exit 4). |
| Companion start | When the saved `phoneLanHost` is on the hotspot (`172.20.10.x`, left by the last hotspot session), `lan\Select-LoopSegmentsPhoneNetwork.ps1` puts the PC's Wi-Fi on the hotspot at start-up, before `lan_config.json`: reads the iPhone's name over USB (before any shortcut: turning Hotspot on drops the phone off USB for a few seconds), then already on it = nothing to do; SSID in range = `netsh wlan connect`; otherwise `usb\Open-IphoneHotspotScreen.ps1` in the background (shortcut `Hotspot Screen On`; Home as soon as the PC joins), up to `-HotspotInRangeSec` (60 s) for the SSID to show, then `netsh wlan connect` and up to `-ConnectWaitSec` (25 s) for a `172.20.10.x` address. Log: `[net] PC Wi-Fi is on the iPhone hotspot '<profile>' (172.20.10.x, joined); not using the USB tether (Apple Mobile Device Ethernet).` The PC leaves the Wi-Fi it was on (its internet now goes over the iPhone's cellular data); a failed join goes back to it. A failure (no saved profile, not in range, no address) does not fall back to the USB tether or the phone LAN Wi-Fi, and `phoneLanHost` stays `172.20.10.1`. A saved `10.0.100.x` joins the `*5pmY*` Wi-Fi instead. `-SkipNetworkSelect` skips it |
| Companion quit | Hotspot is left on and **the PC's Wi-Fi stays on the hotspot**; the unplug automation above turns Hotspot off when the cable comes out, and Windows then moves the Wi-Fi to another saved network by itself. To get back to your router sooner, pick it in Windows Wi-Fi. The PC does not turn it off at quit: that dropped the phone off USB, so the USB Home could not run, and a hidden Loop Segments was left on All Shortcuts, locked. While Hotspot stays on, the PC keeps using its cellular data. |
| Phone must be unlocked | The USB launch fails on a locked phone. The PC cannot see the lock state over USB, so the error never says "locked": a `FOREGROUND_FAILED` / `LAUNCH_FAILED` while Keep Alive / `:8765` still answer (app alive in the background) almost always means a locked screen |
| Route metrics | On the hotspot over Wi-Fi, all of the PC's traffic (Clash/Mihomo's included) uses the iPhone's cellular data. If the USB tether is also up, Windows ranks it and the Wi-Fi equally (35 each) |
| `No iPhone on USB` while Windows shows the phone | Apple Mobile Device Service is listening (`127.0.0.1:27015`) but `usbmux list` is `[]`: restart the service (admin), **then replug** the phone. A restart alone or a replug alone did not fix it |

## Day-to-day mount

After setup, double-click **`rclone\Mount-PhoneL.cmd`** or run:

```cmd
rclone\Mount-PhoneL.cmd
```

Same as `.\rclone\Mount-LoopSegmentsRclone.ps1` — reads **`loop-segments-windows.json`** (IP, drive letter, rclone paths). Leave the window open while **L:** is in use; **Ctrl+C** stops the mount. If `pcld_ios_media/` exists on the phone, the mount **starts there** (`L:\loop`, `L:\archive`, `L:\scripts`) — do not create a nested `L:\pcld_ios_media`. Otherwise Explorer shows `L:\pcld_ios_media\`. After WinFsp attaches, the mount script notifies Explorer (**This PC**) so **L:** appears without F5; the same notify runs when the letter is removed (mount **Ctrl+C** / console X / LAN-watch unmount / `-Remove`). Before the mount is killed (LAN-watch, companion finish) and on that removal notify, Explorer tabs still open on **`L:\…`** are **closed silently** — refreshing a tab on the vanished letter is what popped *Location is not available*. Closed tabs are not reopened on remount. While mounted, the script polls phone `status.json` and **kills rclone** if LAN stays down ~60s (avoids Explorer hangs), then **keeps the window open, waits for the phone to answer again (re-reading `phoneLanHost`), and remounts the same letter** in that window (`-NoAutoRemount` to exit instead). If another mount already took the letter by then, it leaves that one alone and exits. If the phone LAN page cannot be reached at mount time, **`..\lan\Invoke-LoopSegmentsPhoneLanRecoverIfNeeded.ps1`** runs **in-process** and uses USB/`pcapd` (`env_setup\lan`) to align the phone with the PC subnet (or, without USB, reboots off-subnet routers under `P:\all_scripts\5g_router_reboot`), then retries (`-SkipOffSubnetRouterReboot` to disable). Mount log: **`%TEMP%\loopsegments-rclone-mount.log`** (copied to **`rclone\loopsegments-rclone-mount.log`** on quit). If the IP changed: `.\setup\Set-LoopSegmentsLANHost.ps1 <new-ip>` first.

Optional args: **`rclone\Mount-PhoneL.cmd -ReadOnly`**, **`-Remove`**, **`-TestOnly`**, **`-Unstick`**, **`-Quick`**, **`-NoLanWatch`**, **`-NoAutoRemount`**, **`-LanDownSeconds`**, **`-LanPollSeconds`**.

**Explorer frozen after LAN dies:** wait for auto-unmount (L: comes back by itself once the phone answers), or run **`rclone\Unstick-PhoneL.cmd`** (kills mount + restarts Explorer). If Explorer is already wedged: Task Manager → File → Run new task → full path to `Unstick-PhoneL.cmd`.

## Multiple iPhones — unified LAN listing

Each phone runs its own LAN server on **`http://<phone-ip>:8765/`**. To browse **all** phones from one place on the PC:

1. Add every phone to **`phoneLanHosts`** in `loop-segments-windows.json` (keep **`phoneLanHost`** as the primary rclone mount target):

```json
"phoneLanHost": "10.0.100.10",
"phoneLanHosts": [
  { "host": "10.0.100.10", "label": "iPhone A" },
  { "host": "10.0.100.11", "label": "iPhone B" }
]
```

2. One-shot JSON or HTML:

```powershell
.\lan\Get-LoopSegmentsUnifiedLANListing.ps1
.\lan\Get-LoopSegmentsUnifiedLANListing.ps1 -Format html -OutFile unified-lan.html
```

3. Live index page on the PC (re-polls phones on each refresh):

```powershell
.\lan\Serve-LoopSegmentsUnifiedLAN.ps1
# Open http://<pc-ip>:8766/
```

The page asks for the phone LAN login (`webdavUser` + `webdavPassword`, or a `phoneLanHosts` entry's password), because it shows what the phones keep behind that login. It also refuses clients outside private address ranges, and `Host` headers that are not an IP address or `localhost`. Open it by IP, not by a host name.

Links in the unified view point back to each phone’s `:8765` URL — playback and WebDAV still go to the phone that holds the file. **`rclone\Mount-LoopSegmentsRclone.ps1`** still mounts **one** phone at a time (`phoneLanHost`).

### LAN throughput (after rclone mount)

With **`L:`** up, measure PC ↔ phone Wi‑Fi both ways (phone HTTP + rclone mount copy) using a random media file under `L:\archive\` (or `L:\pcld_ios_media\archive\` if the mount is WebDAV root) (≥ `-MinBytes`, default **8 MB**):

```powershell
.\rclone\Mount-PhoneL.cmd          # leave open
.\lan\Measure-LoopSegmentsLanThroughput.ps1
# .\lan\Measure-LoopSegmentsLanThroughput.ps1 -MaxBytes 0      # full file
# .\lan\Measure-LoopSegmentsLanThroughput.ps1 -KeepLocal       # keep temp copy
```

Reports MB transferred and Mbps (default caps at **64 MB**), then recommends a **max media bitrate** for minute segments (**80%** of measured LAN, clamped 5–80 Mbps; Intel av1_qsv CBR near 100M codes blocky / hazy segments) and writes sidecars under `L:\scripts\lan_throughput.json` and `L:\archive\lan_recommended_segment_bitrate.json` (same names under `L:\pcld_ios_media\` if the mount is WebDAV root). **`run_batch_vr_hybrid.ps1`** / **`Run-TranscodeFfmpeg.ps1`** pick that up for `-SegmentVideoBitrateMbps` (flat + fisheye pass-2). If measured throughput is below **`minLanThroughputMbps`** (default **40**), **reboots Wi‑Fi on every known router except the current default gateway**, waits ~20s, and **re-measures** — up to **2** retries, or until throughput is at least the minimum. Companion runs the same loop after Chromium is open (this PC’s AP is left up). This is **not** 5G WAN speed. `-ResultFile <path>` also writes the final result (after re-checks, or `ok: false` with the error) as JSON; the companion writes `%TEMP%\loopsegments-lan-throughput.json`, which the **Quest control page** shows. Its **Measure LAN** button re-runs this probe (HTTP, plus the mount when it is up; never reboots routers): [quest/README.md](quest/README.md#lan-bandwidth-pc--phone-from-the-control-page).

**LAN page (phone `:8765`):** **LAN speed test** on **`/`** / **`/browse`** runs **5×** streamed **HTTP** Range downloads (same file, up to 64 MB each ≈ **320 MB** total) in whatever browser opens the page, takes the **median** Mbps, then **POSTs** `/lan_throughput.json` so the phone writes those same sidecars under `pcld_ios_media/` (no `L:` mount required). HTTP-only (`measureMethod: http-lan-page`) — **no** rclone mount leg and **no** other-router reboot; use this Measure script / companion for those. **WAN speed test** on the same pages (and companion startup): phone POSTs `/wan_throughput.json` — random pCloud video ≥**375 MB**, ~**30 s** WebDAV Range → Mbps (cellular OK).

**Quest encode budget:** segment / `3d_playlist_local` bitrate is for **PC or phone → Quest** play. Run the LAN page from the **Quest browser** so the probe is **phone → Quest** (often the slowest Wi‑Fi path and a better conservative ceiling than phone→PC). A PC-browser run still works for a quick phone→PC check, but it can overstate what Skybox/AirScreen will sustain. Median of 5×64 MB Ranges ≠ Skybox streaming — use the sidecar as headroom, not a perfect mimic.

**`Could not read the media list from the phone LAN server`:** nothing answered at `phoneLanHost` `:8765`, usually because Loop Segments is not open on the phone (it does not mean `archive/` is empty). If the companion’s USB launch never brought up the app or its Face ID prompt, check for an empty `usbmux list`: restart *Apple Mobile Device Service* (admin), then replug the iPhone.

**Do not run the probe during an active Virtual Desktop headset session.** VD streaming the PC screen uses about **50 Mbps** of LAN and will understate phone LAN capacity. The measure script prints this on the console (and warns again if Streamer is running).

## What goes in `loop-segments-windows.json`

| Field | Purpose |
|-------|---------|
| `phoneLanHost` | The companion asks for it at each start (hotspot / phone LAN / empty; 5 s, then the saved one; see [pcloud_web_companion/README.md](pcloud_web_companion/README.md)) and saves a changed choice here. Saved iPhone Wi‑Fi IP (fallback / forced when `phoneLanHostSource=config`). **Empty by default** (no built-in phone IP). Left empty, the companion looks for the phone on the network this PC is on at start (every address of its /24 on `:8765`, then USB), uses that address for the session and keeps the setting empty; not found = a warning, it looks again after the USB launch, and downloads wait in the pCloud inbox. To save an address instead: `setup\Setup-LoopSegmentsWindows.ps1` and the Quest helpers read it from whichever iPhone is on USB and save it. New phone: `.\setup\Set-LoopSegmentsLANHost.ps1 -ForceDiscover` |
| `phoneLanHostSource` | **Super-config:** `config` (default) = force `phoneLanHost`; `usb` = current Wi‑Fi read over USB at companion start (the phone's network monitor: its own address on `en0`; then its Wi‑Fi hardware address looked up in this PC's ARP table after one ping sweep of its own /24s (exact when they share a network); pcapd sniffing as the last fallback). Bare run of `setup\Set-LoopSegmentsPhoneLanHostSource.ps1` toggles |
| `preferUsbPhoneLanHost` | Mirror of `phoneLanHostSource` (`true`↔`usb`) for older callers |
| `phoneLanHosts` | Optional array `{ host, label?, port? }` — unified LAN listing across multiple iPhones |
| `lanPort` | Usually `8765` |
| `minLanThroughputMbps` | Companion/measure: if LAN probe is below this (default `40`), reboot other routers (not current gateway), settle, re-check (up to 2 retries) |
| `mountDriveLetter` | Preferred phone mount letter (default `L`). If that letter is already taken (e.g. Koofr), mount picks a **random free D–Z** and saves it here so Unstick/companion stay in sync. Reuse if rclone is already on that letter. |
| `rcloneRemoteName` | Block name in `rclone.conf` for the phone (default `loopsegments`) |
| `rcloneConfigPath` | **Empty** = auto (`%APPDATA%\rclone\rclone.conf`; created blank on first mount if missing). Only set a full path for a non-default location. |
| `rcloneExe` | **Empty** = `rclone` on PATH |
| `winfspDllPath` | **Empty** = search Program Files; set full path if detection fails |
| `skipWinFspCheck` | `true` if Koofr mount already proves WinFsp works |
| `webdavUser` / `webdavPassword` | Phone LAN WebDAV (defaults match app) |
| `ipaInstallWifiProfile` | **Empty** = each saved Windows Wi‑Fi profile in turn, those in range first (Windows' in-range list is often stale), until one gives an address off the `phoneLanHost` /24. `deploy.ps1`'s USB install moves the PC there when the phone's network after the phone LAN bounce is not already the PC's (SideStore needs www over Wi‑Fi) |
| `wanSeedFolder` | `"/p_cld_media"` (default): on the iPhone hotspot, the companion extension looks for a 375 MB+ video in this pCloud folder (up to 12 folders below it, through the pCloud API) for its startup WAN speed test by direct link ([pcloud_web_companion README](pcloud_web_companion/README.md)) |
| `iCloudDownloads` | **Empty** = `%USERPROFILE%\iCloudDrive\Downloads` — target for repo-root **`copy-to-icloud.ps1`** (also used by **`deploy.ps1`**) |
| `zsignExe` | **Empty** = auto: `..\env_setup\zsign\zsign.exe` next to the repo, else `zsign` on `PATH` (PC-signed USB install; `setup\Set-LoopSegmentsSigning.ps1` downloads it when none is found). Set it only when zsign lives elsewhere on this PC |
| `dlnaFolder` | Optional legacy note / junction target (Explorer); Quest uses `rclone serve dlna` instead |
| `rcloneDlnaAddr` | rclone serve dlna bind address (default `:7879`) |
| `rcloneDlnaName` | DLNA friendly name advertised on LAN (default `Loop Segments`) |
| `virtualDesktopStreamerExe` | Optional full path to **VirtualDesktop.Streamer.exe** if auto-detect misses (companion starts Streamer when idle, starts the service if stopped, and hides Streamer to the tray) |
| `questAdbHost` / `questAdbPort` | Quest Wi‑Fi IP and adb port (default `5555`) for the LAN page **Open on Quest** button. Empty host = an already-connected headset, the last address it was on adb at (`%TEMP%\loopsegments-quest-last-adb.txt`), or mDNS |
| `questAdbSerial` | Optional: pick this adb serial when several Android devices are connected |
| `questAdbExe` | **Empty** = `adb` on PATH / winget / Android SDK / MQDH |
| `questPhoneWifiReset` | `true` (default) = Open on Quest: when the Quest gets no answer from the phone, have the phone switch its Wi-Fi off and on, then open the page again; needs a one-time iPhone setup: [quest/README.md](quest/README.md#automatic-phone-wi-fi-reset) |
| `questPhoneWifiResetterPcName` | `wifiresetter-pc.local` (default) = the `.local` name this PC answers to during that reset; must match the URL in the iPhone's `Reset WiFi` shortcut |
| `questAdbRediscoverSec` | `60` (default) = headset not found over mDNS for this long and no adb device connected: restart the PC's adb server once to rediscover it (at most every 5 min). `0` = off. A headset that switched to another Wi-Fi network cannot be found this way: [quest/README.md](quest/README.md#5-how-the-pc-finds-the-headset) |
| `questSendLanLogin` | `true` (default) = the tab is signed in with the LAN login (login URL, then reloaded plain) |
| `questEnsureInsecureOriginFlag` | `true` (default) = Open on Quest reads `isSecureContext` in the LAN tab and, only when it is false, fixes Quest's `unsafely-treat-insecure-origin-as-secure` flag for the phone origin(s) (restarts Quest Browser, reopens the page) |
| `questClearHistoryOnExit` | `true` (default) = companion close deletes the Quest Browser history entries on the phone LAN page and the Quest control page (other history is kept) |
| `questWifiOffOnExit` | `true` (default) = companion quit opens the headset's **Settings > Wi-Fi** page (toggle in front, awake headset only) and switches its **Wi-Fi off** as its last Quest step (after history, browser, SKYBOX, sensor; before the AP bounce): a sleeping headset does not drain its battery on Wi-Fi or hop networks. While the history delete is postponed, the after-quit helper switches Wi-Fi off after its delete instead (before the held AP bounce). You switch Wi-Fi on in the headset before the next session; wireless debugging comes back by itself. `false` = leave Wi-Fi on |
| `pcWifiIphoneHotspot` | `"iPhone"` (default): companion start on the iPhone hotspot joins the saved Wi-Fi profile named like the USB iPhone (usbmux DeviceName), else one whose name contains this text. `""` = the usbmux name only ([iPhone Personal Hotspot](#iphone-personal-hotspot-pc-on-its-wi-fi-shortcuts-over-usb)) |
| `hotspotScreenOnTetherStart` | `true` (default) = companion start on the iPhone hotspot, when its SSID is not in range, runs `usb\Open-IphoneHotspotScreen.ps1` in the background (shortcut `Hotspot Screen On`: Hotspot on, its screen keeps the SSID advertised until the PC's Wi-Fi joins, then Home). `false` = no shortcut at start-up: only a hotspot that is already on is joined ([iPhone Personal Hotspot](#iphone-personal-hotspot-pc-on-its-wi-fi-shortcuts-over-usb)) |
| `hotspotScreenOnQuestOpen` | `true` (default) = **Open on Quest** with the LAN page on the iPhone hotspot (`172.20.10.x`) runs `usb\Open-IphoneHotspotScreen.ps1` first (nothing when the Quest or this PC's Wi-Fi is already on the hotspot; else the shortcut and up to 90 s for the Quest, then Home once it joins; on a build older than 467 also a Loop Segments relaunch), then opens the page. `false` = open the page only |
| `questHistoryRetryMinutes` | `120` (default) = if that delete fails at quit (nobody wearing the headset, so Quest Browser does not answer; or headset not on adb), a background helper does it once the headset is worn, for up to 2 h; it stops when the companion starts again. `0` = off: [quest/README.md](quest/README.md#after-quit-history-helper) |
| `questClearHistoryFallback` | `"day"` (default) = if that selective delete fails (at quit or in the after-quit helper), clear **all** Quest Browser history from the last 24 hours instead (also empties *Recently closed*; once per after-quit helper run); also `hour`, `week`, `fourweeks`, `all`, or `none` |
| `questCloseLanTabsOnExit` | `true` (default) = companion close first closes Quest Browser tabs on the phone LAN page (and the control page), keeping the last one as a new-tab page when they are the only tabs (Quest Browser's History list only answers with a tab open), then closes Quest Browser itself if Open on Quest started it and no other tabs are left |
| `questKeepAwakeDuringSession` | `true` (default) = while the companion runs, the Quest proximity sensor is held off (`prox_close`) so the headset stays awake on adb; cleanup deletes the Loop Segments history entries first, then turns the sensor back on |
| `questLockPcOnXrEnter` | `true` (default) = while the companion runs, lock this PC when the xr page enters VR / AR (**Enter VR** / **Enter AR** on the Quest). quest_tools' own `lockPcOnXrEnter` (`quest-tools.json`) wins when set: [quest/README.md](quest/README.md#lock-the-pc-when-the-xr-page-enters-vr--ar) |
| `companionCloseAfterKeepAliveMinutes` | `5` (default) = once the phone's Keep Alive has run out (not an export's) and the phone has not answered for 5 min, and no 3d_playlist_local workflow runs, the companion closes itself (its normal quit); `0` = never. Needs `questKeepAwakeDuringSession` ([quest/README.md](quest/README.md#keep-alive-while-the-quest-plays)). |
| `questControlPage` | `true` (default) = while the companion runs, serve the Quest control page on this PC's LAN address, port `questControlPort` (default `18766`), signed in with the phone LAN login; **Open on Quest** also opens it on the headset (`questControlPageOnQuest`) |
| `questSkyboxWebDav` | `true` (default) = the control page's SKYBOX **Push / Update / Clear** buttons (the phone as WebDAV server **Loop Segments**, signed in, at the address in `lan_config.json`), and removal of the Loop Segments entries from SKYBOX at companion close (phone WebDAV servers, any WebDAV server named Loop Segments, the rclone DLNA entry). Edits SKYBOX's database over adb and restarts SKYBOX (if open) only when the server changes |
| `questPlaylistSession` | `true` (default) = 3d_playlist_local workflows (hybrid / fisheye batch, flat orchestrator) hold the Quest sensor off at start, open the control page on the Quest (the workflow window prints a sign-in link for the PC), and get the **End session** button; see [quest/README.md](quest/README.md#3d_playlist_local-workflow-session-sensor-off-control-page-end-session) |
| `questPlaylistOpenWaitMinutes` | `0` (default) = workflow start: keep trying to open the page on the headset (every 5 s) until the workflow ends; a number = give up after that many minutes. The headset's Wi-Fi is usually off at a workflow start (the last cleanup switched it off) |
| `questPlaylistHistoryOrigins` | `[]` (default) = extra Quest Browser history origins to delete (`{pc}` = this PC's address) |
| `questPlaylistEnterExitSec` | `180` (default) = End session: seconds a workflow window gets to exit after Enter before it is killed (`0` = never) |
| `notes` | Free text (e.g. "Koofr remote = koofr on M:") |

## Koofr + Loop Segments on one PC

- **Koofr** and **loopsegments** can share one **`rclone.conf`** — different remote names and drive letters.
- Example: Koofr on **`M:`**, phone on **`L:`** via `mountDriveLetter`.

## Moving to another PC

1. Clone, copy, or sync the repo (`.pcloudignore` skips per-PC junk; do **not** commit `loop-segments-windows.json`).
2. On the new PC: `.\setup\Setup-LoopSegmentsWindows.ps1 -PhoneHost <ip>` (clears foreign `rcloneConfigPath`, builds a local companion venv).
3. Leave **`rcloneConfigPath`** empty unless this PC stores rclone.conf somewhere non-standard.
4. Do **not** rely on a synced `pcloud_web_companion\.venv` — it embeds absolute Python paths from the old user/PC.
5. **PC-signed USB install:** Setup runs `.\setup\Set-LoopSegmentsSigning.ps1`. `..\env_setup\zsign\signing.p12` and zsign come with the synced `env_setup` folder next to the repo (a fresh clone has neither: pass `-P12 <export>`; zsign is downloaded), and it asks for the .p12 password, which each PC keeps in its own Credential Manager.

| Stays on P: / repo (intentional) | Machine-local only |
|----------------------------------|--------------------|
| Extension source, scripts | `%LOCALAPPDATA%\pcloud_web_companion\venv` |
| `chromium-profile.zip` (shared pCloud login) | Playwright browsers, unpacked extension, REST log |
| | `loop-segments-windows.json` (per-PC phone IP) |
| `..\env_setup\zsign\` (`signing.p12`, `zsign.exe`) | .p12 password (Credential Manager `SideStore-signing`, or the older `LoopSegments-signing`) |

## Scripts

| Script | Role |
|--------|------|
| `setup\Setup-LoopSegmentsWindows.ps1` | **New PC bootstrap** — Python 3.12 / pymobiledevice3 / companion venv / portable json |
| `lib\Get-LoopSegmentsPython.ps1` | Shared Python picker (dot-sourced; prefer 3.12, skip 3.14+) |
| `lib\LoopSegments-Windows.ps1` | Shared config (dot-sourced; do not run alone) |
| `lib\Get-LoopSegmentsAltServer.ps1` | Loop Segments wrapper around **`..\env_setup\altserver_refresh\lib\Get-AltServer.ps1`** (locate/start); 7-day / Trust copy stays here |
| `lib\Get-LoopSegmentsVirtualDesktop.ps1` | Locate/start **Virtual Desktop Streamer**, start the service if it is stopped, and hide the Streamer window to the **tray** (`-SkipVirtualDesktop` to skip). Companion finish does not quit Streamer |
| `lib\Get-LoopSegmentsClash.ps1` | Optional: if Clash/mihomo is running, UAC-run **`env_setup\altserver_refresh\VpnMulticast\Remove-VpnMulticastRoute.ps1`** so TUN `224.0.0.0/4` does not steal `.local` mDNS. Phone-IP / `:8765` use numeric IPs and do not need this. |
| `setup\Set-LoopSegmentsSigning.ps1` | PC-signed USB install setup on any PC (Setup runs it; `-SkipSigning` there): downloads zsign (pinned version, SHA-256 checked) when none is found, `-P12 <export>` copies SideStore's certificate to `..\env_setup\zsign\signing.p12`, asks for its password via `cmdkey` (per PC; `-ResetPassword`), then runs the check. `-NoPrompt`, `-SkipZsign`. Exit 0 ready (or set up, no iPhone on USB), 1 something missing |
| `setup\Set-LoopSegmentsWindows.ps1` | Edit per-PC json |
| `setup\Set-LoopSegmentsPhoneLanHostSource.ps1` | **Super-config** before companion: bare run / double-click **toggles** `usb`↔`config`; also `-Usb` / `-Config` / `-Show` |
| `setup\Set-LoopSegmentsLANHost.ps1` | Set `phoneLanHost` (no args = read over USB; or pass IP; `-ForceDiscover` re-reads USB even if `:8765` up) |
| `lan\Discover-LoopSegmentsLanHost.ps1` | USB → save `phoneLanHost`: the phone's own address on its TCP connections over `en0` from its DVT network monitor (`usb\LoopSegments-UsbInfo.py wifi-ip`); nothing open on Wi‑Fi → the phone's Wi‑Fi address in this PC's ARP table after a ping sweep (`source: usb-mac-arp`, exact on a shared network) → pcapd sniffing fallback (a guess: it can pick a peer such as this PC) (`-Force`, `-NoSave` print only; Enter on direct run, `-NoWaitEnter` for callers) |
| `lan\Get-LoopSegmentsUnifiedLANListing.ps1` | **Pool media listings** from all `phoneLanHosts` → JSON or HTML |
| `lan\Serve-LoopSegmentsUnifiedLAN.ps1` | PC HTTP index on `:8766` (merged view; phones still serve files on `:8765`) |
| `lan\Invoke-LoopSegmentsGatewayWifiRebootIfNeeded.ps1` | Wrong subnet: **saved-Wi‑Fi switch first** (`lib\Get-LoopSegmentsWifi.ps1`, no reboot); none reaches the subnet → **loop** (wait tcp/23 → reboot → wait up to ~20s for new PC LAN IP or AP back on telnet → re-check, max 3 rounds; telnet fail continues) / forced / **off-subnet sequential** / **`-RebootOtherRouters`** (low Mbps: every known AP except current gateway) / **`-BouncePhoneLanAp`** (phone LAN page subnet AP after Wi‑Fi→www probe fail; ~20s tcp/23 wait; if WifiRestart drops the telnet session then tcp/23 returns, treats that as success and does **not** reboot twice; exits 1 if bounce does not confirm). **Off-subnet / other-router passes skip APs with closed tcp/23** (avoids ~60s telnet WinError 10060). Direct run waits for Enter; companion passes `-NoWaitEnter`. Quit-time bounce also passes **`-InProcessThrowExit`**: sets `LoopSegmentsGatewayExitCode` and throws `GATEWAY_EXIT:<code>` (including **0**); the script’s outer `try/catch` swallows that quietly (no red stack). No nested `pwsh` / dead-`L:` hang. While the Quest after-quit history helper is waiting for the headset, the quit holds this bounce (`%TEMP%\loopsegments-wifi-bounce-pending.json`) and the helper runs it afterwards (after the delete or its 2 h give-up; output `%TEMP%\loopsegments-wifi-bounce.log`): bouncing first would move the headset to the other Wi-Fi, out of the PC's reach. |
| `lan\Invoke-LoopSegmentsPhoneLanRecoverIfNeeded.ps1` | **iOS tethering** (USB or Personal Hotspot Wi‑Fi: `phoneLanHost` is this PC's default gateway, e.g. `172.20.10.1`) counts as on-subnet: skips the `pcapd` check and never bounces routers (app build 455+ serves `:8765` on the hotspot bridge). Otherwise in-process USB/`pcapd` via **`env_setup\lan`** (phone IP vs PC subnet), then wait for `:8765`. If already on-subnet: short `:8765` wait (**5 s**, `-WaitOnSubnetSec`); if still down, **USB-launches** with **`-ForceRelaunch`** (avoids “already foreground” skip when `:8765` is dead), waits (**60 s**, `-WaitAfterUsbLaunchSec`), then **USB Home** backgrounds again (companion-style; `-SkipUsbLaunch` / `-SkipGoHome`). Does **not** burn the **45 s** pre-reboot grace or bounce routers when Wi‑Fi is already right. Off-subnet / no USB: wait **`-WaitBeforeRebootSec`** (45) then off-subnet router reboot. Idle phone → **soft exit 4**. `-NoWaitEnter` throws `LAN_RECOVER_EXIT:<code>`. |
| `lan\Invoke-LoopSegmentsCompanionWifiReorientAfterIpa.ps1` | **After IPA deploy:** re-run companion Wi‑Fi setup — gateway align (`Invoke-LoopSegmentsGatewayWifiRebootIfNeeded`) then phone LAN recover (`Invoke-LoopSegmentsPhoneLanRecoverIfNeeded`). If `:8765` is still down (often after bouncing off the phone LAN for SideStore), USB-foregrounds Loop Segments and waits again. Direct run waits for Enter; `-NoWaitEnter` throws `COMPANION_WIFI_REORIENT_EXIT:<code>`. |
| `lan\Measure-LoopSegmentsLanThroughput.ps1` | Time up to 64 MB via phone HTTP (+ optional rclone mount) from a random `L:\archive\` (or `L:\pcld_ios_media\archive\`) media file → Mbps + recommended max segment bitrate sidecar for hybrid batch. Phone LAN **LAN speed test** writes the same sidecars over HTTP only (no mount / no router reboot) |
| `lan\Start-LoopSegmentsCloudflareTunnel.ps1` | **Deprecated.** Asks you to type YES before starting, or pass `-AcceptPublicExposure`. **Cloudflare quick tunnel** to configured `phoneLanHost`:`lanPort` (default `:8765`). Prints / clipboard-copies `*.trycloudflare.com` host for the LAN page tunnel textbox → **Update links** (Quest WebXR). Needs `cloudflared` on PATH (`winget install Cloudflare.cloudflared`). Leave window open; Ctrl+C stops. **Security:** while running, the tunnel exposes the whole phone server (media, pCloud listing, export controls) at a public URL, and the LAN password is public in this repo. Close it as soon as you are done, and prefer the Quest insecure-origin flag. Build 443+: save the printed host in the LAN page's Cloudflare tunnel box, or the phone refuses the tunnel (421). |
| `rclone\Mount-PhoneL.cmd` | **Day-to-day** launcher → `Mount-LoopSegmentsRclone.ps1` |
| `rclone\Serve-PhoneDlna.cmd` | **Day-to-day** launcher → `Serve-LoopSegmentsRcloneDlna.ps1` (Quest Network) |
| `rclone\Unstick-PhoneL.cmd` | Kill dead phone mount + restart Explorer |
| `rclone\Mount-LoopSegmentsRclone.ps1` | **`-TestOnly`** / mount / **`-Remove`** / **`-Unstick`** / **`-Quick`** / LAN watch + auto-remount / **`-RemovePort80Proxy`** |
| `rclone\Serve-LoopSegmentsRcloneDlna.ps1` | **`-TestOnly`** / `rclone serve dlna` / **`-Remove`** / **`-Quick`** / **`-Hidden`** (used by the companion's `-EnableRcloneDlna`) / LAN watch |
| `%TEMP%\loopsegments-rclone-mount.log` | live rclone mount log (copied to `rclone\loopsegments-rclone-mount.log` on quit) |
| `%TEMP%\loopsegments-rclone-dlna.log` | live rclone DLNA serve log |
| `pcloud_web_companion\Run-PCloudWebCompanion.ps1` | PC companion: gateway subnet check/reboot, USB-launch Loop Segments, sync profile, start Chromium, Quest control |
| `quest\Watch-LoopSegmentsQuestLanTab.ps1` | Quest Browser over adb + DevTools: `-Once` (the **Open on Quest** button, with `-WaitMinutes 7` so a click on an asleep headset opens the page when it wakes) opens the phone LAN page in a signed-in **normal tab** and checks `isSecureContext` there (fixes the insecure-origin flag only when false); `-EnsureFlags` fixes the flag through `chrome://flags` (by hand); `-ResetFlags` resets all `chrome://flags` entries and restarts the browser (`quest\Reset-QuestBrowserFlags.ps1` wraps it); `-ClearHistory` deletes the Quest Browser history entries on the phone LAN page and the control page, keeping other history (companion close); a failed quit-time delete goes to quest_tools' detached after-quit helper (`Invoke-QuestHistoryRetry.ps1`: does it once the headset is worn, up to `questHistoryRetryMinutes`, then `quest\Invoke-LoopSegmentsHeldWifiBounce.ps1` runs any Wi-Fi AP bounce the quit held for it); `-KeepAwakeSession` holds the proximity sensor off while the companion runs (only once the headset is awake: it would wake one in standby); `-EnableProximity` turns it back on (companion close); `-SkyboxPush` / `-SkyboxUpdate` / `-ClearSkyboxWebDav` put the phone in SKYBOX as a WebDAV server, move it to the current address, or remove it (the control page buttons; the clear also at companion close; via quest_tools' `lib\QuestSkybox.ps1`). Without a mode it opens the page once, like `-Once` (the old keep-watching mode is gone). Setup: [quest/README.md](quest/README.md). Log `%TEMP%\loopsegments-quest-lantab.log` |
| `quest\Set-LoopSegmentsQuestProximitySensor.ps1` | Flip the Quest proximity sensor (off = headset stays awake on adb and shows a "Proximity sensor OFF" notification, opening the notifications list for 20 s to show it; on = sleeps when taken off, notification removed), show the final state or the error, wait for Enter. First moves this PC to the phone's network if it is on another one (runs `lan\Invoke-LoopSegmentsGatewayWifiRebootIfNeeded.ps1`, like companion startup; `-SkipNetworkCheck` skips it), then waits up to 2 min for the headset on adb (`-WaitSec`); never cycles the PC through other saved Wi-Fi networks (it passes quest_tools' `-NoNetworkCycle`, so the PC stays on the phone's network). `-State On|Off|Toggle` (default Toggle), `-NoWait` |
| `quest\Reset-QuestBrowserFlags.ps1` | Reset all Quest Browser `chrome://flags` entries to their defaults (*Reset all*) and restart Quest Browser (closes its tabs; closed again afterwards if it was not running, its own history / *Recently closed* traces removed), checking the insecure-origin flag is no longer enabled afterwards; the next **Open on Quest** sets that flag again. Like `Set-LoopSegmentsQuestProximitySensor.ps1`: moves this PC to the phone's network first if needed, then waits up to 2 min for the headset on adb. Needs the phone LAN page up and the headset worn. Log `%TEMP%\loopsegments-quest-lantab.log` |
| `quest\Set-LoopSegmentsQuestWifiOff.ps1` | Switch the headset's **Wi-Fi off** now (Settings > Wi-Fi opened first on an awake headset), whatever `questWifiOffOnExit` says; adb drops right after. Like `Set-LoopSegmentsQuestProximitySensor.ps1`: PC onto the phone's network first, waits up to 2 min for the headset on adb. Switch Wi-Fi back on in the headset |
| `quest\QuestToolsPath.ps1` | Finds the **quest_tools** repo (`$env:QUEST_TOOLS_REPO`, else `P:\all_scripts\quest_tools` next to `iOS apps`): the generic headset layer these `quest\` scripts load (adb, finding the headset, proximity sensor, Wi-Fi off, Quest Browser DevTools, SKYBOX database; the sensor / Wi-Fi tools above forward to its copies). Setup and adb trouble: `quest_tools\README.md` |
| `quest\LoopSegmentsControlTiles.ps1` | This repo's tiles on the shared Quest control page (quest_tools `QuestControlHost.ps1`, port `controlPort` / `questControlPort`, default 18766): SKYBOX Push / Update / Clear, Measure LAN (PC ↔ phone), **End session** (companion-only sessions: 3d_playlist_local's `Invoke-PlaylistLocalQuestShutdown.ps1`, else a graceful close of the companion's Chromium; hidden while a 3d_playlist_local workflow's Session Control tile is on the page), recent SKYBOX log; the phone LAN login also signs in. Registered by the companion at startup, removed at close |
| `usb\Launch-LoopSegmentsViaUsb.ps1` | Force-open Loop Segments over USB (`pymobiledevice3`); DVT `--userspace --no-kill-existing` first; skips if already foreground; exit **3** if phone locked |
| `usb\Kill-LoopSegmentsViaUsb.ps1` | Force-quit Loop Segments over USB (DVT kill + SIGKILL, matches `LoopSegments` / `.app` path even when background Keep Alive omits bundle id) — stops Keep Alive / `:8765`; verifies process gone and optionally waits until LAN is down (exit **1** if still up; `-SkipLanCheck` / `-LanWaitSec`) |
| `usb\Enable-IphoneTetheringViaUsb.ps1` | iPhone USB tethering on: runs the iPhone shortcut "Hotspot Screen On" (actions: **Set Personal Hotspot** On, then **Open URLs** the Personal Hotspot screen; another name via `-ShortcutName`) through `LoopSegmentsShortcutLink.ps1`, waits for "Apple Mobile Device Ethernet" to get an IPv4, then goes Home. It runs `Hotspot Screen On` only when no tether is up after waiting `-GraceSec` 8 s for an already-on Hotspot. On success saves the phone's tether IP (adapter gateway, normally `172.20.10.1`) as `phoneLanHost`, prints a DONE/FAILED summary (PC IP, phone IP, `phoneLanHost` change, `:8765` reachable) and waits for Enter. pymobiledevice3 has no hotspot switch, so the shortcut is required. `-Watch` repeats on every plug-in (summary + beep, no Enter); `-ShortcutName` / `-WaitSec`. Exit **0** up, **1** failed, **2** no USB iPhone, **4** skipped (old build, export running) |
| `lan\Select-LoopSegmentsPhoneNetwork.ps1` | Run by the companion at start-up, before `lan_config.json` is written. Brings up the network the saved `phoneLanHost` (as confirmed in the start-up prompt) points at: **`10.0.100.x`** → scans and joins the phone LAN AP's Wi-Fi (`netsh wlan connect` to the saved profile matching `*5pmY*`, 5 GHz first, rescan when netsh says not available, up to `-ConnectWaitSec` 25 s; already on that /24 = nothing to do; no IP there = back to the previous Wi-Fi), then reports whether AP `10.0.100.2` answers; **`172.20.10.x`** → the PC's Wi-Fi joins the iPhone's Personal Hotspot (profile named like the USB iPhone, else containing `pcWifiIphoneHotspot`; joined only once its SSID is in range; not in range = `usb\Open-IphoneHotspotScreen.ps1` in the background turns Hotspot on with its screen first, `hotspotScreenOnTetherStart`); the USB tether is not used ([iPhone Personal Hotspot](#iphone-personal-hotspot-pc-on-its-wi-fi-shortcuts-over-usb)); **anything else** → nothing. Never changes `phoneLanHost` (any rewrite during the hotspot step is put back byte-for-byte) and a failed switch does not try the other network. `-WifiApHost`, `-WifiProfile` / `-WifiProfileMatch`, `-ConnectWaitSec`, `-HotspotInRangeSec`, `-HotspotScreenQuestWaitSec`. Exit **0** phone LAN Wi-Fi, **3** iPhone hotspot Wi-Fi, **4** other host, **1** switch failed |
| `usb\Prepare-PhoneForSideStoreViaUsb.ps1` | Run by repo-root `deploy.ps1` after it triggers the IPA build (and before the USB install with `-UseLatest` / `-RunId`). iPhone on USB (usbmux) → quits Loop Segments if it is the **foreground** app (`deploy.ps1` always passes `-NoQuit`, and skips this script with `-SkipUsbInstall`: the USB install relaunches the app at the handover, so it stays open during the build; the quit is for running this script by hand) (DVT kill via `usb\Probe-LoopSegmentsForeground.py --kill`; not while an export or the pending queue runs, checked on the LAN page when reachable) → connects LocalDevVPN if its tunnel process is not running (`usb\Connect-LocalDevVPNViaUsb.py`: launches it, its **Auto-connect on launch** connects in ~5 s, then Home Screen) and leaves `%TEMP%\loopsegments-vpn-turned-on.json` so the install switches it back off. Also leaves `%TEMP%\loopsegments-export-busy.json` while an export or the pending queue runs, so the install never restarts the phone then. No router is touched (the phone LAN Wi‑Fi has no gateway on purpose). LocalDevVPN is skipped when the PC-signed install is ready (`lib\Get-LoopSegmentsSigning.ps1`). `-NoQuit`, `-NoVpn`, `-ForceVpn` (connect anyway: the install's SideStore fallback). Always exit 0 |
| `usb\Install-LoopSegmentsIpaViaUsb.ps1` | Run by repo-root `deploy.ps1` after the IPA download. iPhone on USB, not already on the IPA's build (`-Force`: the same build is reinstalled; an IPA older than the phone's build is never installed) → moves the phone and the PC **off** the phone LAN (`phoneLanHost` /24; SideStore signs over Wi‑Fi www, which the phone LAN lacks): phone on it (read over USB from the DVT network monitor: its address on its **TCP** connections over `en0`; none = no www on Wi‑Fi = the phone LAN, since leftover UDP sockets can keep an old address; `wifi-assoc` tells that apart from no Wi‑Fi at all, 5G only, where a bounce is skipped and the script waits for the phone to join a Wi‑Fi, asking you to tap it; every check during these waits prints the phone's state) → PC onto the phone LAN first (the AP's restart command, telnet, only answers there; `netsh wlan connect` to saved profiles, in range first) → `lan\Invoke-LoopSegmentsGatewayWifiRebootIfNeeded.ps1 -BouncePhoneLanAp` so the phone hops to another saved Wi‑Fi, (no wait for the bounced AP to come back, which can take minutes; `-NoBounce` skips); PC not on the phone's new /24 → `netsh wlan connect` to `ipaInstallWifiProfile` or each saved profile (in range first; the in-range list is often stale) → quits SideStore and restarts LocalDevVPN (tunnel extension quit, fresh app, Auto-connect, ~12 s; no Loop Segments launch) so every try starts both fresh → checks the phone is still on the install Wi‑Fi (its Wi‑Fi address from `wifi-assoc` — iOS uses a private address per network, and redacts SSID/BSSID — and not dropped to 5G), right before the link and every 10 s until the download starts; right before the link and to confirm a "left" it also compares the phone's network name from its live Wi‑Fi log (`wifi-ssid`: wifid's `CurrentBSS {name - bssid}`, unredacted, but an idle phone may log none for a while) with the PC's; if it left (e.g. back to the phone LAN AP, SideStore -1001) it is moved again, or the try is retried like a cut download → launches the link (a launch refused on a locked phone is retried every 10 s for ~1 min) → serves the IPA once at `http://<PC IP>:8766/<random>/LoopSegments.ipa` (TcpListener: no URL ACL / admin; PowerShell 7 inbound firewall allow) → launches Loop Segments over USB with `-openURL sidestore://install?url=…` (`usb\Open-LinkViaLoopSegments.py`; build **428+** opens it and quits) → you tap **Install** in SideStore → a failed try (download cut short, e.g. -1005 — the phone's network at the cut is logged — or SideStore never finished) is retried once (both re-checked, link reopened, tap again); if that fails too, `-RestartPhoneOnError` (set by `deploy.ps1`, off with `-NoPhoneRestart`) restarts the phone over USB, waits for you to unlock it and for LocalDevVPN to reconnect, then tries a last time (not while an export runs: `%TEMP%\loopsegments-export-busy.json` from the prep) → stops serving after one full download (`-WaitSec`, 300) → waits for the phone to report the new build (checked every 1 s on one USB connection; `-InstallWaitSec`, 180) → if the www check switched LocalDevVPN on (`%TEMP%\loopsegments-vpn-turned-on.json`, under 3 h old), quits LocalDevVPN's tunnel extension (no app launch, so no Face ID prompt), then goes back to the Home Screen, all on one USB connection (`usb\LoopSegments-UsbInfo.py vpn-off`, about 4 s; the VPN connect step also ends on the Home Screen). `-KeepVpn` leaves it on. Nothing moves them back afterwards: the phone usually rejoins the phone LAN by itself once that AP's Wi‑Fi is back (iOS auto-join), and the companion's start-up network check moves the PC, and the phone if still needed. The VPN marker is kept up to 3 h, so a deploy that could not switch the VPN off (e.g. timed out) is cleaned up by the next one, even if the VPN was on when that one started. SideStore's *"Some sources were unable to load"* pop-up is harmless here (sources are not used; it only matters if all fail = no internet). **Tried first:** the [PC-signed USB install](#pc-signed-usb-install-zsign-no-install-tap) (`..\env_setup\zsign\sidestore_sign.py`: no tap, no Wi‑Fi moves); not set up or failed → it connects LocalDevVPN (`Prepare-PhoneForSideStoreViaUsb.ps1 -ForceVpn`) and runs the SideStore flow above. `-NoSignedInstall`, `-SigningP12`, `-SigningCredTarget`. Exit 0 installed / skipped, 1 not confirmed, 2 could not start |
| `lib\Get-LoopSegmentsSigning.ps1` | Loop Segments wrapper around [`..\env_setup\zsign`](../../env_setup/zsign/README.md) (dot-sources `SideStoreSigning.ps1`), shared by the prep, the install and the signing setup: the `.p12` and zsign there, the credential (`SideStore-signing`, else `LoopSegments-signing`), `Find-LoopSegmentsZsign` (`zsignExe`, else `..\env_setup\zsign\zsign.exe`, else `PATH`), `Invoke-LoopSegmentsSignPy` (runs `sidestore_sign.py` with `com.loopsegments.app` / `Loop Segments`), `Invoke-LoopSegmentsSigningCheck`, `Test-LoopSegmentsSignedInstallReady`. No `env_setup` next to the repo: not set up, deploys use SideStore |
| `usb\Connect-LocalDevVPNViaUsb.py`, `usb\Open-LinkViaLoopSegments.py`, `usb\LoopSegments-UsbInfo.py` | USB helpers (shared code in `usb\loopsegments_dvt.py`): connect LocalDevVPN (launch it; its tunnel extension in the process list = connected), launch Loop Segments with a link, and read the installed / IPA build and VPN tunnel state |
| `usb\Go-IphoneHomeViaUsb.ps1` | Background the app on companion finish (and after the companion's brief USB foreground) if it is still foreground. Runs **`usb\Home-LoopSegmentsViaUsb.py` first**: lock probe, foreground probe, SpringBoard launch (Settings fallback) and post-check in **one Python process over one userspace tunnel** (~3 s to decide vs ~6 s for the old separate probes, which each paid their own tunnel handshake). Anything it cannot settle (tunnel/DVT error, timeout, still foreground) falls back to the per-step path (skip when backgrounded or lock screen; DVT `--userspace` first; HID `--userspace` skipped unless `-TryUserspaceHid`); no USB → skip. Direct run waits for Enter on error; companion/watchdog pass `-NoWaitEnter` (**in-process**, throws `HOME_USB_EXIT:<code>`) and companion pauses itself after a Home fail |
| `usb\Probe-IphoneUnlock.py` / `usb\Resolve-LoopSegmentsBundleId.py` / `usb\Probe-LoopSegmentsForeground.py` | Helpers for USB unlock probe, AltStore bundle-id suffix, and foreground skip |
| `pcloud_web_companion/` | MV3 extension + `_run_chromium.ps1` (see that folder’s README) |
| `sideload\Register-AltServerAtLogon.ps1` | **AltStore only:** AltServer at logon. **SideStore:** skip or `-Unregister` (LocalDevVPN Wi‑Fi refresh; no PC). UsbWatch is a **different** task — unregister with `env_setup\altserver_refresh\usb\Register-IphoneUsbAltServer.ps1 -Unregister` (also kills leftover Watch processes; task-only unregister used to leave an orphan that still started AltServer on plug-in) |
| `sideload\Register-SideloadlyAutoRefresh.ps1` | **Fallback only** — Sideloadly daemon if AltStore fails |
| `archive/` | Legacy `net use` / port-80 proxy, `Sync-FromPhoneLAN.ps1`, optional HTTP **`Copy-ToLoopSegmentsPhoneLAN.ps1`** (no **L:** mount) |

If you previously registered Sideloadly USB-watch tasks, re-run `.\sideload\Register-SideloadlyAutoRefresh.ps1 -WatchUsb` once so the scheduled task points at the new script path.

### Legacy WebDAV mapped to `http://localhost/`

`-ViaPort80Proxy` (archive script) added a **local** `:80` redirect to the phone. Prefer **`http://<phone-ip>:8765/`** + rclone today. Cleanup:

1. Run **elevated**: `.\rclone\Mount-LoopSegmentsRclone.ps1 -RemovePort80Proxy`
2. **`net use L: /delete /y`** if Explorer still shows an old mapping.

See [../ios/README.md](../ios/README.md) and [../WORKFLOW.md](../WORKFLOW.md).
