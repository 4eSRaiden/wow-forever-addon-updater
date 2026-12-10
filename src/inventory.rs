use crate::{Pair, R};
use std::{
    collections::{BTreeMap, BTreeSet},
    env, fs,
    os::windows::fs::MetadataExt,
    path::Path,
};
include!("profiles.rs");
pub const SUFFIXES: [&str; 5] = [
    "_Forever.toc",
    "-Forever.toc",
    "_Camelot.toc",
    "-Camelot.toc",
    ".toc",
];
const FIELDS: &[&str] = &[
    "author",
    "version",
    "interface",
    "interface-forever",
    "interface-camelot",
    "dependencies",
    "requireddeps",
    "dep",
    "website",
    "url",
    "x-curse-project-id",
    "x-wowi-id",
    "x-wago-id",
    "x-github",
    "x-github-repo",
    "x-source",
    "x-source-url",
    "x-website",
    "x-project-url",
    "x-curseforge",
    "x-wowinterface",
];
#[derive(Default, Debug)]
pub struct Rec {
    pub v: String,
    pub ok: bool,
    pub fields: BTreeMap<String, Vec<String>>,
}
impl Rec {
    pub fn vals(&self, k: &str) -> impl Iterator<Item = &str> {
        self.fields.get(k).into_iter().flatten().map(String::as_str)
    }
    fn author(&self, prefix: &str) -> bool {
        self.vals("author")
            .any(|s| s.to_lowercase().starts_with(&prefix.to_lowercase()))
    }
}
#[derive(Default, Debug)]
pub struct Inventory {
    pub rec: BTreeMap<String, Rec>,
    pub refs: BTreeMap<String, Vec<Pair>>,
    pub group: BTreeMap<String, String>,
    pub err: BTreeMap<String, String>,
}
pub fn safe_child(dir: &Path, name: &str) -> R<()> {
    ensure!(crate::files::component(name), "module_name");
    let target = dir.join(name);
    ensure!(
        !crate::files::reparse(&target)?
            && target.canonicalize()?.parent() == Some(dir.canonicalize()?.as_path()),
        "bad_dir",
        target.display()
    );
    Ok(())
}
pub fn manifest(dir: &Path, k: &str, iface: &str) -> R<Rec> {
    let p = SUFFIXES
        .iter()
        .map(|s| dir.join(format!("{k}{s}")))
        .find(|p| p.is_file())
        .ok_or_else(|| tr!("no_manifest", k))?;
    if fs::symlink_metadata(&p)?.file_attributes() & 0x400 != 0
        || p.canonicalize()?.parent() != Some(dir.canonicalize()?.as_path())
    {
        return Err(tr!("toc_redirect").into());
    }
    ensure!(p.metadata()?.len() <= 64 * 1024 * 1024, "toc_size");
    parse(&fs::read(&p)?, iface)
}
pub fn parse(b: &[u8], iface: &str) -> R<Rec> {
    let mut rec = Rec::default();
    let s = String::from_utf8_lossy(b.strip_prefix(&[0xef, 0xbb, 0xbf]).unwrap_or(b));
    let mut versions = Vec::new();
    for line in s.lines() {
        let Some(rest) = line.strip_prefix("##") else {
            continue;
        };
        let Some((field, val)) = rest.split_once(':') else {
            continue;
        };
        let field = field.trim_matches([' ', '\t']);
        if field.len() > 20 {
            continue;
        }
        let key = field.to_ascii_lowercase();
        if !FIELDS.contains(&key.as_str()) {
            continue;
        }
        let val = val.trim_start_matches([' ', '\t']);

        if key == "version" {
            versions.push(val)
        }
        if key.starts_with("interface") {
            rec.ok |= val
                .split(|c: char| !c.is_alphanumeric() && c != '_')
                .any(|v| v == iface)
        }
        rec.fields.entry(key).or_default().push(val.into());
    }
    if let Some(v) = versions
        .iter()
        .find(|x| {
            let v = x.to_ascii_lowercase();
            v.contains("forever") || v.contains("camelot")
        })
        .or(versions.first())
    {
        rec.v = v.split(" [").next().unwrap_or("").trim().into();
    }
    Ok(rec)
}
pub const POLESTAR: &str = "polestar-guides/polestar";
pub const POLESTAR_REPO_ID: u64 = 1417882268;
pub fn source(p: &str, id: &str) -> R<Pair> {
    let id = id.trim().trim_end_matches('/');
    let digits =
        |s: &str| !s.is_empty() && !s.starts_with('0') && s.bytes().all(|b| b.is_ascii_digit());
    let valid = match p {
        "github" => id.split_once('/').is_some_and(|(o, r)| {
            o.as_bytes().first().is_some_and(u8::is_ascii_alphanumeric)
                && o.bytes().all(|c| c.is_ascii_alphanumeric() || c == b'-')
                && !r.is_empty()
                && r != "."
                && r != ".."
                && r.bytes()
                    .all(|c| c.is_ascii_alphanumeric() || b"._-".contains(&c))
        }),
        "curse" => {
            digits(id)
                || (id.as_bytes().first().is_some_and(u8::is_ascii_lowercase)
                    && id
                        .bytes()
                        .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == b'-'))
        }
        "wowi" => digits(id),
        "wago" => id.len() == 8 && id.bytes().all(|c| c.is_ascii_alphanumeric()),
        _ => false,
    };
    if !valid {
        return Err(tr!("bad_source").into());
    }
    Ok((
        p.into(),
        if p == "github" && id.eq_ignore_ascii_case("fitzforge/polestar") {
            POLESTAR.into()
        } else if p == "github" {
            id.to_ascii_lowercase()
        } else {
            id.into()
        },
    ))
}
pub fn from_url(s: &str) -> R<Option<Pair>> {
    let Some(s) = s.strip_prefix("https://") else {
        return Ok(None);
    };
    let bare = s.split(['?', '#']).next().unwrap();
    let mut path = bare.trim_end_matches('/').split('/');
    let host = path.next().unwrap().to_ascii_lowercase();
    let p = path.collect::<Vec<_>>();
    let pair = match host.as_str() {
        "github.com" | "www.github.com" if p.len() >= 2 => source(
            "github",
            &format!("{}/{}", p[0], p[1].strip_suffix(".git").unwrap_or(p[1])),
        )?,
        "curseforge.com" | "www.curseforge.com" if p.len() >= 3 && p[..2] == ["wow", "addons"] => {
            source("curse", p[2])?
        }
        "wowinterface.com" | "www.wowinterface.com" if p.first() == Some(&"downloads") => {
            let last = *p.last().unwrap();
            let Some(x) = last
                .strip_prefix("info")
                .or_else(|| last.strip_prefix("download"))
            else {
                return Ok(None);
            };
            let n = x.bytes().take_while(u8::is_ascii_digit).count();
            if n == 0 {
                return Ok(None);
            }
            source("wowi", &x[..n])?
        }
        "addons.wago.io"
            if p.len() == 2
                && p[0] == "addons"
                && p[1].len() == 8
                && p[1].bytes().all(|x| x.is_ascii_alphanumeric()) =>
        {
            source("wago", p[1])?
        }
        _ => return Ok(None),
    };
    Ok(Some(pair))
}
pub fn profile(k: &str, r: &Rec) -> Option<Pair> {
    PROFILES
        .iter()
        .find(|(n, a, _, _)| *n == k && r.author(a))
        .map(|(_, _, p, id)| (p.to_string(), id.to_string()))
}
fn refs(k: &str, r: &Rec, with_wago: bool) -> R<Vec<Pair>> {
    let mut v = vec![];
    for (f, p) in [
        ("x-curse-project-id", "curse"),
        ("x-wowi-id", "wowi"),
        ("x-wago-id", "wago"),
    ] {
        let ids: BTreeSet<_> = r
            .vals(f)
            .map(str::trim)
            .filter(|x| !x.is_empty() && !x.contains('@'))
            .collect();
        if ids.len() > 1 {
            return Err(tr!("many_ids", p).into());
        }
        for id in ids {
            v.push(source(p, id)?)
        }
    }
    for f in [
        "x-github",
        "x-github-repo",
        "x-source",
        "x-source-url",
        "x-website",
        "website",
        "x-project-url",
        "x-curseforge",
        "x-wowinterface",
        "url",
    ] {
        for s in r.vals(f).map(str::trim) {
            let p = if s.starts_with("https://") {
                from_url(s)?
            } else if (f == "x-github" || f == "x-github-repo") && s.contains('/') {
                Some(source("github", s)?)
            } else {
                None
            };
            if let Some(q) = p {
                if !v.contains(&q) {
                    v.push(q)
                }
            }
        }
    }
    if v.iter()
        .any(|(p, i)| p == "curse" && i.bytes().all(|b| b.is_ascii_digit()))
    {
        v.retain(|(p, i)| p != "curse" || i.bytes().all(|b| b.is_ascii_digit()))
    }
    for s in ["github", "wowi", "wago"] {
        if v.iter().filter(|(p, _)| p == s).count() > 1 {
            return Err(tr!("ambiguous_sources", s).into());
        }
    }
    if let Some(q) = profile(k, r) {
        if !v.iter().any(|(p, i)| p == &q.0 && i != &q.1) && !v.contains(&q) {
            if q.0 == "github" {
                v.insert(0, q)
            } else {
                v.push(q)
            }
        }
    }
    v.sort_by_key(|(p, _)| (p == "wago" && !with_wago, p != "github"));
    Ok(v)
}
pub fn scan(root: &Path, iface: &str, mapping: &BTreeMap<String, Pair>) -> R<Inventory> {
    let mut inv = Inventory::default();
    let with_wago = env::var("WAGO_API_TOKEN").is_ok_and(|s| !s.is_empty());
    for e in fs::read_dir(root)? {
        let p = e?.path();
        let k = p.file_name().unwrap().to_string_lossy().to_string();
        if !p.is_dir() || k.starts_with('.') || k.starts_with("Blizzard_") {
            continue;
        }
        match safe_child(root, &k).and_then(|_| manifest(&p, &k, iface)) {
            Ok(r) => {
                inv.rec.insert(k, r);
            }
            Err(e) => {
                inv.err.insert(k, e.to_string());
            }
        }
    }
    for parent in ["Polestar", "DBM-Core", "DBM-Party-Forever"] {
        if !inv
            .rec
            .get(parent)
            .is_some_and(|r| profile(parent, r).is_some())
        {
            continue;
        }
        for (k, r) in &inv.rec {
            let owned = match parent {
                "Polestar" => k.strip_prefix("Polestar_").is_some_and(|s| {
                    !s.is_empty() && s.bytes().all(|c| c.is_ascii_alphanumeric() || c == b'_')
                }),
                "DBM-Core" => ["DBM-GUI", "DBM-StatusBarTimers", "DBM-VPVEM"].contains(&k.as_str()),
                _ => k == "DBM-Party-Vanilla",
            };
            if !owned || mapping.contains_key(k) {
                continue;
            }
            let authors = r
                .vals("author")
                .map(str::to_lowercase)
                .collect::<Vec<_>>()
                .join(" ");
            if (parent == "Polestar" && authors.starts_with("polestar"))
                || (parent != "Polestar"
                    && (authors.contains("iceoven") || authors.contains("mysticalos")))
            {
                inv.group.insert(k.clone(), parent.into());
            }
        }
    }
    for (k, r) in &inv.rec {
        if !inv.group.contains_key(k) {
            match mapping
                .get(k)
                .map(|p| Ok(vec![p.clone()]))
                .unwrap_or_else(|| refs(k, r, with_wago))
            {
                Ok(v) => {
                    inv.refs.insert(k.clone(), v);
                }
                Err(e) => {
                    inv.err.insert(k.clone(), e.to_string());
                }
            }
        }
    }
    Ok(inv)
}
