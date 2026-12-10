use crate::{
    inventory::{self, Rec, SUFFIXES},
    R,
};
use sha2::{Digest, Sha256};
use std::{
    collections::{BTreeMap, BTreeSet},
    fs::{self, File},
    io::{self, BufReader, BufWriter, Read, Write},
    os::windows::fs::MetadataExt,
    path::{Path, PathBuf},
};
use walkdir::WalkDir;
use zip::{write::SimpleFileOptions, CompressionMethod, ZipArchive, ZipWriter};
pub type Tree = BTreeMap<String, BTreeMap<PathBuf, String>>;
const MAX_PACKAGE: u64 = 2 * 1024 * 1024 * 1024;
pub fn reparse(p: &Path) -> R<bool> {
    Ok(fs::symlink_metadata(p)?.file_attributes() & 0x400 != 0)
}
pub fn component(s: &str) -> bool {
    let b = s.split('.').next().unwrap_or("").trim_end().to_uppercase();
    let reserved = ["CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$", "CLOCK$"];
    !s.is_empty()
        && s != "."
        && s != ".."
        && !s.ends_with(['.', ' '])
        && !s.contains([':', '/', '\\', '*', '?', '"', '<', '>', '|'])
        && !s.chars().any(|c| c.is_control())
        && !reserved.contains(&b.as_str())
        && !((b.starts_with("COM") || b.starts_with("LPT"))
            && b.chars().count() == 4
            && b.chars()
                .last()
                .is_some_and(|c| c.is_ascii_digit() || "¹²³".contains(c)))
}
fn safe_entry(name: &str, mode: Option<u32>) -> R<&str> {
    let s = name.strip_suffix('/').unwrap_or(name);
    ensure!(!s.is_empty() && s.split('/').all(component), "zip_path");
    ensure!(
        !matches!(
            mode.map(|v| v & 0o170000),
            Some(0o120000 | 0o010000 | 0o020000 | 0o060000 | 0o140000)
        ),
        "zip_link"
    );
    Ok(s)
}
fn allowed_file(p: &Path) -> bool {
    let ext = p
        .extension()
        .and_then(|v| v.to_str())
        .unwrap_or("")
        .to_ascii_lowercase();
    ![
        "exe", "com", "dll", "bat", "cmd", "msi", "scr", "ps1", "lnk", "vbs", "js", "pif", "hta",
        "cpl", "sys", "vbe", "jse", "wsf", "wsh", "url", "reg", "msp",
    ]
    .contains(&ext.as_str())
}
pub fn hash_read(r: &mut impl Read) -> R<String> {
    let mut h = Sha256::new();
    io::copy(r, &mut h)?;
    Ok(format!("{:x}", h.finalize()))
}
pub fn hash(p: &Path) -> R<String> {
    hash_read(&mut BufReader::new(File::open(p)?))
}
pub fn archive_manifest(arc: &Path, k: &str, iface: &str) -> R<Rec> {
    let mut z = ZipArchive::new(BufReader::new(File::open(arc)?))?;
    for suffix in SUFFIXES {
        let n = format!("{k}/{k}{suffix}");
        if let Ok(mut f) = z.by_name(&n) {
            safe_entry(f.name()?.as_ref(), f.unix_mode())?;
            let cap = 64 * 1024 * 1024;
            ensure!(f.size() <= cap, "toc_size");
            let mut b = vec![];
            (&mut f).take(cap + 1).read_to_end(&mut b)?;
            ensure!(b.len() as u64 == f.size() && f.size() <= cap, "toc_size");
            return inventory::parse(&b, iface);
        }
    }
    Err(tr!("missing_dir", k).into())
}
fn code(p: &Path) -> bool {
    p.extension().and_then(|x| x.to_str()).is_some_and(|s| {
        ["lua", "toc", "xml"]
            .iter()
            .any(|v| s.eq_ignore_ascii_case(v))
    })
}
pub fn identical(arc: &Path, folder: &Path) -> R<bool> {
    let mut z = ZipArchive::new(BufReader::new(File::open(arc)?))?;
    let mut expected = BTreeMap::new();
    let prefix = format!("{}/", folder.file_name().unwrap().to_string_lossy());
    let mut total = 0u64;
    for i in 0..z.len() {
        let mut f = z.by_index(i)?;
        let raw = f.name()?;
        let name = safe_entry(raw.as_ref(), f.unix_mode())?;
        if let Some(rel) = name.strip_prefix(&prefix) {
            let p = PathBuf::from(rel);
            if !f.is_dir() && code(&p) {
                total = total.saturating_add(f.size());
                ensure!(total <= 512 * 1024 * 1024, "large_pack");
                let size = f.size();
                let mut reader = (&mut f).take(size + 1);
                let h = hash_read(&mut reader)?;
                ensure!(reader.limit() == 1, "download_incomplete");
                ensure!(expected.insert(p, h).is_none(), "duplicate")
            }
        }
    }
    if !expected
        .keys()
        .any(|p| p.extension().is_some_and(|s| s.eq_ignore_ascii_case("lua")))
    {
        return Ok(false);
    }
    let mut found = 0;
    for f in WalkDir::new(folder).follow_links(false) {
        let f = f?;
        ensure!(!reparse(f.path())?, "found_link", f.path().display());
        if f.file_type().is_file() && code(f.path()) {
            let rel = f.path().strip_prefix(folder)?;
            if expected.get(rel) != Some(&hash(f.path())?) {
                return Ok(false);
            }
            found += 1
        }
    }
    Ok(found == expected.len())
}
pub fn unpack(
    archive: &Path,
    k: &str,
    stage: &Path,
    iface: &str,
    expected: &str,
    include: impl Fn(&str) -> bool,
) -> R<Tree> {
    let mut z = ZipArchive::new(BufReader::new(File::open(archive)?))?;
    let mut result = Tree::new();
    let mut total = 0u64;
    let mut names = BTreeSet::new();
    for i in 0..z.len() {
        let mut f = z.by_index(i)?;
        let name = safe_entry(f.name()?.as_ref(), f.unix_mode())?.to_owned();
        let (n, rel) = name.split_once('/').unwrap_or((&name, ""));
        if !include(n) {
            continue;
        }
        if f.is_dir() {
            continue;
        }
        let rel = Path::new(rel);
        ensure!(
            !rel.as_os_str().is_empty() && allowed_file(rel),
            "file_type",
            name
        );
        ensure!(names.insert(name.to_lowercase()), "dup_pack", name);
        total = total.saturating_add(f.size());
        ensure!(total <= MAX_PACKAGE, "large_pack");
        let p = stage.join(&name);
        fs::create_dir_all(p.parent().unwrap())?;
        let mut out = BufWriter::new(File::create_new(&p)?);
        let size = f.size();
        let mut limited = (&mut f).take(size + 1);
        let mut h = Sha256::new();
        let mut buf = [0u8; 65536];
        let mut actual = 0;
        loop {
            let len = limited.read(&mut buf)?;
            if len == 0 {
                break;
            }
            actual += len as u64;
            ensure!(actual <= size, "large_pack");
            out.write_all(&buf[..len])?;
            h.update(&buf[..len]);
        }
        ensure!(actual == size, "download_incomplete");
        out.flush()?;
        result
            .entry(n.into())
            .or_default()
            .insert(rel.into(), format!("{:x}", h.finalize()));
    }
    ensure!(result.contains_key(k), "no_main");
    for n in result.keys() {
        let r = inventory::manifest(&stage.join(n), n, iface)?;
        ensure!(r.ok, "incompatible_pack", n);
        if n == k {
            ensure!(
                crate::sources::version(&r.v) == crate::sources::version(expected),
                "wrong_version",
                r.v
            )
        }
    }
    Ok(result)
}
// Canonicalise existing ancestors, including junctions, before accepting a new backup path.
pub fn projected(p: &Path) -> R<PathBuf> {
    if p.components()
        .any(|v| matches!(v, std::path::Component::ParentDir))
    {
        return Err(tr!("backup_location").into());
    }
    if p.try_exists()? {
        return Ok(p.canonicalize()?);
    }
    let last = p.file_name().ok_or_else(|| tr!("backup_location"))?;
    Ok(projected(p.parent().ok_or_else(|| tr!("backup_location"))?)?.join(last))
}
pub fn dependencies(stage: &Path, root: &Path, tree: &Tree, iface: &str) -> R<()> {
    for n in tree.keys() {
        let r = inventory::manifest(&stage.join(n), n, iface)?;
        for key in ["dependencies", "requireddeps", "dep"] {
            for deps in r.vals(key) {
                if deps.contains('[') {
                    continue;
                }
                for dep in deps
                    .split(|c: char| c == ',' || c.is_whitespace())
                    .filter(|s| !s.is_empty() && !s.starts_with("Blizzard_"))
                {
                    ensure!(
                        component(dep) && (tree.contains_key(dep) || root.join(dep).is_dir()),
                        "dependency",
                        n,
                        dep
                    )
                }
            }
        }
    }
    Ok(())
}
pub fn backup(root: &Path, tree: &Tree, out: &Path) -> R<PathBuf> {
    fs::create_dir_all(out)?;
    let mut temp = tempfile::Builder::new()
        .prefix("AddOns-avant-MAJ-")
        .suffix(".zip")
        .tempfile_in(out)?;
    let mut hashes = BTreeMap::new();
    {
        let mut z = ZipWriter::new(BufWriter::new(temp.as_file_mut()));
        let opts = SimpleFileOptions::default()
            .compression_method(CompressionMethod::Deflated)
            .compression_level(Some(2));
        for n in tree.keys() {
            let d = root.join(n);
            if !d.try_exists()? {
                continue;
            }
            inventory::safe_child(root, n)?;
            for ent in WalkDir::new(&d).follow_links(false) {
                let e = ent?;
                ensure!(!reparse(e.path())?, "found_link", e.path().display());
                let rel = format!(
                    "AddOns/{}",
                    e.path()
                        .strip_prefix(root)?
                        .to_str()
                        .ok_or_else(|| tr!("zip_path"))?
                        .replace('\\', "/")
                );
                if e.file_type().is_dir() {
                    z.add_directory(format!("{rel}/"), opts)?;
                    continue;
                }
                if e.file_type().is_file() {
                    z.start_file(&rel, opts)?;
                    let mut src = BufReader::new(File::open(e.path())?);
                    let mut h = Sha256::new();
                    let mut buf = [0u8; 65536];
                    loop {
                        let n = src.read(&mut buf)?;
                        if n == 0 {
                            break;
                        }
                        z.write_all(&buf[..n])?;
                        h.update(&buf[..n]);
                    }
                    hashes.insert(rel, format!("{:x}", h.finalize()));
                }
            }
        }
        z.finish()?.flush()?;
    }
    temp.as_file().sync_all()?;
    {
        let mut z = ZipArchive::new(BufReader::new(File::open(temp.path())?))?;
        for (name, h) in hashes {
            let mut f = z.by_name(&name)?;
            ensure!(hash_read(&mut f)? == h, "backup_unreadable")
        }
    }
    let (_, path) = temp.keep()?;
    Ok(path)
}
pub fn swap(
    root: &Path,
    stage: &Path,
    old: &Path,
    tree: &Tree,
    mut verified: impl FnMut(),
) -> R<()> {
    let (mut saved, mut placed) = (Vec::<String>::new(), Vec::<String>::new());
    let res = (|| -> R<()> {
        for n in tree.keys() {
            ensure!(component(n), "module_name");
            let dst = root.join(n);
            if dst.try_exists()? {
                inventory::safe_child(root, n)?;
                fs::rename(&dst, old.join(n))?;
                saved.push(n.clone())
            }
            fs::rename(stage.join(n), &dst)?;
            placed.push(n.clone())
        }
        for (n, files) in tree {
            for (rel, expected) in files {
                ensure!(
                    &hash(&root.join(n).join(rel))? == expected,
                    "verify_copy",
                    n,
                    rel.display()
                )
            }
            verified();
        }
        Ok(())
    })();
    if let Err(cause) = res {
        let mut broken = false;
        for n in placed.iter().rev() {
            if fs::rename(root.join(n), stage.join(n)).is_err() {
                broken = true
            }
        }
        for n in saved.iter().rev() {
            if fs::rename(old.join(n), root.join(n)).is_err() {
                broken = true
            }
        }
        if broken {
            return Err(format!("{cause} — {}", tr!("backup_attempt", old.display())).into());
        }
        return Err(cause);
    }
    Ok(())
}
pub fn cleanup(shared: &Path, root: &Path) -> R<()> {
    ensure!(
        shared
            .file_name()
            .is_some_and(|n| n == ".mise-a-jour-addons")
            && !reparse(shared)?
            && shared.canonicalize()?.parent()
                == Some(root.ancestors().nth(2).unwrap().canonicalize()?.as_path()),
        "work_dir"
    );
    fs::remove_dir_all(shared)?;
    Ok(())
}
