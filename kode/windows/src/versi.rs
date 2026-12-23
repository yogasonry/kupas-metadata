//! Updates: asks GitHub for the newest release when the app opens. Nothing about the user's files is sent.
//! The installer only runs if its size and SHA-256 match what GitHub lists for that release.
use serde::Deserialize;
use sha2::{Digest, Sha256};
use std::{fs::File, io::{Read, Write}, path::PathBuf, sync::{atomic::{AtomicU32, Ordering}, Mutex}, time::Duration};

const FILE: &str = "Kupas-Metadata-Windows.exe";
#[derive(Deserialize)] struct Release { tag_name: String, assets: Vec<Asset> }
#[derive(Deserialize)] struct Asset { name: String, size: u64, digest: Option<String>, browser_download_url: String }
#[derive(Clone)] struct Found { url: String, size: u64, sum: String }
#[derive(Default)] pub struct Versi { found: Mutex<Option<Found>>, ready: Mutex<Option<PathBuf>>, busy: Mutex<()>, percent: AtomicU32 }

fn source() -> (String, String) {
    #[cfg(feature = "uji")] if let Ok(u) = std::env::var("KUPAS_UJI") { let from = u.trim_end_matches("latest").to_string(); return (u, from); }
    ("https://api.github.com/repos/yogasonry/kupas-metadata/releases/latest".into(), "https://github.com/yogasonry/kupas-metadata/releases/download/".into())
}
fn agent(limit: Option<Duration>) -> ureq::Agent {
    use ureq::tls::{RootCerts, TlsConfig, TlsProvider};
    ureq::Agent::config_builder().user_agent("KupasMetadata").timeout_connect(Some(Duration::from_secs(15))).timeout_global(limit)
        .tls_config(TlsConfig::builder().provider(TlsProvider::NativeTls).root_certs(RootCerts::PlatformVerifier).build()).build().into()
}
fn parse(v: &str) -> Option<[u32; 3]> {
    let p: Vec<_> = v.split('.').map(|x| x.parse().ok()).collect::<Option<_>>()?;
    if !(2..=3).contains(&p.len()) { return None; }
    Some([p[0], p[1], *p.get(2).unwrap_or(&0)])
}
impl Versi {
    /// The newer version, or nothing if this is the newest. An error means GitHub could not be asked.
    pub fn check(&self, current: &str) -> Result<Option<String>, String> { self.ask(current).ok_or_else(|| "cek".into()) }
    fn ask(&self, current: &str) -> Option<Option<String>> {
        let (latest, from) = source();
        let body = agent(Some(Duration::from_secs(15))).get(&latest).header("Accept", "application/vnd.github+json").call().ok()?.body_mut().read_to_string().ok()?;
        let r: Release = serde_json::from_str(&body).ok()?;
        let v = r.tag_name.strip_prefix('v')?.to_string();
        if parse(&v)? <= parse(current)? { return Some(None); }
        let a = r.assets.into_iter().find(|a| a.name == FILE)?;
        let sum = a.digest?.strip_prefix("sha256:")?.to_string();
        if sum.len() != 64 || !a.browser_download_url.starts_with(&from) { return None; }
        *self.found.lock().unwrap() = Some(Found { url: a.browser_download_url, size: a.size, sum });
        Some(Some(v))
    }
    pub fn percent(&self) -> u32 { self.percent.load(Ordering::Relaxed) }
    pub fn download(&self) -> Result<(), String> {
        let _one = self.busy.try_lock().map_err(|_| "busy")?;
        if self.ready.lock().unwrap().is_some() { return Ok(()); }
        let f = self.found.lock().unwrap().clone().ok_or("none")?;
        self.percent.store(0, Ordering::Relaxed);
        let e = |x: &dyn std::fmt::Display| x.to_string();
        let mut res = agent(None).get(&f.url).call().map_err(|x| e(&x))?;
        let dir = tempfile::Builder::new().prefix("kupas-").tempdir().map_err(|x| e(&x))?;       // removed again on any error
        let path = dir.path().join(FILE);
        let (mut out, mut hash, mut n, mut buf) = (File::create_new(&path).map_err(|x| e(&x))?, Sha256::new(), 0u64, vec![0u8; 1 << 16]);
        let mut body = res.body_mut().as_reader();
        loop {
            let k = body.read(&mut buf).map_err(|x| e(&x))?; if k == 0 { break; }
            n += k as u64; if n > f.size { return Err("size".into()); }
            hash.update(&buf[..k]); out.write_all(&buf[..k]).map_err(|x| e(&x))?;
            self.percent.store((n * 100 / f.size) as u32, Ordering::Relaxed);
        }
        out.sync_all().map_err(|x| e(&x))?; drop(out);
        let sum: String = hash.finalize().iter().map(|b| format!("{b:02x}")).collect();
        if n != f.size || sum != f.sum { return Err("checksum".into()); }
        let _ = dir.keep(); *self.ready.lock().unwrap() = Some(path);
        Ok(())
    }
    /// Starts the installer; the app must close right after.
    pub fn install(&self) -> Result<(), String> {
        let p = self.ready.lock().unwrap().clone().ok_or("none")?;
        std::process::Command::new(p).args(["/P", "/R", "/UPDATE"]).spawn().map(|_| ()).map_err(|e| e.to_string())
    }
}
#[cfg(test)] mod tests {
    use super::parse;
    #[test] fn order() { assert!(parse("2.10") > parse("2.9.9")); assert!(parse("2.4") == parse("2.4.0")); assert!(parse("2.x").is_none() && parse("3").is_none()); }
}
