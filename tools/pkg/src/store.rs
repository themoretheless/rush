//! On-disk Content-Addressed Store (CAS), local directory tree reader,
//! offline vendoring, and garbage collection.

use std::collections::{BTreeMap, BTreeSet};
use std::fmt;
use std::fs;
use std::io::Read;
use std::path::{Component, Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

use crate::hash::{ContentHash, Sha256, hash_source_tree};
use crate::manifest::Lockfile;

static STAGE_COUNTER: AtomicU64 = AtomicU64::new(0);

/// Atomically writes `bytes` to `dest` via a unique staging temp file and rename.
pub(crate) fn write_atomic_file(dest: &Path, bytes: &[u8]) -> std::io::Result<()> {
    let parent = match dest.parent() {
        Some(p) if !p.as_os_str().is_empty() => {
            fs::create_dir_all(p)?;
            p
        }
        _ => Path::new("."),
    };
    let mut attempts = 0u32;
    let (tmp, mut file) = loop {
        let seq = STAGE_COUNTER.fetch_add(1, Ordering::Relaxed);
        let candidate = parent.join(format!(".tmp-{}-{seq}", std::process::id()));
        match fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&candidate)
        {
            Ok(f) => break (candidate, f),
            Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists && attempts < 16 => {
                attempts += 1;
            }
            Err(e) => return Err(e),
        }
    };
    use std::io::Write;
    if let Err(err) = file.write_all(bytes) {
        drop(file);
        let _ = fs::remove_file(&tmp);
        return Err(err);
    }
    drop(file);
    if let Err(err) = fs::rename(&tmp, dest) {
        let _ = fs::remove_file(&tmp);
        return Err(err);
    }
    Ok(())
}

/// Errors returned by [`CasStore`] and [`read_dir_tree`].
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum StoreError {
    /// Filesystem I/O failure.
    Io {
        /// Path involved in the failing operation.
        path: PathBuf,
        /// Human-readable OS error message.
        message: String,
    },
    /// Invalid or unsafe relative path inside a package tree.
    InvalidPath(String),
    /// Symbolic link encountered when reading a package tree.
    UnsafeSymlink(PathBuf),
    /// Expected CAS entry was not found on disk.
    MissingEntry(ContentHash),
    /// CAS entry on disk failed cryptographic integrity verification.
    CorruptedEntry {
        /// Expected digest from `rush.lock`.
        expected: ContentHash,
        /// Actual digest computed from on-disk files.
        actual: ContentHash,
    },
}

impl StoreError {
    fn io(path: impl Into<PathBuf>, err: &std::io::Error) -> Self {
        Self::Io {
            path: path.into(),
            message: err.to_string(),
        }
    }
}

impl fmt::Display for StoreError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Io { path, message } => write!(f, "I/O error at '{}': {message}", path.display()),
            Self::InvalidPath(p) => write!(f, "invalid relative package path '{p}'"),
            Self::UnsafeSymlink(p) => write!(
                f,
                "unsafe symlink '{}' encountered (symlinks are forbidden in packages)",
                p.display()
            ),
            Self::MissingEntry(h) => write!(f, "missing CAS entry for {h}"),
            Self::CorruptedEntry { expected, actual } => {
                write!(f, "corrupted CAS entry: expected {expected}, got {actual}")
            }
        }
    }
}

impl std::error::Error for StoreError {}

/// Summary of a [`CasStore::vendor`] export.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct VendorReport {
    /// Number of locked packages verified and exported.
    pub exported: usize,
    /// Target vendor directory.
    pub dir: PathBuf,
}

/// Summary of a [`CasStore::gc`] sweep.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct GcReport {
    /// Number of unreferenced CAS entries removed.
    pub removed: usize,
    /// Number of referenced CAS entries preserved.
    pub kept: usize,
}

/// Recursively reads a local package directory into normalized `(posix_rel_path -> bytes)`.
///
/// Skips `.git`, `target`, `vendor`, and `.DS_Store`. Rejects symbolic links.
pub fn read_dir_tree(root: &Path) -> Result<BTreeMap<String, Vec<u8>>, StoreError> {
    let mut out = BTreeMap::new();
    collect_dir_inner(root, "", true, &mut out)?;
    Ok(out)
}

fn read_cas_dir_tree(root: &Path) -> Result<BTreeMap<String, Vec<u8>>, StoreError> {
    let mut out = BTreeMap::new();
    collect_dir_inner(root, "", false, &mut out)?;
    Ok(out)
}

fn collect_dir_entry(
    name: String,
    path: PathBuf,
    ftype: fs::FileType,
    rel_prefix: &str,
    skip_subpackages: bool,
    out: &mut BTreeMap<String, Vec<u8>>,
) -> Result<(), StoreError> {
    let (is_symlink, is_dir, is_file) =
        if ftype.is_symlink() || ftype.is_dir() || ftype.is_file() {
            (ftype.is_symlink(), ftype.is_dir(), ftype.is_file())
        } else {
            let meta = fs::symlink_metadata(&path).map_err(|e| StoreError::io(&path, &e))?;
            (meta.file_type().is_symlink(), meta.is_dir(), meta.is_file())
        };
    if is_symlink {
        return Err(StoreError::UnsafeSymlink(path));
    }
    let rel_posix = if rel_prefix.is_empty() {
        name
    } else {
        format!("{rel_prefix}/{name}")
    };
    if is_dir {
        if skip_subpackages && (path.join("Rush.toml").is_file() || path.join("rush.pkg").is_file())
        {
            return Ok(());
        }
        collect_dir_inner(&path, &rel_posix, skip_subpackages, out)?;
    } else if is_file {
        validate_rel_path(&rel_posix)?;
        let bytes = fs::read(&path).map_err(|e| StoreError::io(&path, &e))?;
        out.insert(rel_posix, bytes);
    }
    Ok(())
}

fn collect_dir_inner(
    dir: &Path,
    rel_prefix: &str,
    skip_subpackages: bool,
    out: &mut BTreeMap<String, Vec<u8>>,
) -> Result<(), StoreError> {
    let entries = fs::read_dir(dir).map_err(|e| StoreError::io(dir, &e))?;
    if !skip_subpackages {
        for entry in entries {
            let entry = entry.map_err(|e| StoreError::io(dir, &e))?;
            let name = entry
                .file_name()
                .into_string()
                .map_err(|_| StoreError::InvalidPath(entry.path().display().to_string()))?;
            if matches!(
                name.as_str(),
                ".git" | ".rush" | "target" | "vendor" | ".DS_Store"
            ) {
                continue;
            }
            let meta =
                fs::symlink_metadata(entry.path()).map_err(|e| StoreError::io(entry.path(), &e))?;
            let ftype = meta.file_type();
            if ftype.is_symlink() {
                return Err(StoreError::UnsafeSymlink(entry.path()));
            }
            if !ftype.is_dir() && !ftype.is_file() {
                return Err(StoreError::InvalidPath(entry.path().display().to_string()));
            }
            collect_dir_entry(name, entry.path(), ftype, rel_prefix, false, out)?;
        }
        return Ok(());
    }

    let mut items = Vec::new();
    for entry in entries {
        let entry = entry.map_err(|e| StoreError::io(dir, &e))?;
        let Ok(name) = entry.file_name().into_string() else {
            continue;
        };
        if matches!(
            name.as_str(),
            ".git" | ".rush" | "target" | "vendor" | ".DS_Store"
        ) {
            continue;
        }
        let ftype = entry
            .file_type()
            .map_err(|e| StoreError::io(entry.path(), &e))?;
        items.push((name, entry.path(), ftype));
    }
    items.sort_by(|a, b| a.0.cmp(&b.0));

    for (name, path, ftype) in items {
        collect_dir_entry(name, path, ftype, rel_prefix, true, out)?;
    }
    Ok(())
}

pub(crate) fn validate_rel_path(rel: &str) -> Result<(), StoreError> {
    if rel.is_empty()
        || rel.starts_with('/')
        || rel.contains('\\')
        || rel.contains('\0')
        || rel.contains(':')
    {
        return Err(StoreError::InvalidPath(rel.to_string()));
    }
    for seg in rel.split('/') {
        if seg.is_empty() || seg == "." || seg == ".." {
            return Err(StoreError::InvalidPath(rel.to_string()));
        }
    }
    for comp in Path::new(rel).components() {
        if !matches!(comp, Component::Normal(_)) {
            return Err(StoreError::InvalidPath(rel.to_string()));
        }
    }
    Ok(())
}

/// Content-addressed on-disk storage layout:
/// `<root>/sha256/<first-2-hex>/<full-64-hex>/`.
#[derive(Clone, Debug)]
pub struct CasStore {
    root: PathBuf,
}

impl CasStore {
    /// Creates a [`CasStore`] rooted at `root`.
    pub fn new(root: PathBuf) -> Self {
        Self { root }
    }

    /// Returns the store root directory.
    pub fn root(&self) -> &Path {
        &self.root
    }

    /// Computes the directory path for `hash`.
    pub fn entry_path(&self, hash: &ContentHash) -> PathBuf {
        hash.sharded_path(&self.root, &["sha256"], "")
    }

    /// Returns `true` if a directory exists for `hash`.
    pub fn contains(&self, hash: &ContentHash) -> bool {
        self.entry_path(hash).is_dir()
    }

    /// Atomically writes `files` into a read-only CAS entry and returns its [`ContentHash`].
    pub fn put_tree(&self, files: &BTreeMap<String, Vec<u8>>) -> Result<ContentHash, StoreError> {
        for rel in files.keys() {
            validate_rel_path(rel)?;
        }
        let hash = hash_source_tree(files);
        let dest = self.entry_path(&hash);
        if dest.is_dir() && self.verify_tree(&hash).is_ok() {
            return Ok(hash);
        }

        let tmp_root = self.root.join("tmp");
        let seq = STAGE_COUNTER.fetch_add(1, Ordering::Relaxed);
        let stage = tmp_root.join(format!("stage-{}-{seq}", std::process::id()));
        match fs::create_dir(&stage) {
            Ok(()) => {}
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => {
                fs::create_dir_all(&tmp_root).map_err(|err| StoreError::io(&tmp_root, &err))?;
                fs::create_dir(&stage).map_err(|err| StoreError::io(&stage, &err))?;
            }
            Err(_) => {
                if stage.exists() {
                    remove_tree_writable(&stage)?;
                }
                fs::create_dir_all(&tmp_root).map_err(|err| StoreError::io(&tmp_root, &err))?;
                fs::create_dir(&stage).map_err(|err| StoreError::io(&stage, &err))?;
            }
        }

        let write_result = (|| -> Result<(), StoreError> {
            let mut created_dirs: BTreeSet<&Path> = BTreeSet::new();
            let mut full = PathBuf::with_capacity(stage.as_os_str().len() + 64);
            full.push(&stage);
            for (rel, bytes) in files {
                full.push(rel);
                if let Some(rel_parent) = Path::new(rel.as_str()).parent()
                    && !rel_parent.as_os_str().is_empty()
                    && created_dirs.insert(rel_parent)
                    && let Some(parent_abs) = full.parent()
                {
                    fs::create_dir_all(parent_abs).map_err(|e| StoreError::io(parent_abs, &e))?;
                }
                #[cfg(unix)]
                {
                    use std::io::Write;
                    use std::os::unix::fs::OpenOptionsExt;
                    let mut f = fs::OpenOptions::new()
                        .write(true)
                        .create_new(true)
                        .mode(0o444)
                        .open(&full)
                        .map_err(|e| StoreError::io(&full, &e))?;
                    f.write_all(bytes).map_err(|e| StoreError::io(&full, &e))?;
                }
                #[cfg(not(unix))]
                {
                    fs::write(&full, bytes).map_err(|e| StoreError::io(&full, &e))?;
                    let mut perms = fs::metadata(&full)
                        .map_err(|e| StoreError::io(&full, &e))?
                        .permissions();
                    perms.set_readonly(true);
                    fs::set_permissions(&full, perms).map_err(|e| StoreError::io(&full, &e))?;
                }
                let depth = rel.bytes().filter(|&b| b == b'/').count() + 1;
                for _ in 0..depth {
                    full.pop();
                }
            }
            Ok(())
        })();
        if let Err(err) = write_result {
            let _ = remove_tree_writable(&stage);
            return Err(err);
        }

        if let Err(err) = fs::rename(&stage, &dest) {
            if err.kind() == std::io::ErrorKind::NotFound
                && let Some(parent) = dest.parent()
            {
                fs::create_dir_all(parent).map_err(|e| StoreError::io(parent, &e))?;
                if fs::rename(&stage, &dest).is_ok() {
                    return Ok(hash);
                }
            }
            if dest.exists() {
                if self.verify_tree(&hash).is_ok() {
                    let _ = remove_tree_writable(&stage);
                    return Ok(hash);
                }
                remove_tree_writable(&dest)?;
                if fs::rename(&stage, &dest).is_ok() {
                    return Ok(hash);
                }
            }
            let _ = remove_tree_writable(&stage);
            return Err(StoreError::io(&dest, &err));
        }

        Ok(hash)
    }

    /// Verifies the cryptographic integrity of a CAS entry by streaming files from disk
    /// without buffering the entire package tree in memory.
    pub fn verify_tree(&self, expected: &ContentHash) -> Result<(), StoreError> {
        let dir = self.entry_path(expected);
        let dir_meta = fs::symlink_metadata(&dir).map_err(|_| StoreError::MissingEntry(*expected))?;
        if dir_meta.file_type().is_symlink() || !dir_meta.is_dir() {
            return Err(StoreError::MissingEntry(*expected));
        }
        let mut paths: Vec<(String, PathBuf, u64)> = Vec::new();
        collect_cas_paths(&dir, "", &mut paths)?;
        paths.sort_by(|a, b| a.0.cmp(&b.0));

        let mut tree_hasher = Sha256::new();
        tree_hasher.update(b"rush-pkg-tree-v1\0");
        tree_hasher.update(&(paths.len() as u64).to_le_bytes());

        let mut buf = vec![0u8; 64 * 1024];
        for (rel, path, size) in paths {
            let mut file_hasher = Sha256::new();
            file_hasher.update(b"rush-pkg-blob-v1\0");
            file_hasher.update(&(size).to_le_bytes());
            let mut f = fs::File::open(&path).map_err(|e| StoreError::io(&path, &e))?;
            let mut read_total = 0u64;
            loop {
                let n = f.read(&mut buf).map_err(|e| StoreError::io(&path, &e))?;
                if n == 0 {
                    break;
                }
                read_total += n as u64;
                file_hasher.update(&buf[..n]);
            }
            if read_total != size {
                return Err(StoreError::CorruptedEntry {
                    expected: *expected,
                    actual: ContentHash::from_bytes(file_hasher.finalize()),
                });
            }
            let file_digest = file_hasher.finalize();
            let rel_bytes = rel.as_bytes();
            tree_hasher.update(&(rel_bytes.len() as u64).to_le_bytes());
            tree_hasher.update(rel_bytes);
            tree_hasher.update(&file_digest);
        }
        let actual = ContentHash::from_bytes(tree_hasher.finalize());
        if &actual != expected {
            return Err(StoreError::CorruptedEntry {
                expected: *expected,
                actual,
            });
        }
        Ok(())
    }

    /// Loads and cryptographically verifies all files for `expected`.
    pub fn get_tree(
        &self,
        expected: &ContentHash,
    ) -> Result<BTreeMap<String, Vec<u8>>, StoreError> {
        let dir = self.entry_path(expected);
        if !dir.is_dir() {
            return Err(StoreError::MissingEntry(*expected));
        }
        let files = read_cas_dir_tree(&dir)?;
        let actual = hash_source_tree(&files);
        if &actual != expected {
            return Err(StoreError::CorruptedEntry {
                expected: *expected,
                actual,
            });
        }
        Ok(files)
    }

    /// Exports all packages from `lockfile` into a self-contained CAS under `vendor_root`.
    pub fn vendor(
        &self,
        lockfile: &Lockfile,
        vendor_root: &Path,
    ) -> Result<VendorReport, StoreError> {
        let target = Self::new(vendor_root.to_path_buf());
        let mut exported = 0usize;
        for pkg in &lockfile.packages {
            if pkg.source.starts_with("override+") || pkg.source.starts_with("path+") {
                continue;
            }
            let files = self.get_tree(&pkg.content_hash)?;
            target.put_tree(&files)?;
            exported += 1;
        }
        Ok(VendorReport {
            exported,
            dir: vendor_root.to_path_buf(),
        })
    }

    /// Removes all CAS entries whose [`ContentHash`] is not in `keep`.
    pub fn gc(&self, keep: &BTreeSet<ContentHash>) -> Result<GcReport, StoreError> {
        let sha_root = self.root.join("sha256");
        if !sha_root.is_dir() {
            return Ok(GcReport {
                removed: 0,
                kept: 0,
            });
        }
        let mut removed = 0usize;
        let mut kept = 0usize;
        let shards = fs::read_dir(&sha_root).map_err(|e| StoreError::io(&sha_root, &e))?;
        for shard_entry in shards {
            let shard_entry = shard_entry.map_err(|e| StoreError::io(&sha_root, &e))?;
            let shard_path = shard_entry.path();
            let Ok(shard_meta) = fs::symlink_metadata(&shard_path) else {
                continue;
            };
            if shard_meta.file_type().is_symlink() || !shard_meta.is_dir() {
                continue;
            }
            let digests = fs::read_dir(&shard_path).map_err(|e| StoreError::io(&shard_path, &e))?;
            for digest_entry in digests {
                let digest_entry = digest_entry.map_err(|e| StoreError::io(&shard_path, &e))?;
                let digest_path = digest_entry.path();
                let Ok(digest_meta) = fs::symlink_metadata(&digest_path) else {
                    continue;
                };
                if digest_meta.file_type().is_symlink() || !digest_meta.is_dir() {
                    continue;
                }
                let Some(hex) = digest_path.file_name().and_then(|n| n.to_str()) else {
                    continue;
                };
                let parsed = ContentHash::from_hex(hex);
                match parsed {
                    Ok(hash) if keep.contains(&hash) => {
                        kept += 1;
                    }
                    _ => {
                        remove_tree_writable(&digest_path)?;
                        removed += 1;
                    }
                }
            }
            if fs::read_dir(&shard_path)
                .map(|mut it| it.next().is_none())
                .unwrap_or(false)
            {
                let _ = fs::remove_dir(&shard_path);
            }
        }
        Ok(GcReport { removed, kept })
    }
}

fn collect_cas_paths(
    dir: &Path,
    rel_prefix: &str,
    out: &mut Vec<(String, PathBuf, u64)>,
) -> Result<(), StoreError> {
    let entries = fs::read_dir(dir).map_err(|e| StoreError::io(dir, &e))?;
    for entry in entries {
        let entry = entry.map_err(|e| StoreError::io(dir, &e))?;
        let path = entry.path();
        let name = entry
            .file_name()
            .into_string()
            .map_err(|_| StoreError::InvalidPath(path.display().to_string()))?;
        if matches!(
            name.as_str(),
            ".git" | ".rush" | "target" | "vendor" | ".DS_Store"
        ) {
            continue;
        }
        let meta = fs::symlink_metadata(&path).map_err(|e| StoreError::io(&path, &e))?;
        let ftype = meta.file_type();
        if ftype.is_symlink() {
            return Err(StoreError::UnsafeSymlink(path));
        }
        let rel_posix = if rel_prefix.is_empty() {
            name
        } else {
            format!("{rel_prefix}/{name}")
        };
        if ftype.is_dir() {
            collect_cas_paths(&path, &rel_posix, out)?;
        } else if ftype.is_file() {
            validate_rel_path(&rel_posix)?;
            out.push((rel_posix, path, meta.len()));
        } else {
            return Err(StoreError::InvalidPath(path.display().to_string()));
        }
    }
    Ok(())
}

fn make_owner_writable(path: &Path) -> Result<(), StoreError> {
    let meta = fs::symlink_metadata(path).map_err(|e| StoreError::io(path, &e))?;
    if meta.file_type().is_symlink() {
        return Ok(());
    }
    let mut perms = meta.permissions();
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        perms.set_mode(perms.mode() | 0o200);
    }
    #[cfg(not(unix))]
    {
        #[allow(clippy::permissions_set_readonly_false)]
        perms.set_readonly(false);
    }
    fs::set_permissions(path, perms).map_err(|e| StoreError::io(path, &e))
}

fn remove_tree_writable(dir: &Path) -> Result<(), StoreError> {
    let meta = match fs::symlink_metadata(dir) {
        Ok(m) => m,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(()),
        Err(e) => return Err(StoreError::io(dir, &e)),
    };
    if meta.file_type().is_symlink() {
        return fs::remove_file(dir).map_err(|e| StoreError::io(dir, &e));
    }
    if meta.permissions().readonly() {
        make_owner_writable(dir)?;
    }
    if meta.is_dir() {
        for entry in fs::read_dir(dir).map_err(|e| StoreError::io(dir, &e))? {
            let entry = entry.map_err(|e| StoreError::io(dir, &e))?;
            remove_tree_writable(&entry.path())?;
        }
        fs::remove_dir(dir).map_err(|e| StoreError::io(dir, &e))?;
    } else {
        fs::remove_file(dir).map_err(|e| StoreError::io(dir, &e))?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::core::CapabilitySet;
    use crate::hash::hash_bytes;
    use crate::manifest::LockedPackage;

    struct TempDir(PathBuf);
    impl TempDir {
        fn new(name: &str) -> Self {
            let seq = STAGE_COUNTER.fetch_add(1, Ordering::Relaxed);
            let p = std::env::temp_dir().join(format!(
                "rush-pkg-store-test-{name}-{}-{seq}",
                std::process::id()
            ));
            fs::create_dir_all(&p).unwrap();
            Self(p)
        }
    }
    impl Drop for TempDir {
        fn drop(&mut self) {
            let _ = remove_tree_writable(&self.0);
        }
    }

    #[test]
    fn put_get_tamper_vendor_and_gc() {
        let tmp = TempDir::new("cas");
        let cas = CasStore::new(tmp.0.join("store"));

        let files1 = BTreeMap::from([
            (
                "rush.pkg".to_string(),
                b"[package]\nname=\"@a/one\"".to_vec(),
            ),
            (
                "src/lib.r".to_string(),
                b"export fn a() -> int { return 1i }".to_vec(),
            ),
        ]);
        let files2 = BTreeMap::from([
            (
                "rush.pkg".to_string(),
                b"[package]\nname=\"@a/two\"".to_vec(),
            ),
            (
                "src/lib.r".to_string(),
                b"export fn b() -> int { return 2i }".to_vec(),
            ),
        ]);

        let h1 = cas.put_tree(&files1).unwrap();
        let h2 = cas.put_tree(&files2).unwrap();
        assert_eq!(cas.get_tree(&h1).unwrap(), files1);
        assert!(cas.contains(&h1));

        // Vendor only h1 via lockfile.
        let lock = Lockfile {
            lockfile_version: 1,
            lang_version: "1.2.0".parse().unwrap(),
            packages: vec![LockedPackage {
                id: "@a/one".parse().unwrap(),
                version: "1.0.0".parse().unwrap(),
                source: "git+https://example.com/one#0123456789abcdef0123456789abcdef01234567"
                    .to_string(),
                content_hash: h1,
                api_hash: hash_bytes("api", b"1"),
                state_epoch: 1,
                transactional: true,
                singleton: false,
                capabilities: CapabilitySet::new(),
                public_deps: vec![],
                deps: vec![],
                signer_key_id: None,
                signature: None,
            }],
        };
        let vendor_dir = tmp.0.join("vendor");
        let rep = cas.vendor(&lock, &vendor_dir).unwrap();
        assert_eq!(rep.exported, 1);
        let vendor_cas = CasStore::new(vendor_dir);
        assert_eq!(vendor_cas.get_tree(&h1).unwrap(), files1);
        assert!(!vendor_cas.contains(&h2));

        // GC removes h2 and keeps h1.
        let gc_rep = cas.gc(&BTreeSet::from([h1])).unwrap();
        assert_eq!(gc_rep.kept, 1);
        assert_eq!(gc_rep.removed, 1);
        assert!(!cas.contains(&h2));

        // Tampering with CAS triggers CorruptedEntry.
        let lib_file = cas.entry_path(&h1).join("src/lib.r");
        make_owner_writable(&lib_file).unwrap();
        fs::write(&lib_file, b"tampered").unwrap();
        assert!(matches!(
            cas.get_tree(&h1).unwrap_err(),
            StoreError::CorruptedEntry { .. }
        ));
    }
}
