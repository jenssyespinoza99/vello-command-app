// Vello Command for Windows and Mac: its own window around the live site.
// Every site update shows up here by itself. The app holds no keys, passwords or lead data of its own.
const { app, BrowserWindow, Menu, clipboard, dialog, nativeTheme, net, screen, session, shell, systemPreferences } = require("electron");
const fs = require("node:fs");
const path = require("node:path");

const SITE = "https://vello-command-ivte.vercel.app";
const RELEASES = "jenssyespinoza99/vello-command-app"; // where new versions of the app itself come from
const OFFLINE = path.join(__dirname, "offline.html");
const isMac = process.platform === "darwin";

app.setAppUserModelId("com.jenssy.vellocommand");
app.userAgentFallback = `${app.userAgentFallback} VelloCommandApp/${app.getVersion()}`; // the site uses this to hide "Install app" in here
nativeTheme.themeSource = "dark";

let win = null;
const parse = (u) => { try { return new URL(u); } catch { return null; } };
const isSite = (u) => parse(u)?.origin === SITE;
const isOfflinePage = (u) => { const p = parse(u); return p?.protocol === "file:" && p.pathname.endsWith("/offline.html"); };
/** Other sites, calls and mail go to the computer's own browser and apps. Anything else is refused. */
const openOutside = (u) => { if (["https:", "http:", "tel:", "sms:", "mailto:", "openphone:"].includes(parse(u)?.protocol)) void shell.openExternal(u); };

// ---------- window size and place, remembered ----------
const stateFile = () => path.join(app.getPath("userData"), "window.json");
function loadState() {
  try {
    const s = JSON.parse(fs.readFileSync(stateFile(), "utf8"));
    const a = screen.getDisplayMatching(s.bounds).workArea;
    const onScreen = s.bounds.x < a.x + a.width - 80 && s.bounds.x + s.bounds.width > a.x + 80 && s.bounds.y >= a.y - 10 && s.bounds.y < a.y + a.height - 80;
    return { bounds: onScreen ? s.bounds : { width: s.bounds.width, height: s.bounds.height }, maximized: !!s.maximized };
  } catch { return { bounds: { width: 1440, height: 900 }, maximized: false }; }
}
function saveState() {
  if (!win || win.isDestroyed()) return;
  try { fs.writeFileSync(stateFile(), JSON.stringify({ bounds: win.getNormalBounds(), maximized: win.isMaximized() })); } catch { /* not remembered this time */ }
}

const webPreferences = { contextIsolation: true, nodeIntegration: false, sandbox: true, spellcheck: true, plugins: true }; // plugins: Chromium's own PDF viewer

function createWindow() {
  const s = loadState();
  win = new BrowserWindow({ ...s.bounds, minWidth: 420, minHeight: 600, title: "Vello Command", backgroundColor: "#0a0a0a", show: false, autoHideMenuBar: true, webPreferences });
  if (s.maximized) win.maximize();
  win.once("ready-to-show", () => win?.show());
  win.on("close", saveState);
  win.on("closed", () => { win = null; });
  win.on("page-title-updated", (e) => { e.preventDefault(); });
  void win.loadURL(SITE).catch(() => { /* did-fail-load shows the offline screen */ });
}

// ---------- rules for every window, pop-ups included ----------
app.on("web-contents-created", (_e, wc) => {
  const guard = (e) => {
    if (e.isMainFrame === false || isSite(e.url) || isOfflinePage(e.url)) return;
    e.preventDefault();
    openOutside(e.url);
  };
  wc.on("will-navigate", guard);
  wc.on("will-redirect", guard);
  wc.on("will-attach-webview", (e) => e.preventDefault());
  // Files in Vello Chat and PDFs open in a second window. Other sites open in the browser.
  wc.setWindowOpenHandler(({ url }) => {
    if (isSite(url) || url.startsWith(`blob:${SITE}/`)) return { action: "allow", overrideBrowserWindowOptions: { width: 1000, height: 800, title: "Vello Command", backgroundColor: "#0a0a0a", autoHideMenuBar: true, webPreferences } };
    openOutside(url);
    return { action: "deny" };
  });
  // No connection (-3 only means a newer page replaced this one).
  wc.on("did-fail-load", (_ev, code, _desc, url, isMainFrame) => {
    if (isMainFrame && code !== -3 && isSite(url)) setImmediate(() => { if (!wc.isDestroyed()) void wc.loadFile(OFFLINE, { hash: encodeURIComponent(url) }); });
  });
  wc.on("render-process-gone", (_ev, d) => { if (d.reason !== "clean-exit") setTimeout(() => { if (!wc.isDestroyed()) wc.reload(); }, 500); });
  wc.on("context-menu", (_ev, p) => {
    const items = [
      ...p.dictionarySuggestions.map((w) => ({ label: w, click: () => wc.replaceMisspelling(w) })),
      ...(p.dictionarySuggestions.length ? [{ type: "separator" }] : []),
      ...(p.linkURL ? [{ label: "Copy link", click: () => clipboard.writeText(p.linkURL) }] : []),
      ...(p.isEditable ? [{ role: "cut" }, { role: "copy" }, { role: "paste" }] : p.selectionText ? [{ role: "copy" }] : []),
    ];
    if (items.length) Menu.buildFromTemplate(items).popup();
  });
});

function setPermissions() {
  // Only the site itself, and only what it uses: microphone, notifications, copy, full screen for the TV pages.
  const ok = ["media", "notifications", "clipboard-sanitized-write", "fullscreen"];
  session.defaultSession.setPermissionRequestHandler(async (wc, perm, done, d) => {
    if (!ok.includes(perm) || !isSite(d.requestingUrl || wc.getURL())) return done(false);
    if (perm !== "media") return done(true);
    if ((d.mediaTypes || []).includes("video")) return done(false);
    done(isMac ? await systemPreferences.askForMediaAccess("microphone") : true);
  });
  session.defaultSession.setPermissionCheckHandler((_wc, perm, origin, d) => ok.includes(perm) && d.mediaType !== "video" && isSite(origin));
}

function setMenu() {
  const go = (f) => () => { const w = BrowserWindow.getFocusedWindow() || win; if (w) f(w.webContents); };
  Menu.setApplicationMenu(Menu.buildFromTemplate([
    ...(isMac ? [{ role: "appMenu" }] : []),
    { role: "editMenu" },
    { label: "View", submenu: [
      { label: "Home", accelerator: "CmdOrCtrl+Shift+H", click: () => void win?.loadURL(SITE).catch(() => {}) },
      { label: "Back", accelerator: isMac ? "Cmd+[" : "Alt+Left", click: go((c) => c.navigationHistory.goBack()) },
      { label: "Forward", accelerator: isMac ? "Cmd+]" : "Alt+Right", click: go((c) => c.navigationHistory.goForward()) },
      { label: "Refresh", accelerator: "CmdOrCtrl+R", click: go((c) => c.reload()) },
      { label: "Refresh", accelerator: "F5", visible: false, click: go((c) => c.reload()) },
      { type: "separator" }, { role: "resetZoom" }, { role: "zoomIn" }, { role: "zoomOut" }, { type: "separator" }, { role: "togglefullscreen" },
    ] },
    { role: "windowMenu" },
  ]));
}

// ---------- new versions of the app itself (rare: site changes never need one) ----------
async function ask(message, detail, yes) {
  const o = { type: "info", message, detail, buttons: [yes, "Later"], defaultId: 0, cancelId: 1, noLink: true };
  return (win ? await dialog.showMessageBox(win, o) : await dialog.showMessageBox(o)).response === 0;
}
function watchForUpdates() {
  if (!app.isPackaged) return;
  let asked = false;
  let check;
  if (isMac) {
    // The Mac app isn't signed by Apple yet, so it can't replace itself: offer the download instead.
    const newer = (a, b) => { const x = a.split(".").map(Number), y = b.split(".").map(Number); for (let i = 0; i < 3; i++) if (x[i] !== y[i]) return x[i] > y[i]; return false; };
    check = async () => {
      const r = await net.fetch(`https://api.github.com/repos/${RELEASES}/releases/latest`);
      const v = r.ok ? String((await r.json()).tag_name || "").replace(/^v/, "") : "";
      if (asked || !/^\d+\.\d+\.\d+$/.test(v) || !newer(v, app.getVersion())) return;
      asked = true;
      if (await ask("A new version of the app is ready.", "Download it, then drag it to Applications to replace this one.", "Download")) void shell.openExternal(`https://github.com/${RELEASES}/releases/latest/download/Vello-Command.dmg`);
    };
  } else {
    // Windows downloads it in the background and installs it on restart, the way LAW does.
    const { autoUpdater } = require("electron-updater");
    autoUpdater.disableDifferentialDownload = true;
    autoUpdater.on("error", () => { /* tries again later */ });
    autoUpdater.on("update-downloaded", async () => {
      if (asked) return;
      asked = true;
      if (await ask("A new version of the app is ready.", "It takes a few seconds and reopens by itself.", "Restart now")) autoUpdater.quitAndInstall(true, true);
    });
    check = () => autoUpdater.checkForUpdates();
  }
  const run = () => { if (!asked) Promise.resolve().then(check).catch(() => { /* offline: tries again later */ }); };
  setTimeout(run, 10_000);
  setInterval(run, 6 * 60 * 60_000);
}

if (!app.requestSingleInstanceLock()) app.quit();
else {
  app.on("second-instance", () => { if (!win) return createWindow(); if (win.isMinimized()) win.restore(); win.show(); win.focus(); });
  app.whenReady().then(() => {
    setPermissions();
    setMenu();
    createWindow();
    watchForUpdates();
    app.on("activate", () => { if (!win) createWindow(); });
  });
  app.on("window-all-closed", () => { if (!isMac) app.quit(); });
}
