use std::collections::{BTreeMap, BTreeSet};
use std::env;
use std::fs;
use std::io::{BufRead, BufReader, BufWriter, Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Child, ChildStdin, ChildStdout, Command, Stdio};
use std::sync::OnceLock;

use crate::core::{ApiEpoch, PackageId, Version, VersionReq};
use crate::hash::{ContentHash, hash_bytes, hash_source_tree};
use crate::manifest::{LockedPackage, PackageManifest, parse_workspace_members};
use crate::resolver::IndexEntry;
use crate::store::write_atomic_file;

use super::types::{
    GitDependencySpec, GitError, GitOid, GitRef, GitUrl, format_locked_git_source_with_channel,
    parse_channel_epoch, parse_git_version_tag, parse_locked_git_source, resolve_relative_subdir,
    synthesize_pseudo_version, validate_subdir,
};

pub(super) const WS_FLAG_ROOT: u8 = 1;
pub(super) const WS_FLAG_MAJOR_DIR: u8 = 2;
pub(super) const WS_FLAG_MEMBER: u8 = 4;

pub(super) type PackageFileMap = BTreeMap<String, Vec<u8>>;
pub(super) type TagCommitRecord = (String, GitOid, Option<u64>);

#[derive(Clone, Debug, PartialEq, Eq)]
pub(super) struct WorkspaceManifestEntry {
    pub(super) subdir: Option<String>,
    pub(super) package: PackageId,
    pub(super) explicit_major: Option<u64>,
    pub(super) flags: u8,
}

#[derive(Clone, Debug)]
pub(super) struct TreeBlobEntry {
    pub(super) mode: String,
    pub(super) is_blob: bool,
    pub(super) path: String,
    pub(super) blob_oid: String,
}

pub(super) struct CachedCommitMeta {
    pub(super) content_hash: ContentHash,
    pub(super) api_hash: ContentHash,
    pub(super) commit_ts: u64,
    pub(super) manifest_bytes: Vec<u8>,
    pub(super) files: Option<PackageFileMap>,
}

/// Bare Git mirror store backed by a local cache directory.
#[derive(Clone, Debug)]
pub struct GitStore {
    cache_dir: PathBuf,
    partial_clone: bool,
}

pub(super) fn supports_partial_clone_url(url: &GitUrl) -> bool {
    let raw = url.as_str();
    if raw.starts_with("https://")
        || raw.starts_with("http://")
        || raw.starts_with("ssh://")
        || raw.starts_with("git://")
        || raw.starts_with("file://")
    {
        return true;
    }
    // SCP-style `user@host:path`: contains `@` and a `:` before any `/`.
    if let Some(at_pos) = raw.find('@') {
        let after_at = &raw[at_pos + 1..];
        if let Some(colon_pos) = after_at.find(':') {
            return !after_at[..colon_pos].contains('/');
        }
    }
    false
}

impl GitStore {
    /// Creates a [`GitStore`] storing bare mirrors under `cache_dir` with partial clones enabled.
    pub fn new(cache_dir: PathBuf) -> Self {
        Self {
            cache_dir,
            partial_clone: true,
        }
    }

    /// Creates a [`GitStore`] with explicit `--filter=blob:none` partial clone configuration.
    pub fn with_partial_clone(cache_dir: PathBuf, partial_clone: bool) -> Self {
        Self {
            cache_dir,
            partial_clone,
        }
    }

    /// Returns whether `--filter=blob:none` partial clones are enabled for supported URLs.
    pub fn partial_clone(&self) -> bool {
        self.partial_clone
    }

    /// Returns the deterministic bare mirror path for `url`.
    pub fn mirror_path(&self, url: &GitUrl) -> PathBuf {
        let digest = hash_bytes("rush-git-mirror-v1", url.canonical().as_bytes());
        let hex_bytes = digest.to_hex_bytes();
        let hex = std::str::from_utf8(&hex_bytes).expect("ASCII hex");
        self.cache_dir.join(format!("{hex}.git"))
    }

    /// Clones a bare mirror on first access or fetches updates (`--prune --tags`) if present.
    #[allow(clippy::result_large_err)]
    pub fn sync_repo(&self, url: &GitUrl) -> Result<PathBuf, GitError> {
        let mirror = self.mirror_path(url);
        if mirror.exists() {
            run_git(
                None,
                [
                    "--git-dir",
                    mirror.to_string_lossy().as_ref(),
                    "fetch",
                    "-q",
                    "--no-auto-gc",
                    "--prune",
                    "--tags",
                    "--",
                    "origin",
                    "+refs/heads/*:refs/heads/*",
                    "+refs/tags/*:refs/tags/*",
                ],
            )?;
        } else {
            if let Some(parent) = mirror.parent() {
                std::fs::create_dir_all(parent).map_err(|e| GitError::CommandFailed {
                    args: "create_dir_all".to_string(),
                    stderr: e.to_string(),
                })?;
            }
            let mirror_str = mirror.to_string_lossy();
            let cloned_partial = self.partial_clone
                && supports_partial_clone_url(url)
                && run_git(
                    None,
                    [
                        "clone",
                        "--bare",
                        "--filter=blob:none",
                        "--",
                        url.as_str(),
                        mirror_str.as_ref(),
                    ],
                )
                .is_ok();
            if !cloned_partial {
                let _ = fs::remove_dir_all(&mirror);
                run_git(
                    None,
                    ["clone", "--bare", "--", url.as_str(), mirror_str.as_ref()],
                )?;
            }
        }
        Ok(mirror)
    }

    #[allow(clippy::result_large_err)]
    fn list_tag_commits_with_patterns(
        &self,
        mirror_dir: &Path,
        patterns: &[&str],
    ) -> Result<Vec<TagCommitRecord>, GitError> {
        let mirror_str = mirror_dir.to_string_lossy();
        let mut args = vec![
            "--git-dir",
            mirror_str.as_ref(),
            "for-each-ref",
            "--format=%(refname:short)\t%(objecttype)\t%(objectname)\t%(*objectname)\t%(committerdate:unix)\t%(*committerdate:unix)",
        ];
        args.extend_from_slice(patterns);
        let out = run_git_bytes(None, args)?;
        let text = String::from_utf8_lossy(&out);
        let mut results = Vec::new();
        for line in text.lines() {
            if line.trim().is_empty() {
                continue;
            }
            let parts: Vec<&str> = line.split('\t').collect();
            if parts.len() < 4 {
                continue;
            }
            let tag_name = parts[0];
            let obj_type = parts[1];
            let obj_oid = parts[2];
            let peeled_oid = parts[3];

            let (commit_str, ts_str) = if obj_type == "tag" && !peeled_oid.is_empty() {
                (peeled_oid, parts.get(5).copied().unwrap_or(""))
            } else {
                (obj_oid, parts.get(4).copied().unwrap_or(""))
            };
            let oid: GitOid = commit_str.parse()?;
            let commit_ts = ts_str.trim().parse::<u64>().ok();
            results.push((tag_name.to_string(), oid, commit_ts));
        }
        Ok(results)
    }

    #[allow(clippy::result_large_err)]
    pub(super) fn list_all_tag_commits(
        &self,
        mirror_dir: &Path,
    ) -> Result<Vec<TagCommitRecord>, GitError> {
        self.list_tag_commits_with_patterns(mirror_dir, &["refs/tags"])
    }

    /// Lists all tags in `mirror_dir` matching SemVer tag conventions for `subdir`/`tag_prefix`.
    #[allow(clippy::result_large_err)]
    pub fn list_version_tags(
        &self,
        mirror_dir: &Path,
        subdir: Option<&str>,
        tag_prefix: Option<&str>,
    ) -> Result<Vec<(Version, String, GitOid)>, GitError> {
        let patterns_owned: Vec<String> = if let Some(prefix) = tag_prefix {
            vec![format!("refs/tags/{prefix}v*")]
        } else if let Some(sub) = subdir {
            let leaf = sub.rsplit('/').next().unwrap_or(sub);
            let mut pats = vec![format!("refs/tags/{sub}/v*")];
            let leaf_pat = format!("refs/tags/{leaf}-v*");
            if !pats.contains(&leaf_pat) {
                pats.push(leaf_pat);
            }
            pats.push("refs/tags/v*".to_string());
            pats
        } else {
            vec!["refs/tags/v*".to_string()]
        };
        let pattern_refs: Vec<&str> = patterns_owned.iter().map(String::as_str).collect();
        let raw_tags = self.list_tag_commits_with_patterns(mirror_dir, &pattern_refs)?;
        let mut results = Vec::new();
        for (tag_name, oid, _ts) in raw_tags {
            let Some(ver) = parse_git_version_tag(&tag_name, subdir, tag_prefix) else {
                continue;
            };
            results.push((ver, tag_name, oid));
        }
        results.sort_by(|a, b| a.0.cmp(&b.0));
        Ok(results)
    }

    /// Finds the highest SemVer tag reachable as an ancestor of (or pointing directly to) `oid`.
    #[allow(clippy::result_large_err)]
    pub fn nearest_ancestor_version_tag(
        &self,
        mirror_dir: &Path,
        oid: &GitOid,
        subdir: Option<&str>,
        tag_prefix: Option<&str>,
    ) -> Result<Option<(Version, GitOid)>, GitError> {
        let merged = run_git(
            None,
            [
                "--git-dir",
                mirror_dir.to_string_lossy().as_ref(),
                "tag",
                "--merged",
                oid.as_str(),
            ],
        )?;
        let merged_set: BTreeSet<&str> = merged.lines().map(str::trim).collect();
        let tags = self.list_version_tags(mirror_dir, subdir, tag_prefix)?;
        let best = tags
            .into_iter()
            .filter(|(_, name, _)| merged_set.contains(name.as_str()))
            .max_by(|a, b| a.0.cmp(&b.0))
            .map(|(ver, _, tag_oid)| (ver, tag_oid));
        Ok(best)
    }

    /// Resolves a specific `Tag`, `Rev`, or `Channel` reference in `mirror_dir` to a commit OID.
    #[allow(clippy::result_large_err)]
    pub fn resolve_ref(
        &self,
        mirror_dir: &Path,
        url: &GitUrl,
        reference: &GitRef,
    ) -> Result<GitOid, GitError> {
        let valid_ref_name = |name: &str| -> bool {
            !name.is_empty()
                && !name.starts_with('-')
                && !name.contains("..")
                && !name.contains('\\')
                && !name.chars().any(|c| c.is_ascii_control() || c.is_ascii_whitespace())
        };
        let rev_expr = match reference {
            GitRef::Rev(oid) => format!("{oid}^{{commit}}"),
            GitRef::Tag(tag) => {
                if !valid_ref_name(tag) {
                    return Err(GitError::RefNotFound {
                        url: url.to_string(),
                        reference: tag.to_string(),
                    });
                }
                format!("refs/tags/{tag}^{{commit}}")
            }
            GitRef::Channel(ch) => {
                if !valid_ref_name(ch) {
                    return Err(GitError::RefNotFound {
                        url: url.to_string(),
                        reference: ch.to_string(),
                    });
                }
                format!("refs/heads/{ch}^{{commit}}")
            }
            GitRef::Version(req) => {
                return Err(GitError::RefNotFound {
                    url: url.to_string(),
                    reference: req.to_string(),
                });
            }
        };
        let out = run_git(
            None,
            [
                "--git-dir",
                mirror_dir.to_string_lossy().as_ref(),
                "rev-parse",
                "--verify",
                "--quiet",
                &rev_expr,
            ],
        )
        .map_err(|_| GitError::RefNotFound {
            url: url.to_string(),
            reference: reference.to_string(),
        })?;
        out.trim().parse()
    }

    /// Returns the Unix commit timestamp (`%ct`) for `oid`.
    #[allow(clippy::result_large_err)]
    pub fn commit_timestamp(&self, mirror_dir: &Path, oid: &GitOid) -> Result<u64, GitError> {
        let out = run_git(
            None,
            [
                "--git-dir",
                mirror_dir.to_string_lossy().as_ref(),
                "show",
                "-s",
                "--format=%ct",
                oid.as_str(),
            ],
        )?;
        out.trim()
            .parse::<u64>()
            .map_err(|_| GitError::CommandFailed {
                args: format!("show -s --format=%ct {oid}"),
                stderr: format!("invalid commit timestamp '{}'", out.trim()),
            })
    }

    #[allow(clippy::result_large_err)]
    pub(super) fn list_commit_entries(
        &self,
        mirror_dir: &Path,
        oid: &GitOid,
    ) -> Result<Vec<TreeBlobEntry>, GitError> {
        let mut batch = BatchCatFile::spawn(mirror_dir)?;
        self.list_commit_entries_with_batch(oid, &mut batch)
    }

    #[allow(clippy::result_large_err)]
    pub(super) fn list_commit_entries_with_batch(
        &self,
        oid: &GitOid,
        batch: &mut BatchCatFile,
    ) -> Result<Vec<TreeBlobEntry>, GitError> {
        batch.list_tree_recursive(&format!("{oid}^{{tree}}"))
    }

    #[allow(clippy::result_large_err)]
    pub(super) fn read_tree_files_from_entries(
        &self,
        mirror_dir: &Path,
        entries: &[TreeBlobEntry],
        subdir: Option<&str>,
    ) -> Result<PackageFileMap, GitError> {
        let mut batch = BatchCatFile::spawn(mirror_dir)?;
        self.read_tree_files_from_entries_with_batch(entries, subdir, &mut batch)
    }

    #[allow(clippy::result_large_err)]
    pub(super) fn read_tree_files_from_entries_with_batch(
        &self,
        entries: &[TreeBlobEntry],
        subdir: Option<&str>,
        batch: &mut BatchCatFile,
    ) -> Result<PackageFileMap, GitError> {
        if let Some(sub) = subdir {
            validate_subdir(sub).map_err(GitError::InvalidSubdir)?;
        }
        let prefix_slash = subdir.map(|s| format!("{s}/"));
        let mut blobs = Vec::new();
        for e in entries {
            let rel_path = match &prefix_slash {
                Some(pfx) => {
                    let Some(stripped) = e.path.strip_prefix(pfx.as_str()) else {
                        continue;
                    };
                    stripped
                }
                None => e.path.as_str(),
            };
            if e.mode == "120000" || e.mode == "160000" {
                return Err(GitError::UnsafeTreeEntry {
                    path: rel_path.to_string(),
                    mode: e.mode.clone(),
                });
            }
            if !e.is_blob {
                continue;
            }
            blobs.push((rel_path.to_string(), e.blob_oid.clone()));
        }
        if blobs.is_empty() {
            return Ok(BTreeMap::new());
        }
        batch.read_blobs(&blobs)
    }

    /// Reads all regular files under `oid` (or `oid:subdir`) safely without touching the working tree.
    ///
    /// Rejects symlinks (`120000`) and gitlinks/submodules (`160000`).
    #[allow(clippy::result_large_err)]
    pub fn read_tree_files(
        &self,
        mirror_dir: &Path,
        oid: &GitOid,
        subdir: Option<&str>,
    ) -> Result<BTreeMap<String, Vec<u8>>, GitError> {
        let mut batch = BatchCatFile::spawn(mirror_dir)?;
        self.read_tree_files_with_batch(oid, subdir, &mut batch)
    }

    #[allow(clippy::result_large_err)]
    pub(super) fn read_tree_files_with_batch(
        &self,
        oid: &GitOid,
        subdir: Option<&str>,
        batch: &mut BatchCatFile,
    ) -> Result<BTreeMap<String, Vec<u8>>, GitError> {
        if let Some(sub) = subdir {
            validate_subdir(sub).map_err(GitError::InvalidSubdir)?;
        }
        let tree_spec = match subdir {
            Some(sub) => format!("{oid}:{sub}"),
            None => format!("{oid}^{{tree}}"),
        };
        let entries = batch.list_tree_recursive(&tree_spec)?;
        let mut blobs = Vec::new();
        for e in entries {
            if e.mode == "120000" || e.mode == "160000" {
                return Err(GitError::UnsafeTreeEntry {
                    path: e.path,
                    mode: e.mode,
                });
            }
            if !e.is_blob {
                continue;
            }
            blobs.push((e.path, e.blob_oid));
        }

        if blobs.is_empty() {
            return Ok(BTreeMap::new());
        }
        batch.read_blobs(&blobs)
    }

    fn meta_cache_path(
        &self,
        oid: &GitOid,
        subdir: Option<&str>,
        epoch_hint: Option<ApiEpoch>,
    ) -> PathBuf {
        let key_input = format!(
            "{oid}:{}:{}",
            subdir.unwrap_or(""),
            epoch_hint.map(|e| e.to_string()).unwrap_or_default()
        );
        hash_bytes("rush-git-meta-v2", key_input.as_bytes()).sharded_path(
            &self.cache_dir,
            &["meta"],
            ".meta",
        )
    }

    pub(super) fn try_read_commit_meta_cache_only(
        &self,
        oid: &GitOid,
        subdir: Option<&str>,
        epoch_hint: Option<ApiEpoch>,
    ) -> Option<CachedCommitMeta> {
        let meta_path = self.meta_cache_path(oid, subdir, epoch_hint);
        let raw = fs::read(&meta_path).ok()?;
        let (content_hash, api_hash, commit_ts, manifest_bytes) = decode_commit_meta(&raw)?;
        Some(CachedCommitMeta {
            content_hash,
            api_hash,
            commit_ts,
            manifest_bytes,
            files: None,
        })
    }

    #[allow(clippy::result_large_err, clippy::too_many_arguments)]
    fn build_commit_meta_cached(
        &self,
        mirror_dir: &Path,
        url: &GitUrl,
        oid: &GitOid,
        subdir: Option<&str>,
        epoch_hint: Option<ApiEpoch>,
        known_commit_ts: Option<u64>,
        commit_entries: Option<&[TreeBlobEntry]>,
        batch: Option<&mut BatchCatFile>,
    ) -> Result<CachedCommitMeta, GitError> {
        let files = match (commit_entries, batch) {
            (Some(entries), Some(b)) => {
                self.read_tree_files_from_entries_with_batch(entries, subdir, b)?
            }
            (Some(entries), None) => {
                self.read_tree_files_from_entries(mirror_dir, entries, subdir)?
            }
            (None, Some(b)) => self.read_tree_files_with_batch(oid, subdir, b)?,
            (None, None) => self.read_tree_files(mirror_dir, oid, subdir)?,
        };
        let Some((manifest_name, manifest_raw)) = PackageManifest::find_manifest_in_tree(&files) else {
            return Err(GitError::ManifestMissing {
                url: url.to_string(),
                commit: oid.clone(),
                subdir: subdir.map(str::to_string),
            });
        };
        let manifest_bytes = manifest_raw.to_vec();
        let content_hash = hash_source_tree(&files);
        let api_hash = std::str::from_utf8(&manifest_bytes)
            .ok()
            .and_then(|s| PackageManifest::parse_manifest_file(manifest_name, s).ok())
            .map(|parsed_manifest| {
                let epoch = epoch_hint.unwrap_or_else(|| parsed_manifest.version.api_epoch());
                crate::surface::extract_api_snapshot(&parsed_manifest, epoch, &files).api_hash()
            })
            .unwrap_or_else(|| hash_bytes("rush-git-manifest-api-v1", &manifest_bytes));
        let commit_ts = match known_commit_ts {
            Some(ts) => ts,
            None => self.commit_timestamp(mirror_dir, oid)?,
        };

        let meta_path = self.meta_cache_path(oid, subdir, epoch_hint);
        let encoded = encode_commit_meta(&content_hash, &api_hash, commit_ts, &manifest_bytes);
        let _ = write_atomic_file(&meta_path, &encoded);

        Ok(CachedCommitMeta {
            content_hash,
            api_hash,
            commit_ts,
            manifest_bytes,
            files: Some(files),
        })
    }

    fn workspace_index_cache_path(&self, oid: &GitOid) -> PathBuf {
        hash_bytes("rush-git-ws-v1", oid.as_str().as_bytes()).sharded_path(
            &self.cache_dir,
            &["ws"],
            ".ws",
        )
    }

    pub(super) fn try_read_workspace_index_cache_only(
        &self,
        oid: &GitOid,
    ) -> Option<Vec<WorkspaceManifestEntry>> {
        let ws_path = self.workspace_index_cache_path(oid);
        let raw = fs::read(&ws_path).ok()?;
        decode_workspace_index(&raw)
    }

    #[allow(clippy::result_large_err)]
    pub(super) fn build_workspace_index_cached(
        &self,
        mirror_dir: &Path,
        oid: &GitOid,
        commit_entries: &[TreeBlobEntry],
        batch: Option<&mut BatchCatFile>,
    ) -> Result<Vec<WorkspaceManifestEntry>, GitError> {
        let mut owned_batch;
        let batch_ref = match batch {
            Some(b) => b,
            None => {
                owned_batch = BatchCatFile::spawn(mirror_dir)?;
                &mut owned_batch
            }
        };
        let mut root_manifest: Option<(String, String)> = None;
        let mut candidate_manifests: BTreeMap<String, (String, String)> = BTreeMap::new();
        for e in commit_entries {
            if !e.is_blob || e.mode == "120000" || e.mode == "160000" {
                continue;
            }
            if e.path == "Rush.toml" {
                root_manifest = Some(("Rush.toml".to_string(), e.blob_oid.clone()));
            } else if e.path == "rush.pkg" && root_manifest.is_none() {
                root_manifest = Some(("rush.pkg".to_string(), e.blob_oid.clone()));
            } else if let Some(dir) = e.path.strip_suffix("/Rush.toml") {
                candidate_manifests.insert(dir.to_string(), (e.path.clone(), e.blob_oid.clone()));
            } else if let Some(dir) = e.path.strip_suffix("/rush.pkg")
                && !candidate_manifests.contains_key(dir)
            {
                candidate_manifests.insert(dir.to_string(), (e.path.clone(), e.blob_oid.clone()));
            }
        }

        let mut entries = Vec::new();
        let mut workspace_members: Vec<String> = Vec::new();
        if let Some((root_name, root_oid)) = root_manifest {
            let fetched = batch_ref.read_blobs(&[(root_name.clone(), root_oid)])?;
            if let Some(root_bytes) = fetched.get(&root_name)
                && let Ok(root_str) = std::str::from_utf8(root_bytes)
            {
                if let Ok(members) = parse_workspace_members(root_str) {
                    workspace_members = members;
                }
                if let Ok(root_pkg) = PackageManifest::parse_manifest_file(&root_name, root_str) {
                    entries.push(WorkspaceManifestEntry {
                        subdir: None,
                        package: root_pkg.name,
                        explicit_major: root_pkg.version_explicit.then_some(root_pkg.version.major),
                        flags: WS_FLAG_ROOT,
                    });
                }
            }
        }

        let mut to_fetch: Vec<(String, String)> = Vec::new();
        let mut selected_flags: BTreeMap<String, (String, u8)> = BTreeMap::new();
        for (dir, (rel_path, blob_oid)) in candidate_manifests {
            let mut flags = 0u8;
            if is_major_epoch_dir(&dir) {
                flags |= WS_FLAG_MAJOR_DIR;
            }
            if workspace_members
                .iter()
                .any(|pat| match_workspace_member(pat, &dir))
            {
                flags |= WS_FLAG_MEMBER;
            }
            if flags != 0 {
                selected_flags.insert(rel_path.clone(), (dir, flags));
                to_fetch.push((rel_path, blob_oid));
            }
        }

        if !to_fetch.is_empty() {
            let blobs = batch_ref.read_blobs(&to_fetch)?;
            for (rel_path, raw_manifest) in blobs {
                let Some((dir, flags)) = selected_flags.get(&rel_path) else {
                    continue;
                };
                if let Ok(src) = std::str::from_utf8(&raw_manifest)
                    && let Ok(member_pkg) = PackageManifest::parse_manifest_file(&rel_path, src)
                {
                    entries.push(WorkspaceManifestEntry {
                        subdir: Some(dir.clone()),
                        package: member_pkg.name,
                        explicit_major: member_pkg
                            .version_explicit
                            .then_some(member_pkg.version.major),
                        flags: *flags,
                    });
                }
            }
        }

        let ws_path = self.workspace_index_cache_path(oid);
        let encoded = encode_workspace_index(&entries);
        let _ = write_atomic_file(&ws_path, &encoded);

        Ok(entries)
    }

    #[allow(clippy::result_large_err)]
    fn read_workspace_index_cached(
        &self,
        mirror_dir: &Path,
        oid: &GitOid,
    ) -> Result<Vec<WorkspaceManifestEntry>, GitError> {
        if let Some(entries) = self.try_read_workspace_index_cache_only(oid) {
            return Ok(entries);
        }
        let commit_entries = self.list_commit_entries(mirror_dir, oid)?;
        self.build_workspace_index_cached(mirror_dir, oid, &commit_entries, None)
    }

    /// Discovers which subdirectory (or `None` for repo root) holds `target_pkg` at commit `oid`.
    ///
    /// Supports Go-style `v<MAJOR>/` folders for major epochs `>= 2` and monorepo
    /// `[workspace] members` discovery (backed by the batched `RWS1` workspace index cache).
    #[allow(clippy::result_large_err)]
    pub fn discover_package_subdir(
        &self,
        mirror_dir: &Path,
        url: &GitUrl,
        oid: &GitOid,
        target_pkg: &PackageId,
        tag_version: Option<&Version>,
    ) -> Result<Option<String>, GitError> {
        let entries = self.read_workspace_index_cached(mirror_dir, oid)?;
        select_subdir_from_ws_entries(&entries, url, oid, target_pkg, tag_version)
    }

    /// Loads and validates `rush.pkg` and package files at `(url, subdir, oid)` using
    /// explicit version in `rush.pkg`.
    #[allow(clippy::result_large_err)]
    pub fn load_index_entry(
        &self,
        mirror_dir: &Path,
        url: &GitUrl,
        subdir: Option<&str>,
        oid: &GitOid,
    ) -> Result<(IndexEntry, BTreeMap<String, Vec<u8>>), GitError> {
        self.load_index_entry_ex(mirror_dir, url, subdir, oid, None, None, None)
    }

    /// Full Git package loader supporting tag-derived versions, channel pseudo-versions,
    /// channel epoch validation, and intra-monorepo `path` dependency rewriting.
    #[allow(clippy::result_large_err, clippy::too_many_arguments)]
    pub fn load_index_entry_ex(
        &self,
        mirror_dir: &Path,
        url: &GitUrl,
        subdir: Option<&str>,
        oid: &GitOid,
        tag_info: Option<(&str, &Version)>,
        channel: Option<&str>,
        tag_prefix: Option<&str>,
    ) -> Result<(IndexEntry, BTreeMap<String, Vec<u8>>), GitError> {
        let (entry, maybe_files) = self.load_index_entry_meta_only(
            mirror_dir, url, subdir, oid, tag_info, channel, tag_prefix, None, None, None, None,
        )?;
        let files = match maybe_files {
            Some(f) => f,
            None => self.read_tree_files(mirror_dir, oid, subdir)?,
        };
        Ok((entry, files))
    }

    #[allow(clippy::result_large_err, clippy::too_many_arguments)]
    pub(super) fn load_index_entry_meta_only(
        &self,
        mirror_dir: &Path,
        url: &GitUrl,
        subdir: Option<&str>,
        oid: &GitOid,
        tag_info: Option<(&str, &Version)>,
        channel: Option<&str>,
        tag_prefix: Option<&str>,
        known_commit_ts: Option<u64>,
        commit_entries: Option<&[TreeBlobEntry]>,
        preloaded_meta: Option<CachedCommitMeta>,
        batch: Option<&mut BatchCatFile>,
    ) -> Result<(IndexEntry, Option<PackageFileMap>), GitError> {
        let epoch_hint = tag_info
            .map(|(_, v)| v.api_epoch())
            .or_else(|| channel.and_then(parse_channel_epoch));
        let cached_meta = match preloaded_meta {
            Some(hit) => hit,
            None => match self.try_read_commit_meta_cache_only(oid, subdir, epoch_hint) {
                Some(hit) => hit,
                None => self.build_commit_meta_cached(
                    mirror_dir,
                    url,
                    oid,
                    subdir,
                    epoch_hint,
                    known_commit_ts,
                    commit_entries,
                    batch,
                )?,
            },
        };
        let manifest_str = std::str::from_utf8(&cached_meta.manifest_bytes).map_err(|_| {
            GitError::ManifestInvalid {
                url: url.to_string(),
                commit: oid.clone(),
                message: "rush.pkg is not valid UTF-8".to_string(),
            }
        })?;
        let mut manifest = PackageManifest::parse(manifest_str)
            .or_else(|_| PackageManifest::parse_rush_toml(manifest_str))
            .map_err(|e| GitError::ManifestInvalid {
                url: url.to_string(),
                commit: oid.clone(),
                message: e.to_string(),
            })?;
        manifest
            .validate_for_git_repo()
            .map_err(|errs| GitError::ManifestInvalid {
                url: url.to_string(),
                commit: oid.clone(),
                message: errs
                    .into_iter()
                    .map(|e| e.to_string())
                    .collect::<Vec<_>>()
                    .join("; "),
            })?;

        let published_at_secs = cached_meta.commit_ts;
        let resolved_version = if let Some((tag_name, tag_ver)) = tag_info {
            if manifest.version_explicit && &manifest.version != tag_ver {
                return Err(GitError::TagVersionMismatch {
                    package: manifest.name,
                    tag: tag_name.to_string(),
                    tag_version: tag_ver.clone(),
                    manifest_version: manifest.version,
                });
            }
            tag_ver.clone()
        } else if manifest.version_explicit {
            manifest.version.clone()
        } else {
            let base = self.nearest_ancestor_version_tag(mirror_dir, oid, subdir, tag_prefix)?;
            let base_ref = base.as_ref().map(|(v, o)| (v, o));
            synthesize_pseudo_version(base_ref, channel, oid, published_at_secs)
        };

        if let Some(ch) = channel
            && let Some(expected_epoch) = parse_channel_epoch(ch)
            && resolved_version.api_epoch() != expected_epoch
        {
            return Err(GitError::ChannelEpochMismatch {
                package: manifest.name,
                channel: ch.to_string(),
                expected_epoch,
                actual_version: resolved_version,
            });
        }

        // Re-check 0.x public dependency rule when version came from a tag.
        if !manifest.version_explicit && resolved_version.major >= 1 {
            for dep in &manifest.public_dependencies {
                for ep in dep.req.epochs() {
                    if matches!(ep, ApiEpoch::Zero(_)) {
                        return Err(GitError::ManifestInvalid {
                            url: url.to_string(),
                            commit: oid.clone(),
                            message: format!(
                                "stable package {} ({}) cannot expose pre-1.0 public dependency {} (epoch {})",
                                manifest.name, resolved_version, dep.package, ep
                            ),
                        });
                    }
                }
            }
        }

        // Rewrite intra-monorepo relative `path` dependencies to the same Git repository.
        let sentinel = Version::new(0, 0, 0);
        for dep in manifest
            .public_dependencies
            .iter_mut()
            .chain(manifest.dependencies.iter_mut())
        {
            if dep.git.is_none()
                && let Some(rel_path) = dep.path.take()
            {
                let dep_subdir = resolve_relative_subdir(subdir, &rel_path).map_err(|msg| {
                    GitError::ManifestInvalid {
                        url: url.to_string(),
                        commit: oid.clone(),
                        message: msg,
                    }
                })?;
                let uses_sentinel = matches!(&dep.req, VersionReq::Compatible(v) if v == &sentinel);
                let reference = if uses_sentinel {
                    GitRef::Rev(oid.clone())
                } else {
                    GitRef::Version(dep.req.clone())
                };
                dep.git = Some(GitDependencySpec {
                    url: url.clone(),
                    subdir: dep_subdir,
                    tag_prefix: None,
                    reference,
                });
            }
        }

        let api_hash = cached_meta.api_hash;
        let source = format_locked_git_source_with_channel(url, subdir, channel, oid);

        let entry = IndexEntry {
            package: manifest.name,
            version: resolved_version,
            source,
            content_hash: cached_meta.content_hash,
            api_hash,
            state_epoch: manifest.state_epoch,
            lang_min: manifest.lang_req,
            published_at_secs,
            transactional: manifest.transactional,
            singleton: manifest.singleton,
            entry: manifest.entry,
            capabilities: manifest.capabilities_required,
            public_deps: manifest.public_dependencies,
            deps: manifest.dependencies,
            yanked: None,
            advisories: Vec::new(),
        };
        Ok((entry, cached_meta.files))
    }

    /// Verifies that a locked Git package's `tag_name` still points to the locked commit
    /// (detecting force-pushed tag rewrites) and that its tree digest matches `content_hash`.
    #[allow(clippy::result_large_err)]
    pub fn verify_locked_tag(
        &self,
        locked: &LockedPackage,
        tag_name: &str,
    ) -> Result<(), GitError> {
        let parsed = parse_locked_git_source(&locked.source).ok_or_else(|| {
            GitError::InvalidUrl(format!("not a locked git source: '{}'", locked.source))
        })?;
        let url: GitUrl = parsed.url.parse()?;
        let mirror = self.sync_repo(&url)?;
        let remote_commit = self.resolve_ref(&mirror, &url, &GitRef::Tag(tag_name.to_string()))?;
        if remote_commit != parsed.commit {
            return Err(GitError::TagMoved {
                package: locked.id.clone(),
                tag: tag_name.to_string(),
                locked_commit: parsed.commit,
                remote_commit,
            });
        }
        let files = self.read_tree_files(&mirror, &parsed.commit, parsed.subdir.as_deref())?;
        let actual = hash_source_tree(&files);
        if actual != locked.content_hash {
            return Err(GitError::ContentMismatch {
                package: locked.id.clone(),
                commit: parsed.commit,
                expected: locked.content_hash,
                actual,
            });
        }
        Ok(())
    }

    /// Verifies the cryptographic signature (`git verify-tag`) on `tag_name` in `mirror_dir`.
    #[allow(clippy::result_large_err)]
    pub fn verify_tag_signature(&self, mirror_dir: &Path, tag_name: &str) -> Result<(), GitError> {
        run_git(
            None,
            [
                "--git-dir",
                mirror_dir.to_string_lossy().as_ref(),
                "verify-tag",
                "--",
                tag_name,
            ],
        )?;
        Ok(())
    }
}

#[allow(clippy::result_large_err)]
pub(super) fn select_subdir_from_ws_entries(
    entries: &[WorkspaceManifestEntry],
    url: &GitUrl,
    oid: &GitOid,
    target_pkg: &PackageId,
    tag_version: Option<&Version>,
) -> Result<Option<String>, GitError> {
    let root_entry = entries.iter().find(|e| e.flags & WS_FLAG_ROOT != 0);

    // 1. Go-style v<MAJOR>/ subdirectory if requested tag has major >= 2.
    if let Some(tv) = tag_version
        && tv.major >= 2
    {
        let major_sub = format!("v{}", tv.major);
        if let Some(major_entry) = entries.iter().find(|e| {
            e.flags & WS_FLAG_MAJOR_DIR != 0
                && e.subdir.as_deref() == Some(major_sub.as_str())
                && &e.package == target_pkg
        }) {
            let root_already_matches_major = root_entry.is_some_and(|rp| {
                &rp.package == target_pkg && rp.explicit_major.is_some_and(|m| m >= tv.major)
            });
            if !root_already_matches_major {
                return Ok(major_entry.subdir.clone());
            }
        }
    }

    // 2. Root package matches target_pkg directly.
    if let Some(rp) = root_entry
        && &rp.package == target_pkg
    {
        return Ok(None);
    }

    // 3. Monorepo [workspace] members discovery.
    if let Some(member) = entries
        .iter()
        .find(|e| e.flags & WS_FLAG_MEMBER != 0 && &e.package == target_pkg)
    {
        return Ok(member.subdir.clone());
    }

    Err(GitError::ManifestMissing {
        url: url.to_string(),
        commit: oid.clone(),
        subdir: None,
    })
}

fn is_major_epoch_dir(dir: &str) -> bool {
    let Some(num_str) = dir.strip_prefix('v') else {
        return false;
    };
    !num_str.is_empty()
        && num_str.bytes().all(|b| b.is_ascii_digit())
        && num_str.parse::<u64>().is_ok_and(|n| n >= 2)
}

pub(crate) fn match_workspace_member(pattern: &str, dir: &str) -> bool {
    let pat = pattern.trim_end_matches('/');
    if pat == "**" {
        return !dir.is_empty();
    }
    if let Some(prefix) = pat.strip_suffix("/**") {
        return dir
            .strip_prefix(prefix)
            .and_then(|r| r.strip_prefix('/'))
            .is_some_and(|rest| !rest.is_empty());
    }
    if let Some(prefix) = pat.strip_suffix("/*") {
        let Some(rest) = dir.strip_prefix(prefix) else {
            return false;
        };
        let Some(leaf) = rest.strip_prefix('/') else {
            return false;
        };
        !leaf.is_empty() && !leaf.contains('/')
    } else {
        pat == dir
    }
}

/// Persistent `git cat-file --batch` worker eliminating per-call subprocess and thread spawns.
pub(super) struct BatchCatFile {
    child: Child,
    writer: Option<BufWriter<ChildStdin>>,
    reader: BufReader<ChildStdout>,
}

impl Drop for BatchCatFile {
    fn drop(&mut self) {
        drop(self.writer.take());
        let _ = self.child.wait();
    }
}

impl BatchCatFile {
    #[allow(clippy::result_large_err)]
    pub(super) fn spawn(mirror_dir: &Path) -> Result<Self, GitError> {
        let mut child = Command::new(git_binary())
            .env("GIT_TERMINAL_PROMPT", "0")
            .args([
                "--git-dir",
                mirror_dir.to_string_lossy().as_ref(),
                "cat-file",
                "--batch",
            ])
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
            .map_err(|e| GitError::CommandFailed {
                args: "cat-file --batch".to_string(),
                stderr: e.to_string(),
            })?;
        let stdin = child.stdin.take().ok_or_else(|| GitError::CommandFailed {
            args: "cat-file --batch".to_string(),
            stderr: "missing stdin pipe".to_string(),
        })?;
        let stdout = child.stdout.take().ok_or_else(|| GitError::CommandFailed {
            args: "cat-file --batch".to_string(),
            stderr: "missing stdout pipe".to_string(),
        })?;
        Ok(Self {
            child,
            writer: Some(BufWriter::new(stdin)),
            reader: BufReader::new(stdout),
        })
    }

    #[allow(clippy::result_large_err)]
    fn fetch_specs<F>(&mut self, specs: &[&str], mut on_object: F) -> Result<(), GitError>
    where
        F: FnMut(usize, &str, Vec<u8>) -> Result<(), GitError>,
    {
        // Keep each pipelined batch well under the 16 KiB OS pipe buffer so synchronous
        // write+flush never deadlocks with child stdout.
        const CHUNK_SPECS: usize = 128;
        let mut header = String::new();
        for (chunk_idx, chunk) in specs.chunks(CHUNK_SPECS).enumerate() {
            let base = chunk_idx * CHUNK_SPECS;
            {
                let writer = self.writer.as_mut().ok_or_else(|| GitError::CommandFailed {
                    args: "cat-file --batch".to_string(),
                    stderr: "stdin closed".to_string(),
                })?;
                for spec in chunk {
                    writeln!(writer, "{spec}").map_err(|e| GitError::CommandFailed {
                        args: "cat-file --batch".to_string(),
                        stderr: format!("stdin write error: {e}"),
                    })?;
                }
                writer.flush().map_err(|e| GitError::CommandFailed {
                    args: "cat-file --batch".to_string(),
                    stderr: format!("stdin flush error: {e}"),
                })?;
            }
            for (local_idx, spec) in chunk.iter().enumerate() {
                header.clear();
                let read_n =
                    self.reader
                        .read_line(&mut header)
                        .map_err(|e| GitError::CommandFailed {
                            args: "cat-file --batch".to_string(),
                            stderr: e.to_string(),
                        })?;
                if read_n == 0 {
                    return Err(GitError::CommandFailed {
                        args: "cat-file --batch".to_string(),
                        stderr: format!("unexpected EOF reading object {spec}"),
                    });
                }
                let header_trimmed = header.trim_end_matches(['\r', '\n']);
                let mut parts = header_trimmed.split_whitespace();
                let _oid = parts.next();
                let obj_type = parts.next().unwrap_or("");
                if obj_type == "missing" {
                    return Err(GitError::CommandFailed {
                        args: format!("cat-file {spec}"),
                        stderr: format!("object missing: {spec}"),
                    });
                }
                let size_str = parts.next();
                let (Some(size_str), true) = (size_str, parts.next().is_none()) else {
                    return Err(GitError::CommandFailed {
                        args: "cat-file --batch".to_string(),
                        stderr: format!("unexpected cat-file header '{header_trimmed}'"),
                    });
                };
                const MAX_GIT_BLOB_BYTES: usize = 64 * 1024 * 1024;
                let size: usize = size_str.parse().map_err(|_| GitError::CommandFailed {
                    args: "cat-file --batch".to_string(),
                    stderr: format!("invalid object size in '{header_trimmed}'"),
                })?;
                if size > MAX_GIT_BLOB_BYTES {
                    return Err(GitError::CommandFailed {
                        args: "cat-file --batch".to_string(),
                        stderr: format!("git object exceeded {MAX_GIT_BLOB_BYTES} byte limit"),
                    });
                }
                let mut buf = vec![0u8; size];
                self.reader
                    .read_exact(&mut buf)
                    .map_err(|e| GitError::CommandFailed {
                        args: "cat-file --batch".to_string(),
                        stderr: e.to_string(),
                    })?;
                let mut nl = [0u8; 1];
                self.reader
                    .read_exact(&mut nl)
                    .map_err(|e| GitError::CommandFailed {
                        args: "cat-file --batch".to_string(),
                        stderr: e.to_string(),
                    })?;
                on_object(base + local_idx, obj_type, buf)?;
            }
        }
        Ok(())
    }

    #[allow(clippy::result_large_err)]
    pub(super) fn read_blobs(
        &mut self,
        blobs: &[(String, String)],
    ) -> Result<BTreeMap<String, Vec<u8>>, GitError> {
        let specs: Vec<&str> = blobs.iter().map(|(_, oid)| oid.as_str()).collect();
        let mut files = BTreeMap::new();
        self.fetch_specs(&specs, |idx, obj_type, buf| {
            if obj_type != "blob" {
                return Err(GitError::CommandFailed {
                    args: "cat-file --batch".to_string(),
                    stderr: format!("expected blob for '{}', got '{obj_type}'", blobs[idx].0),
                });
            }
            files.insert(blobs[idx].0.clone(), buf);
            Ok(())
        })?;
        Ok(files)
    }

    #[allow(clippy::result_large_err)]
    pub(super) fn list_tree_recursive(
        &mut self,
        root_spec: &str,
    ) -> Result<Vec<TreeBlobEntry>, GitError> {
        const MAX_TREE_DEPTH: usize = 64;
        let mut out = Vec::new();
        let mut level: Vec<(String, String)> = vec![(String::new(), root_spec.to_string())];
        let mut depth = 0usize;
        while !level.is_empty() {
            depth += 1;
            if depth > MAX_TREE_DEPTH {
                return Err(GitError::CommandFailed {
                    args: "cat-file --batch".to_string(),
                    stderr: format!("git tree recursion exceeded depth {MAX_TREE_DEPTH}"),
                });
            }
            let specs: Vec<&str> = level.iter().map(|(_, s)| s.as_str()).collect();
            let mut next_level = Vec::new();
            self.fetch_specs(&specs, |idx, obj_type, raw| {
                let prefix = &level[idx].0;
                if obj_type != "tree" {
                    // Match `git ls-tree`: non-tree targets produce empty output if non-missing.
                    return Ok(());
                }
                parse_raw_tree(prefix, &raw, specs[idx], &mut out, &mut next_level)
            })?;
            level = next_level;
        }
        Ok(out)
    }
}

#[allow(clippy::result_large_err)]
fn parse_raw_tree(
    prefix: &str,
    raw: &[u8],
    tree_spec: &str,
    out: &mut Vec<TreeBlobEntry>,
    next_trees: &mut Vec<(String, String)>,
) -> Result<(), GitError> {
    const HEX: &[u8; 16] = b"0123456789abcdef";
    let mut pos = 0usize;
    while pos < raw.len() {
        let Some(sp_rel) = raw[pos..].iter().position(|&b| b == b' ') else {
            return Err(GitError::CommandFailed {
                args: format!("cat-file {tree_spec}"),
                stderr: "malformed git tree entry missing space".to_string(),
            });
        };
        let mode = std::str::from_utf8(&raw[pos..pos + sp_rel]).map_err(|_| {
            GitError::CommandFailed {
                args: format!("cat-file {tree_spec}"),
                stderr: "non-UTF-8 tree mode".to_string(),
            }
        })?;
        let name_start = pos + sp_rel + 1;
        let Some(nul_rel) = raw[name_start..].iter().position(|&b| b == 0) else {
            return Err(GitError::CommandFailed {
                args: format!("cat-file {tree_spec}"),
                stderr: "malformed git tree entry missing NUL".to_string(),
            });
        };
        let name =
            std::str::from_utf8(&raw[name_start..name_start + nul_rel]).map_err(|_| {
                GitError::CommandFailed {
                    args: format!("cat-file {tree_spec}"),
                    stderr: "non-UTF-8 file path in git tree".to_string(),
                }
            })?;
        if name.is_empty()
            || name == "."
            || name == ".."
            || name.contains('/')
            || name.contains('\\')
            || name.contains('\0')
        {
            return Err(GitError::CommandFailed {
                args: format!("cat-file {tree_spec}"),
                stderr: format!("unsafe entry name '{name}' in git tree"),
            });
        }
        let oid_start = name_start + nul_rel + 1;
        if oid_start + 20 > raw.len() {
            return Err(GitError::CommandFailed {
                args: format!("cat-file {tree_spec}"),
                stderr: "truncated oid in git tree".to_string(),
            });
        }
        let mut hex_buf = [0u8; 40];
        for (i, &byte) in raw[oid_start..oid_start + 20].iter().enumerate() {
            hex_buf[i * 2] = HEX[(byte >> 4) as usize];
            hex_buf[i * 2 + 1] = HEX[(byte & 0x0f) as usize];
        }
        let oid_hex = std::str::from_utf8(&hex_buf)
            .expect("ASCII hex")
            .to_string();
        pos = oid_start + 20;

        let full_path = if prefix.is_empty() {
            name.to_string()
        } else {
            format!("{prefix}/{name}")
        };
        if mode == "40000" || mode == "040000" {
            next_trees.push((full_path, oid_hex));
        } else {
            let is_blob = mode != "120000" && mode != "160000";
            out.push(TreeBlobEntry {
                mode: mode.to_string(),
                is_blob,
                path: full_path,
                blob_oid: oid_hex,
            });
        }
    }
    Ok(())
}

pub(super) fn resolve_head_oid_fast(mirror_dir: &Path) -> Option<GitOid> {
    let head_raw = fs::read_to_string(mirror_dir.join("HEAD")).ok()?;
    let head = head_raw.trim();
    if let Ok(oid) = head.parse::<GitOid>() {
        return Some(oid);
    }
    let ref_name = head.strip_prefix("ref: ")?.trim();
    if !ref_name.starts_with("refs/")
        || ref_name.contains("..")
        || ref_name.contains('\\')
        || ref_name.contains('\0')
    {
        return None;
    }
    if let Ok(ref_raw) = fs::read_to_string(mirror_dir.join(ref_name))
        && let Ok(oid) = ref_raw.trim().parse::<GitOid>()
    {
        return Some(oid);
    }
    if let Ok(packed) = fs::read_to_string(mirror_dir.join("packed-refs")) {
        for line in packed.lines() {
            if line.is_empty() || line.starts_with('#') || line.starts_with('^') {
                continue;
            }
            if let Some((oid_str, name)) = line.split_once(' ')
                && name.trim() == ref_name
                && let Ok(oid) = oid_str.trim().parse::<GitOid>()
            {
                return Some(oid);
            }
        }
    }
    None
}

fn encode_commit_meta(
    content_hash: &ContentHash,
    api_hash: &ContentHash,
    commit_ts: u64,
    manifest: &[u8],
) -> Vec<u8> {
    let mut out = Vec::with_capacity(4 + 32 + 32 + 8 + 8 + manifest.len());
    out.extend_from_slice(b"RGM2");
    out.extend_from_slice(content_hash.as_bytes());
    out.extend_from_slice(api_hash.as_bytes());
    out.extend_from_slice(&commit_ts.to_le_bytes());
    out.extend_from_slice(&(manifest.len() as u64).to_le_bytes());
    out.extend_from_slice(manifest);
    out
}

fn decode_commit_meta(raw: &[u8]) -> Option<(ContentHash, ContentHash, u64, Vec<u8>)> {
    if raw.len() < 84 || &raw[..4] != b"RGM2" {
        return None;
    }
    let mut content_bytes = [0u8; 32];
    content_bytes.copy_from_slice(&raw[4..36]);
    let mut api_bytes = [0u8; 32];
    api_bytes.copy_from_slice(&raw[36..68]);
    let ts = u64::from_le_bytes(raw[68..76].try_into().ok()?);
    let len = usize::try_from(u64::from_le_bytes(raw[76..84].try_into().ok()?)).ok()?;
    let end = 84usize.checked_add(len)?;
    if raw.len() != end {
        return None;
    }
    Some((
        ContentHash::from_bytes(content_bytes),
        ContentHash::from_bytes(api_bytes),
        ts,
        raw[84..].to_vec(),
    ))
}

fn encode_workspace_index(entries: &[WorkspaceManifestEntry]) -> Vec<u8> {
    let mut out = Vec::with_capacity(8 + entries.len() * 48);
    out.extend_from_slice(b"RWS1");
    out.extend_from_slice(&(entries.len() as u32).to_le_bytes());
    for entry in entries {
        out.push(entry.flags);
        match entry.explicit_major {
            Some(major) => {
                out.push(1);
                out.extend_from_slice(&major.to_le_bytes());
            }
            None => {
                out.push(0);
                out.extend_from_slice(&0u64.to_le_bytes());
            }
        }
        match &entry.subdir {
            Some(sub) => {
                out.push(1);
                let bytes = sub.as_bytes();
                out.extend_from_slice(&(bytes.len() as u32).to_le_bytes());
                out.extend_from_slice(bytes);
            }
            None => {
                out.push(0);
                out.extend_from_slice(&0u32.to_le_bytes());
            }
        }
        let pkg_str = entry.package.to_string();
        let pkg_bytes = pkg_str.as_bytes();
        out.extend_from_slice(&(pkg_bytes.len() as u32).to_le_bytes());
        out.extend_from_slice(pkg_bytes);
    }
    out
}

fn decode_workspace_index(raw: &[u8]) -> Option<Vec<WorkspaceManifestEntry>> {
    if raw.len() < 8 || &raw[..4] != b"RWS1" {
        return None;
    }
    let count = usize::try_from(u32::from_le_bytes(raw[4..8].try_into().ok()?)).ok()?;
    let mut pos = 8usize;
    let mut entries = Vec::with_capacity(count.min(4096));
    for _ in 0..count {
        let fixed_end = pos.checked_add(1 + 9 + 5)?;
        if fixed_end > raw.len() {
            return None;
        }
        let flags = raw[pos];
        pos += 1;
        let has_major = raw[pos];
        pos += 1;
        let major_val = u64::from_le_bytes(raw[pos..pos + 8].try_into().ok()?);
        pos += 8;
        let explicit_major = match has_major {
            0 => None,
            1 => Some(major_val),
            _ => return None,
        };
        let has_sub = raw[pos];
        pos += 1;
        let sub_len =
            usize::try_from(u32::from_le_bytes(raw[pos..pos + 4].try_into().ok()?)).ok()?;
        pos += 4;
        let sub_end = pos.checked_add(sub_len)?;
        let pkg_len_end = sub_end.checked_add(4)?;
        if pkg_len_end > raw.len() {
            return None;
        }
        let subdir = match has_sub {
            0 => {
                if sub_len != 0 {
                    return None;
                }
                None
            }
            1 => {
                let s = std::str::from_utf8(&raw[pos..sub_end])
                    .ok()?
                    .to_string();
                pos = sub_end;
                Some(s)
            }
            _ => return None,
        };
        let pkg_len =
            usize::try_from(u32::from_le_bytes(raw[pos..pos + 4].try_into().ok()?)).ok()?;
        pos += 4;
        let pkg_end = pos.checked_add(pkg_len)?;
        if pkg_end > raw.len() {
            return None;
        }
        let pkg_str = std::str::from_utf8(&raw[pos..pkg_end]).ok()?;
        pos = pkg_end;
        let package: PackageId = pkg_str.parse().ok()?;
        entries.push(WorkspaceManifestEntry {
            subdir,
            package,
            explicit_major,
            flags,
        });
    }
    if pos != raw.len() {
        return None;
    }
    Some(entries)
}

static GIT_BIN: OnceLock<PathBuf> = OnceLock::new();

fn git_binary() -> &'static Path {
    GIT_BIN
        .get_or_init(|| {
            let path_git = env::var_os("PATH").and_then(|paths| {
                env::split_paths(&paths)
                    .map(|dir| dir.join(if cfg!(windows) { "git.exe" } else { "git" }))
                    .find(|p| p.is_file())
            });
            #[cfg(target_os = "macos")]
            if path_git.as_deref() == Some(Path::new("/usr/bin/git"))
                && let Ok(out) = Command::new("xcrun").args(["--find", "git"]).output()
                && out.status.success()
            {
                let resolved = String::from_utf8_lossy(&out.stdout).trim().to_string();
                if !resolved.is_empty() {
                    let p = PathBuf::from(resolved);
                    if p.is_file() {
                        return p;
                    }
                }
            }
            path_git.unwrap_or_else(|| PathBuf::from("git"))
        })
        .as_path()
}

#[allow(clippy::result_large_err)]
pub(super) fn run_git<'a>(
    cwd: Option<&Path>,
    args: impl IntoIterator<Item = &'a str>,
) -> Result<String, GitError> {
    let bytes = run_git_bytes(cwd, args)?;
    Ok(String::from_utf8_lossy(&bytes).into_owned())
}

#[allow(clippy::result_large_err)]
fn run_git_bytes<'a>(
    cwd: Option<&Path>,
    args: impl IntoIterator<Item = &'a str>,
) -> Result<Vec<u8>, GitError> {
    let args_vec: Vec<&str> = args.into_iter().collect();
    let mut cmd = Command::new(git_binary());
    cmd.env("GIT_TERMINAL_PROMPT", "0");
    cmd.args([
        "-c",
        "protocol.ext.allow=never",
        "-c",
        "core.fsmonitor=false",
        "-c",
        "core.hooksPath=/dev/null",
    ]);
    if let Some(dir) = cwd {
        cmd.current_dir(dir);
    }
    cmd.args(&args_vec);
    let output = cmd.output().map_err(|e| GitError::CommandFailed {
        args: args_vec.join(" "),
        stderr: e.to_string(),
    })?;
    if !output.status.success() {
        return Err(GitError::CommandFailed {
            args: args_vec.join(" "),
            stderr: String::from_utf8_lossy(&output.stderr).trim().to_string(),
        });
    }
    Ok(output.stdout)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn workspace_globs_codec_and_partial_clone_urls() {
        assert!(match_workspace_member("packages/geom", "packages/geom"));
        assert!(!match_workspace_member("packages/geom", "packages/math"));
        assert!(match_workspace_member("packages/*", "packages/geom"));
        assert!(!match_workspace_member(
            "packages/*",
            "packages/crates/core"
        ));
        assert!(match_workspace_member(
            "packages/**",
            "packages/crates/core"
        ));
        assert!(match_workspace_member("packages/**", "packages/geom"));
        assert!(!match_workspace_member("packages/**", "packages"));
        assert!(match_workspace_member("**", "a/b/c"));

        let ws_entries = vec![
            WorkspaceManifestEntry {
                subdir: None,
                package: "@mono/root".parse().unwrap(),
                explicit_major: Some(1),
                flags: WS_FLAG_ROOT,
            },
            WorkspaceManifestEntry {
                subdir: Some("packages/crates/core".to_string()),
                package: "@studio/core".parse().unwrap(),
                explicit_major: None,
                flags: WS_FLAG_MEMBER,
            },
        ];
        let encoded_ws = encode_workspace_index(&ws_entries);
        assert_eq!(decode_workspace_index(&encoded_ws), Some(ws_entries));

        assert!(supports_partial_clone_url(
            &"https://github.com/rush-lang/math.git".parse().unwrap()
        ));
        assert!(supports_partial_clone_url(
            &"file:///tmp/repo".parse().unwrap()
        ));
        assert!(supports_partial_clone_url(
            &"git@github.com:rush-lang/math.git".parse().unwrap()
        ));
        assert!(!supports_partial_clone_url(
            &"/tmp/local-repo".parse().unwrap()
        ));
    }
}
