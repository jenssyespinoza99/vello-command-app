# Vello Command app

The Windows and Mac app for Vello Command: its own window around the live site, so every site update shows up by itself.

It uses the browser engine the computer already has (WebView2 on Windows, WebKit on Mac), which keeps the download small.

- `windows/`: the Windows app (Rust, Tauri). It finds new versions of itself on the Releases page.
- `mac/`: the Mac app (Swift). It offers the download when there is a new version.
- `ui/`: the start and offline screens.
- `test/`: what the installed Windows app is checked against.

Every push to `main` builds, installs and checks both apps on a real PC and a real Mac, then puts them on the Releases page.

There are no keys, passwords or company data in this project or in the app. Sign-in happens on the site.
