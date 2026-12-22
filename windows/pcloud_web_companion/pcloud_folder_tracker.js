(() => {
  const STATE_KEY = "pcloudFolderContext";

  function parseFolderId(text) {
    if (!text) return null;
    const m =
      String(text).match(/[?&#]folder=(\d+)/i) ||
      String(text).match(/folder=(\d+)/i);
    return m ? m[1] : null;
  }

  function readBreadcrumb() {
    const selectors = [
      "[class*='breadcrumb' i]",
      "[class*='Breadcrumb']",
      "nav[aria-label*='breadcrumb' i]",
      "[data-testid*='breadcrumb' i]",
      "[class*='path' i]",
    ];
    for (const sel of selectors) {
      const roots = document.querySelectorAll(sel);
      for (const root of roots) {
        const parts = [...root.querySelectorAll("a, span, button, li")]
          .map((el) => (el.textContent || "").replace(/\s+/g, " ").trim())
          .filter(
            (t) =>
              t &&
              t !== "/" &&
              t.length < 180 &&
              !/^home$/i.test(t) &&
              !/^pcloud$/i.test(t)
          );
        // de-dupe adjacent repeats
        const uniq = [];
        for (const p of parts) {
          if (uniq[uniq.length - 1] !== p) uniq.push(p);
        }
        if (uniq.length >= 1) {
          return {
            path: "/" + uniq.join("/"),
            name: uniq[uniq.length - 1],
          };
        }
      }
    }
    return { path: null, name: null };
  }

  function readAuthHint() {
    let auth = null;
    let apiHost = null;
    const consider = (key, value) => {
      if (!value || typeof value !== "string") return;
      if (/\b((?:api|eapi|apinyc\d*|apieu|api[a-z0-9]+)\.pcloud\.com)\b/i.test(value)) {
        const m = value.match(/\b((?:api|eapi|apinyc\d*|apieu|api[a-z0-9]+)\.pcloud\.com)\b/i);
        if (m) apiHost = apiHost || m[1].toLowerCase();
      }
      if (/eapi|locationid['\"]?\s*[:=]\s*2/i.test(value)) {
        apiHost = apiHost || "eapi.pcloud.com";
      }
      if (/^(auth|pcauth|access_token|token|authtoken)$/i.test(key) && value.length >= 16) {
        auth = value.replace(/^"|"$/g, "");
        return;
      }
      try {
        const j = JSON.parse(value);
        if (!j || typeof j !== "object") return;
        const candidate =
          j.auth || j.pcauth || j.token || j.access_token || j.authToken;
        if (typeof candidate === "string" && candidate.length >= 16) {
          auth = candidate;
        }
        if (j.locationid === 2 || j.locationId === 2) apiHost = "eapi.pcloud.com";
      } catch {
        // ignore
      }
    };

    try {
      for (const store of [localStorage, sessionStorage]) {
        for (let i = 0; i < store.length; i++) {
          const key = store.key(i);
          consider(key, store.getItem(key));
        }
      }
    } catch {
      // storage blocked
    }

    try {
      for (const entry of performance.getEntriesByType("resource")) {
        const m = String(entry.name || "").match(
          /\b((?:api|eapi|apinyc\d*|apieu|api[a-z0-9]+)\.pcloud\.com)\b/i
        );
        if (m) {
          apiHost = m[1].toLowerCase();
          break;
        }
      }
    } catch {
      // ignore
    }

    try {
      const cookieAuth = document.cookie.match(
        /(?:^|;\s*)(?:pcauth|auth|token)=([^;]+)/i
      );
      if (cookieAuth) auth = decodeURIComponent(cookieAuth[1]);
    } catch {
      // ignore
    }

    return { auth, apiHost };
  }

  function publish() {
    const href = location.href;
    const folderId = parseFolderId(href);
    const isSearch =
      /[?&#]q=/i.test(href) ||
      (/filter=/i.test(href) && /folderid=0/i.test(href));
    // Search-result chrome text ("foo" in "/All Files/") is not a real path.
    const crumb = isSearch ? { path: null, name: null } : readBreadcrumb();
    const authHint = readAuthHint();
    const payload = {
      folderId: isSearch ? null : folderId,
      folderPath: crumb.path,
      folderName: crumb.name,
      href,
      isSearch,
      auth: authHint.auth,
      apiHost: authHint.apiHost,
      at: Date.now(),
    };
    try {
      chrome.runtime.sendMessage({ type: "pcloud-folder-context", payload });
    } catch {
      // extension context invalidated
    }
    try {
      chrome.storage.session.set({ [STATE_KEY]: payload });
    } catch {
      // session storage may be unavailable
    }
  }

  // ── Ctrl+L buffer ────────────────────────────────────────────────────────────
  // Every file selected in the grid or opened in the focus screen since the last
  // Ctrl+L, in the order seen. Ctrl+L writes it all, then it is emptied and
  // pCloud's selection cleared. Kept in sessionStorage so a page refresh keeps it.
  //   "select": a selected tile; unselecting it (while on screen) takes it out again.
  //   "viewer": a video opened in the focus screen (its stream link was requested).
  const BUFFER_KEY = "loopSegmentsHybridBuffer";
  const buffer = new Map(); // fileId -> "select" | "viewer"
  const written = new Set(); // written, still shown selected: ignore until unselected
  try {
    for (const [id, how] of JSON.parse(sessionStorage.getItem(BUFFER_KEY) || "[]")) {
      buffer.set(id, how);
    }
  } catch {
    // start empty
  }
  const saveBuffer = () => {
    try {
      sessionStorage.setItem(BUFFER_KEY, JSON.stringify([...buffer]));
    } catch {
      // ignore
    }
  };

  // One file's whole item: climb from a data-id element while the parent still holds only
  // that file. pCloud puts the "selected" class and the "checkBox checked" box on wrappers
  // and siblings of the data-id elements, so the check must cover the whole item.
  function itemRoot(el, dataId) {
    for (let i = 0; i < 8 && el.parentElement && el.parentElement !== document.body; i++) {
      const others = el.parentElement.querySelectorAll("[data-id]"); // files and folders
      if ([...others].some((o) => o.getAttribute("data-id") !== dataId)) break;
      el = el.parentElement;
    }
    return el;
  }
  // Class names are partly generated (e.g. "…-selected"): match the word inside a name.
  const MARK_RE = /(^|[\s_-])(selected|isSelected|checked)([\s_-]|$)/i;
  const isMarked = (el) =>
    MARK_RE.test(String(el.className?.baseVal ?? el.className ?? "")) ||
    el.getAttribute("aria-selected") === "true" ||
    el.getAttribute("aria-checked") === "true" ||
    el.matches?.("input[type='checkbox']:checked");
  const isItemSelected = (root) =>
    isMarked(root) ||
    [...root.querySelectorAll("[class], [aria-selected], [aria-checked], input[type='checkbox']")].some(
      isMarked
    );

  /** Bring the buffer in line with the items on screen; returns how many files are shown. */
  function scanSelection() {
    const firstTile = new Map(); // data-id -> first element carrying it
    for (const el of document.querySelectorAll('[data-id^="f"]')) {
      const dataId = el.getAttribute("data-id") || "";
      if (/^f\d+$/.test(dataId) && !firstTile.has(dataId)) firstTile.set(dataId, el);
    }
    for (const [dataId, tile] of firstTile) {
      const id = dataId.slice(1);
      if (isItemSelected(itemRoot(tile, dataId))) {
        if (!written.has(id) && !buffer.has(id)) buffer.set(id, "select");
      } else {
        written.delete(id);
        if (buffer.get(id) === "select") buffer.delete(id);
      }
    }
    saveBuffer();
    return firstTile.size;
  }

  // pCloud slides in a side panel (ItemsInfo: Share Link, details) when files are
  // selected. Hide it: climb from its ItemsInfo content while the next parent holds no
  // file/folder tiles, so the top of the climb is the panel itself, never the layout
  // around the grid.
  function hideSelectionTray() {
    const inner = document.querySelector('[class*="ItemsInfo__"]');
    if (!inner) return;
    let el = inner;
    while (
      el.parentElement &&
      el.parentElement !== document.body &&
      !el.parentElement.querySelector("[data-id]")
    ) {
      el = el.parentElement;
    }
    // Hide only when the climb stopped at the grid's container (the panel sits beside the
    // tiles). If it ran up to <body> (page still loading, no tiles yet) it would be the
    // whole app: 1.7.54 hid that and my.pcloud.com stayed blank.
    if (!el.parentElement?.querySelector("[data-id]")) return;
    if (el.dataset.loopSegmentsHidden) return;
    const width = Math.round(el.getBoundingClientRect().width);
    el.dataset.loopSegmentsHidden = "1";
    el.style.setProperty("display", "none", "important");
    try {
      chrome.runtime.sendMessage(
        {
          type: "page-log",
          entry: { phase: "selection_tray_hidden", className: String(el.className).slice(0, 160), width },
        },
        () => void chrome.runtime.lastError
      );
    } catch {
      // ignore
    }
  }

  let scanTimer = 0;
  new MutationObserver(() => {
    hideSelectionTray();
    clearTimeout(scanTimer);
    scanTimer = setTimeout(scanSelection, 150);
  }).observe(document.documentElement, {
    subtree: true,
    childList: true,
    attributes: true,
    attributeFilter: ["class", "aria-selected", "aria-checked", "checked"],
  });

  /** pCloud's viewer is open: a visible <video>, or before playback its poster, an image
   * at least half the window wide (grid thumbnails are far smaller). */
  const isFocusScreen = () =>
    [...document.querySelectorAll("video")].some((v) => v.offsetWidth > 0 && v.offsetHeight > 0) ||
    [...document.querySelectorAll("img")].some((i) => i.offsetWidth >= window.innerWidth / 2);

  /** After a successful write: drop those files and clear pCloud's selection. */
  function takeWritten(ids) {
    for (const id of ids) {
      buffer.delete(id);
      written.add(id);
    }
    saveBuffer();
    pressEscape();
  }

  /** pCloud clears its selection on Escape. */
  function pressEscape() {
    for (const type of ["keydown", "keyup"]) {
      document.dispatchEvent(
        new KeyboardEvent(type, { key: "Escape", code: "Escape", keyCode: 27, bubbles: true })
      );
    }
  }

  const selectedOnScreen = () =>
    [...document.querySelectorAll('[data-id]')].filter((el) => {
      const dataId = el.getAttribute("data-id") || "";
      return /^[fd]\d+$/.test(dataId) && isItemSelected(itemRoot(el, dataId));
    }).length;

  /**
   * After a Download was captured: untick everything. An open menu can take the first Escape, so look again and
   * repeat. Not on the focus screen, where Escape would close the video.
   */
  async function clearSelectionAfterDownload(ids) {
    if (isFocusScreen()) return { cleared: false, reason: "focus screen" };
    const buffered = () => ids.filter((id) => buffer.get(id) === "select");
    if (!selectedOnScreen() && !buffered().length) return { cleared: true, tries: 0 };
    for (let tries = 1; tries <= 3; tries++) {
      pressEscape();
      await new Promise((r) => setTimeout(r, 300));
      if (selectedOnScreen()) continue;
      // Unticked files leave the Ctrl+L buffer; the scan only sees the ones on screen.
      for (const id of buffered()) buffer.delete(id);
      scanSelection();
      return { cleared: true, tries };
    }
    return { cleared: false, reason: "still selected after 3 tries" };
  }

  function rememberFileIds(ids, sourceUrl) {
    if (!ids || !ids.length) return;
    const payload = {
      fileIds: ids.map(String),
      at: Date.now(),
      href: location.href,
      sourceUrl: sourceUrl || null,
    };
    try {
      chrome.runtime.sendMessage({ type: "pcloud-selected-fileids", payload });
    } catch {
      // ignore
    }
    try {
      chrome.storage.session.set({ pcloudSelectedFileIds: payload });
    } catch {
      // ignore
    }
  }

  // MAIN-world hook (pcloud_fileid_hook_main.js) posts fileids here — isolated
  // fetch hooks never see my.pcloud.com's own fetch/XHR.
  window.addEventListener("message", (event) => {
    if (event.source !== window) return;
    const data = event.data;
    if (data?.source === "loop-segments-opened-file" && /^\d+$/.test(String(data.fileId))) {
      const id = String(data.fileId);
      if (!buffer.has(id)) buffer.set(id, "viewer");
      saveBuffer();
      return;
    }
    if (!data || data.source !== "loop-segments-fileids") return;
    if (!Array.isArray(data.fileIds) || !data.fileIds.length) return;
    rememberFileIds(data.fileIds, data.url || null);
  });

  publish();
  window.addEventListener("hashchange", publish);
  window.addEventListener("popstate", publish);
  setInterval(publish, 1500);

  document.addEventListener(
    "contextmenu",
    (event) => {
      let el = event.target;
      for (let i = 0; i < 14 && el; i++) {
        const href =
          (el.getAttribute && (el.getAttribute("href") || el.getAttribute("data-href"))) ||
          "";
        const dataId =
          (el.getAttribute &&
            (el.getAttribute("data-folderid") ||
              el.getAttribute("data-folder-id") ||
              el.getAttribute("data-id"))) ||
          "";
        const fromHref = parseFolderId(href);
        const fromData = /^\d{3,}$/.test(String(dataId)) ? String(dataId) : null;
        if (fromHref || fromData) {
          try {
            chrome.runtime.sendMessage({
              type: "pcloud-context-menu-folder",
              folderId: fromHref || fromData,
            });
          } catch {
            // ignore
          }
          return;
        }
        el = el.parentElement;
      }
    },
    true
  );

  // Open Original (⋮ menu in the focused view) opens the same kind of signed CDN tab as a Download
  // that pCloud shows in a tab. Tell the worker which menu item was clicked, so it exports only
  // the Download and leaves an Open Original tab for viewing on the PC.
  document.addEventListener(
    "click",
    (event) => {
      let el = event.target;
      for (let i = 0; i < 6 && el; i++) {
        const text = String((el.innerText || el.textContent || "")).trim();
        if (text && text.length <= 40) {
          let action = null;
          if (/^open original$/i.test(text)) action = "open-original";
          else if (/^download$/i.test(text)) action = "download";
          if (action) {
            try {
              chrome.runtime.sendMessage({ type: "pcloud-menu-click", action });
            } catch {
              // ignore
            }
            return;
          }
        }
        el = el.parentElement;
      }
    },
    true
  );

  const origPush = history.pushState;
  const origReplace = history.replaceState;
  history.pushState = function () {
    const ret = origPush.apply(this, arguments);
    setTimeout(publish, 0);
    return ret;
  };
  history.replaceState = function () {
    const ret = origReplace.apply(this, arguments);
    setTimeout(publish, 0);
    return ret;
  };

  chrome.runtime.onMessage.addListener((message, _sender, sendResponse) => {
    if (message?.type === "collect-selected-video-fileids") {
      const fileTiles = scanSelection();
      // Ctrl+L on the focus screen: drop the most recently opened video, write the rest.
      let droppedFileId = null;
      if (isFocusScreen()) {
        droppedFileId = [...buffer].reverse().find(([, how]) => how === "viewer")?.[0] ?? null;
        if (droppedFileId) {
          buffer.delete(droppedFileId);
          saveBuffer();
        }
      }
      sendResponse({
        ok: true,
        fileIds: [...buffer.keys()],
        fileTiles,
        buffer: [...buffer],
        droppedFileId,
      });
      return;
    }
    if (message?.type === "clear-selection-after-download") {
      clearSelectionAfterDownload((message.fileIds || []).map(String)).then(sendResponse, (err) =>
        sendResponse({ cleared: false, reason: String(err) })
      );
      return true;
    }
    if (message?.type === "hybrid-buffer-written") {
      takeWritten((message.fileIds || []).map(String));
      sendResponse({ ok: true, left: buffer.size });
      return;
    }
  });

  // filter=all -> filter=2 switch (popup checkbox). The MAIN-world hook cannot read
  // chrome.storage, so mirror it into this origin's localStorage (read at
  // document_start on the next load) and post it for the page already open.
  const syncFilterVideo = (enabled) => {
    const on = enabled !== false;
    try {
      localStorage.setItem("loopSegmentsFilterVideo", on ? "1" : "0");
    } catch {
      // ignore
    }
    window.postMessage({ source: "loop-segments-filter-video", enabled: on }, "*");
  };
  try {
    void chrome.storage.local
      .get({ pcloudFilterVideo: true })
      .then(({ pcloudFilterVideo }) => syncFilterVideo(pcloudFilterVideo));
    chrome.storage.onChanged.addListener((changes, area) => {
      if (area === "local" && changes.pcloudFilterVideo) {
        syncFilterVideo(changes.pcloudFilterVideo.newValue);
      }
    });
  } catch {
    // ignore
  }

  // Ctrl+L — caught in pcloud_fileid_hook_main.js (MAIN world, before pCloud's
  // own Share Link handler) and posted here; used when chrome.commands did not
  // consume the chord first.
  let hybridHotkeyBusy = false;
  window.addEventListener(
    "message",
    (event) => {
      if (event.source !== window) return;
      if (event.data?.source !== "loop-segments-hybrid-hotkey") return;
      if (hybridHotkeyBusy) return;
      hybridHotkeyBusy = true;
      window.setTimeout(() => {
        hybridHotkeyBusy = false;
      }, 1500);
      const message =
        event.data.action === "clear"
          ? { type: "clear-hybrid-media-list", notify: true }
          : { type: "write-hybrid-media-list" };
      try {
        chrome.runtime.sendMessage(message, () => {
          void chrome.runtime.lastError;
        });
      } catch {
        // ignore
      }
    },
    true
  );
})();
