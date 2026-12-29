// Drives the installed Windows app the way a person would and checks it against the live site.
// Usage: node test/windows.mjs online | offline | back
import fs from "node:fs";
const mode = process.argv[2];
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
let failed = false;
const check = (name, ok, more = "") => { failed ||= !ok; console.log(`${ok ? "PASS" : "FAIL"} ${name} ${more}`); };
let last = "";
const pages = async () => (await (await fetch("http://127.0.0.1:9222/json")).json()).filter((p) => p.type === "page");
async function until(f, what, ms = 40000) { const end = Date.now() + ms; for (;;) { const v = await f().catch((e) => { last = String(e.cause ?? e); return null; }); if (v) return v; if (Date.now() > end) throw new Error(`timed out: ${what} ${last}`); await wait(500); } }
async function open() {
  const p = await until(async () => (await pages())[0], "app window");
  const ws = new WebSocket(p.webSocketDebuggerUrl); await new Promise((r) => { ws.onopen = r; });
  let n = 0; const waiting = new Map();
  ws.onmessage = (m) => { const d = JSON.parse(m.data); waiting.get(d.id)?.(d.result ?? d); };
  const send = (method, params = {}) => new Promise((r) => { waiting.set(++n, r); ws.send(JSON.stringify({ id: n, method, params })); });
  const js = async (c) => (await send("Runtime.evaluate", { expression: c, returnByValue: true, awaitPromise: true })).result?.value;
  const shot = async (name) => { const s = await send("Page.captureScreenshot", { format: "jpeg", quality: 55, clip: { x: 0, y: 0, width: await js("innerWidth"), height: await js("innerHeight"), scale: 0.6 } }); console.log(`SHOT ${name} ${s.data}`); };
  return { js, shot };
}
try {
  const { js, shot } = await open();
  if (mode === "offline") {
    await until(async () => (await js("location.pathname")) === "/offline.html", "offline screen");
    await wait(500);
    check("offline screen in day colors", (await js("getComputedStyle(document.body).backgroundColor")) === "rgb(245, 242, 234)", await js("getComputedStyle(document.body).backgroundColor"));
    check("offline screen", (await js("document.body.innerText")).includes("offline"), await js("location.href"));
    await shot("offline");
  } else {
    if (mode === "back") await js("document.getElementById('again').click()");
    await until(async () => /\/login/.test(await js("location.href")), "sign-in page");
    await until(() => js("document.querySelectorAll('select option').length > 1"), "positions list");
    check(mode === "back" ? "comes back online" : "opens on the sign-in page", (await js("document.body.innerText")).includes("Sign in"), await js("location.href"));
    if (mode === "online") {
      await wait(1500);
      const agent = await js("navigator.userAgent");
      check("app is recognizable to the site", /VelloCommandApp\/1\.\d+\.\d+$/.test(agent), agent);
      check("downloads are hidden inside the app", !(await js("document.body.innerText")).includes("Get the app"));
      check("the page can't call the app's own code", /not allowed|denied|not found|undefined/i.test(await js("(async()=>{try{await window.__TAURI_INTERNALS__.invoke('plugin:event|listen',{event:'x',target:{kind:'Any'},handler:1});return 'ran'}catch(e){return 'undefined '+e}})()")));
      check("alerts are allowed", (await js("Notification.permission")) === "granted" || (await js("Notification.requestPermission()")) === "granted");
      check("confirm questions exist", (await js("typeof window.confirm")) === "function");
      await shot("login");
      const press = (label) => js(`[...document.querySelectorAll('button')].find((b) => (b.getAttribute('aria-label') || b.textContent).trim() === '${label}')?.click()`);
      await press("Check for updates");
      await until(() => js("document.body.innerText.includes('You have the newest version.')"), "an answer to Check for updates").catch(() => null);
      check("check for updates answers", (await js("document.body.innerText")).includes("You have the newest version."), (await js("document.querySelector('[role=status]')?.innerText")) ?? "");
      await press("Switch to day mode"); await wait(2000);
      check("the frame follows day mode", await js("matchMedia('(prefers-color-scheme: light)').matches"));
      check("the page stayed where it was", /\/login/.test(await js("location.href")));
      await shot("day");
      await js("setTimeout(()=>{location.href='https://example.com/'},50)"); await wait(2500);
      check("other sites stay out of the app", /\/login/.test(await js("location.href")), await js("location.href"));
    }
  }
} catch (e) { check("finished", false, `${e} | ${JSON.stringify(await pages().catch(() => []))}`); }
process.exit(failed ? 1 : 0);
