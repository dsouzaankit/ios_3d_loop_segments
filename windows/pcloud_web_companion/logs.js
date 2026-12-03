function render(logs) {
  const list = document.getElementById("list");
  const meta = document.getElementById("meta");
  meta.textContent = `${logs.length} entries · disk log: windows\\pcloud_web_companion\\rest.log`;
  list.replaceChildren();
  for (const entry of logs) {
    const div = document.createElement("div");
    div.className = "entry " + (entry.ok ? "ok" : "err");
    div.textContent = JSON.stringify(entry, null, 2);
    list.appendChild(div);
  }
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

// pCloud filter=all -> filter=2 rewrite (pcloud_fileid_hook_main.js). On by default;
// pcloud_folder_tracker.js pushes the change to open my.pcloud.com tabs.
const filterVideoBox = document.getElementById("filterVideo");
void chrome.storage.local.get({ pcloudFilterVideo: true }).then(({ pcloudFilterVideo }) => {
  filterVideoBox.checked = pcloudFilterVideo !== false;
});
filterVideoBox.addEventListener("change", async () => {
  const enabled = filterVideoBox.checked;
  await chrome.storage.local.set({ pcloudFilterVideo: enabled });
  document.getElementById("meta").textContent = enabled
    ? "pCloud URLs: filter=all → filter=2 (Video) on"
    : "pCloud URLs: filter=all left alone (rewrite off)";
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

void load();
