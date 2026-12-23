//! Files that do not come through the page's own file picker: the right-click menu and the automatic folder.
//! The page can only read files handed to it here, and only writes new files; nothing is ever replaced.
use serde::{Deserialize, Serialize};
use std::{collections::{HashMap, HashSet}, fs::{self, File}, io::{Read, Seek, SeekFrom, Write}, path::{Path, PathBuf}, sync::Mutex, thread, time::Duration};
use tauri::{ipc::{InvokeBody, Request, Response}, AppHandle, Manager, State, WebviewWindow};
use tauri_plugin_opener::OpenerExt;

const KINDS: [&str; 18] = ["jpg", "jpeg", "png", "webp", "heic", "heif", "avif", "gif", "mp4", "mov", "m4v", "mkv", "webm", "mp3", "m4a", "wav", "flac", "pdf"];
#[derive(Default, Clone, Serialize, Deserialize)] #[serde(default)] pub struct Folder { simpan: Option<PathBuf>, otomatis: Option<PathBuf> }
struct Source { path: PathBuf, to: PathBuf }
#[derive(Default)] pub struct Berkas { sources: Mutex<Vec<Source>>, given: Mutex<usize>, open: Mutex<HashMap<u32, (File, PathBuf)>>, next: Mutex<u32>, done: Mutex<HashSet<PathBuf>>, folder: Mutex<Folder> }
#[derive(Serialize)] pub struct Entry { id: usize, nama: String, ukuran: u64 }

fn known(p: &Path) -> bool { p.extension().and_then(|e| e.to_str()).is_some_and(|e| KINDS.contains(&e.to_lowercase().as_str())) }
/// A new file that does not overwrite anything: "foto (2).jpg".
fn create(dir: &Path, name: &str) -> Result<(File, PathBuf), String> {
    let p = Path::new(Path::new(name).file_name().ok_or("nama")?); let (s, e) = (p.file_stem().unwrap_or_default().to_string_lossy(), p.extension().map(|e| format!(".{}", e.to_string_lossy())).unwrap_or_default());
    for n in 1..10000 {
        let q = dir.join(if n == 1 { format!("{s}{e}") } else { format!("{s} ({n}){e}") });
        match File::create_new(&q) { Ok(f) => return Ok((f, q)), Err(x) if x.kind() == std::io::ErrorKind::AlreadyExists => {} Err(x) => return Err(x.to_string()) }
    }
    Err("nama".into())
}
/// Explorer gives a copy its full size before the content is there, so ask for the file alone: that fails while anyone writes.
fn whole(p: &Path) -> bool {
    let mut o = fs::OpenOptions::new(); o.read(true);
    #[cfg(windows)] { use std::os::windows::fs::OpenOptionsExt; o.share_mode(0); }
    o.open(p).is_ok()
}
fn config(app: &AppHandle) -> Option<PathBuf> { Some(app.path().app_config_dir().ok()?.join("folder.json")) }
/// Puts files in the queue and tells the page.
fn push(app: &AppHandle, l: Vec<Source>) {
    if l.is_empty() { return; }
    app.state::<Berkas>().sources.lock().unwrap().extend(l);
    if let Some(w) = app.get_webview_window("main") { let _ = w.eval("window.aplikasi && aplikasi.ada()"); }
}
/// "--bersihkan <file>", as written in the right-click menu by the installer.
pub fn arguments(app: &AppHandle, args: &[String]) {
    let Some(i) = args.iter().position(|a| a == "--bersihkan") else { return };
    push(app, args[i + 1..].iter().map(PathBuf::from).filter(|p| p.is_absolute() && p.is_file() && known(p)).filter_map(|p| Some(Source { to: p.parent()?.to_path_buf(), path: p })).collect());
}
pub fn start(app: &AppHandle) {
    let b = app.state::<Berkas>();
    if let Some(f) = config(app).and_then(|p| fs::read(p).ok()).and_then(|d| serde_json::from_slice(&d).ok()) { *b.folder.lock().unwrap() = f; }
    #[cfg(feature = "uji")] if let Ok(d) = std::env::var("KUPAS_OTOMATIS") { b.folder.lock().unwrap().otomatis = Some(d.into()); }
    arguments(app, &std::env::args().collect::<Vec<_>>());
    let app = app.clone(); thread::spawn(move || watch(&app));
}
/// Files that arrive in the automatic folder while the app is open; what was already there is left alone.
fn watch(app: &AppHandle) {
    let (mut dir, mut seen, mut sizes) = (None::<PathBuf>, HashSet::<PathBuf>::new(), HashMap::<PathBuf, u64>::new());
    loop {
        let now = app.state::<Berkas>().folder.lock().unwrap().otomatis.clone();
        if let Some(d) = &now { if let Ok(l) = fs::read_dir(d) {
            let mut list: HashMap<PathBuf, u64> = l.flatten().filter_map(|e| { let (m, p) = (e.metadata().ok()?, e.path()); (m.is_file() && known(&p)).then_some((p, m.len())) }).collect();
            if dir != now { dir = now.clone(); seen = list.keys().cloned().collect(); sizes.clear(); }
            seen.retain(|p| list.contains_key(p));
            // results saved into this same folder are not new files
            { let b = app.state::<Berkas>(); seen.extend(b.done.lock().unwrap().iter().filter(|p| list.contains_key(*p)).cloned()); let open: HashSet<PathBuf> = b.open.lock().unwrap().values().map(|(_, p)| p.clone()).collect(); list.retain(|p, _| !open.contains(p)); }
            let fresh: HashMap<_, _> = list.into_iter().filter(|(p, _)| !seen.contains(p)).collect();
            // the size has settled and nobody is still writing
            let mut whole: Vec<_> = fresh.iter().filter(|(p, n)| **n > 0 && sizes.get(*p) == Some(*n) && whole(p)).map(|(p, _)| p.clone()).collect(); whole.sort();
            sizes = fresh; let to = d.join("Bersih");
            if !whole.is_empty() && fs::create_dir_all(&to).is_ok() { seen.extend(whole.iter().cloned()); push(app, whole.into_iter().map(|path| Source { path, to: to.clone() }).collect()); }
        } } else { dir = None; }
        thread::sleep(Duration::from_secs(2));
    }
}

#[tauri::command] pub fn antrean(b: State<Berkas>) -> Vec<Entry> {
    let (l, mut n) = (b.sources.lock().unwrap(), b.given.lock().unwrap());
    let r = l.iter().enumerate().skip(*n).map(|(id, s)| Entry { id, nama: s.path.file_name().unwrap_or_default().to_string_lossy().into(), ukuran: s.path.metadata().map(|m| m.len()).unwrap_or(0) }).collect();
    *n = l.len(); r
}
#[tauri::command(async)] pub fn baca(id: usize, dari: u64, b: State<Berkas>) -> Result<Response, String> {
    let p = b.sources.lock().unwrap().get(id).ok_or("id")?.path.clone(); let mut f = File::open(p).map_err(|e| e.to_string())?;
    f.seek(SeekFrom::Start(dari)).map_err(|e| e.to_string())?; let mut v = Vec::new(); f.take(8 << 20).read_to_end(&mut v).map_err(|e| e.to_string())?; Ok(Response::new(v))
}
/// Opens a new result file: next to its source, or in the chosen folder, or in Downloads.
#[tauri::command(async)] pub fn tulis_buka(nama: String, id: Option<usize>, app: AppHandle, b: State<Berkas>) -> Result<u32, String> {
    let dir = match id { Some(i) => b.sources.lock().unwrap().get(i).ok_or("id")?.to.clone(), None => match b.folder.lock().unwrap().simpan.clone() { Some(d) => d, None => app.path().download_dir().map_err(|e| e.to_string())? } };
    let f = create(&dir, &nama)?; let mut n = b.next.lock().unwrap(); *n += 1; b.open.lock().unwrap().insert(*n, f); Ok(*n)
}
#[tauri::command(async)] pub fn tulis(request: Request, b: State<Berkas>) -> Result<(), String> {
    let n: u32 = request.headers().get("nomor").and_then(|v| v.to_str().ok()).and_then(|v| v.parse().ok()).ok_or("nomor")?;
    let InvokeBody::Raw(d) = request.body() else { return Err("isi".into()) };
    b.open.lock().unwrap().get_mut(&n).ok_or("nomor")?.0.write_all(d).map_err(|e| e.to_string())
}
/// Finishes a result file; an unfinished one is removed again.
#[tauri::command(async)] pub fn tulis_tutup(nomor: u32, jadi: bool, b: State<Berkas>) -> Result<String, String> {
    let (f, p) = b.open.lock().unwrap().remove(&nomor).ok_or("nomor")?; let ok = jadi && f.sync_all().is_ok(); drop(f);
    if !ok { let _ = fs::remove_file(&p); return Err("batal".into()); }
    b.done.lock().unwrap().insert(p.clone()); Ok(p.to_string_lossy().into())
}
#[tauri::command] pub fn lihat(jalur: PathBuf, app: AppHandle, b: State<Berkas>) { if b.done.lock().unwrap().contains(&jalur) { let _ = app.opener().reveal_item_in_dir(jalur); } }
#[tauri::command(async)] pub fn folder(guna: String, aksi: String, window: WebviewWindow, app: AppHandle, b: State<Berkas>) -> Folder {
    let new = match aksi.as_str() { "pilih" => pick(&window).map(Some), "hapus" => Some(None), _ => None };
    let mut f = b.folder.lock().unwrap();
    if let Some(v) = new {
        match guna.as_str() { "simpan" => f.simpan = v, "otomatis" => f.otomatis = v, _ => {} }
        if let Some(p) = config(&app) { let _ = p.parent().map(fs::create_dir_all); let _ = fs::write(p, serde_json::to_vec(&*f).unwrap_or_default()); }
    }
    f.clone()
}
/// The normal Windows folder dialog.
#[cfg(windows)] fn pick(w: &WebviewWindow) -> Option<PathBuf> {
    #[cfg(feature = "uji")] if let Ok(d) = std::env::var("KUPAS_PILIH") { return Some(d.into()); }
    use windows::Win32::{Foundation::HWND, System::Com::{CoCreateInstance, CoInitializeEx, CoTaskMemFree, CLSCTX_INPROC_SERVER, COINIT_APARTMENTTHREADED}, UI::Shell::{FileOpenDialog, IFileOpenDialog, FOS_FORCEFILESYSTEM, FOS_PICKFOLDERS, SIGDN_FILESYSPATH}};
    let owner = w.hwnd().ok().map(|h| h.0 as isize);
    // a thread of its own: the dialog needs a single-threaded COM apartment
    thread::spawn(move || unsafe {
        let _ = CoInitializeEx(None, COINIT_APARTMENTTHREADED);
        let d: IFileOpenDialog = CoCreateInstance(&FileOpenDialog, None, CLSCTX_INPROC_SERVER).ok()?;
        d.SetOptions(d.GetOptions().ok()? | FOS_PICKFOLDERS | FOS_FORCEFILESYSTEM).ok()?; d.Show(owner.map(|h| HWND(h as *mut _))).ok()?;
        let p = d.GetResult().ok()?.GetDisplayName(SIGDN_FILESYSPATH).ok()?; let s = p.to_string().ok(); CoTaskMemFree(Some(p.0 as *const _)); s.map(PathBuf::from)
    }).join().ok().flatten()
}
#[cfg(not(windows))] fn pick(_: &WebviewWindow) -> Option<PathBuf> { std::env::var("KUPAS_PILIH").ok().map(Into::into) }

#[cfg(test)] mod tests {
    use super::*;
    #[test] fn names() {
        let d = tempfile::tempdir().unwrap(); let (_, a) = create(d.path(), "foto.jpg").unwrap(); let (_, b) = create(d.path(), "../foto.jpg").unwrap();
        assert_eq!((a, b), (d.path().join("foto.jpg"), d.path().join("foto (2).jpg"))); assert!(known(Path::new("A.JPG")) && !known(Path::new("a.exe")) && !known(Path::new("jpg")));
    }
}
