use crate::{
    files,
    inventory::{self, Rec},
    Pair, R,
};
use percent_encoding::{utf8_percent_encode, NON_ALPHANUMERIC};
use regex::Regex;
use serde_json::Value as J;
use sha2::{Digest, Sha256};
use std::{
    collections::{BTreeMap, BTreeSet, HashMap},
    env,
    fs::File,
    io::{self, BufReader, Write},
    path::{Path, PathBuf},
    process::{Command, Stdio},
    sync::{Arc, LazyLock, Mutex, OnceLock},
};
const CATALOG: &str =
    "https://raw.githubusercontent.com/layday/instawow-data/data/base-catalogue-v8.compact.json";
const CAP: u64 = 512 * 1024 * 1024;
type Cell<T> = Arc<OnceLock<Result<T, String>>>;
type Cache<T> = Mutex<HashMap<String, Cell<T>>>;
fn cached<T: Clone>(cache: &Cache<T>, k: &str, make: impl FnOnce() -> R<T>) -> R<T> {
    let c = cache.lock().unwrap().entry(k.into()).or_default().clone();
    let v = c.get_or_init(|| make().map_err(|e| e.to_string()));
    v.clone().map_err(Into::into)
}
fn host(url: &str) -> &str {
    url.strip_prefix("https://")
        .and_then(|s| s.split(['/', '?', '#']).next())
        .unwrap_or("")
}
fn https(url: &str, allowed: &[&str]) -> R<String> {
    ensure!(
        allowed.iter().any(|h| host(url).eq_ignore_ascii_case(h)),
        "download_host"
    );
    Ok(url.into())
}
fn syscurl() -> PathBuf {
    PathBuf::from(env::var_os("SystemRoot").unwrap_or_else(|| "C:\\Windows".into()))
        .join("System32/curl.exe")
}
fn get(url: &str, out: Option<&Path>, cap: u64, token: Option<&str>) -> R<Vec<u8>> {
    ensure!(!host(url).is_empty(), "download_host");
    let mut c = Command::new(syscurl());
    c.env_remove("WAGO_API_TOKEN").args([
        "--disable",
        "--globoff",
        "--fail",
        "--silent",
        "--show-error",
        "--proto",
        "=https",
        "--proto-redir",
        "=https",
        "--connect-timeout",
        "8",
        "--max-time",
        if out.is_some() { "180" } else { "12" },
        "--max-filesize",
        &cap.to_string(),
    ]);
    if token.is_none() {
        c.arg("--location");
    } else {
        c.args(["--header", "@-", "--header", "Accept: application/json"]);
        c.stdin(Stdio::piped());
    }
    if let Some(p) = out {
        c.args(["--retry", "2", "--output"]).arg(p);
    }
    c.arg("--")
        .arg(url)
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    if let Some(t) = token {
        ensure!(!t.contains(['\n', '\r']), "wago_key")
    }
    let mut child = c.spawn()?;
    if let Some(t) = token {
        writeln!(
            child.stdin.take().ok_or("stdin")?,
            "Authorization: Bearer {t}"
        )?
    }
    let o = child.wait_with_output()?;
    ensure!(
        o.status.success(),
        "network",
        o.status.code().unwrap_or(-1),
        host(url)
    );
    ensure!(o.stdout.len() as u64 <= cap, "download_size");
    Ok(o.stdout)
}
fn arr(j: &J) -> R<&Vec<J>> {
    j.as_array().ok_or_else(|| tr!("bad_source").into())
}
fn st<'a>(j: &'a J, key: &str) -> R<&'a str> {
    j[key].as_str().ok_or_else(|| tr!("bad_source").into())
}
fn id(j: &J) -> Option<String> {
    j.as_u64()
        .map(|n| n.to_string())
        .or_else(|| j.as_str().map(str::to_owned))
}
#[derive(Debug, Clone)]
pub struct Asset {
    pub url: String,
    size: Option<u64>,
    digest: Option<String>,
    label: String,
}
#[derive(Clone, Debug)]
pub struct Decision {
    pub state: &'static str,
    pub v: String,
    pub source: Pair,
    pub arc: Option<PathBuf>,
}
pub fn label(p: &str) -> &str {
    match p {
        "github" => "GitHub",
        "wowi" => "WoWInterface",
        "wago" => "Wago",
        "curse" => "CurseForge",
        _ => p,
    }
}
pub fn version(v: &str) -> Option<Vec<u64>> {
    static RE: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r"(?i)^(?:plater-)?[vr]?([0-9]+(?:\.[0-9]+)*)(?:[-_](?:forever|camelot|release|stable))*$").unwrap()
    });
    let cap = RE.captures(v.trim())?;
    let mut parts = cap[1]
        .split('.')
        .map(|x| x.parse().ok())
        .collect::<Option<Vec<_>>>()?;
    while parts.len() > 1 && parts.last() == Some(&0) {
        parts.pop();
    }
    Some(parts)
}
fn file_version(s: &str) -> Option<String> {
    static RE: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r"(?i)([0-9]+(?:\.[0-9]+)*)(?:[-_.](?:forever|camelot|release|stable))*\.zip$")
            .unwrap()
    });
    RE.captures(s).map(|cap| cap[1].to_owned())
}
pub struct Client {
    dir: tempfile::TempDir,
    meta: Cache<Arc<J>>,
    files: Cache<PathBuf>,
    catalog: OnceLock<Result<BTreeMap<String, BTreeSet<Pair>>, String>>,
}
impl Client {
    pub fn new() -> R<Self> {
        Ok(Self {
            dir: tempfile::Builder::new().prefix("WoWForever-").tempdir()?,
            meta: Mutex::default(),
            files: Mutex::default(),
            catalog: OnceLock::new(),
        })
    }
    fn json(&self, url: &str, token: Option<&str>) -> R<Arc<J>> {
        cached(&self.meta, url, || {
            Ok(Arc::new(serde_json::from_slice(&get(
                url,
                None,
                if token.is_some() { 8 << 20 } else { 32 << 20 },
                token,
            )?)?))
        })
    }
    fn curse(&self, ident: &str, game: &str) -> R<Vec<J>> {
        let numeric = ident.bytes().all(|c| c.is_ascii_digit());
        let url = format!(
            "https://api.cfwidget.com/{}",
            if numeric {
                ident.into()
            } else {
                format!("wow/addons/{ident}")
            }
        );
        let j = self.json(&url, None)?;
        if numeric {
            ensure!(id(&j["id"]).as_deref() == Some(ident), "cf_project")
        } else {
            ensure!(
                inventory::from_url(j["urls"]["curseforge"].as_str().unwrap_or(""))?
                    == Some(("curse".into(), ident.into())),
                "cf_project"
            )
        }
        let mut v = arr(&j["files"])?
            .iter()
            .filter(|x| {
                x["type"] == "release"
                    && x["versions"]
                        .as_array()
                        .is_some_and(|a| a.iter().any(|v| v == game))
                    && x["name"].as_str().is_some_and(|s| {
                        s.to_ascii_lowercase().ends_with(".zip")
                            && !s.to_ascii_lowercase().contains("nolib")
                    })
            })
            .cloned()
            .collect::<Vec<_>>();
        v.sort_by(|a, b| {
            (b["uploaded_at"].as_str(), b["id"].as_u64())
                .cmp(&(a["uploaded_at"].as_str(), a["id"].as_u64()))
        });
        Ok(v)
    }
    fn cf_asset(f: &J) -> R<Asset> {
        let i = f["id"].as_u64().ok_or_else(|| tr!("bad_source"))?;
        let name = st(f, "name")?;
        ensure!(files::component(name), "archive_name");
        const ENCODE: &percent_encoding::AsciiSet = &NON_ALPHANUMERIC
            .remove(b'.')
            .remove(b'-')
            .remove(b'_')
            .remove(b'~');
        let quoted = utf8_percent_encode(name, ENCODE);
        Ok(Asset {
            url: format!(
                "https://edge.forgecdn.net/files/{}/{}/{}",
                i / 1000,
                i % 1000,
                quoted
            ),
            size: Some(f["filesize"].as_u64().ok_or_else(|| tr!("download_size"))?),
            digest: None,
            label: file_version(name)
                .or_else(|| file_version(&format!("{}.zip", f["display"].as_str().unwrap_or(""))))
                .unwrap_or_default(),
        })
    }
    fn stable(&self, k: &str, reference: &Pair, game: &str) -> R<Asset> {
        let (p, slug) = reference;
        match p.as_str() {
            "curse" => Self::cf_asset(
                self.curse(slug, game)?
                    .first()
                    .ok_or_else(|| tr!("cf_release", game))?,
            ),
            "wago" => {
                let t = env::var("WAGO_API_TOKEN").unwrap_or_default();
                ensure!(!t.is_empty(), "wago_key");
                let j = self.json(
                    &format!(
                        "https://addons.wago.io/api/external/addons/{slug}?game_version=forever"
                    ),
                    Some(&t),
                )?;
                ensure!(j["id"].as_str() == Some(slug), "wago_project");
                let a = &j["recent_release"]["stable"];
                ensure!(
                    a.is_object() && a["stability"].as_str().unwrap_or("stable") == "stable",
                    "wago_release"
                );
                Ok(Asset {
                    url: https(st(a, "download_link")?, &["addons.wago.io", "cdn.wago.io"])?,
                    size: None,
                    digest: None,
                    label: st(a, "label")?.into(),
                })
            }
            "wowi" => {
                let j = self.json(
                    &format!("https://api.mmoui.com/v3/game/WOW/filedetails/{slug}.json"),
                    None,
                )?;
                let a = arr(&j)?
                    .iter()
                    .find(|f| id(&f["UID"]).as_deref() == Some(slug))
                    .ok_or_else(|| tr!("wowi_file"))?;
                ensure!(
                    a["UIPending"].is_null()
                        || id(&a["UIPending"]).as_deref() == Some("0")
                        || a["UIPending"] == false,
                    "wowi_file"
                );
                Ok(Asset {
                    url: https(
                        st(a, "UIDownload")?,
                        &[
                            "cdn.wowinterface.com",
                            "www.wowinterface.com",
                            "wowinterface.com",
                            "cdn.mmoui.com",
                        ],
                    )?,
                    size: None,
                    digest: a["UIMD5"]
                        .as_str()
                        .filter(|v| !v.is_empty())
                        .map(|v| format!("md5:{v}")),
                    label: st(a, "UIVersion")?.into(),
                })
            }
            "github" => {
                let pinned = k == "Polestar" && slug == inventory::POLESTAR;
                let endpoint = if pinned {
                    format!(
                        "https://api.github.com/repositories/{}/releases/latest",
                        inventory::POLESTAR_REPO_ID
                    )
                } else {
                    format!("https://api.github.com/repos/{slug}/releases/latest")
                };
                let j = self.json(&endpoint, None)?;
                ensure!(
                    j["draft"] == false && j["prerelease"] == false,
                    "gh_unstable"
                );
                let canonical = release_repo(&j)?;
                if !pinned && canonical != *slug {
                    // Confirm a transfer with repository metadata from the originally requested GitHub endpoint.
                    let original =
                        self.json(&format!("https://api.github.com/repos/{slug}"), None)?;
                    ensure!(
                        original["full_name"]
                            .as_str()
                            .is_some_and(|s| s.eq_ignore_ascii_case(&canonical)),
                        "gh_url"
                    );
                }
                github(k, slug, &canonical, &j)
            }
            _ => Err(tr!("bad_source").into()),
        }
    }
    fn acquire(&self, a: &Asset) -> R<PathBuf> {
        cached(&self.files, &a.url, || {
            let cap = a.size.unwrap_or(CAP);
            ensure!(cap > 0 && cap <= CAP, "download_size");
            let p = self
                .dir
                .path()
                .join(format!("{:x}.zip", Sha256::digest(a.url.as_bytes())));
            let temp = tempfile::NamedTempFile::new_in(self.dir.path())?;
            get(&a.url, Some(temp.path()), cap, None)?;
            let len = temp.as_file().metadata()?.len();
            ensure!(
                len > 0 && len <= cap && a.size.is_none_or(|n| n == len),
                "download_incomplete"
            );
            if let Some(digest) = &a.digest {
                let (alg, h) = digest.split_once(':').ok_or_else(|| tr!("hash_algo"))?;
                let actual = match alg {
                    "sha256" => files::hash(temp.path())?,
                    "md5" => {
                        let mut h = md5::Md5::new();
                        io::copy(&mut BufReader::new(File::open(temp.path())?), &mut h)?;
                        format!("{:x}", h.finalize())
                    }
                    _ => return Err(tr!("hash_algo").into()),
                };
                ensure!(h.eq_ignore_ascii_case(&actual), "hash_bad")
            }
            temp.persist(&p)?;
            Ok(p)
        })
    }
    fn catalogue(&self) -> R<&BTreeMap<String, BTreeSet<Pair>>> {
        self.catalog
            .get_or_init(|| {
                (|| -> R<_> {
                    let j = self.json(CATALOG, None)?;
                    let mut out = BTreeMap::<String, BTreeSet<Pair>>::new();
                    for row in arr(&j["entries"])? {
                        if row["source"] != "curse"
                            || !row["game_flavours"]
                                .as_array()
                                .is_some_and(|v| v.iter().any(|e| e == "forever_classic"))
                        {
                            continue;
                        }
                        if let Some(i) = id(&row["id"]) {
                            let rf = inventory::source("curse", &i)?;
                            if let Some(groups) = row["folders"].as_array() {
                                for g in groups {
                                    if let Some(ns) = g.as_array() {
                                        for name in ns.iter().filter_map(J::as_str) {
                                            out.entry(name.to_lowercase())
                                                .or_default()
                                                .insert(rf.clone());
                                        }
                                    }
                                }
                            }
                        }
                    }
                    Ok(out)
                })()
                .map_err(|e| e.to_string())
            })
            .as_ref()
            .map_err(|e| e.clone().into())
    }
    fn prove(&self, folder: &Path, k: &str, v: &str, game: &str) -> R<Pair> {
        let set = self
            .catalogue()?
            .get(&k.to_lowercase())
            .ok_or_else(|| tr!("no_source"))?;
        ensure!(set.len() == 1, "ambiguous_name");
        let rf = set.first().unwrap();
        let vs = version(v).ok_or_else(|| tr!("local_version"))?;
        let mut tries = 0;
        for f in self.curse(&rf.1, game)? {
            let a = Self::cf_asset(&f)?;
            if version(&a.label).as_ref() != Some(&vs) {
                continue;
            }
            if files::identical(&self.acquire(&a)?, folder)? {
                return Ok(rf.clone());
            }
            tries += 1;
            if tries == 3 {
                break;
            }
        }
        Err(tr!("unproven", format!("{}:{}", rf.0, rf.1)).into())
    }
    pub fn inspect(
        &self,
        k: &str,
        r: &Rec,
        refs: &[Pair],
        root: &Path,
        game: &str,
        iface: &str,
        downloading: impl Fn(bool),
    ) -> R<Decision> {
        let local = version(&r.v)
            .ok_or_else(|| tr!("local_detail", r.v.chars().take(100).collect::<String>()))?;
        let refs = if refs.is_empty() {
            vec![self.prove(&root.join(k), k, &r.v, game)?]
        } else {
            refs.to_vec()
        };
        let mut valid = vec![];
        let mut errors = vec![];
        for rf in &refs {
            if rf.0 == "wago"
                && refs.len() > 1
                && env::var("WAGO_API_TOKEN").unwrap_or_default().is_empty()
            {
                continue;
            }
            let item = (|| -> R<_> {
                let a = self.stable(k, rf, game)?;
                let mut remote = version(&a.label);
                let mut arc = None;
                let mut v = r.v.clone();
                if remote
                    .as_ref()
                    .is_none_or(|v| v > &local || (v == &local && !r.ok))
                {
                    downloading(true);
                    let file = self.acquire(&a);
                    downloading(false);
                    let file = file?;
                    let new = files::archive_manifest(&file, k, iface)?;
                    ensure!(new.ok, "bad_flavor");
                    remote = Some(version(&new.v).ok_or_else(|| tr!("remote_version"))?);
                    let authors = |rec: &Rec| {
                        rec.vals("author")
                            .map(|v| v.trim().to_lowercase())
                            .filter(|v| !v.is_empty())
                            .collect::<BTreeSet<_>>()
                    };
                    let (b, c) = (authors(r), authors(&new));
                    ensure!(b.is_empty() || c.is_empty() || b == c, "different_author");
                    v = new.v;
                    arc = Some(file)
                }
                let remote = remote.unwrap();
                let state = if remote > local || (remote == local && !r.ok) {
                    "update"
                } else if remote < local {
                    "ahead"
                } else {
                    "current"
                };
                Ok((
                    remote,
                    Decision {
                        state,
                        v,
                        source: rf.clone(),
                        arc,
                    },
                ))
            })();
            match item {
                Ok(d) => valid.push(d),
                Err(e) => errors.push(format!("{} — {e}", label(&rf.0))),
            }
        }
        let mut best = None;
        for d in valid {
            if best.as_ref().is_none_or(|b: &(Vec<u64>, Decision)| {
                (&d.0, d.1.state == "update") > (&b.0, b.1.state == "update")
            }) {
                best = Some(d)
            }
        }
        best.map(|d| d.1).ok_or_else(|| {
            if errors.is_empty() {
                tr!("no_sources").into()
            } else {
                errors.join(" | ").into()
            }
        })
    }
}
fn release_repo(j: &J) -> R<String> {
    let release_id = j["id"]
        .as_u64()
        .filter(|n| *n > 0)
        .ok_or_else(|| tr!("gh_url"))?;
    let suffix = format!("/releases/{release_id}");
    let repo = j["url"]
        .as_str()
        .and_then(|u| u.strip_prefix("https://api.github.com/repos/"))
        .and_then(|s| s.strip_suffix(&suffix))
        .ok_or_else(|| tr!("gh_url"))?;
    let (_, normalized) = inventory::source("github", repo)?;
    ensure!(
        repo.eq_ignore_ascii_case(&normalized)
            || (repo.eq_ignore_ascii_case("fitzforge/polestar")
                && normalized == inventory::POLESTAR),
        "gh_url"
    );
    Ok(repo.to_ascii_lowercase())
}

fn github(k: &str, repo: &str, canonical: &str, j: &J) -> R<Asset> {
    let mut a = arr(&j["assets"])?
        .iter()
        .filter(|x| {
            x["name"].as_str().is_some_and(|s| {
                s.to_ascii_lowercase().ends_with(".zip")
                    && !s.to_ascii_lowercase().contains("nolib")
            })
        })
        .collect::<Vec<_>>();
    let special = match (k, repo) {
        ("DBM-Core", "deadlybossmods/deadlybossmods") => Some(r"(?i)^DBM-Core-[\d.]+\.zip$"),
        ("QuestieDB", "questie/questiedb") => Some(r"(?i)^QuestieDB-[\d.]+-Forever\.zip$"),
        ("Polestar", inventory::POLESTAR) => Some(r"(?i)^Polestar-[\d.]+\.zip$"),
        _ => None,
    };
    if let Some(re) = special {
        let re = Regex::new(re)?;
        a.retain(|v| re.is_match(v["name"].as_str().unwrap()))
    } else {
        let has = |v: &J, words: &[&str]| {
            v["name"]
                .as_str()
                .unwrap()
                .split(['-', '_', '.', ' '])
                .any(|s| words.iter().any(|w| w.eq_ignore_ascii_case(s)))
        };
        if a.iter().any(|v| has(v, &["forever", "camelot"])) {
            a.retain(|v| has(v, &["forever", "camelot"]))
        } else {
            a.retain(|v| {
                !has(
                    v,
                    &[
                        "retail", "mainline", "classic", "era", "vanilla", "mists", "wrath", "b",
                        "bc", "bcc", "tbc", "cata", "wotlk", "mop",
                    ],
                )
            })
        }
        if a.len() > 1 {
            let key = k.to_lowercase();
            a.retain(|v| {
                v["name"]
                    .as_str()
                    .unwrap()
                    .to_lowercase()
                    .strip_prefix(&key)
                    .is_some_and(|s| s.is_empty() || s.starts_with(['-', '_', '.', ' ']))
            })
        }
    }
    ensure!(a.len() == 1, "gh_asset", k);
    let a = a[0];
    let url = st(a, "browser_download_url")?;
    let prefix = format!("https://github.com/{canonical}/releases/download/");
    ensure!(
        url.get(..prefix.len())
            .is_some_and(|p| p.eq_ignore_ascii_case(&prefix)),
        "gh_url"
    );
    let path = &url[prefix.len()..];
    let (tag, filename) = path.rsplit_once('/').ok_or_else(|| tr!("gh_url"))?;
    let tag = percent_encoding::percent_decode_str(tag).decode_utf8()?;
    let filename = percent_encoding::percent_decode_str(filename).decode_utf8()?;
    ensure!(
        !path.contains(['?', '#', '\\'])
            && !tag.is_empty()
            && tag == st(j, "tag_name")?
            && tag
                .split('/')
                .all(|c| !c.is_empty() && c != "." && c != "..")
            && !tag.contains('\\')
            && files::component(&filename)
            && filename == st(a, "name")?,
        "gh_url"
    );
    Ok(Asset {
        url: url.into(),
        size: Some(a["size"].as_u64().ok_or_else(|| tr!("download_size"))?),
        digest: a["digest"].as_str().map(str::to_owned),
        label: file_version(st(a, "name")?)
            .unwrap_or_else(|| j["tag_name"].as_str().unwrap_or("").into()),
    })
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn versions() {
        assert!(version("6.13.0") > version("6.9.4"));
        assert_eq!(version("Plater-v664-Forever"), Some(vec![664]));
        assert_eq!(version("beta"), None);
        assert_eq!(
            file_version("Addon-1.10-forever.zip").as_deref(),
            Some("1.10")
        )
    }
    #[test]
    fn ambiguity() {
        let j = serde_json::json!({"assets":[{"name":"A-Forever.zip"},{"name":"B-Forever.zip"}]});
        assert!(github("Demo", "owner/demo", "owner/demo", &j).is_err());
    }
    #[test]
    fn authorized_hosts() {
        assert!(https(
            "https://cdn.wowinterface.com.bad/x",
            &["cdn.wowinterface.com"]
        )
        .is_err())
    }
}

#[cfg(test)]
mod provider_tests {
    use super::*;
    fn seed(c: &Client, url: &str, j: J) {
        let cell: Cell<Arc<J>> = Arc::new(OnceLock::new());
        cell.set(Ok(Arc::new(j))).unwrap();
        c.meta.lock().unwrap().insert(url.into(), cell);
    }
    fn sample_release(repo: &str, file: &str) -> J {
        let tag = "v0.4.5.1";
        serde_json::json!({"id":476399053,"url":format!("https://api.github.com/repos/{repo}/releases/476399053"),"tag_name":tag,
            "draft":false,"prerelease":false,"assets":[{"name":file,"size":12,"browser_download_url":format!("https://github.com/{repo}/releases/download/{tag}/{file}")}]})
    }
    #[test]
    fn transferred_polestar_uses_repository_id_and_main_package() {
        let c = Client::new().unwrap();
        let mut j = sample_release("Polestar-Guides/polestar", "Polestar-0.4.5.1.zip");
        j["assets"]
            .as_array_mut()
            .unwrap()
            .push(serde_json::json!({"name":"Polestar_Recorder-0.4.5.1.zip"}));
        seed(
            &c,
            "https://api.github.com/repositories/1417882268/releases/latest",
            j,
        );
        for id in ["fitzforge/polestar", "Polestar-Guides/polestar"] {
            let rf = inventory::source("github", id).unwrap();
            let a = c.stable("Polestar", &rf, "1.60.1").unwrap();
            assert!(a.url.ends_with("/Polestar-0.4.5.1.zip"));
            assert_eq!(a.label, "0.4.5.1");
        }
    }
    #[test]
    fn transfer_needs_matching_github_metadata() {
        let c = Client::new().unwrap();
        let rf = inventory::source("github", "old/project").unwrap();
        seed(
            &c,
            "https://api.github.com/repos/old/project/releases/latest",
            sample_release("new/project", "Project-2.zip"),
        );
        let url = "https://api.github.com/repos/old/project";
        seed(&c, url, serde_json::json!({"full_name":"another/project"}));
        assert!(c.stable("Project", &rf, "1.60.1").is_err());
        seed(&c, url, serde_json::json!({"full_name":"new/project"}));
        assert!(c.stable("Project", &rf, "1.60.1").is_ok());
    }
    #[test]
    fn download_requires_matching_repository_tag_and_filename() {
        let mut j = sample_release("new/project", "Project-2.zip");
        for wrong in [
            "https://github.com/other/project/releases/download/v0.4.5.1/Project-2.zip",
            "https://github.com/new/project/releases/download/other/Project-2.zip",
            "https://github.com/new/project/releases/download/v0.4.5.1/Other.zip",
        ] {
            j["assets"][0]["browser_download_url"] = wrong.into();
            assert!(github("Project", "old/project", "new/project", &j).is_err());
        }
    }
    #[test]
    fn wowinterface_matches_requested_project() {
        let c = Client::new().unwrap();
        let data = serde_json::json!([{"UID":"5995","UIPending":"0","UIDownload":"https://cdn.wowinterface.com/downloads/getfile.php?id=5995","UIFileName":"BugSack-v12.1.10.zip","UIVersion":"v12.1.10"}]);
        seed(
            &c,
            "https://api.mmoui.com/v3/game/WOW/filedetails/5995.json",
            data.clone(),
        );
        assert_eq!(
            c.stable("BugSack", &("wowi".into(), "5995".into()), "1.60.1")
                .unwrap()
                .label,
            "v12.1.10"
        );
        seed(
            &c,
            "https://api.mmoui.com/v3/game/WOW/filedetails/5996.json",
            data,
        );
        assert!(c
            .stable("BugSack", &("wowi".into(), "5996".into()), "1.60.1")
            .is_err());
    }
    #[test]
    fn wago_stable_forever_contract() {
        // Isolate the simulated key. No credentials or live Wago service are needed by tests.
        if env::var_os("WOW_UPDATER_WAGO_CONTRACT_CHILD").is_none() {
            let status = Command::new(env::current_exe().unwrap())
                .args([
                    "--exact",
                    "sources::provider_tests::wago_stable_forever_contract",
                ])
                .env("WOW_UPDATER_WAGO_CONTRACT_CHILD", "1")
                .env("WAGO_API_TOKEN", "test-only")
                .status()
                .unwrap();
            assert!(status.success());
            return;
        }
        let c = Client::new().unwrap();
        let key = "abcdefgh";
        let url = format!("https://addons.wago.io/api/external/addons/{key}?game_version=forever");
        seed(
            &c,
            &url,
            serde_json::json!({"id":key,"recent_release":{"stable":{"label":"2.2","download_link":"https://addons.wago.io/download/test","stability":"stable"},"beta":{"label":"3"}}}),
        );
        let f = c
            .stable("Demo", &("wago".into(), key.into()), "1.60.1")
            .unwrap();
        assert_eq!(f.label, "2.2");
        seed(
            &c,
            &url,
            serde_json::json!({"id":"different","recent_release":{}}),
        );
        assert!(c
            .stable("Demo", &("wago".into(), key.into()), "1.60.1")
            .is_err());
    }
}
