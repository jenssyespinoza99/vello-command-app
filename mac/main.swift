// Vello Command for Mac: its own window around the live site, drawn by the browser engine macOS already has (WebKit).
// Every site update shows up here by itself. The app holds no keys, passwords or lead data of its own.
import AVFoundation
import Cocoa
import UserNotifications
import WebKit

let host = "vello-command-ivte.vercel.app"
let site = URL(string: "https://\(host)/")!
let releases = "jenssyespinoza99/vello-command-app" // where new versions of the app itself come from
let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
// Day and night: the site has the switch, the app's frame and offline screen follow. The site's own background colors, so nothing flashes.
let night = NSColor(srgbRed: 10 / 255, green: 10 / 255, blue: 10 / 255, alpha: 1)
let daylight = NSColor(srgbRed: 245 / 255, green: 242 / 255, blue: 234 / 255, alpha: 1)
var day: Bool { UserDefaults.standard.bool(forKey: "day") }

func isSite(_ u: URL?) -> Bool { u?.scheme == "https" && u?.host == host && u?.port == nil }
func isSiteFile(_ u: URL?) -> Bool { u?.scheme == "blob" && isSite(URL(string: String(u!.absoluteString.dropFirst(5)))) }
/// Other sites, calls and mail go to the computer's own browser and apps. Anything else is refused.
func openOutside(_ u: URL?) {
    if let u, ["https", "http", "tel", "sms", "mailto", "openphone"].contains(u.scheme ?? "") { NSWorkspace.shared.open(u) }
}

/// WebKit has no web notifications inside apps, so the site's own alerts are handed to the Mac's notification center.
let alerts = """
(() => {
  if (window.Notification) return;
  const send = (m) => window.webkit.messageHandlers.vello.postMessage(m);
  const live = new Map(); let n = 0;
  class Notification extends EventTarget {
    constructor(title, o = {}) { super(); this.title = String(title); this.body = String(o.body ?? ""); this.tag = String(o.tag ?? ""); this.onclick = null; this.id = this.tag || String(++n); live.set(this.id, this); send({ show: this.id, title: this.title, body: this.body }); }
    close() { live.delete(this.id); send({ close: this.id }); }
    static permission = "\(UserDefaults.standard.string(forKey: "alerts") ?? "default")";
    static async requestPermission(done) { const p = await send({ ask: true }); Notification.permission = p; done?.(p); return p; }
  }
  Object.defineProperty(window, "Notification", { value: Notification, configurable: true, writable: true });
  Object.defineProperty(window, "__velloAlertClicked", { value: (id) => { const a = live.get(id); if (a) { a.onclick?.(new Event("click")); a.dispatchEvent(new Event("click")); } } });
})();
"""

final class App: NSObject, NSApplicationDelegate, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate, WKScriptMessageHandlerWithReply, UNUserNotificationCenterDelegate {
    var main: NSWindow?
    var mainView: WKWebView?
    var extra: [NSWindow] = [] // files opened from Vello Chat, PDFs
    var saved: [ObjectIdentifier: URL] = [:]
    var asked = false

    // ---------- windows ----------
    func makeView(_ c: WKWebViewConfiguration) -> WKWebView {
        let v = WKWebView(frame: .zero, configuration: c)
        v.navigationDelegate = self
        v.uiDelegate = self
        v.allowsBackForwardNavigationGestures = true
        v.allowsMagnification = true
        v.setValue(false, forKey: "drawsBackground") // no white flash while a page loads
        return v
    }
    func makeWindow(_ v: WKWebView, _ size: NSSize) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.title = "Vello Command"
        w.titlebarAppearsTransparent = true
        w.minSize = NSSize(width: 420, height: 600)
        w.collectionBehavior = .fullScreenPrimary
        w.isReleasedWhenClosed = false
        w.contentView = v
        paint(w)
        w.delegate = self
        w.center()
        return w
    }
    func paint(_ w: NSWindow) {
        w.backgroundColor = day ? daylight : night
        w.appearance = NSAppearance(named: day ? .aqua : .darkAqua)
        (w.contentView as? WKWebView)?.underPageBackgroundColor = w.backgroundColor
    }
    /// What the site can ask for, by opening vello-app://day, night or check in a hidden frame. Nothing is loaded.
    func siteAsked(_ what: String?) {
        switch what {
        case "day", "night":
            guard day != (what == "day") else { return }
            UserDefaults.standard.set(what == "day", forKey: "day")
            ([main].compactMap { $0 } + extra).forEach(paint)
        case "check":
            checkForUpdate { how in self.mainView?.evaluateJavaScript("window.dispatchEvent(new CustomEvent('vello-app', { detail: '\(how)' }))") }
        default: break
        }
    }
    func openMain() {
        if let main { main.makeKeyAndOrderFront(nil); return }
        let c = WKWebViewConfiguration()
        c.applicationNameForUserAgent = "Version/17.0 Safari/605.1.15 VelloCommandApp/\(appVersion)" // the site recognizes the app by the last part
        c.preferences.isElementFullscreenEnabled = true
        c.mediaTypesRequiringUserActionForPlayback = []
        c.userContentController.addUserScript(WKUserScript(source: alerts, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        c.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "vello")
        let v = makeView(c)
        let w = makeWindow(v, NSSize(width: 1440, height: 900))
        w.setFrameAutosaveName("main") // size and place, remembered
        main = w; mainView = v
        v.load(URLRequest(url: site))
        w.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ n: Notification) {
        guard let w = n.object as? NSWindow else { return }
        if w === main { main = nil; mainView = nil } else { extra.removeAll { $0 === w } }
    }

    // ---------- where pages may go ----------
    func webView(_ v: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler done: @escaping (WKNavigationActionPolicy) -> Void) {
        let u = a.request.url
        if u?.scheme == "vello-app" { if isSite(v.url) { siteAsked(u?.host) }; return done(.cancel) }
        if a.shouldPerformDownload { return done(isSite(u) || isSiteFile(u) ? .download : .cancel) }
        if a.targetFrame?.isMainFrame == false || a.targetFrame == nil { return done(.allow) } // a new window is decided in createWebViewWith
        if isSite(u) || isSiteFile(u) || u?.isFileURL == true || u?.absoluteString == "about:blank" { return done(.allow) }
        openOutside(u)
        done(.cancel)
    }
    func webView(_ v: WKWebView, decidePolicyFor r: WKNavigationResponse, decisionHandler done: @escaping (WKNavigationResponsePolicy) -> Void) {
        let attached = ((r.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? "").lowercased().hasPrefix("attachment")
        done(r.canShowMIMEType && !attached ? .allow : .download)
    }
    func webView(_ v: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures f: WKWindowFeatures) -> WKWebView? {
        let u = a.request.url
        guard u == nil || isSite(u) || isSiteFile(u) || u?.absoluteString == "about:blank" else { openOutside(u); return nil }
        let nv = makeView(c)
        let w = makeWindow(nv, NSSize(width: f.width?.doubleValue ?? 1000, height: f.height?.doubleValue ?? 800))
        extra.append(w)
        w.makeKeyAndOrderFront(nil)
        return nv
    }
    func webViewDidClose(_ v: WKWebView) { v.window?.close() }

    // ---------- no connection ----------
    func webView(_ v: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) {
        let e = e as NSError
        guard e.domain == NSURLErrorDomain, e.code != NSURLErrorCancelled, let page = Bundle.main.url(forResource: "offline", withExtension: "html") else { return }
        let failed = e.userInfo[NSURLErrorFailingURLErrorKey] as? URL
        var c = URLComponents(url: page, resolvingAgainstBaseURL: false)!
        c.fragment = (isSite(failed) ? failed! : site).absoluteString
        v.loadFileURL(c.url!, allowingReadAccessTo: page)
    }
    func webViewWebContentProcessDidTerminate(_ v: WKWebView) { v.reload() }

    // ---------- the site's questions, files and microphone ----------
    func ask(_ v: WKWebView, _ text: String, _ buttons: [String], _ input: NSTextField? = nil, _ done: @escaping (Bool) -> Void) {
        let a = NSAlert()
        let parts = text.components(separatedBy: "\n\n")
        a.messageText = parts[0]
        a.informativeText = parts.dropFirst().joined(separator: "\n\n")
        a.icon = NSApp.applicationIconImage
        buttons.forEach { a.addButton(withTitle: $0) }
        a.accessoryView = input
        if let w = v.window { a.beginSheetModal(for: w) { done($0 == .alertFirstButtonReturn) } } else { done(a.runModal() == .alertFirstButtonReturn) }
    }
    func webView(_ v: WKWebView, runJavaScriptAlertPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler done: @escaping () -> Void) { ask(v, m, ["OK"]) { _ in done() } }
    func webView(_ v: WKWebView, runJavaScriptConfirmPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler done: @escaping (Bool) -> Void) { ask(v, m, ["OK", "Cancel"], nil, done) }
    func webView(_ v: WKWebView, runJavaScriptTextInputPanelWithPrompt m: String, defaultText t: String?, initiatedByFrame f: WKFrameInfo, completionHandler done: @escaping (String?) -> Void) {
        let i = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24)); i.stringValue = t ?? ""
        ask(v, m, ["OK", "Cancel"], i) { done($0 ? i.stringValue : nil) }
    }
    func webView(_ v: WKWebView, runOpenPanelWith p: WKOpenPanelParameters, initiatedByFrame f: WKFrameInfo, completionHandler done: @escaping ([URL]?) -> Void) {
        let o = NSOpenPanel()
        o.allowsMultipleSelection = p.allowsMultipleSelection
        o.canChooseDirectories = p.allowsDirectories
        let end = { (r: NSApplication.ModalResponse) in done(r == .OK ? o.urls : nil) }
        if let w = v.window { o.beginSheetModal(for: w, completionHandler: end) } else { end(o.runModal()) }
    }
    func webView(_ v: WKWebView, requestMediaCapturePermissionFor o: WKSecurityOrigin, initiatedByFrame f: WKFrameInfo, type: WKMediaCaptureType, decisionHandler done: @escaping (WKPermissionDecision) -> Void) {
        done(type == .microphone && o.protocol == "https" && o.host == host ? .grant : .deny) // macOS still asks the person once
    }

    // ---------- downloads go to the Downloads folder ----------
    func webView(_ v: WKWebView, navigationAction a: WKNavigationAction, didBecome d: WKDownload) { d.delegate = self }
    func webView(_ v: WKWebView, navigationResponse r: WKNavigationResponse, didBecome d: WKDownload) { d.delegate = self }
    func download(_ d: WKDownload, decideDestinationUsing r: URLResponse, suggestedFilename name: String, completionHandler done: @escaping (URL?) -> Void) {
        let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        let safe = (name as NSString).lastPathComponent as NSString
        var to = dir.appendingPathComponent(safe as String); var i = 2
        while FileManager.default.fileExists(atPath: to.path) {
            to = dir.appendingPathComponent("\(safe.deletingPathExtension) \(i)" + (safe.pathExtension.isEmpty ? "" : ".\(safe.pathExtension)")); i += 1
        }
        saved[ObjectIdentifier(d)] = to
        done(to)
    }
    func downloadDidFinish(_ d: WKDownload) { if let u = saved.removeValue(forKey: ObjectIdentifier(d)) { NSWorkspace.shared.activateFileViewerSelecting([u]) } }
    func download(_ d: WKDownload, didFailWithError e: Error, resumeData: Data?) { saved.removeValue(forKey: ObjectIdentifier(d)) }

    // ---------- alerts ----------
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage, replyHandler reply: @escaping (Any?, String?) -> Void) {
        guard m.frameInfo.isMainFrame, m.frameInfo.securityOrigin.protocol == "https", m.frameInfo.securityOrigin.host == host, let b = m.body as? [String: Any] else { return reply(nil, "refused") }
        let center = UNUserNotificationCenter.current()
        if b["ask"] != nil {
            center.requestAuthorization(options: [.alert, .sound]) { ok, _ in
                DispatchQueue.main.async { let p = ok ? "granted" : "denied"; UserDefaults.standard.set(p, forKey: "alerts"); reply(p, nil) }
            }
            return
        }
        if let id = b["show"] as? String {
            let n = UNMutableNotificationContent()
            n.title = b["title"] as? String ?? "Vello Command"
            n.body = b["body"] as? String ?? ""
            center.add(UNNotificationRequest(identifier: id, content: n, trigger: nil))
        } else if let id = b["close"] as? String { center.removeDeliveredNotifications(withIdentifiers: [id]) }
        reply(nil, nil)
    }
    func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        let id = r.notification.request.identifier
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            self.openMain()
            self.mainView?.callAsyncJavaScript("window.__velloAlertClicked?.(id)", arguments: ["id": id], in: nil, in: .page)
            done()
        }
    }

    // ---------- new versions of the app itself (rare: site changes never need one) ----------
    func newer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").compactMap { Int($0) }, y = b.split(separator: ".").compactMap { Int($0) }
        return x.count == 3 && y.count == 3 && y.lexicographicallyPrecedes(x)
    }
    /// By itself it asks once and stays quiet otherwise. With say (someone pressed the button), it always answers.
    func checkForUpdate(_ say: ((String) -> Void)? = nil) {
        guard say != nil || !asked else { return }
        URLSession.shared.dataTask(with: URLRequest(url: URL(string: "https://github.com/\(releases)/releases/latest/download/mac-version.txt")!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)) { data, r, _ in
            guard let data, (r as? HTTPURLResponse)?.statusCode == 200, let latest = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) else { DispatchQueue.main.async { say?("failed") }; return }
            DispatchQueue.main.async {
                guard self.newer(latest, than: appVersion) else { say?("latest"); return }
                guard say != nil || !self.asked else { return }
                self.asked = true
                say?("ready")
                // The app isn't signed by Apple yet, so it can't replace itself: offer the download.
                let a = NSAlert()
                a.messageText = "A new version of the app is ready."
                a.informativeText = "Download it, then drag it to Applications to replace this one."
                a.addButton(withTitle: "Download"); a.addButton(withTitle: "Later")
                if a.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(URL(string: "https://github.com/\(releases)/releases/latest/download/Vello-Command.dmg")!) }
            }
        }.resume()
    }

    // ---------- menus and start ----------
    @objc func checkFromMenu() {
        checkForUpdate { how in
            guard how != "ready" else { return } // that one asks its own question
            let a = NSAlert()
            a.messageText = how == "latest" ? "You have the newest version." : "Couldn’t check for updates."
            a.informativeText = how == "latest" ? "Vello Command \(appVersion)" : "See if you’re online, then try again."
            a.runModal()
        }
    }
    @objc func goHome() { openMain(); mainView?.load(URLRequest(url: site)) }
    @objc func goBack() { (NSApp.keyWindow?.contentView as? WKWebView)?.goBack() }
    @objc func goForward() { (NSApp.keyWindow?.contentView as? WKWebView)?.goForward() }
    @objc func refresh() { (NSApp.keyWindow?.contentView as? WKWebView)?.reload() }
    @objc func zoomIn() { if let v = NSApp.keyWindow?.contentView as? WKWebView { v.pageZoom = min(3, v.pageZoom + 0.1) } }
    @objc func zoomOut() { if let v = NSApp.keyWindow?.contentView as? WKWebView { v.pageZoom = max(0.5, v.pageZoom - 0.1) } }
    @objc func zoomReset() { (NSApp.keyWindow?.contentView as? WKWebView)?.pageZoom = 1 }

    func setMenu() {
        let bar = NSMenu()
        func menu(_ title: String, _ items: [NSMenuItem]) { let m = NSMenu(title: title); items.forEach(m.addItem); let i = NSMenuItem(); i.submenu = m; bar.addItem(i) }
        func item(_ t: String, _ a: Selector?, _ k: String = "", _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem { let i = NSMenuItem(title: t, action: a, keyEquivalent: k); i.keyEquivalentModifierMask = mods; return i }
        menu("Vello Command", [
            item("About Vello Command", #selector(NSApplication.orderFrontStandardAboutPanel(_:))), item("Check for Updates…", #selector(checkFromMenu)), .separator(),
            item("Hide Vello Command", #selector(NSApplication.hide(_:)), "h"), item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]), .separator(),
            item("Quit Vello Command", #selector(NSApplication.terminate(_:)), "q")])
        menu("Edit", [
            item("Undo", Selector(("undo:")), "z"), item("Redo", Selector(("redo:")), "z", [.command, .shift]), .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"), item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Paste and Match Style", #selector(NSTextView.pasteAsPlainText(_:)), "v", [.command, .option, .shift]), item("Select All", #selector(NSText.selectAll(_:)), "a")])
        menu("View", [
            item("Home", #selector(goHome), "h", [.command, .shift]), item("Back", #selector(goBack), "["), item("Forward", #selector(goForward), "]"), item("Refresh", #selector(refresh), "r"), .separator(),
            item("Actual Size", #selector(zoomReset), "0"), item("Zoom In", #selector(zoomIn), "="), item("Zoom Out", #selector(zoomOut), "-"), .separator(),
            item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])])
        menu("Window", [item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"), item("Zoom", #selector(NSWindow.performZoom(_:))), item("Close", #selector(NSWindow.performClose(_:)), "w")])
        NSApp.mainMenu = bar
        NSApp.windowsMenu = bar.items.last?.submenu
    }
    func applicationDidFinishLaunching(_ n: Notification) {
        setMenu()
        UNUserNotificationCenter.current().delegate = self
        openMain()
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { self.checkForUpdate() }
        Timer.scheduledTimer(withTimeInterval: 6 * 60 * 60, repeats: true) { _ in self.checkForUpdate() }
    }
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool { openMain(); return true }
    func applicationSupportsSecureRestorableState(_ a: NSApplication) -> Bool { true }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
