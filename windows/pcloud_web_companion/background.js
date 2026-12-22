const OFFSCREEN_URL = "offscreen.html";
const PCLOUD_HOST_RE = /(^|\.)pcloud\.(com|link)$/i;
const PCLOUD_UI_HOST_RE = /^(my|e|www)\.pcloud\.com$/i;
const PCLOUD_CDN_HOST_RE = /^p[a-z0-9]+\.pcloud\.com$/i;
const FINALIZE_FALLBACK_MS = 1500;
const CAPTURE_DEDUP_MS = 10000;
const POSTED_EXACT_HREFS_KEY = "postedExactHrefs";
const MAX_POSTED_EXACT_HREFS = 200;
const MAX_CAPTURES = 200;
const MAX_REST_LOGS = 100;
const LOCAL_LOG_URL = "http://127.0.0.1:18765/log";
/** Clash TUN-safe: SW fetch to RFC1918 often hangs; PowerShell relay uses DIRECT. */
const LOCAL_LAN_RELAY_URL = "http://127.0.0.1:18765/phone-lan";
const LOCAL_FOCUS_CONSOLE_URL = "http://127.0.0.1:18765/focus-console";
const LOCAL_OPEN_EXPLORER_URL = "http://127.0.0.1:18765/open-explorer";
const LOCAL_QUEST_OPEN_URL = "http://127.0.0.1:18765/quest-open-lan-tab";
const QUEST_OPEN_POLL_MS = 1000;
const QUEST_OPEN_TIMEOUT_MS = 60000;
const LOCAL_WRITE_HYBRID_MEDIA_LIST_URL =
  "http://127.0.0.1:18765/write-hybrid-media-list";
const LOCAL_WRITE_PHONE_INBOX_URL = "http://127.0.0.1:18765/write-phone-inbox";
const LOCAL_PHONE_INBOX_FOLDER_URL = "http://127.0.0.1:18765/phone-inbox-folder";
const LOCAL_CLEAR_HYBRID_MEDIA_LIST_URL =
  "http://127.0.0.1:18765/clear-hybrid-media-list";
/** Coalesce Ctrl+L when both chrome.commands and the page hook fire. */
let hybridMediaListWriteInFlight = null;
const LAN_FETCH_TIMEOUT_MS = 12000;
const PENDING_LAN_KEY = "pendingPhoneLanExports";
const PENDING_LAN_MAX = 24;
const PENDING_LAN_TTL_MS = 5 * 60 * 1000;
const LAN_FLUSH_ALARM = "flush-pending-phone-lan";

/** @type {Map<number, { url: string, filename: string|null, referrer: string|null, timer: ReturnType<typeof setTimeout>|null, done: boolean }>} */
const pending = new Map();
/** @type {Map<string, number>} */
const recentCaptureKeys = new Map();

function isPcloudUrl(url) {
  if (!url || url.startsWith("blob:")) return false;
  try {
    return PCLOUD_HOST_RE.test(new URL(url).hostname);
  } catch {
    return false;
  }
}

function isPcloudUiUrl(url) {
  if (!url) return false;
  try {
    return PCLOUD_UI_HOST_RE.test(new URL(url).hostname);
  } catch {
    return false;
  }
}

/** CDN / signed file links (often opened as a new tab instead of a download). */
function isPcloudCdnFileUrl(url) {
  if (!isPcloudUrl(url)) return false;
  try {
    const u = new URL(url);
    const host = u.hostname.toLowerCase();
    if (PCLOUD_UI_HOST_RE.test(host)) return false;
    if (/^(api|eapi|apinyc\d*|apieu|api[a-z0-9]+)\.pcloud\.com$/i.test(host)) {
      return false;
    }
    const name = filenameFromUrl(url);
    if (!name || !/\.[a-z0-9]{2,8}$/i.test(name)) return false;
    return PCLOUD_CDN_HOST_RE.test(host) || /\.pcloud\.link$/i.test(host);
  } catch {
    return false;
  }
}

function isPcloudDownload(item) {
  return isPcloudUrl(item.finalUrl || item.url) || isPcloudUrl(item.url);
}

function captureKey(url) {
  try {
    const u = new URL(url);
    return `${u.origin}${u.pathname}`;
  } catch {
    return String(url || "");
  }
}

function claimCapture(url) {
  const key = captureKey(url);
  if (!key) return false;
  const now = Date.now();
  for (const [k, at] of recentCaptureKeys) {
    if (now - at > CAPTURE_DEDUP_MS) recentCaptureKeys.delete(k);
  }
  const prev = recentCaptureKeys.get(key);
  if (prev && now - prev < CAPTURE_DEDUP_MS) return false;
  recentCaptureKeys.set(key, now);
  return true;
}

function exactHref(url) {
  try {
    const u = new URL(url);
    u.hash = "";
    return u.href;
  } catch {
    return String(url || "").trim();
  }
}

async function hasPostedExactHref(url) {
  const href = exactHref(url);
  if (!href) return false;
  try {
    const data = await chrome.storage.session.get(POSTED_EXACT_HREFS_KEY);
    const list = data[POSTED_EXACT_HREFS_KEY] || [];
    return list.includes(href);
  } catch {
    return false;
  }
}

async function rememberPostedExactHref(url) {
  const href = exactHref(url);
  if (!href) return;
  try {
    const data = await chrome.storage.session.get(POSTED_EXACT_HREFS_KEY);
    const list = data[POSTED_EXACT_HREFS_KEY] || [];
    const next = [href, ...list.filter((h) => h !== href)].slice(
      0,
      MAX_POSTED_EXACT_HREFS
    );
    await chrome.storage.session.set({ [POSTED_EXACT_HREFS_KEY]: next });
  } catch {
    // ignore
  }
}

async function forgetPostedExactHref(url) {
  const href = exactHref(url);
  if (!href) return;
  try {
    const data = await chrome.storage.session.get(POSTED_EXACT_HREFS_KEY);
    const list = data[POSTED_EXACT_HREFS_KEY] || [];
    await chrome.storage.session.set({
      [POSTED_EXACT_HREFS_KEY]: list.filter((h) => h !== href),
    });
  } catch {
    // ignore
  }
}

async function cancelDownloadQuiet(downloadId) {
  if (downloadId == null) return;
  try {
    await chrome.downloads.cancel(downloadId);
  } catch {
    // already finished or gone
  }
  try {
    await chrome.downloads.erase({ id: downloadId });
  } catch {
    // ignore
  }
}

function baseName(pathOrName) {
  if (!pathOrName) return null;
  const trimmed = String(pathOrName).trim().replace(/[\\/]+$/, "");
  if (!trimmed) return null;
  const parts = trimmed.split(/[/\\]/);
  const name = parts[parts.length - 1];
  return name || null;
}

function filenameFromUrl(url) {
  try {
    const path = new URL(url).pathname;
    const name = baseName(decodeURIComponent(path));
    if (!name || name === "/" || !name.includes(".")) return null;
    return name;
  } catch {
    return null;
  }
}

async function ensureOffscreen() {
  const contexts = await chrome.runtime.getContexts({
    contextTypes: ["OFFSCREEN_DOCUMENT"],
    documentUrls: [chrome.runtime.getURL(OFFSCREEN_URL)],
  });
  if (contexts.length > 0) return;

  await chrome.offscreen.createDocument({
    url: OFFSCREEN_URL,
    reasons: ["CLIPBOARD"],
    justification: "Copy cancelled pCloud download URL and filename to the clipboard",
  });
}

async function copyToClipboard(text) {
  await ensureOffscreen();
  await chrome.runtime.sendMessage({ type: "copy-to-clipboard", text });
}

async function loadLanConfig() {
  const url = chrome.runtime.getURL("lan_config.json");
  const res = await fetch(url, { cache: "no-store" });
  if (!res.ok) {
    throw new Error(`lan_config.json HTTP ${res.status}`);
  }
  const raw = (await res.text()).replace(/^\uFEFF/, "").trim();
  if (!raw) throw new Error("lan_config.json is empty");
  const cfg = JSON.parse(raw);
  const phoneLanHost = String(cfg.phoneLanHost || "").trim();
  if (!phoneLanHost) throw new Error("phoneLanHost missing in lan_config.json");
  return {
    phoneLanHost,
    lanPort: Number(cfg.lanPort) > 0 ? Number(cfg.lanPort) : 8765,
    webdavUser: String(cfg.webdavUser || "admin"),
    webdavPassword: String(cfg.webdavPassword || ""),
  };
}

function lanBaseUrl(cfg) {
  return `http://${cfg.phoneLanHost}:${cfg.lanPort}`;
}

// The phone's LAN pages (/, /browse) ask for the WebDAV login, and their scripts rely on the
// browser resending it. Answer the prompt here so the companion's LAN tab never stalls on it.
// Only for the configured phone, and once per request: a wrong password then falls through to
// the normal browser prompt instead of looping.
const lanAuthAnswered = new Set();
chrome.webRequest.onAuthRequired.addListener(
  (details, callback) => {
    if (details.isProxy || lanAuthAnswered.has(details.requestId)) {
      callback({});
      return;
    }
    loadLanConfig()
      .then((cfg) => {
        const asked = new URL(details.url);
        const password = asked.host === new URL(lanBaseUrl(cfg)).host ? cfg.webdavPassword : "";
        if (!password) {
          callback({});
          return;
        }
        lanAuthAnswered.add(details.requestId);
        if (details.tabId >= 0) void rememberLanLoginTab(details.tabId);
        callback({ authCredentials: { username: cfg.webdavUser, password } });
      })
      .catch(() => callback({}));
  },
  { urls: ["http://*:8765/*"] },
  ["asyncBlocking"]
);
for (const ev of [chrome.webRequest.onCompleted, chrome.webRequest.onErrorOccurred]) {
  ev.addListener((details) => lanAuthAnswered.delete(details.requestId), { urls: ["http://*:8765/*"] });
}

// Startup race: the companion opens the phone LAN page from Chromium's command line, and that
// first request can reach the phone before this worker has registered onAuthRequired above, so
// Chromium shows its own sign-in popup (and forgets what is typed there at the next run). Chromium
// commits the 401 page under that popup, so the tab looks loaded. At browser start Chromium has no
// cached login, so a phone tab whose login this worker never answered is one behind the popup:
// navigate it again and the retried request is answered here.
async function rememberLanLoginTab(tabId) {
  try {
    const { lanLoginTabs = [] } = await chrome.storage.session.get("lanLoginTabs");
    if (!lanLoginTabs.includes(tabId)) await chrome.storage.session.set({ lanLoginTabs: [...lanLoginTabs, tabId] });
  } catch {}
}

async function retryLanTabsStuckOnLogin(pass) {
  // Once per browser start: MV3 workers restart often during a session, and a page that is
  // simply loading then must not be restarted. chrome.storage.session is cleared at browser start.
  const key = `lanLoginRetry${pass}`;
  try {
    if ((await chrome.storage.session.get(key))[key]) return;
    await chrome.storage.session.set({ [key]: true });
  } catch {}
  let cfg;
  try {
    cfg = await loadLanConfig();
  } catch {
    return;
  }
  const origin = new URL(lanBaseUrl(cfg)).origin;
  const onPhone = (u) => {
    try {
      return !!u && new URL(u).origin === origin;
    } catch {
      return false;
    }
  };
  let answered = [];
  try {
    answered = (await chrome.storage.session.get("lanLoginTabs")).lanLoginTabs || [];
  } catch {}
  const seen = [];
  for (const tab of await chrome.tabs.query({})) {
    const target = tab.pendingUrl || tab.url || "";
    if (!onPhone(target)) continue;
    seen.push(`${tab.id}:${tab.status}:${answered.includes(tab.id) ? "signed-in" : "not-answered"}`);
    if (answered.includes(tab.id)) continue;
    try {
      await chrome.tabs.update(tab.id, { url: target });
      void appendRestLog({ type: "lan_login_retry", pass, url: target, tabStatus: tab.status, silent: true });
    } catch {}
  }
  void appendRestLog({ type: "lan_login_check", pass, phoneTabs: seen.join(", ") || "none", silent: true });
}
// The worker starts with the browser; the tab and its popup may come a moment later.
void retryLanTabsStuckOnLogin(1);
setTimeout(() => void retryLanTabsStuckOnLogin(2), 3000);
setTimeout(() => void retryLanTabsStuckOnLogin(3), 8000);

/** Clash/TUN often proxies RFC1918 phone LAN; surface a hint when fetch dies. */
function formatLanFetchError(err) {
  const base = `fetch failed: ${err && err.message ? err.message : err}`;
  return (
    `${base} — phone LAN goes via 127.0.0.1:18765 relay (Clash TUN-safe). ` +
    `If this persists, check the companion console is still running and phone :8765 is up`
  );
}

/**
 * POST/GET the phone LAN API through the local PowerShell sink (empty WinHTTP proxy).
 * Falls back to direct fetch only if the relay is down.
 */
async function fetchPhoneLan(targetUrl, { method = "POST", headers = {}, body = null } = {}) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), LAN_FETCH_TIMEOUT_MS);
  const headerObj = { ...headers };
  try {
    try {
      const relayRes = await fetch(LOCAL_LAN_RELAY_URL, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          url: targetUrl,
          method,
          headers: headerObj,
          body,
          timeoutMs: LAN_FETCH_TIMEOUT_MS,
        }),
        signal: controller.signal,
      });
      const wrap = await relayRes.json().catch(() => null);
      if (wrap && typeof wrap.status === "number") {
        const textBody = wrap.body == null ? "" : String(wrap.body);
        return {
          ok: wrap.status >= 200 && wrap.status < 300,
          status: wrap.status,
          via: wrap.via || "relay",
          async text() {
            return textBody;
          },
        };
      }
      if (!relayRes.ok) {
        throw new Error(`lan relay HTTP ${relayRes.status}`);
      }
    } catch (relayErr) {
      // Sink not up yet / crashed — try direct (works without Clash TUN).
      console.warn("phone-lan relay failed, trying direct:", relayErr);
    }

    const res = await fetch(targetUrl, {
      method,
      headers: headerObj,
      body,
      signal: controller.signal,
    });
    return {
      ok: res.ok,
      status: res.status,
      via: "direct",
      async text() {
        return res.text();
      },
    };
  } finally {
    clearTimeout(timer);
  }
}

function looksLikeLanDown(err) {
  const s = String(err && err.message ? err.message : err || "");
  return /fetch failed|aborted|Timeout|timed out|relay fetch failed|HTTP 502|status 502|Failed to fetch|NetworkError/i.test(
    s
  );
}

async function notifyUser(title, message) {
  try {
    await chrome.notifications.create({
      type: "basic",
      iconUrl: "icon.png",
      title,
      message: String(message || "").slice(0, 180),
      priority: 2,
    });
  } catch (err) {
    console.warn("notification failed:", err);
  }
}

async function focusCompanionConsole() {
  try {
    await fetch(LOCAL_FOCUS_CONSOLE_URL, { method: "GET", cache: "no-store" });
  } catch (err) {
    console.warn("focus companion console failed:", err);
  }
}

function pcloudPathToDriveRelative(path) {
  const parts = String(path || "")
    .replace(/\\/g, "/")
    .split("/")
    .map((s) => s.trim())
    .filter(Boolean);
  if (parts.length && /^all files$/i.test(parts[0])) parts.shift();
  return parts.join("\\");
}

async function rememberContextMenuFolderTarget(folderId) {
  const id = folderId ? String(folderId) : "";
  if (!id) return;
  try {
    await chrome.storage.session.set({
      pcloudContextMenuFolder: { folderId: id, at: Date.now() },
    });
  } catch {
    // ignore
  }
}

async function loadRecentContextMenuFolderId() {
  try {
    const { pcloudContextMenuFolder } = await chrome.storage.session.get(
      "pcloudContextMenuFolder"
    );
    const id = pcloudContextMenuFolder?.folderId;
    const at = Number(pcloudContextMenuFolder?.at || 0);
    if (!id || Date.now() - at > 8000) return null;
    return String(id);
  } catch {
    return null;
  }
}

async function resolveAuthAndHost() {
  const tracked = await loadTrackedFolderContext();
  let auth = tracked?.auth || null;
  let apiHost = tracked?.apiHost || null;
  const cookies = await readAuthCandidatesFromCookies();
  if (!auth && cookies.length) {
    auth = cookies[0].auth;
    apiHost = apiHost || cookies[0].apiHost;
  }
  return { auth, apiHost, cookies };
}

async function resolveFolderIdToPcloudPath(folderId) {
  const { auth, apiHost, cookies } = await resolveAuthAndHost();
  const auths = [];
  if (auth) auths.push({ auth, apiHost });
  for (const c of cookies || []) {
    if (auth && c.auth === auth) continue;
    auths.push({ auth: c.auth, apiHost: c.apiHost || apiHost });
  }
  let lastError = null;
  for (const candidate of auths.slice(0, 6)) {
    const meta = await pcloudApiFolderMeta(
      folderId,
      candidate.auth,
      candidate.apiHost || apiHost,
      null
    );
    if (meta && !meta.error && meta.path) {
      return { path: meta.path, name: meta.name || null, error: null };
    }
    lastError = meta?.error || lastError;
  }
  return { path: null, name: null, error: lastError || "folder path unresolved" };
}

async function postOpenExplorer({ folderPath, fileName }) {
  const relative = pcloudPathToDriveRelative(folderPath);
  const body = JSON.stringify({
    folderPath: folderPath || "",
    relative,
    fileName: fileName || "",
  });
  const res = await fetch(LOCAL_OPEN_EXPLORER_URL, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body,
  });
  const raw = await res.text();
  let payload = null;
  try {
    payload = raw ? JSON.parse(raw) : null;
  } catch {
    payload = null;
  }
  if (!res.ok || !payload?.ok) {
    const err =
      payload?.error || raw || `open-explorer HTTP ${res.status}`;
    throw new Error(String(err).slice(0, 240));
  }
  return payload;
}

function openExplorerFetchErrorMessage(err) {
  const raw = String(err && err.message ? err.message : err || "");
  if (/failed to fetch|networkerror|load failed|err_connection_refused/i.test(raw)) {
    return "Companion sink not running on 127.0.0.1:18765 (restart Run-PCloudWebCompanion).";
  }
  return raw.slice(0, 240);
}

/**
 * Open the my.pcloud.com folder (tab URL, right-clicked tree node, or tracked
 * context) in Windows Explorer on the mounted pCloud Drive letter.
 */
let openPcloudDriveInFlight = null;
async function openCurrentPcloudFolderOnPDrive({ url = null, folderId = null } = {}) {
  if (openPcloudDriveInFlight) return openPcloudDriveInFlight;
  openPcloudDriveInFlight = openCurrentPcloudFolderOnPDriveOnce({ url, folderId });
  try {
    return await openPcloudDriveInFlight;
  } finally {
    openPcloudDriveInFlight = null;
  }
}

async function openCurrentPcloudFolderOnPDriveOnce({ url = null, folderId = null } = {}) {
  let resolvedFolderId = folderId ? String(folderId) : null;
  let fileName = null;
  let folderPath = null;
  let source = "unknown";

  if (!resolvedFolderId && url) {
    resolvedFolderId = parseFolderIdFromText(url);
    if (resolvedFolderId) source = "url";
  }
  if (!resolvedFolderId) {
    const fromMenu = await loadRecentContextMenuFolderId();
    if (fromMenu) {
      resolvedFolderId = fromMenu;
      source = "tree_node";
    }
  }

  const tabs = await chrome.tabs.query({ active: true, lastFocusedWindow: true });
  const tabUrl = url || tabs[0]?.url || null;
  if (!resolvedFolderId && tabUrl && isPcloudUiUrl(tabUrl) && !isSearchResultsUrl(tabUrl)) {
    resolvedFolderId = parseFolderIdFromText(tabUrl);
    if (resolvedFolderId) source = "tab_url";
  }

  if (resolvedFolderId) {
    const meta = await resolveFolderIdToPcloudPath(resolvedFolderId);
    folderPath = meta.path;
    if (!folderPath) {
      const message = meta.error || `Could not resolve folder ${resolvedFolderId}`;
      await notifyUser("Loop Segments: pCloud Drive", message);
      await appendRestLog({
        phase: "open_explorer",
        ok: false,
        silent: true,
        folderId: resolvedFolderId,
        source,
        error: message,
      });
      return { ok: false, error: message };
    }
  } else {
    const folder = await resolvePcloudFolderContext({
      referrer: tabUrl,
      url: tabUrl,
    });
    folderPath = folder?.folderPath || null;
    fileName = null;
    source = folder?.source || "context";
    if (!folderPath) {
      const message = "No pCloud folder on this tab (open a folder, not search).";
      await notifyUser("Loop Segments: pCloud Drive", message);
      await appendRestLog({
        phase: "open_explorer",
        ok: false,
        silent: true,
        source,
        error: message,
        tabUrl,
      });
      return { ok: false, error: message };
    }
  }

  try {
    const opened = await postOpenExplorer({ folderPath, fileName });
    const shown = opened.path || pcloudPathToDriveRelative(folderPath);
    // No success toast — chrome.notifications pulls Chromium over the Explorer window.
    await appendRestLog({
      phase: "open_explorer",
      ok: true,
      silent: true,
      folderId: resolvedFolderId,
      folderPath,
      source,
      windowsPath: shown,
    });
    return { ok: true, path: shown, folderPath };
  } catch (err) {
    const message = openExplorerFetchErrorMessage(err);
    await notifyUser("Loop Segments: pCloud Drive", message);
    await appendRestLog({
      phase: "open_explorer",
      ok: false,
      silent: true,
      folderId: resolvedFolderId,
      folderPath,
      source,
      error: message,
    });
    return { ok: false, error: message };
  }
}

async function ensureExplorerContextMenu() {
  if (!chrome.contextMenus?.create) return;
  try {
    await chrome.contextMenus.removeAll();
    await chrome.contextMenus.create({
      id: "open-pcloud-on-p",
      title: "Open this folder in pCloud Drive",
      contexts: ["page", "frame", "link", "selection"],
      documentUrlPatterns: [
        "https://my.pcloud.com/*",
        "https://e.pcloud.com/*",
        "https://www.pcloud.com/*",
      ],
    });
    await chrome.contextMenus.create({
      id: "write-hybrid-media-list",
      title: "Write hybrid media_files.txt (web_compann_plst)",
      contexts: ["page", "frame"],
      documentUrlPatterns: [
        "https://my.pcloud.com/*",
        "https://e.pcloud.com/*",
        "https://*.pcloud.com/*",
      ],
    });
  } catch (err) {
    console.warn("contextMenus:", err);
  }
}

async function probePhoneLanReady() {
  try {
    const cfg = await loadLanConfig();
    const res = await fetchPhoneLan(`${lanBaseUrl(cfg)}/status.json`, { method: "GET" });
    if (!res || typeof res.status !== "number") return false;
    if (res.status === 502 || res.status === 0) return false;
    return res.status < 500 || res.status === 401 || res.status === 403;
  } catch {
    return false;
  }
}

async function loadPendingLanExports() {
  try {
    const { [PENDING_LAN_KEY]: rows = [] } = await chrome.storage.local.get(PENDING_LAN_KEY);
    return Array.isArray(rows) ? rows : [];
  } catch {
    return [];
  }
}

async function savePendingLanExports(rows) {
  await chrome.storage.local.set({ [PENDING_LAN_KEY]: rows.slice(0, PENDING_LAN_MAX) });
}

async function schedulePendingLanFlush() {
  try {
    await chrome.alarms.create(LAN_FLUSH_ALARM, { periodInMinutes: 1 });
  } catch (err) {
    console.warn("lan flush alarm failed:", err);
  }
}

async function dropExpiredPendingLanExports() {
  const now = Date.now();
  const rows = await loadPendingLanExports();
  const keep = [];
  const dropped = [];
  for (const row of rows) {
    const age = now - (Number(row.queuedAt) || 0);
    if (age > PENDING_LAN_TTL_MS) dropped.push(row);
    else keep.push(row);
  }
  if (dropped.length) {
    await savePendingLanExports(keep);
    const names = dropped
      .flatMap((r) =>
        r.kind === "queue" ? (r.items || []).map((i) => i.displayName) : [r.saveName]
      )
      .filter(Boolean)
      .slice(0, 4)
      .join(", ");
    await appendRestLog({
      phase: "lan_pending_denied",
      ok: false,
      silent: true,
      itemCount: dropped.length,
      error: "Loop Segments LAN page still down; dropped queued export(s)",
    });
    await notifyUser(
      "Loop Segments: LAN still down",
      `Denied ${dropped.length} queued export(s)${names ? `: ${names}` : ""}. Open the app / wait for companion setup.`
    );
  }
  return keep;
}

async function enqueuePendingLanExport(entry) {
  const rows = await dropExpiredPendingLanExports();
  rows.push({
    ...entry,
    queuedAt: Date.now(),
  });
  const overflow = rows.length - PENDING_LAN_MAX;
  if (overflow > 0) rows.splice(0, overflow);
  await savePendingLanExports(rows);
  await schedulePendingLanFlush();
  const n = rows.length;
  const label =
    entry.kind === "queue"
      ? `${(entry.items || []).length} file(s)`
      : entry.saveName || "export";
  await appendRestLog({
    phase: "lan_pending",
    ok: true,
    silent: true,
    mode: entry.kind,
    saveName: entry.saveName || null,
    itemCount: entry.kind === "queue" ? (entry.items || []).length : 1,
    pendingCount: n,
    message: "Phone LAN page not ready; queued locally",
  });
  await notifyUser(
    "Loop Segments: waiting for LAN",
    `${label} queued (${n} pending). Companion is still bringing the app LAN page up.`
  );
}

async function flushPendingLanExports() {
  await dropExpiredPendingLanExports();
  const rows = await loadPendingLanExports();
  if (!rows.length) return;
  const ready = await probePhoneLanReady();
  if (!ready) return;
  await savePendingLanExports([]);
  const failed = [];
  let sent = 0;
  for (const row of rows) {
    try {
      if (row.kind === "queue") {
        await postLanExportQueueNow(row.items || [], {
          mode: row.mode || "prepend",
          startFirst: row.startFirst !== false,
        });
      } else {
        const posted = await postLanExportNow({
          saveName: row.saveName,
          folderPath: row.folderPath,
        });
        await maybeWaitForExportAck(posted, {
          saveName: row.saveName,
          folderPath: row.folderPath,
        });
      }
      sent += 1;
    } catch (err) {
      if (looksLikeLanDown(err)) failed.push(row);
      else {
        await appendRestLog({
          phase: "lan_pending_flush",
          ok: false,
          silent: true,
          error: String(err && err.message ? err.message : err),
        });
      }
    }
  }
  if (failed.length) {
    const current = await loadPendingLanExports();
    await savePendingLanExports([...failed, ...current]);
  }
  if (sent > 0) {
    await notifyUser(
      "Loop Segments: LAN is up",
      `Sent ${sent} queued export(s) to the phone.`
    );
  }
}

async function withPhoneLanGate(kind, payload, send) {
  await dropExpiredPendingLanExports();
  let cfg = null;
  try {
    cfg = await loadLanConfig();
  } catch {
    cfg = null;
  }
  const ready = await probePhoneLanReady();
  if (!ready) {
    await enqueuePendingLanExport({ kind, ...payload });
    return { deferred: true, cfg };
  }
  try {
    return await send();
  } catch (err) {
    if (looksLikeLanDown(err)) {
      await enqueuePendingLanExport({ kind, ...payload });
      return { deferred: true, cfg };
    }
    throw err;
  }
}

async function cancelAllInFlightPcloudDownloads(reason) {
  try {
    const items = await chrome.downloads.search({ state: "in_progress" });
    let n = 0;
    for (const item of items || []) {
      if (!isPcloudDownload(item)) continue;
      await cancelDownloadQuiet(item.id);
      n += 1;
    }
    if (n > 0) {
      await appendRestLog({
        phase: "download_cancel",
        ok: true,
        message: reason,
        cancelled: n,
      });
    }
  } catch {
    // ignore
  }
}

function basicAuthHeader(user, password) {
  const token = btoa(`${user}:${password}`);
  return `Basic ${token}`;
}

function parseFolderIdFromText(text) {
  if (!text) return null;
  const m = String(text).match(/[?&#]folder=(\d+)/i) || String(text).match(/folder=(\d+)/i);
  return m ? m[1] : null;
}

function isSearchResultsUrl(url) {
  if (!url) return false;
  return (
    /[?&#]q=/i.test(url) ||
    (/filter=/i.test(url) && /folderid=0/i.test(url))
  );
}

function isGarbledFolderPath(path, folderId, tabUrl) {
  if (isSearchResultsUrl(tabUrl) && !folderId) return true;
  if (!path) return false;
  if (/["']/.test(path)) return true;
  if (/All Files/i.test(path)) return true;
  if (/\bin\b/i.test(path) && /\//.test(path)) return true;
  const parts = String(path)
    .split("/")
    .map((p) => p.trim())
    .filter(Boolean);
  if (parts.some((p) => p.length <= 1 || /^["'.]+$/.test(p))) return true;
  if (parts.some((p) => /\s+in\s+/i.test(p))) return true;
  return false;
}

/**
 * Injected (MAIN world): right-click the file row → Open Location, wait for folder=.
 */
async function openLocationForFileName(fileName) {
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  const startHref = location.href;

  const normalize = (s) =>
    String(s || "")
      .replace(/\u00a0/g, " ")
      .replace(/\s+/g, " ")
      .trim()
      .toLowerCase();

  const needle = normalize(fileName);
  if (!needle) return { ok: false, error: "empty fileName" };
  const stem = needle.replace(/\.[a-z0-9]{1,5}$/i, "");
  const tokens = stem
    .split(/[^a-z0-9]+/i)
    .map((t) => t.toLowerCase())
    .filter((t) => t.length >= 4);
  const prefixes = [needle, stem];
  if (stem.length > 16) prefixes.push(stem.slice(0, 16), stem.slice(0, 24));

  const labelOf = (el) =>
    normalize(
      el.getAttribute("title") ||
        el.getAttribute("aria-label") ||
        el.getAttribute("data-name") ||
        el.getAttribute("data-filename") ||
        el.textContent
    );

  const scoreLabel = (label) => {
    if (!label) return -1;
    if (label === needle || label === stem) return 1000;
    if (label.includes(needle) || needle.includes(label)) return 800 - Math.abs(label.length - needle.length);
    if (label.includes(stem) || stem.includes(label)) return 700 - Math.abs(label.length - stem.length);
    for (const p of prefixes) {
      if (p && (label.startsWith(p) || p.startsWith(label))) return 600;
      if (p && label.includes(p)) return 500;
    }
    if (tokens.length) {
      const hit = tokens.filter((t) => label.includes(t)).length;
      if (hit >= Math.min(2, tokens.length)) return 300 + hit * 20;
      if (hit === 1 && tokens[0].length >= 6) return 200;
    }
    return -1;
  };

  const nodes = [
    ...document.querySelectorAll(
      '[title], [aria-label], [data-name], [data-filename], a, span, div, tr, li, button, [role="row"], [role="listitem"], [class*="file" i], [class*="item" i], [class*="name" i]'
    ),
  ];

  let target = null;
  let bestScore = -1;
  const samples = [];
  for (const el of nodes) {
    const label = labelOf(el);
    if (!label || label.length < 3 || label.length > 300) continue;
    const score = scoreLabel(label);
    if (score < 0) continue;
    if (samples.length < 8) samples.push(label.slice(0, 80));
    // Prefer smaller leaf nodes with higher score
    const sizePenalty = Math.min(el.querySelectorAll("*").length || 0, 50);
    const adjusted = score * 10 - sizePenalty - label.length;
    if (adjusted > bestScore) {
      bestScore = adjusted;
      target = el;
    }
  }

  // Fallback: selected / focused row in search results.
  if (!target) {
    target =
      document.querySelector('[aria-selected="true"], .selected, [class*="selected" i], [class*="active" i][class*="item" i]') ||
      null;
  }

  if (!target) {
    return {
      ok: false,
      error: "file row not found",
      fileName,
      samples,
      href: location.href,
    };
  }

  const row =
    target.closest(
      '[role="row"], [role="listitem"], tr, li, [class*="row" i], [class*="item" i], [class*="file" i]'
    ) || target;
  row.scrollIntoView({ block: "center", inline: "nearest" });
  await sleep(200);

  // Try left-click select first (search UIs often need selection before context menu).
  const rect = row.getBoundingClientRect();
  const x = Math.max(5, rect.left + Math.min(Math.max(rect.width / 3, 24), 80));
  const y = Math.max(5, rect.top + rect.height / 2);
  const left = {
    bubbles: true,
    cancelable: true,
    view: window,
    clientX: x,
    clientY: y,
    button: 0,
    buttons: 1,
  };
  row.dispatchEvent(new MouseEvent("mousedown", left));
  row.dispatchEvent(new MouseEvent("mouseup", left));
  row.dispatchEvent(new MouseEvent("click", left));
  await sleep(200);

  const right = {
    bubbles: true,
    cancelable: true,
    view: window,
    clientX: x,
    clientY: y,
    button: 2,
    buttons: 2,
  };
  row.dispatchEvent(new MouseEvent("mousedown", right));
  row.dispatchEvent(new MouseEvent("mouseup", right));
  row.dispatchEvent(new MouseEvent("contextmenu", right));
  await sleep(500);

  const menuText = (el) => normalize(el.textContent);
  const menuItems = [
    ...document.querySelectorAll(
      '[role="menuitem"], [class*="context" i] *, [class*="menu" i] li, [class*="Menu"] button, [class*="menu" i] button, [class*="menu" i] span, [class*="menu" i] div, [class*="dropdown" i] *'
    ),
  ];
  const openLoc = menuItems.find((el) => {
    const t = menuText(el);
    return (
      /open\s*location/.test(t) ||
      /show\s*(in\s*)?(enclosing\s*)?folder/.test(t) ||
      /show\s*location/.test(t) ||
      /go\s*to\s*folder/.test(t) ||
      /view\s*location/.test(t) ||
      /^location$/.test(t)
    );
  });
  if (!openLoc) {
    return {
      ok: false,
      error: "Open Location menu item not found",
      matchedLabel: labelOf(target).slice(0, 120),
      menuSample: menuItems
        .map((el) => (el.textContent || "").trim())
        .filter(Boolean)
        .slice(0, 16),
      href: location.href,
    };
  }
  openLoc.dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true, view: window }));
  openLoc.click();

  for (let i = 0; i < 48; i++) {
    await sleep(250);
    const href = location.href;
    const folderMatch =
      href.match(/[?&#]folder=(\d+)/i) || href.match(/folder=(\d+)/i);
    const leftSearch = !/[?&#]q=/i.test(href);
    if (folderMatch && leftSearch) {
      return {
        ok: true,
        folderId: folderMatch[1],
        href,
        method: "open_location",
        matchedLabel: labelOf(target).slice(0, 120),
      };
    }
  }
  return {
    ok: false,
    error: "timed out waiting for folder navigation",
    href: location.href,
    matchedLabel: labelOf(target).slice(0, 120),
  };
}

/** Injected into my.pcloud.com (MAIN world) to read folder id + session auth. */
function extractPcloudFolderFromPage() {
  const blob = `${location.href}\n${location.hash}\n${location.search}`;
  const folderMatch =
    blob.match(/[?&#]folder=(\d+)/i) || blob.match(/folder=(\d+)/i);
  const folderId = folderMatch ? folderMatch[1] : null;

  let path = null;
  let name = null;
  const crumbRoots = [];
  const selectors = [
    "[class*='breadcrumb' i]",
    "[class*='Breadcrumb']",
    "nav[aria-label*='breadcrumb' i]",
    "[data-testid*='breadcrumb' i]",
  ];
  for (const sel of selectors) {
    document.querySelectorAll(sel).forEach((el) => crumbRoots.push(el));
  }
  for (const root of crumbRoots) {
    const parts = [...root.querySelectorAll("a, span, button")]
      .map((el) => (el.textContent || "").trim())
      .filter((t) => t && t !== "/" && t.toLowerCase() !== "home");
    if (parts.length) {
      path = "/" + parts.join("/");
      name = parts[parts.length - 1];
      break;
    }
  }

  let auth = null;
  let apiHost = null;
  const consider = (key, value) => {
    if (!value || typeof value !== "string") return;
    const detected = detectApiHostFromText(value);
    if (detected) apiHost = apiHost || detected;
    if (/eapi|europe|locationid['\"]?\s*[:=]\s*2/i.test(value)) {
      apiHost = apiHost || "eapi.pcloud.com";
    }
    if (/^(auth|pcauth|access_token|token)$/i.test(key) && value.length >= 16) {
      auth = value.replace(/^"|"$/g, "");
      return;
    }
    try {
      const j = JSON.parse(value);
      if (!j || typeof j !== "object") return;
      const candidate =
        j.auth || j.pcauth || j.token || j.access_token || j.authToken;
      if (typeof candidate === "string" && candidate.length >= 16) auth = candidate;
      if (j.locationid === 2 || j.locationId === 2) apiHost = "eapi.pcloud.com";
      const hostCand =
        j.apihost || j.apiHost || j.hostname || j.host || j.api_server;
      if (typeof hostCand === "string") {
        apiHost = detectApiHostFromText(hostCand) || apiHost;
      }
    } catch {
      // not JSON
    }
  };

  for (const store of [localStorage, sessionStorage]) {
    for (let i = 0; i < store.length; i++) {
      const key = store.key(i);
      consider(key, store.getItem(key));
    }
  }

  // Performance entries often include apinyc*.pcloud.com listfolder calls.
  try {
    for (const entry of performance.getEntriesByType("resource")) {
      const detected = detectApiHostFromText(entry.name || "");
      if (detected) {
        apiHost = detected;
        break;
      }
    }
  } catch {
    // ignore
  }

  const cookieAuth = document.cookie.match(
    /(?:^|;\s*)(?:pcauth|auth)=([^;]+)/i
  );
  if (cookieAuth) auth = decodeURIComponent(cookieAuth[1]);

  return {
    folderId,
    path,
    name,
    auth,
    apiHost,
    href: location.href,
  };
}

/**
 * CDN download host → API host, e.g. pnyc1.pcloud.com → apinyc1.pcloud.com
 */
function apiHostFromCdnUrl(urlOrHost) {
  if (!urlOrHost) return null;
  let host = String(urlOrHost).trim().toLowerCase();
  try {
    if (/^https?:\/\//i.test(host)) host = new URL(host).hostname;
  } catch {
    // already a hostname-ish string
  }
  host = host.replace(/^www\./, "");
  // pnyc1.pcloud.com → apinyc1.pcloud.com
  let m = host.match(/^p([a-z0-9]+)\.pcloud\.com$/i);
  if (m) return `api${m[1]}.pcloud.com`;
  // already an API edge host
  if (/^(?:api|eapi|apinyc\d*|apieu|api[a-z0-9]+)\.pcloud\.com$/i.test(host)) {
    return host;
  }
  return null;
}

/** Last API host that answered result 0 (account region): tried before the fixed fallbacks. */
let lastGoodPcloudApiHost = null;
function rememberGoodPcloudApiHost(host) {
  if (host) lastGoodPcloudApiHost = String(host).toLowerCase();
}

function pcloudApiHosts(preferredHost, cdnUrl) {
  const hosts = [];
  const fromCdn = apiHostFromCdnUrl(cdnUrl);
  if (fromCdn) hosts.push(fromCdn);
  if (preferredHost) {
    hosts.push(String(preferredHost).replace(/^https?:\/\//i, "").toLowerCase());
  }
  if (lastGoodPcloudApiHost) hosts.push(lastGoodPcloudApiHost);
  // Fallbacks only — prefer CDN-derived / discovered host.
  hosts.push(
    "apinyc1.pcloud.com",
    "apinyc0.pcloud.com",
    "api.pcloud.com",
    "eapi.pcloud.com",
    "apieu.pcloud.com"
  );
  return [...new Set(hosts.filter(Boolean))];
}

function detectApiHostFromText(text) {
  if (!text) return null;
  const m = String(text).match(
    /\b((?:api|eapi|apinyc\d*|apieu|api[a-z0-9]+)\.pcloud\.com)\b/i
  );
  return m ? m[1].toLowerCase() : null;
}

async function readAuthCandidatesFromCookies() {
  const urls = [
    "https://my.pcloud.com",
    "https://e.pcloud.com",
    "https://api.pcloud.com",
    "https://eapi.pcloud.com",
    "https://apinyc1.pcloud.com",
  ];
  const all = [];
  for (const url of urls) {
    try {
      all.push(...(await chrome.cookies.getAll({ url })));
    } catch {
      // ignore
    }
  }
  try {
    all.push(...(await chrome.cookies.getAll({ domain: "pcloud.com" })));
  } catch {
    // ignore
  }

  const seen = new Set();
  const candidates = [];
  for (const c of all) {
    if (!c?.value || c.value.length < 16) continue;
    const key = `${c.name}|${c.value.slice(0, 12)}`;
    if (seen.has(key)) continue;
    seen.add(key);
    candidates.push({
      name: c.name,
      auth: c.value,
      domain: c.domain,
      apiHost: /e\.pcloud|eapi/i.test(c.domain || "")
        ? "eapi.pcloud.com"
        : null,
    });
  }

  // Prefer likely auth cookie names first.
  candidates.sort((a, b) => {
    const score = (n) =>
      /^(pcauth|auth|token|access_token)$/i.test(n) ? 0 : 1;
    return score(a.name) - score(b.name);
  });
  return candidates;
}

// pCloud folderid -> full path. Folder ids are global and paths rarely change, so a
// short-lived cache lets files in the same (or a nearby) folder skip the parent walk.
const PCLOUD_FOLDER_PATH_TTL_MS = 10 * 60 * 1000;
const pcloudFolderPathCache = new Map(); // id -> { path, at }
const pcloudFolderMetaInFlight = new Map(); // id -> Promise (parallel files, one walk)

function cachedPcloudFolderPath(folderId) {
  const hit = pcloudFolderPathCache.get(String(folderId));
  if (!hit) return null;
  if (Date.now() - hit.at > PCLOUD_FOLDER_PATH_TTL_MS) {
    pcloudFolderPathCache.delete(String(folderId));
    return null;
  }
  return hit.path;
}

function rememberPcloudFolderPath(folderId, path) {
  if (folderId == null || !path) return;
  pcloudFolderPathCache.set(String(folderId), { path, at: Date.now() });
}

/** listfolder for the folder itself only (nofiles=1: no file list download). */
async function pcloudListFolderSelf(folderId, auth, host) {
  const url =
    `https://${host}/listfolder?folderid=${encodeURIComponent(folderId)}` +
    `&recursive=0&nofiles=1&noshares=1&auth=${encodeURIComponent(auth)}`;
  const res = await fetch(url);
  const json = await res.json();
  return json && json.result === 0 && json.metadata ? json.metadata : { error: `result=${json?.result}` };
}

async function pcloudApiFolderMeta(folderId, auth, preferredHost, cdnUrl) {
  const cached = cachedPcloudFolderPath(folderId);
  if (cached) {
    return { path: cached, name: baseName(cached) || cached, host: preferredHost, method: "cache" };
  }
  const key = String(folderId);
  const pending = pcloudFolderMetaInFlight.get(key);
  if (pending) return pending;
  const run = pcloudApiFolderMetaUncached(folderId, auth, preferredHost, cdnUrl);
  pcloudFolderMetaInFlight.set(key, run);
  try {
    return await run;
  } finally {
    pcloudFolderMetaInFlight.delete(key);
  }
}

async function pcloudApiFolderMetaUncached(folderId, auth, preferredHost, cdnUrl) {
  const uniqueHosts = pcloudApiHosts(preferredHost, cdnUrl);
  const errors = [];

  // (No getpath fallback: it is not a pCloud API method — returns an HTML 404.)
  for (const host of uniqueHosts) {
    try {
      const meta = await pcloudListFolderSelf(folderId, auth, host);
      if (meta.error) {
        errors.push(`${host}/listfolder ${meta.error}`);
        continue;
      }
      rememberGoodPcloudApiHost(host);
      let path = typeof meta.path === "string" && meta.path ? meta.path : null;
      const name = typeof meta.name === "string" ? meta.name : null;
      if (!path) {
        path = await buildPathFromParents(meta, auth, host);
      }
      if (path) rememberPcloudFolderPath(folderId, path);
      return {
        path,
        name,
        host,
        method: "listfolder",
      };
    } catch (err) {
      errors.push(`${host}/listfolder ${err}`);
    }
  }
  return { error: errors.slice(0, 8).join("; ") };
}

/**
 * Build a folder's path from its listfolder metadata (name, folderid,
 * parentfolderid) when `path` is omitted: one nofiles listfolder per ancestor,
 * stopping early at any cached ancestor. Every folder on the way is cached.
 * Returns null if a lookup fails part-way (a partial path would be wrong).
 */
async function buildPathFromParents(meta, auth, host) {
  const chain = []; // leaf -> root: { id, name }
  let cur = meta;
  let prefix = "";
  for (let depth = 0; depth < 32; depth++) {
    if (!cur || cur.error) return null;
    const id = cur.folderid != null ? String(cur.folderid) : null;
    if (id === "0" || cur.name === "/") break; // root
    if (!cur.name) return null;
    chain.push({ id, name: cur.name });
    const parentId = cur.parentfolderid != null ? String(cur.parentfolderid) : null;
    if (parentId == null) return null;
    if (parentId === "0") break; // top-level folder: parent is the root
    const cachedParent = cachedPcloudFolderPath(parentId);
    if (cachedParent) {
      prefix = String(cachedParent).replace(/\/+$/, "");
      break;
    }
    try {
      cur = await pcloudListFolderSelf(parentId, auth, host);
    } catch {
      return null;
    }
  }
  if (!chain.length) return null;
  // Root-first names; cache each folder's own path on the way down.
  const names = chain.map((c) => c.name).reverse();
  const ids = chain.map((c) => c.id).reverse();
  let path = prefix;
  for (let i = 0; i < names.length; i++) {
    path = `${path}/${names[i]}`;
    rememberPcloudFolderPath(ids[i], path);
  }
  return path;
}

async function loadTrackedFolderContext() {
  try {
    const session = await chrome.storage.session.get("pcloudFolderContext");
    if (session.pcloudFolderContext) return session.pcloudFolderContext;
  } catch {
    // ignore
  }
  try {
    const local = await chrome.storage.local.get("pcloudFolderContext");
    return local.pcloudFolderContext || null;
  } catch {
    return null;
  }
}

async function resolvePcloudFolderContext(downloadItem) {
  const tracked = await loadTrackedFolderContext();
  const fromReferrer = parseFolderIdFromText(downloadItem?.referrer);
  const cdnUrl = downloadItem?.cdnUrl || downloadItem?.url || null;
  const cdnApiHost = apiHostFromCdnUrl(cdnUrl);
  let folderId =
    tracked?.folderId || fromReferrer || null;
  let path = tracked?.folderPath || null;
  let name = tracked?.folderName || null;
  let auth = tracked?.auth || null;
  let apiHost = cdnApiHost || tracked?.apiHost || null;
  let tabUrl = tracked?.href || downloadItem?.referrer || null;
  let source = tracked?.folderId ? "tracker" : fromReferrer ? "referrer" : null;
  const cookieNames = [];

  if (
    tracked?.isSearch ||
    isGarbledFolderPath(path, folderId, tabUrl)
  ) {
    path = null;
    name = null;
    if (tracked?.isSearch || isSearchResultsUrl(tabUrl)) {
      folderId = null;
      source = null;
    }
  }

  const tabs = await chrome.tabs.query({});
  const pcloudTabs = tabs
    .filter((t) => {
      try {
        // Only my/e UI — never treat CDN file tabs as folder context.
        return t.url && isPcloudUiUrl(t.url);
      } catch {
        return false;
      }
    })
    .sort((a, b) => Number(b.active) - Number(a.active));

  for (const tab of pcloudTabs) {
    tabUrl = tab.url || tabUrl;
    const searching = isSearchResultsUrl(tab.url);
    const idFromTab = parseFolderIdFromText(tab.url);
    if (idFromTab && !searching) {
      folderId = idFromTab;
      source = "tab_url";
    }

    try {
      const injected = await chrome.scripting.executeScript({
        target: { tabId: tab.id },
        world: "MAIN",
        func: extractPcloudFolderFromPage,
      });
      const page = injected?.[0]?.result;
      if (!page) continue;
      if (page.folderId && !searching) {
        folderId = page.folderId;
        source = "page_hash";
      }
      // Never take breadcrumb text from search results (garbled "x" in "/All Files/").
      if (!searching) {
        if (page.path && !isGarbledFolderPath(page.path, page.folderId, tab.url)) {
          path = page.path;
        }
        if (page.name && page.name !== '"') name = page.name;
      }
      if (page.auth) auth = page.auth;
      if (page.apiHost) apiHost = page.apiHost;
    } catch {
      // tab may be restricted
    }
  }

  const cookieCandidates = await readAuthCandidatesFromCookies();
  for (const c of cookieCandidates) cookieNames.push(c.name);
  if (!auth && cookieCandidates.length) {
    auth = cookieCandidates[0].auth;
    apiHost = apiHost || cookieCandidates[0].apiHost;
  }

  let apiError = null;
  if (folderId) {
    const authsToTry = [];
    if (auth) authsToTry.push({ auth, apiHost, name: "primary" });
    for (const c of cookieCandidates) {
      if (auth && c.auth === auth) continue;
      authsToTry.push({
        auth: c.auth,
        apiHost: c.apiHost || apiHost,
        name: c.name,
      });
    }

    for (const candidate of authsToTry.slice(0, 6)) {
      const meta = await pcloudApiFolderMeta(
        folderId,
        candidate.auth,
        candidate.apiHost || apiHost,
        cdnUrl
      );
      if (meta && !meta.error) {
        path = meta.path || path;
        name = meta.name || name;
        source = meta.method;
        apiHost = meta.host || apiHost;
        apiError = null;
        break;
      }
      apiError = meta?.error || apiError;
    }
  }

  if (path && !name) name = baseName(path);
  if (name === "/") name = null;

  return {
    folderId: folderId || null,
    folderPath: path || null,
    folderName: name || null,
    source: source || null,
    tabUrl: tabUrl || null,
    apiHost: apiHost || null,
    cdnUrl: cdnUrl || null,
    cdnApiHost: cdnApiHost || null,
    hasAuth: Boolean(auth),
    cookieNames: [...new Set(cookieNames)].slice(0, 20),
    apiError: apiError || null,
    auth: auth || null,
  };
}

async function findPcloudTabId() {
  const tabs = await chrome.tabs.query({});
  const pcloudTabs = tabs
    .filter((t) => {
      try {
        // Only my/e UI — never treat CDN file tabs as folder context.
        return t.url && isPcloudUiUrl(t.url);
      } catch {
        return false;
      }
    })
    .sort((a, b) => Number(b.active) - Number(a.active));
  return pcloudTabs[0]?.id ?? null;
}

async function repairFolderViaOpenLocation(fileName) {
  const tabId = await findPcloudTabId();
  if (tabId == null) {
    return { ok: false, error: "no pCloud tab" };
  }

  let result;
  try {
    const injected = await chrome.scripting.executeScript({
      target: { tabId },
      world: "MAIN",
      func: openLocationForFileName,
      args: [fileName],
    });
    result = injected?.[0]?.result || { ok: false, error: "empty inject result" };
  } catch (err) {
    return {
      ok: false,
      error: String(err && err.message ? err.message : err),
    };
  }

  await appendRestLog({
    phase: "open_location",
    ok: Boolean(result?.ok),
    fileName,
    ...result,
  });

  if (!result?.ok) return result;

  // Give the SPA a moment, then re-resolve from the new folder=.
  await new Promise((r) => setTimeout(r, 500));
  const repaired = await resolvePcloudFolderContext({});
  return {
    ok: Boolean(repaired.folderPath || repaired.folderId),
    method: "open_location",
    folder: repaired,
  };
}

function extractSearchEntries(json) {
  const entries = [];
  const pushRows = (rows) => {
    if (!Array.isArray(rows)) return;
    for (const row of rows) {
      if (row && typeof row === "object") entries.push(row);
    }
  };
  for (const key of ["items", "matches", "results", "entries", "files", "file"]) {
    if (Array.isArray(json[key])) pushRows(json[key]);
    else if (json[key] && typeof json[key] === "object") entries.push(json[key]);
  }
  if (Array.isArray(json.metadata)) pushRows(json.metadata);
  else if (json.metadata && typeof json.metadata === "object") {
    if (Array.isArray(json.metadata.contents)) pushRows(json.metadata.contents);
    else entries.push(json.metadata);
  }
  // Deep-ish fallback: first array-of-objects that looks like metadata.
  if (!entries.length) {
    for (const value of Object.values(json)) {
      if (!Array.isArray(value) || !value.length) continue;
      if (value.every((v) => v && typeof v === "object" && (v.name || v.fileid || v.path))) {
        pushRows(value);
        break;
      }
    }
  }
  return entries;
}

function parentPathFromFileEntry(entry) {
  const name = String(entry.name || "");
  let path = typeof entry.path === "string" ? entry.path : null;
  if (path && name) {
    const suffix = "/" + name;
    if (path.toLowerCase().endsWith(suffix.toLowerCase())) {
      path = path.slice(0, -suffix.length) || "/";
    } else if (!entry.isfolder) {
      const idx = path.lastIndexOf("/");
      if (idx > 0) path = path.slice(0, idx);
    }
  } else if (path && !entry.isfolder) {
    const idx = path.lastIndexOf("/");
    if (idx > 0) path = path.slice(0, idx);
  }
  return path;
}

async function repairFolderViaSearchApi(fileName, auth, preferredHost, cdnUrl) {
  if (!auth || !fileName) {
    return { ok: false, error: "auth/fileName required" };
  }
  const hosts = pcloudApiHosts(preferredHost, cdnUrl);
  const stem = fileName.replace(/\.[^.]+$/, "") || fileName;
  const tokenBits = stem
    .split(/[^a-zA-Z0-9]+/)
    .filter((t) => t.length >= 4)
    .slice(0, 4);
  const queries = [
    fileName,
    stem,
    tokenBits.join(" "),
    tokenBits.slice(0, 2).join(" "),
    tokenBits[0],
  ].filter((q, i, arr) => q && arr.indexOf(q) === i);

  const attempts = [];
  const needle = fileName.toLowerCase();
  const stemNeedle = stem.toLowerCase();

  for (const host of hosts) {
    for (const query of queries) {
      for (const style of ["browser", "legacy"]) {
        try {
          const params = new URLSearchParams({
            auth,
            query,
          });
          if (style === "browser") {
            params.set("offset", "0");
            params.set("limit", "100");
            params.set("iconformat", "id");
          } else {
            params.set("searchall", "1");
          }
          const res = await fetch(`https://${host}/search?${params.toString()}`);
          const json = await res.json();
          const code = json?.result;
          const entries = extractSearchEntries(json || {});
          attempts.push({
            host,
            style,
            query,
            result: code,
            entryCount: entries.length,
            keys: json ? Object.keys(json).slice(0, 12) : [],
          });
          if (code !== 0 || !entries.length) continue;

          let best = null;
          for (const entry of entries) {
            if (entry.isfolder) continue;
            const name = String(entry.name || "");
            const nameLower = name.toLowerCase();
            let rank = -1;
            if (nameLower === needle) rank = 100;
            else if (nameLower === stemNeedle) rank = 90;
            else if (nameLower.includes(needle) || needle.includes(nameLower)) rank = 80;
            else if (nameLower.includes(stemNeedle) || stemNeedle.includes(nameLower)) rank = 70;
            else if (tokenBits.filter((t) => nameLower.includes(t.toLowerCase())).length >= 2) {
              rank = 50;
            }
            if (rank < 0) continue;
            if (!best || rank > best.rank) best = { entry, rank, name };
          }
          if (!best) continue;

          let path = parentPathFromFileEntry(best.entry);
          const parentId =
            best.entry.parentfolderid != null
              ? String(best.entry.parentfolderid)
              : null;
          if (parentId) {
            const meta = await pcloudApiFolderMeta(parentId, auth, host, cdnUrl);
            if (meta && !meta.error) path = meta.path || path;
          }
          if (!path) continue;
          return {
            ok: true,
            method: "search_api",
            query,
            matchedName: best.name,
            folder: {
              folderId: parentId,
              folderPath: path,
              folderName: baseName(path),
              source: "search_api",
              tabUrl: null,
              apiHost: host,
              hasAuth: true,
              cookieNames: [],
              apiError: null,
              auth,
            },
          };
        } catch (err) {
          attempts.push({
            host,
            style,
            query,
            error: String(err && err.message ? err.message : err),
          });
        }
      }
    }
  }
  return {
    ok: false,
    error: "search_api no match",
    attempts: attempts.slice(0, 20),
  };
}

async function ensureUsableFolderPath(folder, fileName, cdnUrl) {
  const garbled = isGarbledFolderPath(
    folder.folderPath,
    folder.folderId,
    folder.tabUrl
  );
  const missing = !folder.folderPath;
  if (!garbled && !missing) return folder;

  const effectiveCdn = cdnUrl || folder.cdnUrl || null;
  if (!folder.apiHost && effectiveCdn) {
    folder.apiHost = apiHostFromCdnUrl(effectiveCdn) || folder.apiHost;
  }

  await appendRestLog({
    phase: "folder_repair",
    ok: false,
    message: garbled
      ? "garbled folderPath — trying Open Location"
      : "missing folderPath — trying Open Location",
    folderPath: folder.folderPath,
    tabUrl: folder.tabUrl,
    fileName,
    cdnUrl: effectiveCdn,
    cdnApiHost: apiHostFromCdnUrl(effectiveCdn),
  });

  const viaUi = await repairFolderViaOpenLocation(fileName);
  if (viaUi.ok && viaUi.folder?.folderPath) {
    await appendRestLog({
      phase: "folder_repair",
      ok: true,
      method: "open_location",
      folderPath: viaUi.folder.folderPath,
      folderId: viaUi.folder.folderId,
    });
    return viaUi.folder;
  }

  const authCandidates = [];
  if (folder.auth) authCandidates.push({ auth: folder.auth, apiHost: folder.apiHost });
  try {
    const cookies = await readAuthCandidatesFromCookies();
    for (const c of cookies) {
      if (/^pcauth$/i.test(c.name) || /^auth$/i.test(c.name)) {
        authCandidates.push({ auth: c.auth, apiHost: c.apiHost || folder.apiHost });
      }
    }
  } catch {
    // ignore
  }

  let viaSearch = { ok: false, error: "search_api not attempted" };
  const seenAuth = new Set();
  for (const cand of authCandidates) {
    if (!cand.auth || seenAuth.has(cand.auth)) continue;
    seenAuth.add(cand.auth);
    viaSearch = await repairFolderViaSearchApi(
      fileName,
      cand.auth,
      cand.apiHost,
      effectiveCdn
    );
    if (viaSearch.ok && viaSearch.folder?.folderPath) break;
  }
  if (viaSearch.ok && viaSearch.folder?.folderPath) {
    await appendRestLog({
      phase: "folder_repair",
      ok: true,
      method: "search_api",
      folderPath: viaSearch.folder.folderPath,
      folderId: viaSearch.folder.folderId,
      openLocationError: viaUi.error || null,
    });
    return viaSearch.folder;
  }

  await appendRestLog({
    phase: "folder_repair",
    ok: false,
    error: viaUi.error || viaSearch.error || "repair failed",
    openLocation: viaUi,
    searchApi: viaSearch,
  });

  // Do not POST a garbled path.
  if (garbled) {
    return {
      ...folder,
      folderPath: null,
      folderName: null,
      source: folder.source,
      apiError: viaUi.error || viaSearch.error || "garbled path unrepaired",
    };
  }
  return folder;
}

async function appendRestLog(entry) {
  const row = { at: new Date().toISOString(), ...entry };
  console.log("[rest]", row);

  try {
    const { restLogs = [] } = await chrome.storage.local.get("restLogs");
    restLogs.unshift(row);
    await chrome.storage.local.set({ restLogs: restLogs.slice(0, MAX_REST_LOGS) });
  } catch (err) {
    console.error("storage rest log failed:", err);
  }

  try {
    await fetch(LOCAL_LOG_URL, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(row),
    });
  } catch (err) {
    console.warn("disk rest log sink unreachable:", err);
  }

  try {
    if (!row.silent) {
      const title = row.ok ? "Loop Segments: queued" : "Loop Segments: REST failed";
      const message = row.ok
        ? `${row.saveName || ""} → ${row.endpoint || ""}`.trim()
        : String(row.error || row.message || "unknown error").slice(0, 180);
      await chrome.notifications.create({
        type: "basic",
        iconUrl: "icon.png",
        title,
        message,
        priority: 2,
      });
    }
  } catch (err) {
    console.warn("notification failed:", err);
  }

  return row;
}

function listingFolderPath(path) {
  if (!path) return null;
  let p = String(path).replace(/\\/g, "/").trim();
  if (!p) return null;
  if (!p.startsWith("/")) p = `/${p}`;
  if (!p.endsWith("/")) p = `${p}/`;
  return p;
}

async function postLanExportNow({ saveName, folderPath }) {
  const cfg = await loadLanConfig();
  const folderListing = listingFolderPath(folderPath);
  if (!folderListing) {
    const error = "folderPath required for export_from_folder.json (CDN url not posted)";
    await appendRestLog({
      phase: "request",
      ok: false,
      endpoint: `${lanBaseUrl(cfg)}/export_from_folder.json`,
      mode: "folder",
      saveName,
      folderPath: null,
      error,
      host: cfg.phoneLanHost,
      port: cfg.lanPort,
    });
    throw new Error(error);
  }

  const endpoint = `${lanBaseUrl(cfg)}/export_from_folder.json`;
  const bodyObj = {
    folderPath: folderListing,
    displayName: saveName,
    seekMs: 0,
    id: crypto.randomUUID(),
  };
  const body = JSON.stringify(bodyObj);
  const started = Date.now();

  await appendRestLog({
    phase: "request",
    ok: true,
    endpoint,
    mode: "folder",
    saveName,
    folderPath: folderListing,
    body: bodyObj,
    host: cfg.phoneLanHost,
    port: cfg.lanPort,
  });

  let res;
  try {
    res = await fetchPhoneLan(endpoint, {
      method: "POST",
      headers: {
        Authorization: basicAuthHeader(cfg.webdavUser, cfg.webdavPassword),
        "Content-Type": "application/json",
      },
      body,
    });
  } catch (err) {
    const error = formatLanFetchError(err);
    await appendRestLog({
      phase: "response",
      ok: false,
      endpoint,
      mode: "folder",
      saveName,
      folderPath: folderListing,
      ms: Date.now() - started,
      error,
    });
    throw new Error(error);
  }

  const rawText = await res.text();
  let payload = null;
  try {
    payload = rawText ? JSON.parse(rawText) : null;
  } catch {
    payload = null;
  }

  const ok = res.ok;
  await appendRestLog({
    phase: "response",
    ok,
    endpoint,
    mode: "folder",
    saveName,
    folderPath: folderListing,
    ms: Date.now() - started,
    httpStatus: res.status,
    via: res.via || null,
    responseText: rawText.slice(0, 2000),
    payload,
    error: ok ? null : `HTTP ${res.status}: ${rawText.slice(0, 500)}`,
    triggerId: payload?.triggerId || null,
  });

  if (!ok) {
    throw new Error(`Loop Segments API ${res.status}: ${rawText.slice(0, 500)}`);
  }

  return { endpoint, status: res.status, payload, cfg, mode: "folder" };
}

/** The PC is on the iPhone's Personal Hotspot: iOS always gives the phone 172.20.10.1 there. */
function isIosHotspotHost(host) {
  return /^172\.20\.10\.\d{1,3}$/.test(String(host || "").trim());
}

/**
 * Send the signed pCloud CDN link (Open Original / download) to export_from_url.json.
 * Only while tethered: the link is tied to the IP that asked for it, and on the hotspot
 * the phone's internet IP is the PC's, so the phone can read it without pCloud WebDAV.
 */
async function postLanUrlExportNow({ url, saveName, cfg }) {
  const endpoint = `${lanBaseUrl(cfg)}/export_from_url.json`;
  const bodyObj = { url, saveName, id: crypto.randomUUID() };
  const started = Date.now();
  await appendRestLog({
    phase: "request",
    ok: true,
    endpoint,
    mode: "url",
    saveName,
    message: "iPhone hotspot: sending the pCloud direct link (not WebDAV)",
    host: cfg.phoneLanHost,
    port: cfg.lanPort,
  });

  let res;
  try {
    res = await fetchPhoneLan(endpoint, {
      method: "POST",
      headers: {
        Authorization: basicAuthHeader(cfg.webdavUser, cfg.webdavPassword),
        "Content-Type": "application/json",
      },
      body: JSON.stringify(bodyObj),
    });
  } catch (err) {
    const error = formatLanFetchError(err);
    await appendRestLog({
      phase: "response",
      ok: false,
      endpoint,
      mode: "url",
      saveName,
      ms: Date.now() - started,
      error,
    });
    throw new Error(error);
  }

  const rawText = await res.text();
  let payload = null;
  try {
    payload = rawText ? JSON.parse(rawText) : null;
  } catch {
    payload = null;
  }
  const ok = res.ok;
  await appendRestLog({
    phase: "response",
    ok,
    endpoint,
    mode: "url",
    saveName,
    ms: Date.now() - started,
    httpStatus: res.status,
    via: res.via || null,
    responseText: rawText.slice(0, 2000),
    payload,
    error: ok ? null : `HTTP ${res.status}: ${rawText.slice(0, 500)}`,
    triggerId: payload?.triggerId || null,
  });
  if (!ok) {
    throw new Error(`Loop Segments API ${res.status}: ${rawText.slice(0, 500)}`);
  }
  return { endpoint, status: res.status, payload, cfg, mode: "url" };
}

// Each Open Original click signs a new link for the same file, so the exact-href dedupe misses it,
// and a URL export cannot resume: a second send restarts that file from 0. Skip it by file name.
const DIRECT_LINK_SENT_KEY = "directLinkSentByName";
const DIRECT_LINK_DEDUP_MS = 30 * 60 * 1000;

function directLinkNameKey(saveName) {
  return String(saveName || "").trim().toLowerCase();
}

/** Minutes since this file was last sent by direct link, or null if not within the dedupe window. */
async function directLinkSentMinutesAgo(saveName) {
  const key = directLinkNameKey(saveName);
  if (!key) return null;
  try {
    const data = await chrome.storage.session.get(DIRECT_LINK_SENT_KEY);
    const at = (data[DIRECT_LINK_SENT_KEY] || {})[key];
    if (!at || Date.now() - at > DIRECT_LINK_DEDUP_MS) return null;
    return Math.max(0, Math.round((Date.now() - at) / 60000));
  } catch {
    return null;
  }
}

async function rememberDirectLinkSent(saveName) {
  const key = directLinkNameKey(saveName);
  if (!key) return;
  try {
    const data = await chrome.storage.session.get(DIRECT_LINK_SENT_KEY);
    const map = data[DIRECT_LINK_SENT_KEY] || {};
    const now = Date.now();
    for (const [k, at] of Object.entries(map)) {
      if (now - at > DIRECT_LINK_DEDUP_MS) delete map[k];
    }
    map[key] = now;
    await chrome.storage.session.set({ [DIRECT_LINK_SENT_KEY]: map });
  } catch {
    // ignore
  }
}

/** The phone's status.json shows this file as the export now running (or starting). */
async function phoneIsExportingName(cfg, saveName) {
  const src = await readPhoneExportSource(cfg);
  if (!src) return false;
  const phase = String(src.phase || "").toLowerCase();
  return (
    directLinkNameKey(src.displayName) === directLinkNameKey(saveName) &&
    (phase === "running" || phase === "resolving" || phase === "starting")
  );
}

/**
 * Tethered and the capture is a pCloud CDN file link: post it as a URL export, ahead of WebDAV.
 * Returns the accepted post, `{ skipped: true }` for a repeat of the same file (sent < 3 min ago,
 * or < 30 min ago and the phone is exporting it now), or null when the folder (WebDAV) route
 * should run instead. A re-send after a phone restart or a failed export still goes through.
 */
async function tryTetheredDirectLinkExport({ url, saveName }) {
  if (!isPcloudCdnFileUrl(url)) return null;
  let cfg;
  try {
    cfg = await loadLanConfig();
  } catch {
    return null;
  }
  if (!isIosHotspotHost(cfg.phoneLanHost)) return null;
  const minutesAgo = await directLinkSentMinutesAgo(saveName);
  if (minutesAgo !== null && (minutesAgo < 3 || (await phoneIsExportingName(cfg, saveName)))) {
    await appendRestLog({
      phase: "direct_link",
      ok: true,
      saveName,
      url,
      message:
        `skipped — ${saveName} was sent by direct link ${minutesAgo} min ago ` +
        `(a new signed link would restart it from 0)`,
    });
    return { skipped: true, cfg };
  }
  // Links expire, so never park one for later: phone not up → the folder route (which defers).
  if (!(await probePhoneLanReady())) return null;
  try {
    const posted = await postLanUrlExportNow({ url, saveName, cfg });
    const ack = await maybeWaitForExportAck(posted, { saveName });
    const st = String(ack?.status || "").toLowerCase();
    if (ack && st !== "accepted") {
      await appendRestLog({
        phase: "direct_link",
        ok: false,
        saveName,
        message: `URL export ${st || "not accepted"} — falling back to WebDAV folder export`,
      });
      return null;
    }
    await rememberDirectLinkSent(saveName);
    return posted;
  } catch (err) {
    await appendRestLog({
      phase: "direct_link",
      ok: false,
      saveName,
      error: String(err && err.message ? err.message : err),
      message: "falling back to WebDAV folder export",
    });
    return null;
  }
}

// ---- pCloud inbox: every export request goes to the phone as a file in pCloud ----
// The request is <repo>/phone_inbox/<time>-<id>.json (PCloudInbox.swift reads it over WebDAV and deletes it),
// uploaded with the pCloud web login. If that fails, the sink writes it on pCloud Drive, whose own upload can
// take from half a minute to several minutes.
// Each item has its pCloud path plus a direct link and the internet IP the link was signed for; the phone uses
// the link while it has that same IP, else the path. If the phone's LAN server is up, a nudge makes it look now;
// otherwise it looks at its next foreground. Only when the phone reports a WebDAV outage are the items POSTed.
const PHONE_INBOX_MAX_ITEMS = 50; // PendingExportQueue.maxItems
const PHONE_INBOX_WAIT_MS = 100 * 1000;
const PHONE_INBOX_LINK_WORKERS = 4;
const PHONE_INBOX_DEFAULT_FOLDER = "/all_scripts/iOS apps/ios_3d_loop_segments/phone_inbox/"; // as in PCloudInbox.swift
const PHONE_INBOX_UPLOAD_MS = 25 * 1000; // all tries together

function phoneAuthHeaders(cfg) {
  return {
    Authorization: basicAuthHeader(cfg.webdavUser, cfg.webdavPassword),
    "Content-Type": "application/json",
  };
}

/**
 * "inbox": the app is up and reads the pCloud inbox. "legacy": it is up but older than build 498 (or refuses the
 * LAN login, which the POST route reports). "offline": no Loop Segments server there. Old copies of the iPhone
 * SOCKS server have their debug page on port 8765 too (now 8766), so any other answer counts as offline.
 */
async function phoneInboxMode(cfg) {
  try {
    const res = await fetchPhoneLan(`${lanBaseUrl(cfg)}/status.json`, {
      method: "GET",
      headers: phoneAuthHeaders(cfg),
    });
    if (res.status === 401 || res.status === 403) return "legacy";
    if (!res.ok) return "offline";
    const s = JSON.parse(await res.text());
    if (s?.pcloudInbox) return "inbox";
    return s?.pendingExportQueue ? "legacy" : "offline";
  } catch {
    return "offline";
  }
}

/** The internet IP pCloud sees for this browser (through its proxy, like the links), or null. */
async function pcloudSeenWanIp() {
  for (const host of ["api.pcloud.com", "eapi.pcloud.com"]) {
    try {
      const j = await (await fetch(`https://${host}/getip`, { cache: "no-store" })).json();
      if (j?.result === 0 && j.ip) return String(j.ip);
    } catch {
      // next host
    }
  }
  return null;
}

/** Inbox rows for export items ({ displayName, folderPath, fileId?, url? }), each with a direct link when possible. */
async function buildPhoneInboxItems(items) {
  const wanIp = await pcloudSeenWanIp();
  const rows = items.map((it) => ({
    id: it.id || crypto.randomUUID(),
    displayName: it.displayName,
    folderPath: listingFolderPath(it.folderPath),
  }));
  let next = 0;
  const work = async () => {
    while (next < items.length) {
      const i = next++;
      const link = items[i].url
        ? { url: items[i].url, expiresAt: null }
        : items[i].fileId
          ? await pcloudGetFileLink(items[i].fileId, null)
          : {};
      if (!link.url) continue; // path only
      rows[i].url = link.url;
      if (link.expiresAt) rows[i].urlExpiresAt = link.expiresAt;
      if (wanIp) rows[i].urlWanIP = wanIp;
    }
  };
  // Without the IP the phone cannot tell whether a link is for it, and would skip it.
  if (wanIp) await Promise.all(Array.from({ length: PHONE_INBOX_LINK_WORKERS }, work));
  return rows;
}

/** The inbox folder's path inside pCloud, from the sink (which knows where this project is). */
async function phoneInboxFolder() {
  try {
    const res = await fetch(LOCAL_PHONE_INBOX_FOLDER_URL, { cache: "no-store", signal: AbortSignal.timeout(4000) });
    const j = await res.json();
    if (j?.ok && j.folderPath) return j.folderPath;
  } catch {
    // sink older or down
  }
  return PHONE_INBOX_DEFAULT_FOLDER;
}

/** Upload the request with the pCloud web login: it is in pCloud as soon as this returns. */
async function uploadPhoneInboxFile(batch) {
  const folderPath = await phoneInboxFolder();
  const stamp = new Date().toISOString().replace(/[-:]/g, "").replace("T", "-").slice(0, 15);
  const file = `${stamp}-${batch.id}.json`;
  const blob = new Blob([JSON.stringify(batch)], { type: "application/json" });
  const deadline = Date.now() + PHONE_INBOX_UPLOAD_MS;
  const errors = [];
  for (const cand of (await readAuthCandidatesFromCookies()).slice(0, 4)) {
    for (const host of pcloudApiHosts(cand.apiHost, null)) {
      const left = deadline - Date.now();
      if (left < 1000) throw new Error(`timed out; ${errors.slice(0, 4).join("; ")}`);
      try {
        const form = new FormData();
        form.append("file", blob, file);
        const res = await fetch(
          `https://${host}/uploadfile?path=${encodeURIComponent(folderPath.replace(/\/+$/, ""))}` +
            `&filename=${encodeURIComponent(file)}&nopartial=1&auth=${encodeURIComponent(cand.auth)}`,
          { method: "POST", body: form, signal: AbortSignal.timeout(Math.min(left, 12000)) }
        );
        const j = await res.json();
        const meta = j?.metadata?.[0];
        if (j?.result === 0 && meta?.name === file && meta.size === blob.size) {
          rememberGoodPcloudApiHost(host);
          return { ok: true, file, folderPath, via: "web upload" };
        }
        errors.push(`${host} result=${j?.result}${j?.error ? ` ${j.error}` : ""}`);
      } catch (err) {
        errors.push(`${host} ${err?.name || "error"}`);
      }
    }
  }
  throw new Error(errors.slice(0, 4).join("; ") || "no pCloud web session");
}

async function writePhoneInboxFile(batch) {
  let uploadError;
  try {
    return await uploadPhoneInboxFile(batch);
  } catch (err) {
    uploadError = String(err?.message || err);
  }
  // Should the upload have arrived after all, the phone skips this copy: same item ids.
  const written = await writePhoneInboxFileOnDrive(batch);
  return { ...written, via: "pCloud Drive", uploadError };
}

async function writePhoneInboxFileOnDrive(batch) {
  const res = await fetch(LOCAL_WRITE_PHONE_INBOX_URL, {
    method: "POST",
    headers: { "Content-Type": "application/json", "X-LoopSegments-Companion": "1" },
    body: JSON.stringify(batch),
    cache: "no-store",
  });
  const j = await res.json().catch(() => null);
  if (!j?.ok) throw new Error(j?.error || `HTTP ${res.status}`);
  return j;
}

/** Nudge the phone and wait until it took the batch: "imported", or why not (its `pcloudInbox.state`). */
async function nudgePhoneInbox(cfg, batch, written) {
  try {
    const res = await fetchPhoneLan(`${lanBaseUrl(cfg)}/inbox_nudge.json`, {
      method: "POST",
      headers: phoneAuthHeaders(cfg),
      body: JSON.stringify({ files: [written.file], folderPath: written.folderPath }),
    });
    if (!res.ok) return { state: "failed", message: `HTTP ${res.status}` };
  } catch {
    return { state: "offline_app", message: "the app stopped answering" };
  }
  const started = Date.now();
  let last = null;
  while (Date.now() - started < PHONE_INBOX_WAIT_MS) {
    await new Promise((r) => setTimeout(r, 2000));
    try {
      const res = await fetchPhoneLan(`${lanBaseUrl(cfg)}/status.json`, {
        method: "GET",
        headers: phoneAuthHeaders(cfg),
      });
      last = JSON.parse(await res.text())?.pcloudInbox || last;
    } catch {
      continue; // relay/direct may flap
    }
    if (last?.importedBatchIds?.includes(batch.id)) return { state: "imported", message: last.message };
    if (last && !["checking", "ok", "idle"].includes(last.state)) return last;
  }
  return { state: "timeout", message: last?.message || "no answer" };
}

/** WebDAV outage on the phone: send the same items, same ids, straight to its queue. */
async function postPhoneInboxBatch(cfg, batch) {
  const endpoint = `${lanBaseUrl(cfg)}/export_queue.json`;
  const res = await fetchPhoneLan(endpoint, {
    method: "POST",
    headers: phoneAuthHeaders(cfg),
    body: JSON.stringify(batch),
  });
  const text = await res.text();
  if (!res.ok) throw new Error(`Loop Segments API ${res.status}: ${text.slice(0, 300)}`);
  return res.status;
}

/**
 * Hand export items to the phone through the pCloud inbox. Returns null when the older POST routes must be used
 * (app older than build 498, or phone not reachable and the file could not be written), else an api result for
 * the capture flow. The phone's address does not matter: hotspot and other Wi-Fi go the same way.
 */
async function sendViaPhoneInbox(items) {
  let cfg;
  try {
    cfg = await loadLanConfig();
  } catch {
    return null;
  }
  const mode = await phoneInboxMode(cfg);
  if (mode === "legacy") return null;

  const kept = items.slice(0, PHONE_INBOX_MAX_ITEMS);
  const batch = {
    version: 1,
    inbox: true,
    id: crypto.randomUUID(),
    createdAt: Date.now() / 1000,
    items: await buildPhoneInboxItems(kept),
  };
  const label = kept.length === 1 ? kept[0].displayName : `${kept.length} files`;
  const log = (ok, message, extra = {}) =>
    appendRestLog({
      phase: "phone_inbox",
      ok,
      silent: true,
      batchId: batch.id,
      saveName: label,
      itemCount: kept.length,
      withLink: batch.items.filter((i) => i.url).length,
      message,
      ...extra,
    });
  if (kept.length < items.length) {
    await log(false, `the phone's queue holds ${PHONE_INBOX_MAX_ITEMS}: left out ${items.length - kept.length} file(s)`);
  }

  let written = null;
  try {
    written = await writePhoneInboxFile(batch);
    await log(true, `written to pCloud (${written.via}): ${written.file}`, written.uploadError ? { uploadError: written.uploadError } : {});
  } catch (err) {
    await log(false, "could not write the inbox file", { error: String(err?.message || err) });
    if (mode === "offline") return null; // the local pending list retries for a few minutes
  }

  let outcome = { state: "offline_app" };
  if (mode === "inbox") {
    outcome = written ? await nudgePhoneInbox(cfg, batch, written) : { state: "outage" };
  }
  if (outcome.state === "outage") {
    try {
      const status = await postPhoneInboxBatch(cfg, batch);
      await log(true, "pCloud WebDAV is not used now: items POSTed to the phone", { httpStatus: status });
      outcome = { state: "imported" };
    } catch (err) {
      await log(false, "POST to the phone failed", { error: String(err?.message || err) });
      if (!written) throw err;
    }
  }
  if (outcome.state === "imported") {
    await log(true, "the phone took the request");
    // The first item starts at once under its own id, so the usual ack wait applies.
    return { cfg, status: 202, mode: "inbox", payload: { triggerId: batch.items[0].id } };
  }
  await log(outcome.state === "offline_app", `waiting in pCloud (${outcome.state})`, { detail: outcome.message });
  await notifyUser(
    "Loop Segments: saved to pCloud",
    outcome.state === "login"
      ? `${label}: sign in to pCloud in the phone app, then it starts.`
      : `${label}: starts when you next open the phone app.`
  );
  return { cfg, status: 202, mode: "inbox", deferred: true, payload: null };
}

// ---- Multi-select on the iPhone hotspot: companion-side queue of direct-link exports ----
// Only for phone apps older than build 498 (no pCloud inbox).
// The phone's own FIFO only holds WebDAV (folder) items, and signed links expire, so the companion
// keeps the list and asks pCloud for a fresh link (getfilelink, the call behind Open Original)
// only when it sends the next item: the first at once, each next one after the phone's
// export of the previous one ends. A user Pause on the phone holds the list.
const DIRECT_LINK_QUEUE_KEY = "directLinkQueue";
const DIRECT_LINK_PUMP_ALARM = "direct-link-queue-pump";
const DIRECT_LINK_START_GRACE_MS = 3 * 60 * 1000;
// Same cap as the phone's own FIFO (PendingExportQueue.maxItems): a new selection goes in front,
// and what falls past the end (oldest waiting files) is dropped.
const DIRECT_LINK_QUEUE_MAX_ITEMS = 50;
let directLinkPumpBusy = false;
// Popup edits (Remove / Clear). The pump keeps its own copy of the list across network calls, so the
// edits live here and every save applies them; the pump's last step (or the popup's own call when the
// pump is idle) writes them back. Clear drops what was added before it; a new selection is not touched.
const directLinkRemovedKeys = new Set();
let directLinkClearedAt = 0;
let directLinkEditGen = 0;

async function loadDirectLinkQueue() {
  try {
    const data = await chrome.storage.local.get(DIRECT_LINK_QUEUE_KEY);
    const q = data[DIRECT_LINK_QUEUE_KEY] || {};
    return {
      items: applyDirectLinkEdits(Array.isArray(q.items) ? q.items : []),
      current: q.current || null,
      // A new selection's first file preempts the running export (the phone soft-pauses it to
      // Paused, like the WebDAV queue's startFirst).
      startNow: Boolean(q.startNow),
    };
  } catch {
    return { items: [], current: null };
  }
}

function applyDirectLinkEdits(items) {
  let out = items;
  if (directLinkClearedAt) out = out.filter((i) => (i.addedAt || 0) > directLinkClearedAt);
  if (directLinkRemovedKeys.size) {
    out = out.filter((i) => !directLinkRemovedKeys.has(directLinkNameKey(i.displayName)));
  }
  return out;
}

async function saveDirectLinkQueue(q) {
  q.items = applyDirectLinkEdits(q.items);
  try {
    await chrome.storage.local.set({ [DIRECT_LINK_QUEUE_KEY]: q });
  } catch {
    // ignore
  }
}

/** pCloud `getfilelink` with the signed-in web session: a fresh direct link for one file id. */
async function pcloudGetFileLink(fileId, preferredHost) {
  const authCandidates = await readAuthCandidatesFromCookies();
  const errors = [];
  for (const cand of authCandidates.slice(0, 4)) {
    for (const host of pcloudApiHosts(preferredHost || cand.apiHost, null)) {
      try {
        const res = await fetch(
          `https://${host}/getfilelink?fileid=${encodeURIComponent(fileId)}` +
            `&auth=${encodeURIComponent(cand.auth)}`
        );
        const j = await res.json();
        if (j?.result === 0 && Array.isArray(j.hosts) && j.hosts.length && j.path) {
          rememberGoodPcloudApiHost(host);
          const expires = Date.parse(j.expires || "");
          return {
            url: `https://${j.hosts[0]}${j.path}`,
            expiresAt: Number.isFinite(expires) ? expires / 1000 : null,
          };
        }
        errors.push(`${host} result=${j?.result}${j?.error ? ` ${j.error}` : ""}`);
      } catch (err) {
        errors.push(`${host} ${err}`);
      }
    }
  }
  return { error: errors.slice(0, 6).join("; ") || "no pCloud web session (sign in to my.pcloud.com)" };
}

/** The phone's current export ({ displayName, phase }) from status.json, or null. */
async function readPhoneExportSource(cfg) {
  try {
    const res = await fetchPhoneLan(`${lanBaseUrl(cfg)}/status.json`, {
      method: "GET",
      headers: { Authorization: basicAuthHeader(cfg.webdavUser, cfg.webdavPassword) },
    });
    if (!res.ok) return null;
    const s = JSON.parse(await res.text());
    return (s && s.exportSource) || null;
  } catch {
    return null;
  }
}

/** Put a multi-select on the companion's direct-link list (ahead of older items) and send its first item now. */
async function enqueueDirectLinkItems(items) {
  const q = await loadDirectLinkQueue();
  const now = Math.max(Date.now(), directLinkClearedAt + 1);
  const fresh = items.map((i) => ({
    fileId: String(i.fileId),
    displayName: i.displayName,
    folderPath: i.folderPath || null,
    addedAt: now,
  }));
  const names = new Set(fresh.map((i) => directLinkNameKey(i.displayName)));
  for (const name of names) directLinkRemovedKeys.delete(name); // picked again: no longer removed
  q.items = [...fresh, ...q.items.filter((i) => !names.has(directLinkNameKey(i.displayName)))];
  const overflow = q.items.slice(DIRECT_LINK_QUEUE_MAX_ITEMS);
  q.items = q.items.slice(0, DIRECT_LINK_QUEUE_MAX_ITEMS);
  q.current = null; // the new selection's first item replaces whatever runs now
  q.startNow = true;
  await saveDirectLinkQueue(q);
  try {
    await chrome.alarms.create(DIRECT_LINK_PUMP_ALARM, { periodInMinutes: 0.5 });
  } catch {
    // ignore
  }
  await appendRestLog({
    phase: "direct_link_queue",
    ok: true,
    message: `iPhone hotspot: ${fresh.length} selected file(s) on the companion's direct-link list (${q.items.length} in all)`,
    items: fresh.map((i) => i.displayName),
  });
  if (overflow.length) {
    await appendRestLog({
      phase: "direct_link_queue",
      ok: false,
      message: `list is capped at ${DIRECT_LINK_QUEUE_MAX_ITEMS}: dropped ${overflow.length} file(s) from the end`,
      items: overflow.map((i) => i.displayName),
    });
  }
  await pumpDirectLinkQueue();
}

/** Send the next listed file when the phone is free (or at once for a new selection). */
async function pumpDirectLinkQueue() {
  if (directLinkPumpBusy) return "the list is already being checked";
  directLinkPumpBusy = true;
  try {
    const q = await loadDirectLinkQueue();
    const now = Date.now();
    if (!q.items.length && !q.current) {
      await saveDirectLinkQueue({ items: [], current: null });
      try {
        await chrome.alarms.clear(DIRECT_LINK_PUMP_ALARM);
      } catch {
        // ignore
      }
      return "the list is empty";
    }

    let cfg;
    try {
      cfg = await loadLanConfig();
    } catch {
      return "no LAN config (lan_config.json)";
    }
    if (!isIosHotspotHost(cfg.phoneLanHost)) {
      await saveDirectLinkQueue(q);
      return "waiting: this PC is not on the iPhone hotspot"; // hold until it is
    }
    if (!(await probePhoneLanReady())) {
      await saveDirectLinkQueue(q);
      return "waiting: the phone does not answer on the LAN";
    }

    const src = await readPhoneExportSource(cfg);
    const phase = String(src?.phase || "").toLowerCase();
    const srcName = directLinkNameKey(src?.displayName);

    if (!q.startNow && q.current) {
      const ours = srcName === directLinkNameKey(q.current.displayName);
      if (ours && phase === "running") {
        q.current.seenRunning = true;
        await saveDirectLinkQueue(q);
        return `waiting: the phone is exporting ${q.current.displayName}`;
      }
      if (ours && phase === "paused" && q.current.seenRunning) {
        await saveDirectLinkQueue(q); // user Pause holds the list, as the phone's own FIFO does
        return `waiting: ${q.current.displayName} is paused on the phone (resume or stop it there)`;
      }
      if (!q.current.seenRunning && now - (q.current.sentAt || 0) < DIRECT_LINK_START_GRACE_MS) {
        await saveDirectLinkQueue(q); // still starting on the phone
        return `waiting: ${q.current.displayName} is still starting on the phone`;
      }
      q.current = null; // finished, failed or never started: next item
    }
    if (!q.startNow && !q.current && phase === "running") {
      await saveDirectLinkQueue(q); // something else is exporting; wait for it
      return `waiting: the phone is exporting ${src?.displayName || "another file"}`;
    }
    if (!q.items.length) {
      await saveDirectLinkQueue(q);
      return "no files waiting";
    }

    const item = q.items.shift();
    q.startNow = false;
    const link = await pcloudGetFileLink(item.fileId, null);
    if (!link.url) {
      await appendRestLog({
        phase: "direct_link_queue",
        ok: false,
        saveName: item.displayName,
        fileId: item.fileId,
        error: `getfilelink: ${link.error}`,
        message: "no direct link — sending this file as a WebDAV folder export instead",
      });
      await saveDirectLinkQueue(q);
      if (item.folderPath) {
        try {
          const posted = await postLanExport({ saveName: item.displayName, folderPath: item.folderPath });
          if (!posted?.deferred) {
            q.current = { displayName: item.displayName, sentAt: Date.now(), seenRunning: false };
            await saveDirectLinkQueue(q);
          }
        } catch {
          // logged by postLanExportNow
        }
      }
      return q.current
        ? `no direct link: sent ${item.displayName} as a WebDAV folder export`
        : `no direct link for ${item.displayName}: ${link.error}`;
    }

    q.current = { displayName: item.displayName, sentAt: Date.now(), seenRunning: false };
    await saveDirectLinkQueue(q);
    try {
      const posted = await postLanUrlExportNow({ url: link.url, saveName: item.displayName, cfg });
      const ack = await maybeWaitForExportAck(posted, { saveName: item.displayName });
      const st = String(ack?.status || "").toLowerCase();
      if (ack && st !== "accepted") {
        q.current = null;
      } else {
        await rememberDirectLinkSent(item.displayName);
      }
    } catch (err) {
      q.current = null;
      if (looksLikeLanDown(err)) q.items.unshift(item); // phone dropped off: retry this one later
    }
    await saveDirectLinkQueue(q);
    await appendRestLog({
      phase: "direct_link_queue",
      ok: Boolean(q.current),
      saveName: item.displayName,
      message: q.current
        ? `sent by direct link; ${q.items.length} left on the companion's list`
        : `not started; ${q.items.length} left`,
    });
    return q.current
      ? `sent ${item.displayName}; ${q.items.length} left`
      : `${item.displayName} was not started; ${q.items.length} left`;
  } finally {
    try {
      await writeBackDirectLinkEdits();
    } catch {
      // ignore
    }
    directLinkPumpBusy = false;
  }
}

/** Save the list again until no popup edit arrived meanwhile. Caller holds directLinkPumpBusy. */
async function writeBackDirectLinkEdits() {
  for (let tries = 0; tries < 5; tries++) {
    const gen = directLinkEditGen;
    if (!gen) return;
    await saveDirectLinkQueue(await loadDirectLinkQueue());
    if (gen === directLinkEditGen) return;
  }
}

/**
 * Popup Resume: the list does not restart by itself after a Chromium restart or an extension Reload
 * (Chrome drops the alarm). Start the 30 s check again and run it once now. Nothing is re-added or
 * re-sent: the file last sent counts as done unless the phone is still exporting (or has paused) it.
 */
async function resumeDirectLinkQueue() {
  const q = await loadDirectLinkQueue();
  if (!q.items.length) {
    return { ok: false, message: "no files waiting" };
  }
  try {
    await chrome.alarms.create(DIRECT_LINK_PUMP_ALARM, { periodInMinutes: 0.5 });
  } catch {
    // ignore
  }
  await appendRestLog({
    phase: "direct_link_queue",
    ok: true,
    message: `popup: resume (${q.items.length} waiting)`,
  });
  const message = await pumpDirectLinkQueue();
  return { ok: true, message: message || "checked" };
}

/** Popup: { remove: displayName } or { clear: true }. Only waiting files; the one on the phone keeps going. */
async function editDirectLinkQueue({ remove, clear }) {
  if (clear) {
    directLinkClearedAt = Date.now();
  } else if (remove) {
    directLinkRemovedKeys.add(directLinkNameKey(remove));
  } else {
    return { ok: false, error: "nothing to do" };
  }
  directLinkEditGen++;
  await appendRestLog({
    phase: "direct_link_queue",
    ok: true,
    message: clear ? "popup: cleared the companion's direct-link list" : "popup: removed from the direct-link list",
    saveName: remove || undefined,
  });
  if (!directLinkPumpBusy) {
    directLinkPumpBusy = true;
    try {
      await writeBackDirectLinkEdits();
    } finally {
      directLinkPumpBusy = false;
    }
  }
  return { ok: true };
}

// ---- Startup WAN speed test by direct link (iPhone hotspot only) ----
// Once per browser start: crawl a remembered seed folder (default /p_cld_media) with pCloud's API,
// pick a random video of at least 375 MB, get a fresh direct link (getfilelink), check its size on
// the content server, and give it to the phone's /wan_throughput.json (build 496+), so the speed
// test runs without pCloud WebDAV. Off the hotspot the launcher's WebDAV test runs instead.
const WAN_SEED_FOLDER_KEY = "wanSeedFolder";
const WAN_SEED_FOLDER_DEFAULT = "/p_cld_media";
const WAN_STARTUP_STATE_KEY = "wanStartupProbe";
const WAN_STARTUP_ALARM = "wan-startup-probe";
const WAN_STARTUP_MAX_TRIES = 20;
const WAN_MIN_BYTES = 375 * 1024 * 1024;
const WAN_CRAWL_MAX_LISTINGS = 12;
const WAN_CRAWL_ENOUGH = 25;
let wanStartupBusy = false;

/** `wanSeedFolder` from lan_config.json (the launcher copies it from loop-segments-windows.json), else /p_cld_media. */
async function loadWanSeedFolder() {
  try {
    const res = await fetch(chrome.runtime.getURL("lan_config.json"), { cache: "no-store" });
    const raw = (await res.text()).replace(/^\uFEFF/, "").trim();
    const v = String(JSON.parse(raw)[WAN_SEED_FOLDER_KEY] || "").trim();
    if (v) return v.startsWith("/") ? v : `/${v}`;
  } catch {
    // ignore
  }
  return WAN_SEED_FOLDER_DEFAULT;
}

/** listfolder (one level, with files) by path or folder id; contents or null. */
async function pcloudListFolderContents({ path, folderId }, auth, host) {
  const where =
    folderId != null
      ? `folderid=${encodeURIComponent(folderId)}`
      : `path=${encodeURIComponent(path)}`;
  const res = await fetch(
    `https://${host}/listfolder?${where}&recursive=0&noshares=1&auth=${encodeURIComponent(auth)}`
  );
  const j = await res.json();
  if (j?.result !== 0 || !j.metadata) throw new Error(`listfolder result=${j?.result}${j?.error ? ` ${j.error}` : ""}`);
  return { path: j.metadata.path || path || null, contents: j.metadata.contents || [] };
}

function shuffleInPlace(list) {
  for (let i = list.length - 1; i > 0; i--) {
    const k = Math.floor(Math.random() * (i + 1));
    [list[i], list[k]] = [list[k], list[i]];
  }
  return list;
}

/**
 * Breadth-first through the seed folder, subfolders in random order, at most 12 listings:
 * videos of at least 375 MB as { fileId, name, size, path }.
 */
async function crawlSeedFolderForBigVideos(seedPath) {
  const authCandidates = await readAuthCandidatesFromCookies();
  if (!authCandidates.length) throw new Error("no pCloud web session (sign in to my.pcloud.com)");
  let auth = null;
  let host = null;
  let first = null;
  const errors = [];
  for (const cand of authCandidates.slice(0, 4)) {
    for (const h of pcloudApiHosts(cand.apiHost, null)) {
      try {
        first = await pcloudListFolderContents({ path: seedPath }, cand.auth, h);
        auth = cand.auth;
        host = h;
        rememberGoodPcloudApiHost(h);
        break;
      } catch (err) {
        errors.push(`${h}: ${err.message || err}`);
      }
    }
    if (first) break;
  }
  if (!first) throw new Error(`cannot list ${seedPath}: ${errors.slice(0, 3).join("; ")}`);

  const videos = [];
  const queue = [];
  let listings = 0;
  const take = (folder) => {
    listings += 1;
    const subfolders = [];
    for (const e of folder.contents) {
      if (e.isfolder) {
        subfolders.push({ folderId: e.folderid, path: folder.path ? `${folder.path.replace(/\/+$/, "")}/${e.name}` : null });
      } else if (isLikelyVideoName(e.name) && Number(e.size) >= WAN_MIN_BYTES && e.fileid != null) {
        videos.push({
          fileId: String(e.fileid),
          name: e.name,
          size: Number(e.size),
          path: folder.path ? `${folder.path.replace(/\/+$/, "")}/${e.name}` : e.name,
        });
      }
    }
    queue.push(...shuffleInPlace(subfolders));
  };
  take(first);
  while (queue.length && listings < WAN_CRAWL_MAX_LISTINGS && videos.length < WAN_CRAWL_ENOUGH) {
    const next = queue.shift();
    try {
      take(await pcloudListFolderContents({ folderId: next.folderId }, auth, host));
    } catch {
      // skip that folder
    }
  }
  return { videos, listings, host };
}

/** Total size the content server reports for `url` (1-byte Range GET), or null. */
async function directLinkTotalBytes(url) {
  const ctrl = new AbortController();
  const timer = setTimeout(() => ctrl.abort(), 15000);
  try {
    const res = await fetch(url, { headers: { Range: "bytes=0-0" }, signal: ctrl.signal });
    const range = res.headers.get("content-range") || "";
    const m = range.match(/\/(\d+)\s*$/);
    try {
      await res.body?.cancel();
    } catch {
      // ignore
    }
    if (m) return Number(m[1]);
    const len = Number(res.headers.get("content-length"));
    return res.status === 200 && len > 1 ? len : null;
  } catch {
    return null;
  } finally {
    clearTimeout(timer);
  }
}

async function scheduleStartupWanProbe() {
  try {
    const data = await chrome.storage.session.get(WAN_STARTUP_STATE_KEY);
    if (data[WAN_STARTUP_STATE_KEY]?.done) return;
    await chrome.alarms.create(WAN_STARTUP_ALARM, { delayInMinutes: 0.5, periodInMinutes: 1 });
  } catch {
    // ignore
  }
}

async function finishStartupWanProbe(state) {
  state.done = true;
  try {
    await chrome.storage.session.set({ [WAN_STARTUP_STATE_KEY]: state });
    await chrome.alarms.clear(WAN_STARTUP_ALARM);
  } catch {
    // ignore
  }
}

/** One try of the startup speed test; retried by alarm until it runs (or 20 tries). */
async function runStartupWanProbe() {
  if (wanStartupBusy) return;
  wanStartupBusy = true;
  let state = { done: false, tries: 0 };
  try {
    try {
      state = (await chrome.storage.session.get(WAN_STARTUP_STATE_KEY))[WAN_STARTUP_STATE_KEY] || state;
    } catch {
      // ignore
    }
    if (state.done) return;
    state.tries = (state.tries || 0) + 1;
    try {
      await chrome.storage.session.set({ [WAN_STARTUP_STATE_KEY]: state });
    } catch {
      // ignore
    }
    if (state.tries > WAN_STARTUP_MAX_TRIES) {
      await appendRestLog({ phase: "wan_startup", ok: false, message: "gave up: phone not ready or busy for 20 min" });
      await finishStartupWanProbe(state);
      return;
    }

    let cfg;
    try {
      cfg = await loadLanConfig();
    } catch {
      return;
    }
    if (!isIosHotspotHost(cfg.phoneLanHost)) {
      // Not tethered: nothing to do this browser session (the launcher's WebDAV test covers it).
      await finishStartupWanProbe(state);
      return;
    }
    if (!(await probePhoneLanReady())) return; // retry next minute
    const src = await readPhoneExportSource(cfg);
    if (String(src?.phase || "").toLowerCase() === "running") return; // don't measure over an export

    const seed = await loadWanSeedFolder();
    let crawl;
    try {
      crawl = await crawlSeedFolderForBigVideos(seed);
    } catch (err) {
      await appendRestLog({ phase: "wan_startup", ok: false, seedFolder: seed, error: String(err.message || err) });
      return; // pCloud session may not be ready yet: retry
    }
    const picks = shuffleInPlace(crawl.videos.slice());
    if (!picks.length) {
      await appendRestLog({
        phase: "wan_startup",
        ok: false,
        seedFolder: seed,
        message: `no video of 375 MB or more in ${crawl.listings} folder(s) under ${seed}`,
      });
      await finishStartupWanProbe(state);
      return;
    }

    let chosen = null;
    for (const v of picks.slice(0, 4)) {
      const link = await pcloudGetFileLink(v.fileId, crawl.host);
      if (!link.url) continue;
      const total = await directLinkTotalBytes(link.url);
      if (total == null || total < WAN_MIN_BYTES || Math.abs(total - v.size) > 1) {
        await appendRestLog({
          phase: "wan_startup",
          ok: false,
          message: `size check failed for ${v.name}: listing ${v.size}, content server ${total}`,
        });
        continue;
      }
      chosen = { ...v, url: link.url, total };
      break;
    }
    if (!chosen) {
      await appendRestLog({ phase: "wan_startup", ok: false, seedFolder: seed, message: "no file passed getfilelink + size check" });
      return;
    }

    await appendRestLog({
      phase: "wan_startup",
      ok: true,
      seedFolder: seed,
      message: `WAN speed test by direct link: ${chosen.path} (${Math.round(chosen.total / 1048576)} MB, ${crawl.videos.length} candidate(s) in ${crawl.listings} folder(s))`,
    });
    const endpoint = `${lanBaseUrl(cfg)}/wan_throughput.json`;
    const started = Date.now();
    try {
      const res = await fetchPhoneLan(endpoint, {
        method: "POST",
        headers: {
          Authorization: basicAuthHeader(cfg.webdavUser, cfg.webdavPassword),
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          url: chosen.url,
          displayName: chosen.name,
          contentLength: chosen.total,
          label: `direct link: ${seed}`,
        }),
      });
      const raw = await res.text();
      let j = null;
      try {
        j = raw ? JSON.parse(raw) : null;
      } catch {
        j = null;
      }
      if (j?.running) return; // another test is under way on the phone: try again next minute
      await appendRestLog({
        phase: "wan_startup",
        ok: j?.ok === true,
        httpStatus: res.status,
        ms: Date.now() - started,
        measuredMbps: j?.measuredMbps ?? null,
        transferredBytes: j?.transferredBytes ?? null,
        displayName: chosen.name,
        error: j?.ok === true ? null : j?.error || raw.slice(0, 300),
        message:
          j?.ok === true
            ? `WAN ${Number(j.measuredMbps).toFixed(1)} Mbps (direct link, no WebDAV)`
            : "WAN speed test by direct link failed",
      });
      await finishStartupWanProbe(state);
    } catch (err) {
      await appendRestLog({
        phase: "wan_startup",
        ok: false,
        endpoint,
        error: formatLanFetchError(err),
      });
    }
  } finally {
    wanStartupBusy = false;
  }
}

const ACK_IN_PROGRESS = new Set(["queued", "resolving"]);

async function waitForExportAck({
  cfg,
  triggerId,
  saveName,
  folderPath,
  timeoutMs = 90000,
}) {
  if (!cfg || !triggerId) return null;
  const ackUrl = `${lanBaseUrl(cfg)}/pcld_ios_media/scripts/export_trigger.ack.json`;
  const headers = {
    Authorization: basicAuthHeader(cfg.webdavUser, cfg.webdavPassword),
  };
  const started = Date.now();
  let last = null;
  while (Date.now() - started < timeoutMs) {
    try {
      const res = await fetchPhoneLan(ackUrl, { method: "GET", headers });
      const raw = await res.text();
      const a = raw ? JSON.parse(raw) : null;
      if (a && a.triggerId === triggerId) {
        last = a;
        const st = String(a.status || "").toLowerCase();
        if (!ACK_IN_PROGRESS.has(st)) {
          const ok = st === "accepted";
          await appendRestLog({
            phase: "ack",
            ok,
            endpoint: ackUrl,
            saveName: saveName || null,
            folderPath: folderPath || null,
            triggerId,
            status: a.status,
            message: a.message || null,
            ms: Date.now() - started,
          });
          if (!ok) {
            const title = saveName
              ? `Loop Segments: skipped ${saveName}`
              : "Loop Segments: export not started";
            await notifyUser(
              title,
              String(a.message || a.status || "rejected").slice(0, 180)
            );
          }
          return a;
        }
      }
    } catch {
      // keep polling — relay/direct may flap
    }
    await new Promise((r) => setTimeout(r, 1000));
  }
  await appendRestLog({
    phase: "ack",
    ok: false,
    endpoint: ackUrl,
    saveName: saveName || null,
    folderPath: folderPath || null,
    triggerId,
    status: last && last.status,
    message: last && last.message,
    error: last
      ? `no consume from app (ack stuck at ${last.status})`
      : "no ack from app",
    ms: Date.now() - started,
  });
  await notifyUser(
    "Loop Segments: no ack from app",
    saveName
      ? `${saveName} queued on LAN but the app did not consume the trigger`
      : "LAN queued but the app did not consume the trigger"
  );
  return last;
}

async function maybeWaitForExportAck(api, extra = {}) {
  if (!api || api.deferred || !api.cfg) return null;
  const triggerId = api.payload && api.payload.triggerId;
  if (!triggerId) return null;
  return waitForExportAck({
    cfg: api.cfg,
    triggerId,
    saveName: extra.saveName || api.payload.displayName || null,
    folderPath: extra.folderPath || api.payload.folderPath || null,
  });
}

async function postLanExport({ saveName, folderPath }) {
  const folderListing = listingFolderPath(folderPath);
  if (!folderListing) {
    return postLanExportNow({ saveName, folderPath });
  }
  return withPhoneLanGate(
    "folder",
    { saveName, folderPath: folderListing },
    () => postLanExportNow({ saveName, folderPath: folderListing })
  );
}

function isArchiveDownload(filename, url) {
  const name = String(filename || "");
  const u = String(url || "");
  if (/\.zip$/i.test(name)) return true;
  if (/getzip|getziplink|savezip|pubzip/i.test(u)) return true;
  if (/application\/zip|application\/x-zip/i.test(u)) return true;
  return false;
}

function isLikelyVideoName(name) {
  return /\.(mp4|m4v|mov|mkv|webm|avi|wmv|ts|m2ts|mpg|mpeg|m4a)$/i.test(
    String(name || "")
  );
}

/** 3d_playlist_local batch / generate_media_listings_lcl.py extensions. */
function isBatchVideoName(name) {
  return /\.(mp4|wmv|ts|mkv)$/i.test(String(name || ""));
}

function parseFileIdsFromUrl(urlString) {
  if (!urlString) return [];
  try {
    const u = new URL(urlString);
    const raw = u.searchParams.get("fileids") || u.searchParams.get("fileid");
    if (raw) {
      return String(raw)
        .split(",")
        .map((s) => s.trim())
        .filter((s) => /^\d+$/.test(s));
    }
  } catch {
    // fall through
  }
  const m = String(urlString).match(/[?&]fileids?=([^&#]+)/i);
  if (!m) return [];
  try {
    return decodeURIComponent(m[1])
      .split(",")
      .map((s) => s.trim())
      .filter((s) => /^\d+$/.test(s));
  } catch {
    return [];
  }
}

function parseFileIdsFromRequestBody(requestBody) {
  if (!requestBody) return [];
  const texts = [];
  if (requestBody.formData) {
    for (const [key, values] of Object.entries(requestBody.formData)) {
      if (!/fileids?/i.test(key)) continue;
      for (const v of values || []) texts.push(String(v));
    }
  }
  if (requestBody.raw && Array.isArray(requestBody.raw)) {
    for (const part of requestBody.raw) {
      try {
        if (part?.bytes) {
          texts.push(new TextDecoder("utf-8").decode(part.bytes));
        }
      } catch {
        // ignore
      }
    }
  }
  const ids = [];
  for (const text of texts) {
    const m = String(text).match(/(?:^|&)?fileids?=([^&]+)/i);
    const chunk = m ? m[1] : text;
    try {
      const decoded = decodeURIComponent(String(chunk).replace(/\+/g, " "));
      ids.push(
        ...decoded
          .split(",")
          .map((s) => s.trim())
          .filter((s) => /^\d+$/.test(s))
      );
    } catch {
      // ignore
    }
    try {
      const j = JSON.parse(text);
      const raw = j?.fileids ?? j?.fileIds ?? j?.fileid ?? j?.fileId;
      if (Array.isArray(raw)) {
        ids.push(...raw.map(String).filter((s) => /^\d+$/.test(s)));
      } else if (raw != null) {
        ids.push(
          ...String(raw)
            .split(",")
            .map((s) => s.trim())
            .filter((s) => /^\d+$/.test(s))
        );
      }
    } catch {
      // not JSON
    }
  }
  return [...new Set(ids)];
}

async function persistSelectedFileIds(fileIds, meta = {}) {
  const ids = [...new Set((fileIds || []).map(String).filter((s) => /^\d+$/.test(s)))];
  if (!ids.length) return;
  const payload = {
    fileIds: ids,
    at: Date.now(),
    source: meta.source || null,
    sourceUrl: meta.sourceUrl || null,
  };
  try {
    await chrome.storage.session.set({ pcloudSelectedFileIds: payload });
  } catch {
    // ignore
  }
  try {
    await chrome.storage.local.set({ pcloudSelectedFileIds: payload });
  } catch {
    // ignore
  }
  void appendRestLog({
    phase: "selected_fileids",
    ok: true,
    fileIds: ids,
    source: payload.source,
    sourceUrl: payload.sourceUrl,
    count: ids.length,
  });
}

async function loadSelectedFileIds() {
  try {
    const session = await chrome.storage.session.get("pcloudSelectedFileIds");
    const payload = session.pcloudSelectedFileIds;
    if (payload?.fileIds?.length && Date.now() - (payload.at || 0) < 120_000) {
      return payload.fileIds.map(String);
    }
  } catch {
    // ignore
  }
  try {
    const local = await chrome.storage.local.get("pcloudSelectedFileIds");
    const payload = local.pcloudSelectedFileIds;
    if (payload?.fileIds?.length && Date.now() - (payload.at || 0) < 120_000) {
      return payload.fileIds.map(String);
    }
  } catch {
    // ignore
  }
  return [];
}

/** Archive download can race ahead of getthumbslinks/getziplink persistence. */
async function waitForSelectedFileIds({ timeoutMs = 2500, intervalMs = 150 } = {}) {
  const deadline = Date.now() + timeoutMs;
  let ids = await loadSelectedFileIds();
  while (!ids.length && Date.now() < deadline) {
    await new Promise((r) => setTimeout(r, intervalMs));
    ids = await loadSelectedFileIds();
  }
  return ids;
}

async function pcloudApiFilePath(fileId, auth, preferredHost, cdnUrl) {
  const uniqueHosts = pcloudApiHosts(preferredHost, cdnUrl);
  const errors = [];
  // stat first: getpath is not a pCloud API method (HTML 404), so it only cost a round trip.
  for (const host of uniqueHosts) {
    try {
      const statUrl =
        `https://${host}/stat?fileid=${encodeURIComponent(fileId)}` +
        `&auth=${encodeURIComponent(auth)}`;
      const statRes = await fetch(statUrl);
      const statJson = await statRes.json();
      if (statJson?.result === 0 && statJson.metadata) {
        rememberGoodPcloudApiHost(host);
        const meta = statJson.metadata;
        let path = typeof meta.path === "string" && meta.path ? meta.path : null;
        const name = typeof meta.name === "string" ? meta.name : null;
        const parentId =
          meta.parentfolderid != null ? String(meta.parentfolderid) : null;

        // stat-by-fileid often omits metadata.path — rebuild via parent folder.
        if (!path && name && parentId != null) {
          const parentMeta = await pcloudApiFolderMeta(
            parentId,
            auth,
            host,
            cdnUrl
          );
          if (parentMeta?.path) {
            const parentPath = String(parentMeta.path).replace(/\/+$/, "") || "";
            path =
              !parentPath || parentPath === "/"
                ? `/${name}`
                : `${parentPath}/${name}`;
            return {
              path,
              name,
              host,
              method: parentMeta.method
                ? `stat+parent(${parentMeta.method})`
                : "stat+parent",
            };
          }
        }

        if (path) return { path, name, host, method: "stat" };
        if (name) return { path: null, name, host, method: "stat-name" };
      }
      errors.push(`${host}/stat result=${statJson?.result}`);
    } catch (err) {
      errors.push(`${host}/stat ${err}`);
    }
  }
  return { error: errors.slice(0, 8).join("; ") };
}

function splitPathToFolderAndName(fullPath) {
  const p = String(fullPath || "").replace(/\\/g, "/");
  if (!p) return { folderPath: null, displayName: null };
  const parts = p.split("/").filter(Boolean);
  if (!parts.length) return { folderPath: null, displayName: null };
  const displayName = parts[parts.length - 1];
  const folderPath =
    parts.length > 1 ? "/" + parts.slice(0, -1).join("/") + "/" : "/";
  return { folderPath, displayName };
}

/** Files resolved at once: each is a stat + (uncached) parent walk; folder walks are shared. */
const RESOLVE_FILE_CONCURRENCY = 8;
/** fileId -> { value, at }: a repeat Ctrl+L on the same files makes no API calls. */
const pcloudFilePathCache = new Map();
const PCLOUD_FILE_PATH_TTL_MS = 10 * 60 * 1000;

async function resolveFileIdsToExportItems(fileIds, folderHint) {
  const authCandidates = await readAuthCandidatesFromCookies();
  const resolveOne = async (fileId) => {
    const hit = pcloudFilePathCache.get(fileId);
    if (hit && Date.now() - hit.at < PCLOUD_FILE_PATH_TTL_MS) return hit.value;
    let resolved = null;
    for (const cand of authCandidates.slice(0, 4)) {
      resolved = await pcloudApiFilePath(
        fileId,
        cand.auth,
        folderHint?.apiHost || cand.apiHost,
        null
      );
      if (resolved?.path || resolved?.name) break;
    }
    if (resolved?.path) pcloudFilePathCache.set(fileId, { value: resolved, at: Date.now() });
    return resolved;
  };
  // Parallel, a few at a time; results keep the selection order.
  const resolvedList = new Array(fileIds.length);
  let next = 0;
  const worker = async () => {
    while (next < fileIds.length) {
      const i = next++;
      try {
        resolvedList[i] = await resolveOne(fileIds[i]);
      } catch (err) {
        resolvedList[i] = { error: String(err) };
      }
    }
  };
  await Promise.all(
    Array.from({ length: Math.min(RESOLVE_FILE_CONCURRENCY, fileIds.length) }, worker)
  );

  const items = [];
  const errors = [];
  for (let i = 0; i < fileIds.length; i++) {
    const fileId = fileIds[i];
    const resolved = resolvedList[i];
    if (resolved?.path) {
      const { folderPath, displayName } = splitPathToFolderAndName(resolved.path);
      if (displayName && isLikelyVideoName(displayName)) {
        items.push({
          folderPath,
          displayName,
          pcloudPath: resolved.path,
          seekMs: 0,
          id: crypto.randomUUID(),
          fileId,
          resolveMethod: resolved.method || "path",
        });
      } else if (displayName) {
        errors.push(`${fileId}: skip non-video ${displayName}`);
      }
    } else if (resolved?.name && isLikelyVideoName(resolved.name)) {
      errors.push(
        `${fileId}: name-only “${resolved.name}” (no folderPath; ${resolved.method || "stat-name"}) — phone would WebDAV-walk bookmarks only`
      );
      // Still queue with null folder as last resort (deep files often miss bookmarks).
      items.push({
        folderPath: folderHint?.folderPath || null,
        displayName: resolved.name,
        pcloudPath: null,
        seekMs: 0,
        id: crypto.randomUUID(),
        fileId,
        resolveMethod: resolved.method || "stat-name",
      });
    } else {
      errors.push(`${fileId}: ${resolved?.error || "unresolved"}`);
    }
  }
  return { items, errors };
}

/** The tab's Ctrl+L buffer (pcloud_folder_tracker.js): { fileIds, fileTiles, buffer } or null. */
async function collectSelectedVideoFileIdsFromTab(tabId) {
  try {
    const res = await chrome.tabs.sendMessage(tabId, { type: "collect-selected-video-fileids" });
    return Array.isArray(res?.fileIds) ? res : null;
  } catch {
    return null; // content script not loaded in this tab (refresh it)
  }
}

async function postWriteHybridMediaList(items) {
  const body = JSON.stringify({
    items: (items || []).map((it) => ({
      folderPath: it.folderPath || null,
      displayName: it.displayName || null,
      pcloudPath: it.pcloudPath || null,
      fileId: it.fileId || null,
    })),
  });
  const res = await fetch(LOCAL_WRITE_HYBRID_MEDIA_LIST_URL, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body,
    cache: "no-store",
  });
  let json = null;
  try {
    json = await res.json();
  } catch {
    json = { ok: false, error: `HTTP ${res.status}` };
  }
  if (!res.ok && json && !json.error) {
    json.error = `HTTP ${res.status}`;
  }
  return json;
}

/** Popup button / Ctrl+Shift+L: empty the hybrid list via the local sink. */
let hybridMediaListClearInFlight = null;
async function clearHybridMediaList({ notify = false } = {}) {
  // Coalesce chrome.commands + page hook firing for one Ctrl+Shift+L.
  if (hybridMediaListClearInFlight) return hybridMediaListClearInFlight;
  hybridMediaListClearInFlight = clearHybridMediaListInner(notify);
  try {
    return await hybridMediaListClearInFlight;
  } finally {
    hybridMediaListClearInFlight = null;
  }
}

async function clearHybridMediaListInner(notify) {
  let json = null;
  try {
    const res = await fetch(LOCAL_CLEAR_HYBRID_MEDIA_LIST_URL, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "X-LoopSegments-Companion": "1",
      },
      body: "{}",
      cache: "no-store",
    });
    try {
      json = await res.json();
    } catch {
      json = { ok: false, error: `HTTP ${res.status}` };
    }
    if (!res.ok && json && !json.error) json.error = `HTTP ${res.status}`;
  } catch (err) {
    json = {
      ok: false,
      error: `sink POST failed (is companion console running?): ${err && err.message ? err.message : err}`,
    };
  }
  await appendRestLog({ phase: "hybrid_media_list_clear", ok: Boolean(json?.ok), api: json });
  if (notify) {
    try {
      await chrome.notifications.create({
        type: "basic",
        iconUrl: "icon.png",
        title: json?.ok ? "3d playlist: media_files.txt cleared" : "3d playlist: clear failed",
        message: json?.ok
          ? json.existed
            ? `Cleared ${json.cleared} path(s)`
            : "No list to clear yet"
          : json?.error || "clear failed",
        priority: 2,
      });
    } catch {
      // ignore
    }
  }
  return json;
}

async function writeHybridMediaListFromSelection() {
  if (hybridMediaListWriteInFlight) {
    return hybridMediaListWriteInFlight;
  }
  hybridMediaListWriteInFlight = writeHybridMediaListFromSelectionInner();
  try {
    return await hybridMediaListWriteInFlight;
  } finally {
    hybridMediaListWriteInFlight = null;
  }
}

async function writeHybridMediaListFromSelectionInner() {
  const tabId = await findPcloudTabId();
  if (tabId == null) {
    const err = "no pCloud tab";
    await appendRestLog({ phase: "hybrid_media_list", ok: false, error: err });
    return { ok: false, error: err };
  }

  // The tab's buffer (pcloud_folder_tracker.js): every tile selected and every video opened
  // in the focus screen since the last Ctrl+L. (Ids captured from pCloud's thumbnail
  // requests are every file on screen, not a selection, so they are never used here.)
  const sel = await collectSelectedVideoFileIdsFromTab(tabId);
  const fileIds = sel ? sel.fileIds.map(String) : [];
  const fileIdSource = "buffer";
  // On the focus screen the tab has already dropped the video opened last.
  const dropped = sel?.droppedFileId ? `dropped the open video; ` : "";
  void appendRestLog({
    phase: "hybrid_buffer",
    ok: fileIds.length > 0,
    buffer: sel?.buffer ?? null,
    droppedFileId: sel?.droppedFileId ?? null,
    fileTiles: sel?.fileTiles ?? null,
  });
  if (!fileIds.length) {
    const err = !sel
      ? "pCloud tab not ready: refresh it, then Ctrl+L"
      : `${dropped}nothing else selected or opened since the last Ctrl+L`;
    await appendRestLog({
      phase: "hybrid_media_list",
      ok: false,
      error: err,
      fileIdSource,
    });
    try {
      await chrome.notifications.create({
        type: "basic",
        iconUrl: "icon.png",
        title: "3d playlist: no selection",
        message: err,
        priority: 2,
      });
    } catch {
      // ignore
    }
    return { ok: false, error: err };
  }

  const folder = await resolvePcloudFolderContext({});
  const { items, errors } = await resolveFileIdsToExportItems(fileIds, folder);
  const batchItems = items.filter((it) => isBatchVideoName(it.displayName));
  const skippedNonVideo = items.length - batchItems.length;

  await appendRestLog({
    phase: "hybrid_media_list_resolve",
    ok: batchItems.length > 0,
    fileIds,
    itemCount: batchItems.length,
    items: batchItems.slice(0, 8).map((it) => ({
      displayName: it.displayName,
      folderPath: it.folderPath,
      pcloudPath: it.pcloudPath || null,
      resolveMethod: it.resolveMethod || null,
    })),
    resolveErrors: errors.slice(0, 8),
  });

  if (!batchItems.length) {
    // Only non-videos buffered (e.g. images): drop them so the next Ctrl+L starts clean.
    // A lookup failure keeps the buffer for a retry.
    if (errors.every((e) => /skip non-video/.test(e))) {
      try {
        await chrome.tabs.sendMessage(tabId, { type: "hybrid-buffer-written", fileIds });
      } catch {
        // tab gone
      }
    }
    const err =
      errors[0] ||
      "no batch video paths resolved (.mp4/.mkv/.wmv/.ts only)";
    await appendRestLog({
      phase: "hybrid_media_list",
      ok: false,
      error: err,
      fileIds,
      fileIdSource,
      errors: errors.slice(0, 12),
      skippedNonVideo,
    });
    try {
      await chrome.notifications.create({
        type: "basic",
        iconUrl: "icon.png",
        title: "3d playlist: nothing to write",
        message: err,
        priority: 2,
      });
    } catch {
      // ignore
    }
    return { ok: false, error: err, skippedNonVideo };
  }

  let api = null;
  let apiError = null;
  try {
    api = await postWriteHybridMediaList(batchItems);
  } catch (err) {
    apiError = String(err && err.message ? err.message : err);
  }

  const ok = Boolean(api?.ok);
  if (ok) {
    // Written (or skipped as non-video): empty the tab's buffer and clear pCloud's selection.
    try {
      await chrome.tabs.sendMessage(tabId, { type: "hybrid-buffer-written", fileIds });
    } catch {
      // tab gone
    }
  }
  await appendRestLog({
    phase: "hybrid_media_list",
    ok,
    fileIds,
    fileIdSource,
    itemCount: batchItems.length,
    skippedNonVideo,
    written: api?.written ?? null,
    mode: api?.mode ?? null,
    total: api?.total ?? null,
    maxPaths: api?.maxPaths ?? null,
    missingOnDisk: api?.missingOnDisk ?? null,
    mediaListFile: api?.mediaListFile ?? null,
    errors: errors.slice(0, 12),
    sinkErrors: api?.errors || null,
    apiError,
    api,
  });

  const title = ok ? "3d playlist: media_files.txt" : "3d playlist: write failed";
  const message = ok
    ? (sel?.droppedFileId ? "Dropped the open video. " : "") +
      (api.mode === "overwrite"
        ? `Overwrote list with ${api.written} path(s) (max ${api.maxPaths} reached)`
        : api.mode === "append"
          ? `Appended ${api.written} path(s); list has ${api.total}/${api.maxPaths}` +
            (api.alreadyListed ? ` (${api.alreadyListed} already listed)` : "")
          : `Wrote ${api.written} video path(s)`) +
      (api.missingOnDisk ? ` (${api.missingOnDisk} missing on Drive)` : "") +
      (skippedNonVideo ? `; skipped ${skippedNonVideo} non-batch video` : "") +
      (api.explorerOpened ? ` — opened ${api.explorerPath || api.mediaListFile}` : "")
    : apiError || api?.error || "sink POST failed (is companion console running?)";
  try {
    await chrome.notifications.create({
      type: "basic",
      iconUrl: "icon.png",
      title,
      message,
      priority: 2,
    });
  } catch {
    // ignore
  }

  return ok
    ? {
        ok: true,
        written: api.written,
        mode: api.mode,
        total: api.total,
        maxPaths: api.maxPaths,
        missingOnDisk: api.missingOnDisk,
        mediaListFile: api.mediaListFile,
        skippedNonVideo,
      }
    : { ok: false, error: apiError || api?.error || "write failed" };
}

async function postLanExportQueueNow(items, { mode = "prepend", startFirst = true } = {}) {
  const cfg = await loadLanConfig();
  const endpoint = `${lanBaseUrl(cfg)}/export_queue.json`;
  const bodyObj = {
    mode,
    startFirst,
    items: items.map((it) => ({
      folderPath: it.folderPath || undefined,
      displayName: it.displayName,
      seekMs: it.seekMs ?? 0,
      id: it.id || crypto.randomUUID(),
    })),
  };
  const body = JSON.stringify(bodyObj);
  const started = Date.now();

  await appendRestLog({
    phase: "request",
    ok: true,
    endpoint,
    mode: "queue",
    queueMode: mode,
    itemCount: bodyObj.items.length,
    body: bodyObj,
    host: cfg.phoneLanHost,
    port: cfg.lanPort,
  });

  let res;
  try {
    res = await fetchPhoneLan(endpoint, {
      method: "POST",
      headers: {
        Authorization: basicAuthHeader(cfg.webdavUser, cfg.webdavPassword),
        "Content-Type": "application/json",
      },
      body,
    });
  } catch (err) {
    const error = formatLanFetchError(err);
    await appendRestLog({
      phase: "response",
      ok: false,
      endpoint,
      mode: "queue",
      ms: Date.now() - started,
      error,
    });
    throw new Error(error);
  }

  const rawText = await res.text();
  let payload = null;
  try {
    payload = rawText ? JSON.parse(rawText) : null;
  } catch {
    payload = null;
  }

  const ok = res.ok;
  await appendRestLog({
    phase: "response",
    ok,
    endpoint,
    mode: "queue",
    ms: Date.now() - started,
    httpStatus: res.status,
    via: res.via || null,
    responseText: rawText.slice(0, 2000),
    payload,
    error: ok ? null : `HTTP ${res.status}: ${rawText.slice(0, 500)}`,
  });

  if (!ok) {
    throw new Error(`Loop Segments API ${res.status}: ${rawText.slice(0, 500)}`);
  }

  return { endpoint, status: res.status, payload, cfg, mode: "queue" };
}

async function postLanExportQueue(items, { mode = "prepend", startFirst = true } = {}) {
  return withPhoneLanGate(
    "queue",
    { items, mode, startFirst },
    () => postLanExportQueueNow(items, { mode, startFirst })
  );
}

async function openLanBrowseNow(cfg) {
  const base = lanBaseUrl(cfg);
  const rootUrl = `${base}/`;
  try {
    const tabs = await chrome.tabs.query({});
    const sameHost = tabs.filter((t) => {
      for (const raw of [t.url, t.pendingUrl]) {
        if (!raw) continue;
        try {
          const u = new URL(raw);
          if (`${u.protocol}//${u.host}` === base) return true;
        } catch {
          /* ignore */
        }
      }
      return false;
    });
    const existing =
      sameHost.find((t) => {
        for (const raw of [t.url, t.pendingUrl]) {
          if (!raw) continue;
          try {
            const p = new URL(raw).pathname;
            return p === "/" || p === "";
          } catch {
            /* ignore */
          }
        }
        return false;
      }) || sameHost[0];

    if (existing?.id != null) {
      // Prefer LAN monitor root; navigate away from /browse if that was the old target.
      // Never activate/focus — stay on my.pcloud.com during queue/download clicks.
      const needRoot = (() => {
        for (const raw of [existing.url, existing.pendingUrl]) {
          if (!raw) continue;
          try {
            const p = new URL(raw).pathname;
            return p !== "/" && p !== "";
          } catch {
            return true;
          }
        }
        return true;
      })();

      if (needRoot) {
        await chrome.tabs.update(existing.id, { url: rootUrl });
        await appendRestLog({
          phase: "browse",
          ok: true,
          browseUrl: rootUrl,
          message: "navigated existing Loop Segments LAN tab → / (left focus)",
        });
        return;
      }

      await appendRestLog({
        phase: "browse",
        ok: true,
        browseUrl: rootUrl,
        message: "Loop Segments LAN root tab already open; left focus",
      });
      return;
    }

    // Background tab so the first queue after cold start also stays on pCloud.
    await chrome.tabs.create({ url: rootUrl, active: false });
    await appendRestLog({
      phase: "browse",
      ok: true,
      browseUrl: rootUrl,
      message: "opened new Loop Segments LAN root tab (background)",
    });
  } catch (err) {
    await appendRestLog({
      phase: "browse",
      ok: false,
      browseUrl: rootUrl,
      error: String(err && err.message ? err.message : err),
    });
  }
}

/** Serialize so parallel callers (export + flush) cannot each create a LAN tab. */
let openLanBrowseChain = Promise.resolve();
function openLanBrowse(cfg) {
  const run = openLanBrowseChain.then(() => openLanBrowseNow(cfg));
  openLanBrowseChain = run.catch(() => {});
  return run;
}

async function recordCapture(entry) {
  const { captures = [] } = await chrome.storage.local.get("captures");
  captures.unshift(entry);
  await chrome.storage.local.set({ captures: captures.slice(0, MAX_CAPTURES) });
}

async function finalize(downloadId) {
  const rec = pending.get(downloadId);
  if (!rec || rec.done) return;
  rec.done = true;
  if (rec.timer) clearTimeout(rec.timer);
  pending.delete(downloadId);

  const url = rec.url;
  // Kill the downloads-shelf transfer immediately. Leave any CDN view tab open.
  await cancelDownloadQuiet(downloadId);

  if (!claimCapture(url)) {
    await appendRestLog({
      phase: "capture",
      ok: true,
      downloadId,
      url,
      message: "duplicate capture skipped (already handled)",
    });
    return;
  }

  await runCapturePipeline({
    url,
    filename: rec.filename || filenameFromUrl(url) || "pcloud-download",
    referrer: rec.referrer || null,
    downloadId,
  });
}

async function runArchiveQueuePipeline({ url, filename, referrer, downloadId }) {
  let folder = {
    folderId: null,
    folderPath: null,
    folderName: null,
    apiHost: null,
    apiError: null,
  };
  try {
    folder = await resolvePcloudFolderContext({
      referrer: referrer || null,
      url,
      cdnUrl: url,
    });
  } catch (err) {
    folder.apiError = String(err && err.message ? err.message : err);
  }

  // Prefer ids already stored; also parse download URL (rare) and wait briefly
  // for MAIN-world / webRequest capture of getthumbslinks|getziplink.
  let fileIds = await loadSelectedFileIds();
  if (!fileIds.length) {
    fileIds = parseFileIdsFromUrl(url);
    if (fileIds.length) {
      await persistSelectedFileIds(fileIds, {
        source: "archive_download_url",
        sourceUrl: url,
      });
    }
  }
  if (!fileIds.length) {
    fileIds = await waitForSelectedFileIds({ timeoutMs: 2500 });
  }
  await appendRestLog({
    phase: "archive_queue",
    ok: fileIds.length > 0,
    downloadId: downloadId ?? null,
    url,
    saveName: filename,
    fileIds,
    message:
      fileIds.length > 0
        ? `Archive download cancelled; resolving ${fileIds.length} selected fileid(s)`
        : "Archive download cancelled but no recent getthumbslinks/getziplink fileids — select files and retry Download",
  });

  if (!fileIds.length) {
    try {
      await chrome.notifications.create({
        type: "basic",
        iconUrl: "icon.png",
        title: "Loop Segments: no selection ids",
        message:
          "Multi-select Download was cancelled, but fileids were not captured. Select files again and Download.",
        priority: 2,
      });
    } catch {
      // ignore
    }
    return;
  }

  const { items, errors } = await resolveFileIdsToExportItems(fileIds, folder);
  await appendRestLog({
    phase: "archive_resolve",
    ok: items.length > 0,
    itemCount: items.length,
    items: items.map((i) => ({
      displayName: i.displayName,
      folderPath: i.folderPath,
      fileId: i.fileId,
      resolveMethod: i.resolveMethod || null,
    })),
    errors: errors.slice(0, 12),
    withFolderPath: items.filter((i) => i.folderPath).length,
    nameOnly: items.filter((i) => !i.folderPath).length,
  });

  if (!items.length) {
    try {
      await chrome.notifications.create({
        type: "basic",
        iconUrl: "icon.png",
        title: "Loop Segments: queue empty",
        message: "No video files resolved from selection.",
        priority: 2,
      });
    } catch {
      // ignore
    }
    return;
  }

  let api = null;
  let apiError = null;
  let lanCfg = null;
  try {
    api = await sendViaPhoneInbox(items);
    lanCfg = api?.cfg || null;
  } catch (err) {
    apiError = String(err && err.message ? err.message : err);
  }

  // App without the inbox, iPhone hotspot: the companion keeps the list and sends each file by direct link.
  try {
    const tetherCfg = await loadLanConfig();
    if (!api && !apiError && isIosHotspotHost(tetherCfg.phoneLanHost) && items.every((i) => i.fileId)) {
      await enqueueDirectLinkItems(items);
      await openLanBrowse(tetherCfg);
      try {
        await chrome.notifications.create({
          type: "basic",
          iconUrl: "icon.png",
          title: `Loop Segments: ${items.length} by direct link`,
          message: items.map((i) => i.displayName).slice(0, 4).join(", "),
          priority: 2,
        });
      } catch {
        // ignore
      }
      await recordCapture({
        url,
        filename,
        folderPath: folder.folderPath,
        at: new Date().toISOString(),
        apiStatus: "direct_link_queue",
        apiError: null,
        queueCount: items.length,
      });
      return;
    }
  } catch {
    // no LAN config: the WebDAV queue below reports it
  }

  if (!api && !apiError) {
    try {
      api = await postLanExportQueue(items, { mode: "prepend", startFirst: true });
      lanCfg = api.cfg || null;
    } catch (err) {
      apiError = String(err && err.message ? err.message : err);
    }
  }

  if (!lanCfg) {
    try {
      lanCfg = await loadLanConfig();
    } catch {
      // ignore
    }
  }
  if (lanCfg && !api?.deferred) await openLanBrowse(lanCfg);

  try {
    if (api?.deferred) {
      // Waiting-for-LAN notification already shown.
    } else {
      await chrome.notifications.create({
        type: "basic",
        iconUrl: "icon.png",
        title: apiError
          ? "Loop Segments: queue failed"
          : `Loop Segments: queued ${items.length}`,
        message: apiError
          ? String(apiError).slice(0, 180)
          : items.map((i) => i.displayName).slice(0, 4).join(", "),
        priority: 2,
      });
    }
  } catch {
    // ignore
  }

  await recordCapture({
    url,
    filename,
    folderPath: folder.folderPath,
    at: new Date().toISOString(),
    apiStatus: api ? api.status : null,
    apiError,
    queueCount: items.length,
  });
}

async function runCapturePipeline({ url, filename, referrer, downloadId }) {
  if (isArchiveDownload(filename, url)) {
    await runArchiveQueuePipeline({ url, filename, referrer, downloadId });
    return;
  }

  if (await hasPostedExactHref(url)) {
    await appendRestLog({
      phase: "capture",
      ok: true,
      downloadId: downloadId ?? null,
      url,
      saveName: filename,
      message: "identical href skipped (already posted this session)",
    });
    return;
  }
  await rememberPostedExactHref(url);

  let folder = {
    folderId: null,
    folderPath: null,
    folderName: null,
    source: null,
    tabUrl: null,
    apiHost: null,
    hasAuth: false,
    cookieNames: [],
    apiError: null,
  };

  try {
    folder = await resolvePcloudFolderContext({
      referrer: referrer || null,
      url,
      cdnUrl: url,
    });
    folder = await ensureUsableFolderPath(folder, filename, url);
  } catch (err) {
    folder.apiError = String(err && err.message ? err.message : err);
  }

  await appendRestLog({
    phase: "folder_resolve",
    ok: Boolean(folder.folderPath || folder.folderName),
    folderId: folder.folderId,
    folderPath: folder.folderPath,
    folderName: folder.folderName,
    folderSource: folder.source,
    tabUrl: folder.tabUrl,
    hasAuth: folder.hasAuth,
    cookieNames: folder.cookieNames,
    apiError: folder.apiError,
    apiHost: folder.apiHost,
    cdnUrl: folder.cdnUrl || url || null,
    cdnApiHost: folder.cdnApiHost || apiHostFromCdnUrl(url) || null,
  });

  await appendRestLog({
    phase: "capture",
    ok: true,
    downloadId: downloadId ?? null,
    url,
    saveName: filename,
    folderId: folder.folderId,
    folderPath: folder.folderPath,
    folderName: folder.folderName,
    folderSource: folder.source,
    message: "pCloud download intercepted; posting to Loop Segments",
  });

  const clipboardLines = [url, filename];
  if (folder.folderPath) clipboardLines.push(folder.folderPath);
  if (folder.folderName && folder.folderName !== folder.folderPath) {
    clipboardLines.push(folder.folderName);
  }
  if (!folder.folderPath && !folder.folderName && folder.folderId) {
    clipboardLines.push(`folder=${folder.folderId}`);
  }
  const clipboardText = clipboardLines.join("\n");

  let api = null;
  let apiError = null;
  let lanCfg = null;

  // A repeat Download signs a new link; sending it again would restart the file.
  const sentMinutesAgo = await directLinkSentMinutesAgo(filename);
  if (sentMinutesAgo !== null) {
    lanCfg = await loadLanConfig().catch(() => null);
    if (sentMinutesAgo < 3 || (lanCfg && (await phoneIsExportingName(lanCfg, filename)))) {
      await appendRestLog({
        phase: "phone_inbox",
        ok: true,
        saveName: filename,
        message: `skipped — ${filename} was sent ${sentMinutesAgo} min ago`,
      });
      return;
    }
  }
  let directApi = null;
  try {
    directApi = await sendViaPhoneInbox([
      {
        displayName: filename,
        folderPath: folder.folderPath,
        url: isPcloudCdnFileUrl(url) ? url : null,
      },
    ]);
    if (directApi) await rememberDirectLinkSent(filename);
  } catch (err) {
    await appendRestLog({
      phase: "phone_inbox",
      ok: false,
      saveName: filename,
      error: String(err && err.message ? err.message : err),
    });
  }
  // App without the inbox: on the iPhone hotspot the signed link beats WebDAV (works through WebDAV outages).
  if (!directApi) directApi = await tryTetheredDirectLinkExport({ url, saveName: filename });
  if (directApi?.skipped) {
    // Same file already sent by direct link: no repost (URL nor WebDAV folder) that would restart it.
    return;
  }
  if (directApi) {
    api = directApi;
    lanCfg = directApi.cfg || null;
  } else {
    try {
      api = await postLanExport({
        saveName: filename,
        folderPath: folder.folderPath,
      });
      lanCfg = api.cfg || null;
    } catch (err) {
      apiError = String(err && err.message ? err.message : err);
      await forgetPostedExactHref(url);
    }
  }

  if (!lanCfg) {
    try {
      lanCfg = await loadLanConfig();
    } catch (err) {
      await appendRestLog({
        phase: "browse",
        ok: false,
        error: `lan_config: ${err && err.message ? err.message : err}`,
      });
    }
  }

  if (lanCfg && !api?.deferred) {
    await openLanBrowse(lanCfg);
  }

  if (api && !api.deferred && api.mode !== "url") {
    await maybeWaitForExportAck(api, {
      saveName: filename,
      folderPath: folder.folderPath,
    });
  }

  try {
    await recordCapture({
      url,
      filename,
      folderId: folder.folderId,
      folderPath: folder.folderPath,
      folderName: folder.folderName,
      at: new Date().toISOString(),
      apiStatus: api ? api.status : null,
      apiError,
      triggerId: api?.payload?.triggerId || null,
    });
    await copyToClipboard(clipboardText);
  } catch (err) {
    await appendRestLog({
      phase: "clipboard",
      ok: false,
      url,
      saveName: filename,
      error: String(err && err.message ? err.message : err),
    });
  }
}

// Last pCloud menu click ("open-original" | "download") seen in a my.pcloud.com page.
const MENU_CLICK_KEY = "pcloudLastMenuClick";
const OPEN_ORIGINAL_WINDOW_MS = 10 * 1000;

async function rememberPcloudMenuClick(action) {
  if (action !== "open-original" && action !== "download") return;
  try {
    await chrome.storage.session.set({ [MENU_CLICK_KEY]: { action, at: Date.now() } });
  } catch {
    // ignore
  }
}

/** A CDN tab opened within 10 s of an Open Original click (and no Download click since). */
async function isOpenOriginalTab() {
  try {
    const data = await chrome.storage.session.get(MENU_CLICK_KEY);
    const last = data[MENU_CLICK_KEY];
    return Boolean(
      last && last.action === "open-original" && Date.now() - last.at < OPEN_ORIGINAL_WINDOW_MS
    );
  } catch {
    return false;
  }
}

async function handleCdnFileNavigation(tabId, url) {
  if (!isPcloudCdnFileUrl(url)) return;
  // Open Original is for watching on the PC: no export (Download clicks still export).
  if (await isOpenOriginalTab()) {
    if (claimCapture(url)) {
      await appendRestLog({
        phase: "cdn_tab",
        ok: true,
        url,
        message: "Open Original tab left open; not exported (use Download to export)",
      });
    }
    return;
  }
  // A Download that pCloud showed in a tab (or inline play): leave the tab open and still queue
  // Loop Segments, unless this exact signed URL was already posted this Chromium session.
  if (await hasPostedExactHref(url)) {
    await appendRestLog({
      phase: "cdn_tab",
      ok: true,
      url,
      message: "CDN tab left open; identical href skipped (already posted this session)",
    });
    return;
  }
  if (!claimCapture(url)) {
    await appendRestLog({
      phase: "cdn_tab",
      ok: true,
      url,
      message: "CDN tab left open (duplicate of in-flight capture)",
    });
    return;
  }

  await appendRestLog({
    phase: "cdn_tab",
    ok: true,
    url,
    message: "CDN file tab left open; posting to Loop Segments",
  });

  await runCapturePipeline({
    url,
    filename: filenameFromUrl(url) || "pcloud-download",
    referrer: null,
    downloadId: null,
  });
}

function trackPcloudDownload(item, filenameHint) {
  const url = isPcloudUrl(item.finalUrl || item.url)
    ? item.finalUrl || item.url
    : item.url;
  const existing = pending.get(item.id);
  const filename = filenameHint || existing?.filename || baseName(item.filename);

  // Cancel the downloads-shelf transfer immediately. Do not close CDN view tabs.
  void cancelDownloadQuiet(item.id);
  void (async () => {
    for (let i = 0; i < 8; i++) {
      await new Promise((r) => setTimeout(r, 250));
      await cancelDownloadQuiet(item.id);
    }
  })();

  if (existing) {
    if (filename) existing.filename = filename;
    if (url) existing.url = url;
    if (item.referrer) existing.referrer = item.referrer;
    return existing;
  }

  const rec = {
    url,
    filename: filename || null,
    referrer: item.referrer || null,
    timer: null,
    done: false,
  };
  rec.timer = setTimeout(() => {
    void finalize(item.id);
  }, FINALIZE_FALLBACK_MS);
  pending.set(item.id, rec);
  return rec;
}

chrome.webRequest.onBeforeRequest.addListener(
  (details) => {
    try {
      const url = details.url || "";
      if (!/getthumbslinks|getziplink|getzip\b|savezip|pubzip/i.test(url)) {
        return;
      }
      const fromUrl = parseFileIdsFromUrl(url);
      const fromBody = parseFileIdsFromRequestBody(details.requestBody);
      const ids = [...new Set([...fromUrl, ...fromBody])];
      if (!ids.length) return;
      void persistSelectedFileIds(ids, {
        source: "webRequest",
        sourceUrl: url.slice(0, 500),
      });
    } catch {
      // ignore
    }
  },
  {
    urls: [
      "https://*.pcloud.com/*getthumbslinks*",
      "https://*.pcloud.com/*getziplink*",
      "https://*.pcloud.com/*getzip*",
      "https://*.pcloud.com/*savezip*",
      "https://*.pcloud.com/*pubzip*",
      "https://pcloud.com/*getthumbslinks*",
      "https://pcloud.com/*getziplink*",
      "https://pcloud.com/*getzip*",
    ],
  },
  ["requestBody"]
);

/** Private-LAN http origin of the LAN page the button was clicked on (never a URL from the page). */
function questOpenUrlFromSender(sender) {
  let u;
  try {
    u = new URL(sender?.tab?.url || sender?.url || "");
  } catch {
    return null;
  }
  if (u.protocol !== "http:") return null;
  const h = u.hostname;
  const isPrivate =
    /^10\.\d{1,3}\.\d{1,3}\.\d{1,3}$/.test(h) ||
    /^192\.168\.\d{1,3}\.\d{1,3}$/.test(h) ||
    /^172\.(1[6-9]|2\d|3[01])\.\d{1,3}\.\d{1,3}$/.test(h);
  if (!isPrivate) return null;
  return `${u.origin}/`;
}

async function questOpenFetch(method, body) {
  const res = await fetch(LOCAL_QUEST_OPEN_URL, {
    method,
    headers: {
      "Content-Type": "application/json",
      "X-LoopSegments-Companion": "1",
    },
    body: body ? JSON.stringify(body) : undefined,
    cache: "no-store",
  });
  const raw = await res.text();
  let payload = null;
  try {
    payload = raw ? JSON.parse(raw) : null;
  } catch {
    payload = null;
  }
  if (!payload) throw new Error(raw || `quest-open HTTP ${res.status}`);
  return payload;
}

/** Ask the companion sink to run adb once, then wait for it to finish.
 *  The Quest control page is not opened in this Chromium (as in 3d_playlist_local): the sink opens
 *  it on the headset (questControlPageOnQuest). */
async function openLanPageOnQuest(sender) {
  const url = questOpenUrlFromSender(sender);
  if (!url) return { ok: false, message: "Not a private-LAN http:// page." };
  try {
    let st = await questOpenFetch("POST", { url });
    const deadline = Date.now() + QUEST_OPEN_TIMEOUT_MS;
    // "queued" ends the wait: the sink keeps the job running until the headset wakes.
    while (st?.state === "running" && Date.now() < deadline) {
      await new Promise((r) => setTimeout(r, QUEST_OPEN_POLL_MS));
      st = await questOpenFetch("GET");
    }
    // Headset asleep / off adb: the companion keeps trying and opens it when the headset wakes.
    if (st?.state === "queued") return st;
    if (st?.state === "running") {
      return { ok: false, message: "Still waiting on adb - see loopsegments-quest-lantab.log in %TEMP%." };
    }
    void appendRestLog({
      type: "quest_open",
      endpoint: "quest-open-lan-tab",
      url,
      ok: !!st?.ok,
      message: st?.message || st?.detail || "",
      silent: true,
    });
    return st;
  } catch (err) {
    return { ok: false, message: openExplorerFetchErrorMessage(err) };
  }
}

chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
  if (message?.type === "quest-open-lan-tab") {
    void (async () => sendResponse(await openLanPageOnQuest(sender)))();
    return true;
  }
  if (message?.type === "pcloud-selected-fileids") {
    const payload = message.payload || {};
    void (async () => {
      await persistSelectedFileIds(payload.fileIds || [], {
        source: "content_message",
        sourceUrl: payload.sourceUrl || payload.href || null,
      });
      sendResponse({ ok: true });
    })();
    return true;
  }
  if (message?.type === "pcloud-menu-click") {
    void rememberPcloudMenuClick(message.action);
    sendResponse({ ok: true });
    return;
  }
  if (message?.type === "pcloud-context-menu-folder") {
    void rememberContextMenuFolderTarget(message.folderId);
    sendResponse({ ok: true });
    return;
  }
  if (message?.type === "open-pcloud-on-p") {
    void (async () => {
      const result = await openCurrentPcloudFolderOnPDrive({
        url: message.url || null,
        folderId: message.folderId || null,
      });
      sendResponse(result);
    })();
    return true;
  }
  if (message?.type === "write-hybrid-media-list") {
    void (async () => {
      const result = await writeHybridMediaListFromSelection();
      sendResponse(result);
    })();
    return true;
  }
  if (message?.type === "page-log") {
    void appendRestLog({ ok: true, ...(message.entry || {}) });
    sendResponse({ ok: true });
    return;
  }
  if (message?.type === "direct-link-queue-resume") {
    void (async () => {
      try {
        sendResponse(await resumeDirectLinkQueue());
      } catch (err) {
        sendResponse({ ok: false, message: String(err) });
      }
    })();
    return true;
  }
  if (message?.type === "direct-link-queue-edit") {
    void (async () => {
      try {
        sendResponse(await editDirectLinkQueue(message));
      } catch (err) {
        sendResponse({ ok: false, error: String(err) });
      }
    })();
    return true;
  }
  if (message?.type === "clear-hybrid-media-list") {
    void (async () => {
      sendResponse(await clearHybridMediaList({ notify: Boolean(message.notify) }));
    })();
    return true;
  }  if (message?.type !== "pcloud-folder-context") return;
  const payload = message.payload || {};
  void (async () => {
    try {
      await chrome.storage.session.set({ pcloudFolderContext: payload });
    } catch {
      // ignore
    }
    try {
      await chrome.storage.local.set({ pcloudFolderContext: payload });
    } catch {
      // ignore
    }
    sendResponse({ ok: true });
  })();
  return true;
});

chrome.downloads.onDeterminingFilename.addListener((item, suggest) => {
  if (!isPcloudDownload(item)) return;

  const name = baseName(item.filename);
  trackPcloudDownload(item, name);
  suggest();
  void finalize(item.id);
});

chrome.downloads.onCreated.addListener((item) => {
  if (!isPcloudDownload(item)) return;
  trackPcloudDownload(item, baseName(item.filename));
});

chrome.downloads.onChanged.addListener((delta) => {
  if (delta.id == null) return;
  if (delta.state?.current === "in_progress" || delta.filename || delta.url) {
    void (async () => {
      try {
        const [item] = await chrome.downloads.search({ id: delta.id });
        if (item && isPcloudDownload(item)) {
          await cancelDownloadQuiet(item.id);
        }
      } catch {
        // ignore
      }
    })();
  }
});

// pCloud often opens the signed CDN URL in a new tab (inline media) instead of
// firing downloads.onCreated — especially on the first click after launch.
// Leave that tab open (view / Open Original). Still queue Loop Segments.
chrome.tabs.onUpdated.addListener((tabId, changeInfo, tab) => {
  const url = changeInfo.url || (changeInfo.status === "loading" ? tab.url : null);
  if (!url || !isPcloudCdnFileUrl(url)) return;
  void handleCdnFileNavigation(tabId, url);
});

chrome.tabs.onCreated.addListener((tab) => {
  if (!tab?.id || !tab.url || !isPcloudCdnFileUrl(tab.url)) return;
  void handleCdnFileNavigation(tab.id, tab.url);
});

// Same capture as onUpdated, earlier in the navigation — still does not close the tab.
if (chrome.webNavigation?.onBeforeNavigate) {
  chrome.webNavigation.onBeforeNavigate.addListener((details) => {
    if (details.frameId !== 0) return;
    if (!details.url || !isPcloudCdnFileUrl(details.url)) return;
    void handleCdnFileNavigation(details.tabId, details.url);
  });
}

chrome.contextMenus.onClicked.addListener((info, tab) => {
  if (info?.menuItemId === "write-hybrid-media-list") {
    void writeHybridMediaListFromSelection();
    return;
  }
  if (info?.menuItemId !== "open-pcloud-on-p") return;
  void openCurrentPcloudFolderOnPDrive({
    url: info.linkUrl || info.pageUrl || tab?.url || null,
    folderId: parseFolderIdFromText(info.linkUrl || "") || null,
  });
});

if (chrome.commands?.onCommand) {
  chrome.commands.onCommand.addListener((command) => {
    void appendRestLog({
      phase: "command",
      ok: true,
      command,
    });
    if (command === "open-pcloud-on-p") {
      void openCurrentPcloudFolderOnPDrive();
      return;
    }
    if (command === "write-hybrid-media-list") {
      void writeHybridMediaListFromSelection();
      return;
    }
    if (command === "clear-hybrid-media-list") {
      void clearHybridMediaList({ notify: true });
    }
  });
}

chrome.notifications.onClicked.addListener((notificationId) => {
  try {
    chrome.notifications.clear(notificationId);
  } catch {
    // ignore
  }
  void focusCompanionConsole();
});

chrome.alarms.onAlarm.addListener((alarm) => {
  if (alarm?.name === LAN_FLUSH_ALARM) {
    void flushPendingLanExports();
  }
  if (alarm?.name === DIRECT_LINK_PUMP_ALARM) {
    void pumpDirectLinkQueue();
  }
  if (alarm?.name === WAN_STARTUP_ALARM) {
    void runStartupWanProbe();
  }
});

chrome.runtime.onInstalled.addListener(() => {
  void ensureExplorerContextMenu();
  void appendRestLog({
    phase: "startup",
    ok: true,
    message: "extension installed/updated",
  });
  void cancelAllInFlightPcloudDownloads("onInstalled");
  void schedulePendingLanFlush();
  void flushPendingLanExports();
  // LAN monitor tab: _run_chromium CLI 2nd URL only (SW/onInstalled used to race → 3 tabs).
});

chrome.runtime.onStartup.addListener(() => {
  void ensureExplorerContextMenu();
  void logServiceWorkerBoot("onStartup");
  void cancelAllInFlightPcloudDownloads("onStartup");
  void schedulePendingLanFlush();
  void flushPendingLanExports();
  void scheduleStartupWanProbe();
});

async function logServiceWorkerBoot(reason) {
  try {
    const cfg = await loadLanConfig();
    await appendRestLog({
      phase: "sw_boot",
      ok: true,
      message: reason,
      host: cfg.phoneLanHost,
      port: cfg.lanPort,
      endpoint: `${lanBaseUrl(cfg)}/export_from_folder.json`,
      lanRelay: LOCAL_LAN_RELAY_URL,
    });
  } catch (err) {
    await appendRestLog({
      phase: "sw_boot",
      ok: false,
      message: reason,
      error: String(err && err.message ? err.message : err),
    });
  }
}

// Runs when the service worker starts (including --load-extension launches).
void ensureExplorerContextMenu();
void logServiceWorkerBoot("service_worker_eval");
void cancelAllInFlightPcloudDownloads("service_worker_eval");
void schedulePendingLanFlush();
void flushPendingLanExports();
void scheduleStartupWanProbe();
// Startup LAN tab: _run_chromium CLI only.