// Background noise: left out of the popup unless it failed (rest.log has everything).
const ROUTINE = new Set([
  "sw_boot",
  "selected_fileids",
  "selection_tray_hidden",
  "hybrid_buffer",
  "lan_login_check",
  "lan_login_retry",
]);
const entryName = (entry) => String(entry.phase || entry.type || "log");

/** "8:40 PM · phone inbox · 4 files · the phone took the request" */
function entryLine(entry) {
  const at = new Date(entry.at);
  const time = Number.isNaN(at.getTime())
    ? ""
    : at.toLocaleTimeString([], { hour: "numeric", minute: "2-digit" });
  const count = entry.itemCount;
  const subject = entry.saveName || (count != null ? `${count} item(s)` : "");
  const text = entry.error || entry.apiError || entry.message || entry.reason || entry.folderPath || "";
  const line = [time, entryName(entry).replaceAll("_", " "), subject, text].filter(Boolean).join(" · ");
  return line.length > 180 ? `${line.slice(0, 179)}…` : line;
}

/** One short line; a click opens the full JSON. */
function entryRow(entry) {
  const row = document.createElement("details");
  row.className = "entry " + (entry.ok === false ? "err" : "ok");
  const summary = document.createElement("summary");
  summary.textContent = entryLine(entry);
  const json = document.createElement("pre");
  json.textContent = JSON.stringify(entry, null, 2);
  row.append(summary, json);
  return row;
}

function render(logs) {
  const shown = logs.filter((entry) => entry.ok === false || !ROUTINE.has(entryName(entry)));
  const hidden = logs.length - shown.length;
  const failed = shown.filter((entry) => entry.ok === false).length;
  const heading = document.getElementById("logHeading"); // the log stays folded until clicked
  heading.textContent =
    `Debug log · ${shown.length} entries` +
    (failed ? `, ${failed} failed` : "") +
    (hidden ? ` (${hidden} routine hidden)` : "");
  heading.className = failed ? "err" : "";
  document.getElementById("meta").textContent = "Full log: windows\\pcloud_web_companion\\rest.log";
  document.getElementById("list").replaceChildren(...shown.map(entryRow));
}

async function load() {
  const { restLogs = [] } = await chrome.storage.local.get("restLogs");
  render(restLogs);
}

document.getElementById("refresh").addEventListener("click", () => {
  void load();
});
document.getElementById("clear").addEventListener("click", async () => {
  await chrome.storage.local.set({ restLogs: [] });
  render([]);
});

// pcloud_fileid_hook_main.js clears the saved sort on every page load, so a reload is enough.
document.getElementById("unsort").addEventListener("click", async () => {
  const meta = document.getElementById("meta");
  try {
    const tabs = await chrome.tabs.query({ url: ["https://my.pcloud.com/*", "https://e.pcloud.com/*"] });
    const [current] = await chrome.tabs.query({ active: true, currentWindow: true });
    const tab =
      tabs.find((t) => t.id === current?.id) ||
      tabs.sort((a, b) => (b.lastAccessed || 0) - (a.lastAccessed || 0))[0];
    if (!tab) {
      meta.textContent = "Remove sorting: no pCloud tab is open";
      return;
    }
    await chrome.tabs.reload(tab.id);
    meta.textContent = "Sorting removed; pCloud tab reloaded";
  } catch (err) {
    meta.textContent = `Remove sorting: ${err && err.message ? err.message : err}`;
  }
});

let openPBusy = false;
document.getElementById("openP").addEventListener("click", async () => {
  if (openPBusy) return;
  openPBusy = true;
  const btn = document.getElementById("openP");
  const meta = document.getElementById("meta");
  btn.disabled = true;
  meta.textContent = "Opening pCloud Drive folder…";
  try {
    const result = await chrome.runtime.sendMessage({ type: "open-pcloud-on-p" });
    meta.textContent = result?.ok
      ? `Opened ${result.path || "pCloud Drive"}`
      : `pCloud Drive: ${result?.error || "failed"}`;
  } catch (err) {
    meta.textContent = `pCloud Drive: ${err && err.message ? err.message : err}`;
  } finally {
    openPBusy = false;
    btn.disabled = false;
  }
});

let writeHybridBusy = false;
document.getElementById("writeHybrid").addEventListener("click", async () => {
  if (writeHybridBusy) return;
  writeHybridBusy = true;
  const btn = document.getElementById("writeHybrid");
  const meta = document.getElementById("meta");
  btn.disabled = true;
  meta.textContent = "Writing web_compann_plst media_files.txt…";
  try {
    const result = await chrome.runtime.sendMessage({
      type: "write-hybrid-media-list",
    });
    if (result?.ok) {
      let msg =
        result.mode === "overwrite"
          ? `Overwrote list with ${result.written} path(s) (max ${result.maxPaths} reached)`
          : result.mode === "append"
            ? `Appended ${result.written} path(s); list has ${result.total}/${result.maxPaths}`
            : `Wrote ${result.written} path(s)`;
      if (result.missingOnDisk) msg += ` (${result.missingOnDisk} missing on Drive)`;
      if (result.skippedNonVideo) msg += `; skipped ${result.skippedNonVideo} non-batch`;
      if (result.mediaListFile) msg += ` → ${result.mediaListFile}`;
      if (result.explorerOpened) msg += " (Explorer)";
      meta.textContent = msg;
    } else {
      meta.textContent = `Hybrid list: ${result?.error || "failed"}`;
    }
  } catch (err) {
    meta.textContent = `Hybrid list: ${err && err.message ? err.message : err}`;
  } finally {
    writeHybridBusy = false;
    btn.disabled = false;
  }
});

let clearHybridBusy = false;
document.getElementById("clearHybrid").addEventListener("click", async () => {
  if (clearHybridBusy) return;
  clearHybridBusy = true;
  const btn = document.getElementById("clearHybrid");
  const meta = document.getElementById("meta");
  btn.disabled = true;
  meta.textContent = "Clearing web_compann_plst media_files.txt…";
  try {
    const result = await chrome.runtime.sendMessage({ type: "clear-hybrid-media-list" });
    meta.textContent = result?.ok
      ? result.existed
        ? `Cleared ${result.cleared} path(s) → ${result.mediaListFile}`
        : `No list to clear (${result.mediaListFile} not found)`
      : `Clear list: ${result?.error || "failed"}`;
  } catch (err) {
    meta.textContent = `Clear list: ${err && err.message ? err.message : err}`;
  } finally {
    clearHybridBusy = false;
    btn.disabled = false;
  }
});

// Requests still in the pCloud inbox (phone_inbox): read on click only, resent by background.js.
let inboxBusy = false;

function inboxRow(request) {
  const row = document.createElement("div");
  row.className = "row";
  const files = document.createElement("div");
  files.className = "files";
  const line = (text, className) => {
    const div = document.createElement("div");
    div.textContent = text;
    if (className) div.className = className;
    files.appendChild(div);
  };
  if (request.error) {
    line(request.file);
    line(`could not be read: ${request.error}`, "err");
  } else {
    for (const item of request.items) {
      line(item.displayName);
      const link = !item.hasLink
        ? "no direct link"
        : item.urlExpiresAt && item.urlExpiresAt * 1000 < Date.now()
          ? "direct link expired"
          : "has direct link";
      line(`${item.folderPath || "folder unknown"} · ${link}`, "sub");
    }
    line(`requested ${new Date(request.createdAt * 1000).toLocaleString()}`, "sub");
  }
  if (request.posted) line("already sent directly, but this file could not be deleted; Resend tries again", "sub");
  const btn = document.createElement("button");
  btn.textContent = "Resend";
  btn.addEventListener("click", () => void resendInbox([request.file], btn));
  row.append(files, btn);
  return row;
}

function setInboxBusy(busy) {
  inboxBusy = busy;
  document.getElementById("inboxShow").disabled = busy;
  for (const btn of document.querySelectorAll("#inbox button")) btn.disabled = busy;
}

/** Fills the list; returns a short text for the status line. */
async function readInbox() {
  const result = await chrome.runtime.sendMessage({ type: "phone-inbox-list" });
  if (!result?.ok) throw new Error(result?.error || "failed");
  const { requests, total } = result;
  document.getElementById("inbox").hidden = !total;
  document.getElementById("inboxHeading").textContent =
    `Waiting for the phone · ${total}` + (total > requests.length ? ` (newest ${requests.length} shown)` : "");
  document.getElementById("inboxRows").replaceChildren(...requests.map(inboxRow));
  const all = document.getElementById("inboxResendAll");
  all.hidden = requests.length < 2;
  all.onclick = () => void resendInbox(requests.map((r) => r.file), all);
  return total ? `${total} request(s) waiting for the phone` : "No requests waiting for the phone";
}

async function withInbox(startText, action) {
  if (inboxBusy) return;
  const meta = document.getElementById("meta");
  setInboxBusy(true);
  meta.textContent = startText;
  try {
    meta.textContent = await action();
  } catch (err) {
    meta.textContent = `pCloud inbox: ${err && err.message ? err.message : err}`;
  } finally {
    setInboxBusy(false);
  }
}

/** Only one resend runs at a time, so all buttons are off meanwhile; the clicked one says "Sending…". */
async function resendInbox(files, btn) {
  if (inboxBusy) return;
  const label = btn.textContent;
  btn.textContent = "Sending…";
  btn.classList.add("sending");
  await withInbox(`Resending ${files.length} request(s) to the phone (up to 2 min)…`, async () => {
    const result = await chrome.runtime.sendMessage({ type: "phone-inbox-resend", files });
    await readInbox().catch(() => {});
    return `Resend: ${result?.message || "failed"}`;
  });
  btn.textContent = label;
  btn.classList.remove("sending");
}

document.getElementById("inboxShow").addEventListener("click", () => {
  void withInbox("Reading the pCloud inbox…", readInbox);
});

void load();
