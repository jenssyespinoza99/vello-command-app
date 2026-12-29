// Vello Command for Windows: its own window around the live site, drawn by the browser engine Windows already has (WebView2).
// Every site update shows up here by itself. The app holds no keys, passwords or lead data of its own.
#![windows_subsystem = "windows"]

use base64::Engine;
use sha2::{Digest, Sha512};
use std::net::{TcpStream, ToSocketAddrs};
use std::{cell::Cell, io::Read, os::windows::process::CommandExt, process::Command, rc::Rc, sync::Mutex, time::Duration};
use tauri::webview::{Color, NewWindowResponse, PermissionKind, PermissionResponse};
use tauri::{AppHandle, Manager, Url, WebviewUrl, WebviewWindow, WebviewWindowBuilder};
use tauri_plugin_window_state::StateFlags;
use webview2_com::Microsoft::Web::WebView2::Win32::{
    ICoreWebView2, ICoreWebView2Settings2, ICoreWebView2_13, COREWEBVIEW2_PREFERRED_COLOR_SCHEME_DARK, COREWEBVIEW2_PREFERRED_COLOR_SCHEME_LIGHT, COREWEBVIEW2_WEB_ERROR_STATUS, COREWEBVIEW2_WEB_ERROR_STATUS_CONNECTION_ABORTED,
    COREWEBVIEW2_WEB_ERROR_STATUS_HOST_NAME_NOT_RESOLVED, COREWEBVIEW2_WEB_ERROR_STATUS_OPERATION_CANCELED,
    COREWEBVIEW2_WEB_ERROR_STATUS_SERVER_UNREACHABLE,
};
use webview2_com::{NavigationCompletedEventHandler, NavigationStartingEventHandler};
use windows::core::{w, Interface, BOOL, HSTRING, PWSTR};
use windows::Win32::UI::WindowsAndMessaging::{MessageBoxW, IDYES, MB_ICONINFORMATION, MB_SETFOREGROUND, MB_YESNO};

const HOST: &str = "vello-command-ivte.vercel.app";
const SITE: &str = "https://vello-command-ivte.vercel.app/";
const RELEASE: &str = "https://github.com/jenssyespinoza99/vello-command-app/releases/latest/download"; // where new versions of the app itself come from
const OFFLINE: &str = "http://tauri.localhost/offline.html";

const NIGHT: Color = Color(10, 10, 10, 255); // the site's own background, so nothing flashes
const DAY: Color = Color(245, 242, 234, 255);

fn is_site(u: &Url) -> bool {
    u.scheme() == "https" && u.host_str() == Some(HOST) && u.port().is_none()
}
/// The app's own two pages: the start and offline screens.
fn is_own(u: &Url) -> bool {
    u.host_str() == Some("tauri.localhost") || u.as_str() == "about:blank"
}
fn is_site_file(u: &Url) -> bool {
    u.scheme() == "blob" && Url::parse(u.path()).is_ok_and(|inner| is_site(&inner))
}
/// Other sites, calls and mail go to the computer's own browser and apps. Anything else is refused.
fn open_outside(u: &Url) {
    if ["https", "http", "tel", "sms", "mailto", "openphone"].contains(&u.scheme()) {
        let _ = open::that_detached(u.as_str());
    }
}

// ---------- day and night: the site has the switch, the app's frame and its own two pages follow ----------

fn day_file(app: &AppHandle) -> Option<std::path::PathBuf> {
    Some(app.path().app_local_data_dir().ok()?.join("day"))
}
fn is_day(app: &AppHandle) -> bool {
    day_file(app).is_some_and(|f| f.exists())
}
fn colors(day: bool) -> (Option<tauri::Theme>, Color) {
    if day { (Some(tauri::Theme::Light), DAY) } else { (Some(tauri::Theme::Dark), NIGHT) }
}
unsafe fn page_colors(core: &ICoreWebView2, day: bool) -> windows::core::Result<()> {
    core.cast::<ICoreWebView2_13>()?.Profile()?.SetPreferredColorScheme(if day { COREWEBVIEW2_PREFERRED_COLOR_SCHEME_LIGHT } else { COREWEBVIEW2_PREFERRED_COLOR_SCHEME_DARK })
}
fn set_day(app: &AppHandle, day: bool) {
    if let Some(f) = day_file(app) {
        let _ = f.parent().map(std::fs::create_dir_all);
        let _ = if day { std::fs::write(f, "") } else { std::fs::remove_file(f) };
    }
    if let Some(w) = app.get_webview_window("main") {
        let (theme, back) = colors(day);
        let _ = w.set_theme(theme);
        let _ = w.set_background_color(Some(back));
    }
}

fn open_window(app: &AppHandle) -> tauri::Result<WebviewWindow> {
    let (theme, back) = colors(is_day(app));
    let win = WebviewWindowBuilder::new(app, "main", WebviewUrl::App("start.html".into()))
        .title("Vello Command")
        .inner_size(1440.0, 900.0)
        .min_inner_size(420.0, 600.0)
        .center()
        .prevent_overflow()
        .theme(theme)
        .background_color(back)
        .zoom_hotkeys_enabled(true)
        .disable_drag_drop_handler() // lets people drop files into Vello Chat
        .on_navigation(|u| {
            if is_site(u) || is_own(u) || is_site_file(u) {
                return true;
            }
            open_outside(u);
            false
        })
        // Files in Vello Chat and PDFs open in a second window. Other sites open in the browser.
        .on_new_window(|u, _| {
            if is_site(&u) || is_site_file(&u) || u.as_str() == "about:blank" {
                return NewWindowResponse::Allow;
            }
            open_outside(&u);
            NewWindowResponse::Deny
        })
        // Only what the site uses.
        .on_permission_request(|_, kind| match kind {
            PermissionKind::Microphone | PermissionKind::Notifications | PermissionKind::Autoplay | PermissionKind::AutomaticDownloads => PermissionResponse::Allow,
            _ => PermissionResponse::Deny,
        })
        .build()?;
    let handle = app.clone();
    win.with_webview(move |view| {
        if let Err(e) = unsafe { prepare(view.controller(), handle) } {
            eprintln!("webview: {e}");
        }
    })?;
    Ok(win)
}

/// Lets the site recognize the app, opens the site once the start screen is up, and shows the offline screen when a page of the site can't be reached.
unsafe fn prepare(controller: webview2_com::Microsoft::Web::WebView2::Win32::ICoreWebView2Controller, app: AppHandle) -> windows::core::Result<()> {
    let core = controller.CoreWebView2()?;
    let settings: ICoreWebView2Settings2 = core.Settings()?.cast()?;
    let mut agent = PWSTR::null();
    settings.UserAgent(&mut agent)?;
    let agent = webview2_com::take_pwstr(agent);
    settings.SetUserAgent(&HSTRING::from(format!("{agent} VelloCommandApp/{}", app.package_info().version)))?;

    page_colors(&core, is_day(&app))?;

    let mut token = 0;
    let asked = app.clone();
    core.add_FrameNavigationStarting(
        &NavigationStartingEventHandler::create(Box::new(move |core, args| {
            let (Some(core), Some(args)) = (core, args) else { return Ok(()) };
            let (mut to, mut at) = (PWSTR::null(), PWSTR::null());
            args.Uri(&mut to)?;
            let to = webview2_com::take_pwstr(to);
            // The site asks for one of three things by opening one of these addresses in a hidden frame. Nothing is loaded.
            let Some(what) = to.strip_prefix("vello-app://") else { return Ok(()) };
            args.SetCancel(true)?;
            core.Source(&mut at)?;
            if !Url::parse(&webview2_com::take_pwstr(at)).is_ok_and(|u| is_site(&u)) {
                return Ok(());
            }
            let app = asked.clone();
            match what.trim_end_matches('/') {
                "day" | "night" => {
                    let day = what.starts_with("day");
                    if day != is_day(&app) {
                        page_colors(&core, day)?;
                        std::thread::spawn(move || set_day(&app, day));
                    }
                }
                "check" => {
                    std::thread::spawn(move || update(&app, true));
                }
                _ => {}
            }
            Ok(())
        })),
        &mut token,
    )?;
    let newest = Rc::new(Cell::new(0u64));
    let started = newest.clone();
    core.add_NavigationStarting(
        &NavigationStartingEventHandler::create(Box::new(move |_, args| {
            if let Some(args) = args {
                let mut id = 0;
                args.NavigationId(&mut id)?;
                started.set(id);
            }
            Ok(())
        })),
        &mut token,
    )?;
    core.add_NavigationCompleted(
        &NavigationCompletedEventHandler::create(Box::new(move |core, args| {
            let (Some(core), Some(args)) = (core, args) else { return Ok(()) };
            let mut at = PWSTR::null();
            core.Source(&mut at)?;
            let at = webview2_com::take_pwstr(at);
            if at.ends_with("/start.html") {
                return core.Navigate(&HSTRING::from(SITE));
            }
            let (mut ok, mut why, mut id) = (BOOL::default(), COREWEBVIEW2_WEB_ERROR_STATUS::default(), 0);
            args.IsSuccess(&mut ok)?;
            args.WebErrorStatus(&mut why)?;
            args.NavigationId(&mut id)?;
            // A page that was stopped, or replaced by a newer one, isn't a lost connection.
            if ok.as_bool() || id != newest.get() || why == COREWEBVIEW2_WEB_ERROR_STATUS_OPERATION_CANCELED {
                return Ok(());
            }
            let Some(back) = Url::parse(&at).ok().filter(is_site) else { return Ok(()) };
            let mut page = Url::parse(&format!("{OFFLINE}?why={}", why.0)).expect("own page");
            page.set_fragment(Some(back.as_str()));
            let lost = (COREWEBVIEW2_WEB_ERROR_STATUS_SERVER_UNREACHABLE.0..=COREWEBVIEW2_WEB_ERROR_STATUS_HOST_NAME_NOT_RESOLVED.0).contains(&why.0);
            if lost && why != COREWEBVIEW2_WEB_ERROR_STATUS_CONNECTION_ABORTED {
                return core.Navigate(&HSTRING::from(page.as_str()));
            }
            // Not clear from the code alone (a download ends a page load this way too), so see if the site can be reached.
            let app = app.clone();
            std::thread::spawn(move || {
                let reachable = (HOST, 443).to_socket_addrs().is_ok_and(|mut all| all.any(|a| TcpStream::connect_timeout(&a, Duration::from_secs(5)).is_ok()));
                if let (false, Some(w)) = (reachable, app.get_webview_window("main")) {
                    let _ = w.navigate(page);
                }
            });
            Ok(())
        })),
        &mut token,
    )
}

// ---------- new versions of the app itself (rare: site changes never need one) ----------

fn fetch(name: &str, limit: u64) -> Option<Vec<u8>> {
    let agent: ureq::Agent = ureq::Agent::config_builder()
        .https_only(true)
        .timeout_connect(Some(Duration::from_secs(30)))
        .timeout_global(Some(Duration::from_secs(3 * 60 * 60))) // slow connections still get there
        .tls_config(ureq::tls::TlsConfig::builder().provider(ureq::tls::TlsProvider::NativeTls).root_certs(ureq::tls::RootCerts::PlatformVerifier).build())
        .build()
        .into();
    let mut out = Vec::new();
    agent.get(format!("{RELEASE}/{name}")).call().ok()?.into_body().into_reader().take(limit).read_to_end(&mut out).ok()?;
    Some(out)
}
fn number(v: &str) -> Option<[u32; 3]> {
    let p: Vec<u32> = v.trim().split('.').map(str::parse).collect::<Result<_, _>>().ok()?;
    p.try_into().ok()
}

/// Tells the site how a check for updates is going (it asked with "vello-app://check").
fn tell(app: &AppHandle, how: &str) {
    if let Some(w) = app.get_webview_window("main") {
        let _ = w.eval(format!("window.dispatchEvent(new CustomEvent('vello-app', {{ detail: '{how}' }}))"));
    }
}

static LOOKING: Mutex<()> = Mutex::new(()); // one look at a time

/// Looks for a newer version, by itself or because someone pressed "Check for updates". True once it has asked to restart.
fn update(app: &AppHandle, by_hand: bool) -> Option<bool> {
    let Ok(_one) = LOOKING.try_lock() else {
        if by_hand {
            tell(app, "downloading");
        }
        return Some(false);
    };
    let found = look(app, by_hand);
    if by_hand && found != Some(true) {
        tell(app, if found.is_none() { "failed" } else { "latest" });
    }
    found
}

/// Downloads a newer version in the background, checks it arrived whole, and asks before restarting.
fn look(app: &AppHandle, by_hand: bool) -> Option<bool> {
    let list = String::from_utf8(fetch("latest.yml", 64 * 1024)?).ok()?;
    let read = |key: &str| list.lines().find_map(|l| l.strip_prefix(key)).map(|v| v.trim().trim_matches(['\'', '"']).to_string());
    let (version, sum) = (read("version:")?, read("sha512:")?);
    let now = app.package_info().version.to_string();
    if number(&version)? <= number(&now)? {
        return Some(false);
    }
    if by_hand {
        tell(app, "downloading");
    }
    let setup = fetch("Vello-Command-Setup.exe", 400 * 1024 * 1024)?;
    if base64::engine::general_purpose::STANDARD.encode(Sha512::digest(&setup)) != sum {
        return None;
    }
    let dir = app.path().app_local_data_dir().ok()?.join("update");
    std::fs::create_dir_all(&dir).ok()?;
    let file = dir.join("Vello-Command-Setup.exe");
    std::fs::write(&file, setup).ok()?;
    tell(app, "ready");
    let yes = unsafe {
        MessageBoxW(None, w!("A new version of the app is ready. It takes a few seconds and reopens by itself.\n\nRestart now?"), w!("Vello Command"), MB_YESNO | MB_ICONINFORMATION | MB_SETFOREGROUND)
    } == IDYES;
    if yes {
        const NO_WINDOW: u32 = 0x0800_0000;
        if Command::new(&file).args(["/S", "/UPDATE", "/R"]).creation_flags(NO_WINDOW).spawn().is_ok() {
            app.exit(0);
        }
    }
    Some(true)
}

fn main() {
    let keep = StateFlags::SIZE | StateFlags::POSITION | StateFlags::MAXIMIZED;
    tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _, _| {
            if let Some(w) = app.get_webview_window("main") {
                let _ = w.unminimize();
                let _ = w.show();
                let _ = w.set_focus();
            }
        }))
        .plugin(tauri_plugin_window_state::Builder::default().with_state_flags(keep).build())
        .setup(|app| {
            let win = open_window(app.handle())?;
            let handle = app.handle().clone();
            std::thread::spawn(move || {
                std::thread::sleep(Duration::from_secs(10));
                if win.url().is_ok_and(|u| u.path() == "/start.html") {
                    let _ = win.navigate(Url::parse(SITE).expect("site")); // the start screen never reported in
                }
                while update(&handle, false) != Some(true) {
                    std::thread::sleep(Duration::from_secs(6 * 60 * 60));
                }
            });
            Ok(())
        })
        .run(tauri::generate_context!())
        .expect("Vello Command could not start");
}
