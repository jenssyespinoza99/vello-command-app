// Opens the real app and checks it against the live site: sign-in page, offline screen, coming back online, outside links kept out.
// Run by GitHub on Windows and Mac before an installer is made. Not part of the installer.
const { app, BrowserWindow, shell } = require("electron");
const fs = require("node:fs");
const path = require("node:path");
const out = path.join(__dirname, "smoke"); fs.mkdirSync(out, { recursive: true });
const opened = []; shell.openExternal = async (u) => { opened.push(u); };
require("./main.js");
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
const until = async (f, what) => { for (let i = 0; i < 60; i++) { if (await f()) return; await wait(500); } throw new Error(`timed out: ${what}`); };
const results = [];
const check = (name, ok, more = "") => { results.push(`${ok ? "PASS" : "FAIL"} ${name} ${more}`); console.log(results.at(-1)); };
app.whenReady().then(async () => {
  try {
    await until(() => BrowserWindow.getAllWindows().length, "window");
    const w = BrowserWindow.getAllWindows()[0]; const wc = w.webContents;
    const shot = async (n) => {
      const img = await wc.capturePage();
      fs.writeFileSync(path.join(out, `${process.platform}-${n}.png`), img.toPNG());
      console.log(`SHOT ${n} ${img.resize({ width: Math.min(700, img.getSize().width) }).toJPEG(60).toString("base64")}`); // small copy in the log
    };
    const js = (c) => wc.executeJavaScript(c);
    await until(() => /\/login/.test(wc.getURL()) && !wc.isLoading(), "sign-in page");
    await until(() => js("document.querySelectorAll('select option').length > 1").catch(() => false), "positions list").catch(() => {});
    await wait(1500);
    check("opens on the sign-in page", (await js("document.body.innerText")).includes("Sign in"), wc.getURL());
    check("positions load", await js("document.querySelectorAll('select option').length > 1"));
    check("no code access from the page", await js("typeof require === 'undefined' && typeof process === 'undefined'"));
    check("app is recognizable to the site", /VelloCommandApp\//.test(await js("navigator.userAgent")));
    await shot("1-login");
    await js("location.href='https://example.com/'").catch(() => {}); await wait(1500);
    check("other sites go to the browser", /\/login/.test(wc.getURL()) && opened.includes("https://example.com/"), opened.join(","));
    // A dead proxy cuts the whole app off, the way a lost connection does.
    wc.on("did-fail-load", (_e, code, desc, url, main) => console.log("did-fail-load", code, desc, url, main));
    await wc.session.setProxy({ proxyRules: "127.0.0.1:9" }); await wc.session.closeAllConnections();
    wc.reload();
    await until(() => wc.getURL().startsWith("file:") && !wc.isLoading(), "offline screen");
    await wait(800);
    check("offline screen", (await js("document.body.innerText")).includes("offline"));
    await shot("2-offline");
    await wc.session.setProxy({ mode: "system" }); await wc.session.closeAllConnections();
    await js("document.getElementById('again')?.click()").catch(() => {});
    await until(() => /\/login/.test(wc.getURL()) && wc.getURL().startsWith("https") && !wc.isLoading(), "back online");
    check("comes back online", true, wc.getURL());
    await js("document.cookie='vc_smoke=1; max-age=600'"); await wc.session.cookies.flushStore();
    w.setSize(420, 850); await wait(1500); await shot("3-narrow");
  } catch (e) { check("finished", false, `${e} at ${BrowserWindow.getAllWindows()[0]?.webContents.getURL()}`); }
  fs.writeFileSync(path.join(out, `${process.platform}.txt`), results.join("\n"));
  app.exit(results.some((r) => r.startsWith("FAIL")) ? 1 : 0);
});
