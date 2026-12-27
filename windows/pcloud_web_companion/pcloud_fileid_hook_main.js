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

  // Unsorted by default. pCloud's sort menu has no "off": it reads the saved
  // sort (localStorage sortOptions.browse, folders and search alike) and skips
  // sorting when sortBy is not one of its columns. Set that on each load, before
  // the page's scripts run, on each search request, and whenever the page moves to
  // another folder or search: pCloud reads the saved sort again for each of them.
  // (Not on listfolder requests: a folder seen before comes from pCloud's cache.)
  // A sort picked from the menu lasts until then.
  const SEARCH_RE = /\/search(?:[?#]|$)/i;

  function removeSorting() {
    try {
      if (window !== window.top || !/^(my|e)\.pcloud\.com$/.test(location.hostname)) return;
      let saved = null;
      try {
        saved = JSON.parse(localStorage.getItem("sortOptions"));
      } catch {
        // ignore - unreadable value, replaced below
      }
      const options = saved && typeof saved === "object" ? saved : {};
      options.browse = { sortBy: "none", sortDirection: "sortAsc", folderFirst: false, sortType: "text" };
      localStorage.setItem("sortOptions", JSON.stringify(options));
    } catch {
      // ignore
    }
  }
  removeSorting();

  /** The folder or search a my.pcloud.com URL shows; other parameters do not count. */
  function placeOf(url) {
    const hash = new URL(url, location.href).hash;
    const cut = hash.indexOf("?");
    const params = new URLSearchParams(cut < 0 ? "" : hash.slice(cut + 1));
    const path = cut < 0 ? hash : hash.slice(0, cut);
    return JSON.stringify([path, ...["folder", "q", "folderid", "filter"].map((k) => params.get(k))]);
  }
  try {
    let place = placeOf(location.href);
    const onMove = (url) => {
      try {
        const next = placeOf(url);
        if (next === place) return;
        place = next;
        removeSorting();
      } catch {
        // ignore - never break pCloud navigation
      }
    };
    for (const name of ["pushState", "replaceState"]) {
      const original = history[name];
      history[name] = function (state, title, url) {
        if (url != null) onMove(url);
        return original.apply(this, arguments);
      };
    }
    // Back / forward / typed URL: window capture runs before pCloud's router listener.
    window.addEventListener("popstate", () => onMove(location.href), true);
  } catch {
    // ignore
  }

  // pCloud returns search hits by parent folder id (oldest folder first), so a .log
  // can land between clips; a folder's own list mixes types too. Group both:
  // folders, videos, images, the rest; pCloud's order stays within each group.
  // The page shows this order while unsorted.
  const LISTING_RE = /\/(?:search|listfolder)(?:[?#]|$)/i;
  const TYPE_GROUP = { 2: 1, 1: 2 }; // pCloud category: 2 = video, 1 = image
  const typeGroup = (item) => (item.isfolder ? 0 : TYPE_GROUP[item.category] || 3);

  function groupListing(text) {
    try {
      const data = JSON.parse(text);
      const items = data.items || data.metadata?.contents; // search, listfolder
      if (!Array.isArray(items)) return text;
      items.sort((a, b) => typeGroup(a) - typeGroup(b)); // stable
      return JSON.stringify(data);
    } catch {
      return text;
    }
  }

  /** Make this search or folder request hand the page its items grouped. */
  function groupListingResponse(xhr) {
    const native = Object.getOwnPropertyDescriptor(XMLHttpRequest.prototype, "responseText").get;
    let from = null;
    let grouped = null;
    const read = () => {
      const text = native.call(xhr); // throws, as the original does, for a non-text responseType
      if (xhr.readyState !== 4 || !text) return text;
      if (text !== from) {
        from = text;
        grouped = groupListing(text);
      }
      return grouped;
    };
    const nativeResponse = Object.getOwnPropertyDescriptor(XMLHttpRequest.prototype, "response").get;
    const isText = () => xhr.responseType === "" || xhr.responseType === "text";
    Object.defineProperty(xhr, "responseText", { configurable: true, get: read });
    Object.defineProperty(xhr, "response", {
      configurable: true,
      get: () => (isText() ? read() : nativeResponse.call(xhr)),
    });
  }

  function maybeCapture(url, body) {
    if (url && SEARCH_RE.test(url)) {
      removeSorting();
      return;
    }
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
        if (LISTING_RE.test(this.__lsUrl)) {
          groupListingResponse(this);
        } else {
          // A reused request object goes back to the native getters.
          delete this.responseText;
          delete this.response;
        }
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
})();
