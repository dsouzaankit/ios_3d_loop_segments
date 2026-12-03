// MAIN world: page fetch/XHR see this hook (isolated content scripts do not).
(() => {
  if (window.__loopSegmentsFileIdHook) return;
  window.__loopSegmentsFileIdHook = true;

  function parseFileIdsFromUrl(url) {
    try {
      const u = new URL(url, location.href);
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
    const m = String(url).match(/[?&]fileids?=([^&#]+)/i);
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

  function parseFileIdsFromBody(body) {
    if (body == null) return [];
    let text = "";
    if (typeof body === "string") text = body;
    else if (body instanceof URLSearchParams) text = body.toString();
    else if (typeof FormData !== "undefined" && body instanceof FormData) {
      const parts = [];
      for (const [k, v] of body.entries()) {
        if (typeof v === "string") parts.push(`${k}=${v}`);
      }
      text = parts.join("&");
    } else {
      return [];
    }
    const ids = [];
    const m = text.match(/(?:^|&)fileids?=([^&]+)/i);
    if (m) {
      try {
        ids.push(
          ...decodeURIComponent(m[1].replace(/\+/g, " "))
            .split(",")
            .map((s) => s.trim())
            .filter((s) => /^\d+$/.test(s))
        );
      } catch {
        // ignore
      }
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
    return [...new Set(ids)];
  }

  function publish(ids, url) {
    if (!ids.length) return;
    window.postMessage(
      {
        source: "loop-segments-fileids",
        fileIds: ids.map(String),
        url: String(url || ""),
        at: Date.now(),
      },
      "*"
    );
  }

  // A video opened in the focus screen asks for its stream link: buffered for Ctrl+L.
  // (Not getthumblink: the viewer also preloads the neighbours' posters with it.)
  const OPEN_FILE_RE = /\/(getvideolinks?|getmediatranscodelink|gethlslink)\b/i;

  function maybeCapture(url, body) {
    if (url && OPEN_FILE_RE.test(url)) {
      const id = parseFileIdsFromUrl(url)[0] || parseFileIdsFromBody(body)[0];
      if (id) window.postMessage({ source: "loop-segments-opened-file", fileId: id }, "*");
      return;
    }
    if (!url || !/getthumbslinks|getziplink|getzip\b|savezip|pubzip/i.test(url)) {
      return;
    }
    const fromUrl = parseFileIdsFromUrl(url);
    const fromBody = parseFileIdsFromBody(body);
    publish([...new Set([...fromUrl, ...fromBody])], url);
  }

  try {
    const origFetch = window.fetch;
    if (typeof origFetch === "function") {
      window.fetch = function (input, init) {
        try {
          const url = typeof input === "string" ? input : input && input.url;
          const body = init && init.body != null ? init.body : null;
          maybeCapture(url, body);
        } catch {
          // ignore
        }
        return origFetch.apply(this, arguments);
      };
    }
  } catch {
    // ignore
  }

  try {
    const XO = XMLHttpRequest.prototype.open;
    const XS = XMLHttpRequest.prototype.send;
    XMLHttpRequest.prototype.open = function (method, url) {
      this.__lsUrl = url;
      return XO.apply(this, arguments);
    };
    XMLHttpRequest.prototype.send = function (body) {
      try {
        maybeCapture(this.__lsUrl, body);
      } catch {
        // ignore
      }
      return XS.apply(this, arguments);
    };
  } catch {
    // ignore
  }

  // my.pcloud.com preventDefault()s contextmenu and often opens its overlay on
  // pointer/mouse button 2 before contextmenu fires. Shift+right-click (capture,
  // MAIN world) stops those handlers so Chrome's native menu can show.
  // Do not preventDefault on contextmenu — that is what would hide the native menu.
  try {
    const isShiftRightClick = (event) => {
      const right =
        event.type === "contextmenu" ||
        event.button === 2 ||
        event.which === 3;
      if (!right) return false;
      if (event.shiftKey) return true;
      try {
        return Boolean(event.getModifierState && event.getModifierState("Shift"));
      } catch {
        return false;
      }
    };
    const bypassPcloudContextMenu = (event) => {
      if (!isShiftRightClick(event)) return;
      event.stopImmediatePropagation();
    };
    const types = [
      "contextmenu",
      "pointerdown",
      "pointerup",
      "mousedown",
      "mouseup",
      "auxclick",
    ];
    for (const type of types) {
      window.addEventListener(type, bypassPcloudContextMenu, true);
      document.addEventListener(type, bypassPcloudContextMenu, true);
    }
  } catch {
    // ignore
  }

  // Ctrl+L = write hybrid media_files.txt, Ctrl+Shift+L = clear it. my.pcloud.com
  // binds Ctrl+L to its own Share Link, so take both chords here: MAIN world,
  // document_start, window capture runs before any listener pCloud's scripts add
  // later. keyup/keypress are eaten too in case pCloud reacts on those. The isolated
  // tracker forwards the message to the service worker (MAIN world has no chrome.runtime).
  try {
    const isHybridChord = (event) => {
      if (!event.ctrlKey || event.altKey || event.metaKey) return false;
      return event.code === "KeyL" || String(event.key || "").toLowerCase() === "l";
    };
    const takeHybridChord = (event) => {
      if (!isHybridChord(event)) return;
      event.preventDefault();
      event.stopImmediatePropagation();
      if (event.type === "keydown" && !event.repeat) {
        window.postMessage(
          { source: "loop-segments-hybrid-hotkey", action: event.shiftKey ? "clear" : "write" },
          "*"
        );
      }
    };
    for (const type of ["keydown", "keypress", "keyup"]) {
      window.addEventListener(type, takeHybridChord, true);
    }
  } catch {
    // ignore
  }

  // filter=all -> filter=2 (Video). my.pcloud.com is a React Router hash app
  // (#/filemanager?q=name%3Axyz&folderid=0&filter=all); its search box sends
  // filter=all when no type is picked. Rewriting history.pushState alone would
  // change only the URL: the router keeps the location it was handed. So:
  //  1. wrap window.globalNavigate (pCloud reassigns it every render) and fix
  //     the `to` before the router sees it — results and URL both say Video;
  //  2. fix the hash at document_start for a loaded / reloaded URL;
  //  3. fix it on popstate (typed / pasted URL, back/forward) in window capture,
  //     before the router's own listener reads window.location.
  //  Off switch: popup checkbox -> chrome.storage -> pcloud_folder_tracker.js, which
  //  mirrors it into this origin's localStorage (read here synchronously at
  //  document_start) and posts live changes. Default on.
  try {
    const FILTER_FLAG_KEY = "loopSegmentsFilterVideo";
    let filterRewriteOn = true;
    try {
      filterRewriteOn = localStorage.getItem(FILTER_FLAG_KEY) !== "0";
    } catch {
      // ignore
    }
    window.addEventListener("message", (event) => {
      if (event.source !== window) return;
      if (event.data?.source !== "loop-segments-filter-video") return;
      filterRewriteOn = event.data.enabled !== false;
    });
    const FILTER_ALL_RE = /([?&])filter=all(?=&|$)/i;
    const fixFilter = (s) =>
      filterRewriteOn && typeof s === "string" && FILTER_ALL_RE.test(s)
        ? s.replace(FILTER_ALL_RE, "$1filter=2")
        : s;
    const fixHashInPlace = () => {
      const h = location.hash;
      const fixed = fixFilter(h);
      if (fixed !== h) {
        history.replaceState(history.state, "", location.pathname + location.search + fixed);
      }
    };
    fixHashInPlace();
    window.addEventListener("popstate", fixHashInPlace, true);
    window.addEventListener("hashchange", fixHashInPlace, true);

    const wrapNavigate = (nav) => {
      if (typeof nav !== "function" || nav.__lsFilterWrapped) return nav;
      const wrapped = function (to, opts) {
        try {
          if (typeof to === "string") {
            to = fixFilter(to);
          } else if (to && typeof to === "object" && typeof to.search === "string") {
            // pCloud passes URLSearchParams.toString() (no leading "?").
            const raw = to.search;
            const q = raw.startsWith("?") ? raw : "?" + raw;
            const fixed = fixFilter(q);
            if (fixed !== q) to = { ...to, search: raw.startsWith("?") ? fixed : fixed.slice(1) };
          }
        } catch {
          // ignore — never break pCloud navigation
        }
        return nav.apply(this, [to, opts, ...Array.prototype.slice.call(arguments, 2)]);
      };
      wrapped.__lsFilterWrapped = true;
      return wrapped;
    };
    let navigateFn = wrapNavigate(window.globalNavigate);
    Object.defineProperty(window, "globalNavigate", {
      configurable: true,
      enumerable: true,
      get() {
        return navigateFn;
      },
      set(v) {
        navigateFn = wrapNavigate(v);
      },
    });
  } catch {
    // ignore
  }
})();
