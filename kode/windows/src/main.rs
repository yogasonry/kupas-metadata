#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]
mod versi;
use tauri::{webview::{DownloadEvent, NewWindowResponse, PermissionKind, PermissionResponse}, AppHandle, Manager, State, WebviewUrl, WebviewWindow, WebviewWindowBuilder};
use tauri_plugin_opener::OpenerExt;
use versi::Versi;

const INSTAGRAM: &str = "https://www.instagram.com/yogasonry";

#[tauri::command] fn jendela(window: WebviewWindow, aksi: &str) -> tauri::Result<()> {
    match aksi {
        "kecil" => window.minimize(),
        "besar" => if window.is_maximized()? { window.unmaximize() } else { window.maximize() },
        "tutup" => window.close(),
        _ => Ok(()),
    }
}
#[tauri::command(async)] fn cek(app: AppHandle, v: State<Versi>) -> Option<String> { v.check(&app.package_info().version.to_string()) }
#[tauri::command(async)] fn unduh(v: State<Versi>) -> Result<(), String> { v.download() }
/// Test builds print what the test script reports; the released app ignores it.
#[tauri::command] fn catat(t: String) { if cfg!(feature = "uji") { println!("{t}"); } }
#[tauri::command] fn kemajuan(v: State<Versi>) -> u32 { v.percent() }
#[tauri::command] fn pasang(app: AppHandle, v: State<Versi>) -> Result<(), String> { v.install()?; app.exit(0); Ok(()) }

fn main() {
    tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _, _| { if let Some(w) = app.get_webview_window("main") { let _ = w.unminimize(); let _ = w.set_focus(); } }))
        .plugin(tauri_plugin_opener::init())
        .manage(Versi::default())
        .invoke_handler(tauri::generate_handler![catat, jendela, cek, unduh, kemajuan, pasang])
        .setup(|app| {
            #[cfg(feature = "uji")] let extra = std::env::var("KUPAS_SKRIP").ok().and_then(|p| std::fs::read_to_string(p).ok()).unwrap_or_default();
            #[cfg(not(feature = "uji"))] let extra = String::new();
            let (link, save) = (app.handle().clone(), app.handle().clone());
            // No system title bar: the page draws its own strip, Windows keeps the shadow, rounded corners and resizing.
            let window = WebviewWindowBuilder::new(app, "main", WebviewUrl::App("index.html".into()))
                .title("Kupas Metadata").inner_size(780.0, 760.0).min_inner_size(480.0, 440.0).prevent_overflow_with_margin(tauri::LogicalSize::new(16.0, 16.0)).center().decorations(false).shadow(true)
                .disable_drag_drop_handler()                                        // the page handles dropped files itself
                .initialization_script(include_str!("jembatan.js")).initialization_script(extra)
                .on_navigation(|u| u.scheme() == "tauri" || u.host_str() == Some("tauri.localhost"))
                .on_new_window(move |u, _| { if u.as_str() == INSTAGRAM { let _ = link.opener().open_url(INSTAGRAM, None::<&str>); } NewWindowResponse::Deny })
                // Saving several files at once counts as automatic downloads; the app needs no other permission.
                .on_permission_request(|_, k| if matches!(k, PermissionKind::AutomaticDownloads) { PermissionResponse::Allow } else { PermissionResponse::Deny })
                // Saved files go to Downloads and are shown in the folder.
                .on_download(move |_, e| {
                    match e {
                        DownloadEvent::Requested { destination, .. } => if let (Some(n), Ok(d)) = (destination.file_name().map(|n| n.to_owned()), save.path().download_dir()) { *destination = free(&d, &n.to_string_lossy()); },
                        DownloadEvent::Finished { path: Some(p), success: true, .. } => { let _ = save.opener().reveal_item_in_dir(p); }
                        _ => {}
                    }
                    true
                })
                ;
            // Test builds pass the debugging port on themselves.
            #[cfg(feature = "uji")] let window = match std::env::var("KUPAS_ARGUMEN") { Ok(a) => window.additional_browser_args(&a), _ => window };
            window.build()?;
            Ok(())
        })
        .run(tauri::generate_context!()).expect("Kupas Metadata tidak bisa dibuka");
}
/// A name that does not overwrite anything: "foto (2).jpg".
fn free(dir: &std::path::Path, name: &str) -> std::path::PathBuf {
    let p = std::path::Path::new(name); let (s, e) = (p.file_stem().unwrap_or_default().to_string_lossy(), p.extension().map(|e| format!(".{}", e.to_string_lossy())).unwrap_or_default());
    (1..).map(|n| dir.join(if n == 1 { format!("{s}{e}") } else { format!("{s} ({n}){e}") })).find(|p| !p.exists()).unwrap()
}
