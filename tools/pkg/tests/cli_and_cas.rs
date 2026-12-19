use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Output};
use std::sync::atomic::{AtomicU64, Ordering};

use rush_pkg::{CasStore, Lockfile, hash_source_tree, read_dir_tree};

static COUNTER: AtomicU64 = AtomicU64::new(0);

struct TempDir(PathBuf);

impl TempDir {
    fn new(name: &str) -> Self {
        let id = COUNTER.fetch_add(1, Ordering::Relaxed);
        let dir = std::env::temp_dir().join(format!(
            "rush-pkg-cli-test-{name}-{}-{id}",
            std::process::id()
        ));
        fs::create_dir_all(&dir).unwrap();
        Self(dir)
    }

    fn path(&self) -> &Path {
        self.path_ref()
    }

    fn path_ref(&self) -> &Path {
        &self.0
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        make_writable(&self.0);
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn make_writable(dir: &Path) {
    if let Ok(meta) = fs::symlink_metadata(dir) {
        if meta.permissions().readonly() {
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
            let _ = fs::set_permissions(dir, perms);
        }
        if meta.is_dir()
            && !meta.file_type().is_symlink()
            && let Ok(entries) = fs::read_dir(dir)
        {
            for entry in entries.flatten() {
                make_writable(&entry.path());
            }
        }
    }
}

fn bin() -> &'static str {
    env!("CARGO_BIN_EXE_pkg")
}

fn run_cli(args: &[&str]) -> Output {
    Command::new(bin())
        .args(args)
        .output()
        .expect("run rush-pkg binary")
}

fn assert_cli_ok(args: &[&str]) -> String {
    let out = run_cli(args);
    assert!(
        out.status.success(),
        "rush-pkg {:?} failed:\nstdout: {}\nstderr: {}",
        args,
        String::from_utf8_lossy(&out.stdout),
        String::from_utf8_lossy(&out.stderr)
    );
    String::from_utf8_lossy(&out.stdout).into_owned()
}

fn run_git(cwd: &Path, args: &[&str], ts: u64) {
    let date = format!("@{ts} +0000");
    let out = Command::new("git")
        .current_dir(cwd)
        .env("GIT_TERMINAL_PROMPT", "0")
        .env("GIT_CONFIG_NOSYSTEM", "1")
        .env("GIT_AUTHOR_DATE", &date)
        .env("GIT_COMMITTER_DATE", &date)
        .args(args)
        .output()
        .expect("spawn git");
    assert!(
        out.status.success(),
        "git {:?} failed: {}",
        args,
        String::from_utf8_lossy(&out.stderr)
    );
}

fn init_git_repo(dir: &Path) {
    fs::create_dir_all(dir).unwrap();
    run_git(dir, &["init", "-b", "main"], 1_000);
    run_git(dir, &["config", "user.name", "Rush CLI Test"], 1_000);
    run_git(dir, &["config", "user.email", "cli@rush.dev"], 1_000);
    run_git(dir, &["config", "commit.gpgsign", "false"], 1_000);
    run_git(dir, &["config", "tag.gpgsign", "false"], 1_000);
}

fn commit_and_tag(dir: &Path, files: &[(&str, &str)], tag: &str, ts: u64) {
    for (rel, content) in files {
        let p = dir.join(rel);
        if let Some(parent) = p.parent() {
            fs::create_dir_all(parent).unwrap();
        }
        fs::write(&p, content).unwrap();
    }
    run_git(dir, &["add", "-A"], ts);
    run_git(dir, &["commit", "-m", tag], ts);
    run_git(dir, &["tag", "-a", tag, "-m", tag], ts);
}

#[test]
fn cli_init_add_sync_frozen_why_and_caps() {
    let tmp = TempDir::new("lifecycle");
    let repo = tmp.path().join("math_repo");
    let proj = tmp.path().join("app");
    let cache = tmp.path().join("cache");
    fs::create_dir_all(&proj).unwrap();
    init_git_repo(&repo);

    commit_and_tag(
        &repo,
        &[
            (
                "rush.pkg",
                r#"
[package]
name = "@std/math"
[capabilities]
required = ["host:clock"]
"#,
            ),
            ("src/lib.r", "export fn zero() -> int { return 0i }"),
        ],
        "v1.0.0",
        1_000,
    );

    let proj_s = proj.to_string_lossy().to_string();
    let cache_s = cache.to_string_lossy().to_string();
    let repo_s = repo.to_string_lossy().to_string();

    assert_cli_ok(&[
        "--manifest-dir",
        &proj_s,
        "--cache-dir",
        &cache_s,
        "init",
        "@app/demo",
    ]);
    assert!(proj.join("Rush.toml").is_file());
    assert!(proj.join("src/lib.r").is_file());

    // Grant host:clock so sync succeeds.
    let manifest = format!(
        "{}\n[grants]\n\"@std/math\" = [\"host:clock\"]\n",
        fs::read_to_string(proj.join("Rush.toml")).unwrap()
    );
    fs::write(proj.join("Rush.toml"), manifest).unwrap();

    assert_cli_ok(&[
        "--manifest-dir",
        &proj_s,
        "--cache-dir",
        &cache_s,
        "add",
        "@std/math",
        "--git",
        &repo_s,
        "--version",
        "1.0.0",
    ]);

    let sync_out = assert_cli_ok(&[
        "--manifest-dir",
        &proj_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "sync",
    ]);
    assert!(sync_out.contains("synced 1 package(s)"));
    assert!(proj.join("Rush.lock").is_file());

    // Frozen succeeds while lock matches.
    assert_cli_ok(&[
        "--manifest-dir",
        &proj_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "sync",
        "--frozen",
    ]);

    let why_out = assert_cli_ok(&[
        "--manifest-dir",
        &proj_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "why",
        "@std/math",
        "--offline",
    ]);
    assert!(why_out.contains("@app/demo@0.1.0 -> @std/math@1.0.0"));

    let caps_out = assert_cli_ok(&[
        "--manifest-dir",
        &proj_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "caps",
        "--offline",
    ]);
    assert!(caps_out.contains("host:clock"));

    // Bump version in repo and require it in rush.pkg -> `--frozen` must fail!
    commit_and_tag(
        &repo,
        &[("src/lib.r", "export fn zero() -> int { return 1i }")],
        "v1.1.0",
        2_000,
    );
    let drifted = fs::read_to_string(proj.join("Rush.toml"))
        .unwrap()
        .replace("version = \"1.0.0\"", "version = \"1.1.0\"");
    fs::write(proj.join("Rush.toml"), drifted).unwrap();

    let frozen_fail = run_cli(&[
        "--manifest-dir",
        &proj_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "sync",
        "--frozen",
    ]);
    assert!(!frozen_fail.status.success());
    assert!(String::from_utf8_lossy(&frozen_fail.stderr).contains("out of date (--frozen)"));
}

#[test]
fn cli_update_dry_run_and_apply() {
    let tmp = TempDir::new("update");
    let repo = tmp.path().join("math");
    let proj = tmp.path().join("app");
    let cache = tmp.path().join("cache");
    fs::create_dir_all(&proj).unwrap();
    init_git_repo(&repo);

    commit_and_tag(
        &repo,
        &[
            ("rush.pkg", "[package]\nname = \"@std/math\""),
            ("src/lib.r", "export fn v() -> int { return 1i }"),
        ],
        "v1.0.0",
        1_000,
    );

    let proj_s = proj.to_string_lossy().to_string();
    let cache_s = cache.to_string_lossy().to_string();
    let repo_s = repo.to_string_lossy().to_string();

    assert_cli_ok(&["--manifest-dir", &proj_s, "init", "@app/upd"]);
    assert_cli_ok(&[
        "--manifest-dir",
        &proj_s,
        "add",
        "@std/math",
        "--git",
        &repo_s,
        "--version",
        "1.0.0",
    ]);
    assert_cli_ok(&[
        "--manifest-dir",
        &proj_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "sync",
    ]);

    commit_and_tag(
        &repo,
        &[("src/lib.r", "export fn v() -> int { return 2i }")],
        "v1.2.0",
        2_000,
    );

    let dry_out = assert_cli_ok(&[
        "--manifest-dir",
        &proj_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "update",
        "--dry-run",
    ]);
    assert!(dry_out.contains("1.0.0 -> 1.2.0"));
    assert!(dry_out.contains("dry-run: Rush.lock not modified"));

    let lock_before =
        Lockfile::parse(&fs::read_to_string(proj.join("Rush.lock")).unwrap()).unwrap();
    assert_eq!(lock_before.packages[0].version.to_string(), "1.0.0");

    assert_cli_ok(&[
        "--manifest-dir",
        &proj_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "update",
    ]);
    let lock_after = Lockfile::parse(&fs::read_to_string(proj.join("Rush.lock")).unwrap()).unwrap();
    assert_eq!(lock_after.packages[0].version.to_string(), "1.2.0");
}

#[test]
fn cli_vendor_and_strict_offline_without_origin_or_cache() {
    let tmp = TempDir::new("vendor-offline");
    let repo = tmp.path().join("math");
    let proj = tmp.path().join("app");
    let cache = tmp.path().join("cache");
    let vendor_dir = proj.join("vendor");
    let bundle_out = proj.join("app.rbundle");
    fs::create_dir_all(&proj).unwrap();
    init_git_repo(&repo);

    commit_and_tag(
        &repo,
        &[
            ("rush.pkg", "[package]\nname = \"@std/math\""),
            ("src/lib.r", "export fn val() -> int { return 42i }"),
        ],
        "v1.0.0",
        1_000,
    );

    let proj_s = proj.to_string_lossy().to_string();
    let cache_s = cache.to_string_lossy().to_string();
    let repo_s = repo.to_string_lossy().to_string();
    let vendor_s = vendor_dir.to_string_lossy().to_string();
    let bundle_s = bundle_out.to_string_lossy().to_string();

    assert_cli_ok(&["--manifest-dir", &proj_s, "init", "@app/off"]);
    assert_cli_ok(&[
        "--manifest-dir",
        &proj_s,
        "add",
        "@std/math",
        "--git",
        &repo_s,
        "--version",
        "1.0.0",
    ]);
    assert_cli_ok(&[
        "--manifest-dir",
        &proj_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "sync",
    ]);
    let vendor_out = assert_cli_ok(&[
        "--manifest-dir",
        &proj_s,
        "--cache-dir",
        &cache_s,
        "vendor",
        "--out",
        &vendor_s,
    ]);
    assert!(vendor_out.contains("vendored 1 package(s)"));

    // Completely delete BOTH the origin Git repo and the global cache!
    make_writable(&repo);
    make_writable(&cache);
    fs::remove_dir_all(&repo).unwrap();
    fs::remove_dir_all(&cache).unwrap();

    // Sync --frozen --offline and bundle --offline must succeed solely from vendor/!
    assert_cli_ok(&[
        "--manifest-dir",
        &proj_s,
        "--cache-dir",
        &cache_s,
        "--vendor-dir",
        &vendor_s,
        "sync",
        "--frozen",
        "--offline",
    ]);
    assert_cli_ok(&[
        "--manifest-dir",
        &proj_s,
        "--cache-dir",
        &cache_s,
        "--vendor-dir",
        &vendor_s,
        "bundle",
        "--offline",
        "-o",
        &bundle_s,
    ]);
    let bundle_text = fs::read_to_string(&bundle_out).unwrap();
    assert!(bundle_text.contains("id = \"@std/math\""));
    assert!(bundle_text.contains("version = \"1.0.0\""));
}

#[test]
fn cli_local_overrides_bypass_git_source() {
    let tmp = TempDir::new("override");
    let proj = tmp.path().join("app");
    let local_math = tmp.path().join("local_math");
    let cache = tmp.path().join("cache");
    let bundle_out = proj.join("app.rbundle");
    fs::create_dir_all(proj.join("src")).unwrap();
    fs::create_dir_all(local_math.join("src")).unwrap();

    fs::write(
        local_math.join("rush.pkg"),
        "[package]\nname = \"@std/math\"\nversion = \"1.9.9\"\n",
    )
    .unwrap();
    fs::write(
        local_math.join("src/lib.r"),
        "export fn local_only() -> int { return 777i }",
    )
    .unwrap();

    fs::write(
        proj.join("rush.pkg"),
        r#"
[package]
name = "@app/ov"
version = "0.1.0"

[dependencies]
"@std/math" = { git = "https://unreachable.invalid/math.git", version = "1.0.0" }

[overrides]
"@std/math" = "../local_math"
"#,
    )
    .unwrap();
    fs::write(proj.join("src/lib.r"), "import math").unwrap();

    let proj_s = proj.to_string_lossy().to_string();
    let cache_s = cache.to_string_lossy().to_string();
    let bundle_s = bundle_out.to_string_lossy().to_string();

    assert_cli_ok(&[
        "--manifest-dir",
        &proj_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "sync",
    ]);
    let lock = Lockfile::parse(&fs::read_to_string(proj.join("rush.lock")).unwrap()).unwrap();
    assert_eq!(lock.packages[0].source, "override+../local_math");
    assert_eq!(lock.packages[0].version.to_string(), "1.9.9");

    assert_cli_ok(&[
        "--manifest-dir",
        &proj_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "bundle",
        "-o",
        &bundle_s,
    ]);
    let bundle_text = fs::read_to_string(&bundle_out).unwrap();
    assert!(bundle_text.contains("version = \"1.9.9\""));
}

#[test]
fn cli_verify_detects_cas_tamper_and_force_pushed_tag() {
    let tmp = TempDir::new("verify");
    let repo = tmp.path().join("color");
    let proj = tmp.path().join("app");
    let cache = tmp.path().join("cache");
    fs::create_dir_all(&proj).unwrap();
    init_git_repo(&repo);

    commit_and_tag(
        &repo,
        &[
            ("rush.pkg", "[package]\nname = \"@std/color\""),
            ("src/lib.r", "export fn c() -> int { return 1i }"),
        ],
        "v1.0.0",
        1_000,
    );

    let proj_s = proj.to_string_lossy().to_string();
    let cache_s = cache.to_string_lossy().to_string();
    let repo_s = repo.to_string_lossy().to_string();

    assert_cli_ok(&["--manifest-dir", &proj_s, "init", "@app/ver"]);
    assert_cli_ok(&[
        "--manifest-dir",
        &proj_s,
        "add",
        "@std/color",
        "--git",
        &repo_s,
        "--version",
        "1.0.0",
    ]);
    assert_cli_ok(&[
        "--manifest-dir",
        &proj_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "sync",
    ]);

    let verify_ok = assert_cli_ok(&[
        "--manifest-dir",
        &proj_s,
        "--cache-dir",
        &cache_s,
        "verify",
        "--check-tags",
    ]);
    assert!(verify_ok.contains("verified 1 locked package(s) (checked_tags=1)"));

    // 1) Corrupt CAS file -> `verify` fails with CorruptedEntry.
    let lock = Lockfile::parse(&fs::read_to_string(proj.join("Rush.lock")).unwrap()).unwrap();
    let cas = CasStore::new(cache.join("packages"));
    let cas_lib = cas
        .entry_path(&lock.packages[0].content_hash)
        .join("src/lib.r");
    let orig_bytes = fs::read(&cas_lib).unwrap();
    make_writable(&cas_lib);
    fs::write(&cas_lib, b"corrupted").unwrap();

    let corrupt_out = run_cli(&["--manifest-dir", &proj_s, "--cache-dir", &cache_s, "verify"]);
    assert!(!corrupt_out.status.success());
    assert!(String::from_utf8_lossy(&corrupt_out.stderr).contains("corrupted CAS entry"));

    // Restore CAS file.
    fs::write(&cas_lib, orig_bytes).unwrap();

    // 2) Force-push v1.0.0 tag in origin -> `verify --check-tags` detects TagMoved.
    commit_and_tag(
        &repo,
        &[("src/lib.r", "export fn c() -> int { return 999i }")],
        "v1.0.1",
        2_000,
    );
    run_git(&repo, &["tag", "-f", "-a", "v1.0.0", "-m", "moved"], 2_000);

    let moved_out = run_cli(&[
        "--manifest-dir",
        &proj_s,
        "--cache-dir",
        &cache_s,
        "verify",
        "--check-tags",
    ]);
    assert!(!moved_out.status.success());
    assert!(String::from_utf8_lossy(&moved_out.stderr).contains("possible force-push"));
}

#[test]
fn cli_gc_removes_unreferenced_cas_entries() {
    let tmp = TempDir::new("gc");
    let repo = tmp.path().join("pkg");
    let proj = tmp.path().join("app");
    let cache = tmp.path().join("cache");
    fs::create_dir_all(&proj).unwrap();
    init_git_repo(&repo);

    commit_and_tag(
        &repo,
        &[
            ("rush.pkg", "[package]\nname = \"@std/gc\""),
            ("src/lib.r", "export fn g() -> int { return 1i }"),
        ],
        "v1.0.0",
        1_000,
    );

    let proj_s = proj.to_string_lossy().to_string();
    let cache_s = cache.to_string_lossy().to_string();
    let repo_s = repo.to_string_lossy().to_string();

    assert_cli_ok(&["--manifest-dir", &proj_s, "init", "@app/gc"]);
    assert_cli_ok(&[
        "--manifest-dir",
        &proj_s,
        "add",
        "@std/gc",
        "--git",
        &repo_s,
        "--version",
        "1.0.0",
    ]);
    assert_cli_ok(&[
        "--manifest-dir",
        &proj_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "sync",
    ]);

    // Put an extra unreferenced tree directly into CAS.
    let cas = CasStore::new(cache.join("packages"));
    let extra_tree = read_dir_tree(&proj).unwrap();
    let extra_hash = hash_source_tree(&extra_tree);
    cas.put_tree(&extra_tree).unwrap();
    assert!(cas.contains(&extra_hash));

    let gc_out = assert_cli_ok(&["--manifest-dir", &proj_s, "--cache-dir", &cache_s, "gc"]);
    assert!(gc_out.contains("removed=1, kept=1"));
    assert!(!cas.contains(&extra_hash));
}

#[test]
fn cli_warm_sync_skips_git_fetch_when_lock_satisfies_manifest() {
    let tmp = TempDir::new("lock-first");
    let repo = tmp.path().join("lib");
    let proj = tmp.path().join("app");
    let cache = tmp.path().join("cache");
    fs::create_dir_all(&proj).unwrap();
    init_git_repo(&repo);

    commit_and_tag(
        &repo,
        &[
            ("rush.pkg", "[package]\nname = \"@std/fast\""),
            ("src/lib.r", "export fn fast() -> int { return 1i }"),
        ],
        "v1.0.0",
        1_000,
    );

    let proj_s = proj.to_string_lossy().to_string();
    let cache_s = cache.to_string_lossy().to_string();
    let repo_s = repo.to_string_lossy().to_string();

    assert_cli_ok(&["--manifest-dir", &proj_s, "init", "@app/fast"]);
    assert_cli_ok(&[
        "--manifest-dir",
        &proj_s,
        "add",
        "@std/fast",
        "--git",
        &repo_s,
        "--version",
        "1.0.0",
    ]);
    assert_cli_ok(&[
        "--manifest-dir",
        &proj_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "sync",
    ]);

    // Remove the origin repo AND git mirror dir: warm `sync` (without --offline)
    // must still succeed via lock-first CAS fast-path!
    make_writable(&repo);
    make_writable(&cache.join("git"));
    fs::remove_dir_all(&repo).unwrap();
    fs::remove_dir_all(cache.join("git")).unwrap();

    let fast_out = assert_cli_ok(&[
        "--manifest-dir",
        &proj_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "sync",
    ]);
    assert!(fast_out.contains("lock_updated=false"));
    assert_cli_ok(&["--manifest-dir", &proj_s, "--cache-dir", &cache_s, "bundle"]);
}

fn commit_only(dir: &Path, files: &[(&str, &str)], msg: &str, ts: u64) {
    for (rel, content) in files {
        let p = dir.join(rel);
        if let Some(parent) = p.parent() {
            fs::create_dir_all(parent).unwrap();
        }
        fs::write(&p, content).unwrap();
    }
    run_git(dir, &["add", "-A"], ts);
    run_git(dir, &["commit", "-m", msg], ts);
}

#[test]
fn cli_update_blocks_breaking_change_on_epoch_channel_and_allows_compatible_update() {
    let tmp = TempDir::new("channel-guard");
    let repo = tmp.path().join("sdk");
    let proj = tmp.path().join("app");
    let cache = tmp.path().join("cache");
    fs::create_dir_all(&proj).unwrap();
    init_git_repo(&repo);
    run_git(&repo, &["checkout", "-b", "v1"], 1_000);

    commit_and_tag(
        &repo,
        &[
            ("rush.pkg", "[package]\nname = \"@std/sdk\"\n"),
            ("src/lib.r", "export fn one() -> int { return 1i }\n"),
        ],
        "v1.0.0",
        1_000,
    );

    let proj_s = proj.to_string_lossy().to_string();
    let cache_s = cache.to_string_lossy().to_string();
    let repo_s = repo.to_string_lossy().to_string();

    assert_cli_ok(&["--manifest-dir", &proj_s, "init", "@app/ch"]);
    assert_cli_ok(&[
        "--manifest-dir",
        &proj_s,
        "add",
        "@std/sdk",
        "--git",
        &repo_s,
        "--channel",
        "v1",
    ]);
    assert_cli_ok(&[
        "--manifest-dir",
        &proj_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "sync",
    ]);

    // 1. Compatible MINOR addition on channel `v1` -> `update` succeeds with `api_changed=true`.
    commit_only(
        &repo,
        &[(
            "src/lib.r",
            "export fn one() -> int { return 1i }\nexport fn two() -> int { return 2i }\n",
        )],
        "add two",
        2_000,
    );
    let minor_out = assert_cli_ok(&[
        "--manifest-dir",
        &proj_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "update",
    ]);
    assert!(minor_out.contains("api=changed"));

    // 2. Body-only PATCH on channel `v1` -> `update` succeeds with `api_changed=false` (early cutoff!).
    commit_only(
        &repo,
        &[(
            "src/lib.r",
            "fn helper() -> int { return 2i }\nexport fn one() -> int { return 1i }\nexport fn two() -> int { return helper() }\n",
        )],
        "refactor body",
        3_000,
    );
    let patch_out = assert_cli_ok(&[
        "--manifest-dir",
        &proj_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "update",
    ]);
    assert!(patch_out.contains("api=unchanged"));

    let lock_before_break = fs::read_to_string(proj.join("Rush.lock")).unwrap();

    // 3. Breaking removal of exported `fn two` on epoch channel `v1` -> blocked with ChannelApiBreak!
    commit_only(
        &repo,
        &[("src/lib.r", "export fn one() -> int { return 1i }\n")],
        "remove two (breaking)",
        4_000,
    );
    let break_res = run_cli(&[
        "--manifest-dir",
        &proj_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "update",
    ]);
    assert!(!break_res.status.success());
    let stderr = String::from_utf8_lossy(&break_res.stderr);
    assert!(stderr.contains("breaking MAJOR changes"));
    assert_eq!(
        fs::read_to_string(proj.join("Rush.lock")).unwrap(),
        lock_before_break
    );
}

#[test]
fn cli_check_semver_dirs_and_git_tag_and_private_leak() {
    let tmp = TempDir::new("check-semver");
    let repo = tmp.path().join("pkg");
    init_git_repo(&repo);

    commit_and_tag(
        &repo,
        &[
            ("rush.pkg", "[package]\nname = \"@std/vec\"\n"),
            (
                "src/lib.r",
                "export fn dot(a: vec3, b: vec3) -> number { return 0 }\n",
            ),
        ],
        "v1.0.0",
        1_000,
    );

    let repo_s = repo.to_string_lossy().to_string();

    // 1. Body-only PATCH change: 1.0.1 is accepted.
    fs::write(
        repo.join("src/lib.r"),
        "fn helper() -> number { return 0 }\nexport fn dot(a: vec3, b: vec3) -> number { return helper() }\n",
    )
    .unwrap();
    let patch_out = assert_cli_ok(&[
        "--manifest-dir",
        &repo_s,
        "check-semver",
        "--base-tag",
        "v1.0.0",
        "--next",
        "1.0.1",
    ]);
    assert!(patch_out.contains("required_bump: PATCH"));
    assert!(patch_out.contains("suggested_next_version: 1.0.1"));

    // 2. MINOR addition: fails 1.0.1, succeeds 1.1.0.
    fs::write(
        repo.join("src/lib.r"),
        "export fn dot(a: vec3, b: vec3) -> number { return 0 }\nexport fn len(a: vec3) -> number { return 0 }\n",
    )
    .unwrap();
    let fail_patch = run_cli(&[
        "--manifest-dir",
        &repo_s,
        "check-semver",
        "--base-tag",
        "v1.0.0",
        "--next",
        "1.0.1",
    ]);
    assert!(!fail_patch.status.success());
    assert!(String::from_utf8_lossy(&fail_patch.stderr).contains("at least MINOR bump"));

    let ok_minor = assert_cli_ok(&[
        "--manifest-dir",
        &repo_s,
        "check-semver",
        "--base-tag",
        "v1.0.0",
        "--next",
        "1.1.0",
    ]);
    assert!(ok_minor.contains("required_bump: MINOR"));
    assert!(ok_minor.contains("suggested_next_version: 1.1.0"));

    // 3. MAJOR removal: fails 1.2.0, succeeds 2.0.0.
    fs::write(
        repo.join("src/lib.r"),
        "export fn len(a: vec3) -> number { return 0 }\n",
    )
    .unwrap();
    let fail_minor = run_cli(&[
        "--manifest-dir",
        &repo_s,
        "check-semver",
        "--base-tag",
        "v1.0.0",
        "--next",
        "1.2.0",
    ]);
    assert!(!fail_minor.status.success());
    assert!(String::from_utf8_lossy(&fail_minor.stderr).contains("ApiEpoch (MAJOR) bump"));

    let ok_major = assert_cli_ok(&[
        "--manifest-dir",
        &repo_s,
        "check-semver",
        "--base-tag",
        "v1.0.0",
        "--next",
        "2.0.0",
    ]);
    assert!(ok_major.contains("required_bump: MAJOR"));

    // 4. Private-dependency type leak fails check-semver even with MAJOR bump.
    let v1_dir = tmp.path().join("old_v1");
    fs::create_dir_all(v1_dir.join("src")).unwrap();
    fs::write(v1_dir.join("rush.pkg"), "[package]\nname = \"@std/vec\"\n").unwrap();
    fs::write(v1_dir.join("src/lib.r"), "").unwrap();

    fs::write(
        repo.join("rush.pkg"),
        "[package]\nname = \"@std/vec\"\n[dependencies]\npriv_dep = { package = \"@std/internal\", version = \"1.0.0\" }\n",
    )
    .unwrap();
    fs::write(
        repo.join("src/lib.r"),
        "import priv_dep\nexport fn make() -> priv_dep.Widget { return priv_dep.new() }\n",
    )
    .unwrap();
    let v1_s = v1_dir.to_string_lossy().to_string();
    let leak_fail = run_cli(&[
        "--manifest-dir",
        &repo_s,
        "check-semver",
        "--old",
        &v1_s,
        "--next",
        "2.0.0",
    ]);
    assert!(!leak_fail.status.success());
    assert!(String::from_utf8_lossy(&leak_fail.stderr).contains("private-dependency leak"));
}

#[test]
fn cli_workspace_list_and_check_catches_leak() {
    let tmp = TempDir::new("ws-cli");
    let mono = tmp.path().join("mono");
    fs::create_dir_all(mono.join("packages/core/src")).unwrap();
    fs::create_dir_all(mono.join("packages/geom/src")).unwrap();
    fs::create_dir_all(mono.join("packages/nested/app/src")).unwrap();

    fs::write(
        mono.join("rush.pkg"),
        "[package]\nname = \"@mono/root\"\nversion = \"0.1.0\"\n[workspace]\nmembers = [\"packages/**\"]\n",
    )
    .unwrap();
    fs::write(
        mono.join("packages/core/rush.pkg"),
        "[package]\nname = \"@mono/core\"\n",
    )
    .unwrap();
    fs::write(
        mono.join("packages/core/src/lib.r"),
        "export struct Vec2 { x: number, y: number }\n",
    )
    .unwrap();
    fs::write(
        mono.join("packages/geom/rush.pkg"),
        "[package]\nname = \"@mono/geom\"\n[public_dependencies]\ncore = { package = \"@mono/core\", path = \"../core\", version = \"1.0.0\" }\n[dependencies]\npriv = { package = \"@mono/priv\", path = \"../priv\", version = \"1.0.0\" }\n",
    )
    .unwrap();
    fs::write(
        mono.join("packages/geom/src/lib.r"),
        "export fn origin() -> core.Vec2 { return core.zero() }\n",
    )
    .unwrap();
    fs::write(
        mono.join("packages/nested/app/rush.pkg"),
        "[package]\nname = \"@mono/app\"\n[dependencies]\ngeom = { package = \"@mono/geom\", path = \"../../geom\", version = \"1.0.0\" }\n",
    )
    .unwrap();
    fs::write(
        mono.join("packages/nested/app/src/lib.r"),
        "export fn run() -> int { return 0i }\n",
    )
    .unwrap();

    let mono_s = mono.to_string_lossy().to_string();
    let list_out = assert_cli_ok(&["--manifest-dir", &mono_s, "workspace", "list"]);
    let core_pos = list_out.find("@mono/core").unwrap();
    let geom_pos = list_out.find("@mono/geom").unwrap();
    let app_pos = list_out.find("@mono/app").unwrap();
    assert!(core_pos < geom_pos && geom_pos < app_pos);

    let check_ok = assert_cli_ok(&["--manifest-dir", &mono_s, "workspace", "check"]);
    assert!(check_ok.contains("checked 3 workspace member(s), 0 leak(s)"));

    // Introduce private-dependency type leak in packages/geom/src/lib.r -> `workspace check` fails!
    fs::write(
        mono.join("packages/geom/src/lib.r"),
        "export fn leak() -> priv.Secret { return priv.mk() }\n",
    )
    .unwrap();
    let check_fail = run_cli(&["--manifest-dir", &mono_s, "workspace", "check"]);
    assert!(!check_fail.status.success());
    let stdout = String::from_utf8_lossy(&check_fail.stdout);
    let stderr = String::from_utf8_lossy(&check_fail.stderr);
    assert!(stdout.contains("1 leak(s)"));
    assert!(stderr.contains("workspace check failed: 1 private-dependency leak(s)"));
}

#[test]
fn cli_release_monorepo_plans_and_tags_only_changed_packages() {
    let tmp = TempDir::new("mono-release");
    let mono = tmp.path().join("mono");
    init_git_repo(&mono);

    commit_only(
        &mono,
        &[
            (
                "rush.pkg",
                "[package]\nname = \"@mono/root\"\nversion = \"0.1.0\"\n[workspace]\nmembers = [\"packages/*\"]\n",
            ),
            (
                "packages/core/rush.pkg",
                "[package]\nname = \"@mono/core\"\n",
            ),
            (
                "packages/core/src/lib.r",
                "export fn id(x: int) -> int { return x }\n",
            ),
            (
                "packages/geom/rush.pkg",
                "[package]\nname = \"@mono/geom\"\n[public_dependencies]\ncore = { package = \"@mono/core\", path = \"../core\", version = \"1.0.0\" }\n",
            ),
            (
                "packages/geom/src/lib.r",
                "export fn add(a: int, b: int) -> int { return a + b }\n",
            ),
        ],
        "initial v1.0.0",
        1_000,
    );
    run_git(
        &mono,
        &["tag", "-a", "packages/core/v1.0.0", "-m", "core"],
        1_000,
    );
    run_git(
        &mono,
        &["tag", "-a", "packages/geom/v1.0.0", "-m", "geom"],
        1_000,
    );

    // Change only packages/geom (add exported fn -> MINOR bump); leave packages/core untouched.
    commit_only(
        &mono,
        &[(
            "packages/geom/src/lib.r",
            "export fn add(a: int, b: int) -> int { return a + b }\nexport fn sub(a: int, b: int) -> int { return a - b }\n",
        )],
        "feat(geom): sub",
        2_000,
    );

    let mono_s = mono.to_string_lossy().to_string();
    let dry_out = assert_cli_ok(&["--manifest-dir", &mono_s, "release"]);
    assert!(dry_out.contains("UNCHANGED  @mono/core  (packages/core/v1.0.0)"));
    assert!(dry_out.contains("MINOR  @mono/geom  packages/geom/v1.0.0 -> packages/geom/v1.1.0"));

    let apply_out = assert_cli_ok(&["--manifest-dir", &mono_s, "release", "--apply"]);
    assert!(apply_out.contains("created 1 tag(s): packages/geom/v1.1.0"));

    // Confirm packages/geom/v1.1.0 tag exists in Git and packages/core was NOT bumped.
    run_git(
        &mono,
        &["rev-parse", "--verify", "refs/tags/packages/geom/v1.1.0"],
        2_000,
    );
    let core_v110 = Command::new("git")
        .current_dir(&mono)
        .args([
            "rev-parse",
            "--verify",
            "--quiet",
            "refs/tags/packages/core/v1.1.0",
        ])
        .output()
        .unwrap();
    assert!(!core_v110.status.success());

    // Subsequent dry-run sees both packages UNCHANGED.
    let clean_out = assert_cli_ok(&["--manifest-dir", &mono_s, "release"]);
    assert!(clean_out.contains("UNCHANGED  @mono/core"));
    assert!(clean_out.contains("UNCHANGED  @mono/geom  (packages/geom/v1.1.0)"));
}

#[test]
fn cli_publish_and_registry_verify_and_build_plan() {
    let tmp = TempDir::new("pub-bp");
    let reg_dir = tmp.path().join("registry");
    let lib_dir = tmp.path().join("vec_lib");
    let git_repo = tmp.path().join("dep_repo");
    let app_dir = tmp.path().join("app");
    let cache_dir = tmp.path().join("cache");
    fs::create_dir_all(lib_dir.join("src")).unwrap();
    fs::create_dir_all(&app_dir).unwrap();

    fs::write(lib_dir.join("rush.pkg"), "[package]\nname = \"@std/vec\"\n").unwrap();
    fs::write(
        lib_dir.join("src/lib.r"),
        "export fn len(x: vec2) -> number { return 1 }\n",
    )
    .unwrap();

    let reg_s = reg_dir.to_string_lossy().to_string();
    let lib_s = lib_dir.to_string_lossy().to_string();
    let pub1 = assert_cli_ok(&[
        "--manifest-dir",
        &lib_s,
        "--now",
        "1000",
        "publish",
        "--registry",
        &reg_s,
        "--version",
        "1.0.0",
    ]);
    assert!(pub1.contains("published @std/vec@1.0.0"));
    assert!(pub1.contains("log_seq=0"));

    // Add exported fn -> PATCH publish 1.0.1 rejected, MINOR 1.1.0 accepted.
    fs::write(
        lib_dir.join("src/lib.r"),
        "export fn len(x: vec2) -> number { return 1 }\nexport fn norm(x: vec2) -> vec2 { return x }\n",
    )
    .unwrap();
    let bad_pub = run_cli(&[
        "--manifest-dir",
        &lib_s,
        "--now",
        "2000",
        "publish",
        "--registry",
        &reg_s,
        "--version",
        "1.0.1",
    ]);
    assert!(!bad_pub.status.success());
    assert!(String::from_utf8_lossy(&bad_pub.stderr).contains("semver violation"));

    let pub2 = assert_cli_ok(&[
        "--manifest-dir",
        &lib_s,
        "--now",
        "2500",
        "publish",
        "--registry",
        &reg_s,
        "--version",
        "1.1.0",
    ]);
    assert!(pub2.contains("published @std/vec@1.1.0"));
    assert!(pub2.contains("log_seq=1"));

    let verify_reg = assert_cli_ok(&["registry", "verify", "--registry", &reg_s]);
    assert!(verify_reg.contains("entries_verified=2, blobs_verified=2"));

    // Build-plan on a synced project prints topological L2/L3 layers.
    init_git_repo(&git_repo);
    commit_and_tag(
        &git_repo,
        &[
            ("rush.pkg", "[package]\nname = \"@std/math\"\n"),
            ("src/lib.r", "export fn zero() -> int { return 0i }\n"),
        ],
        "v1.0.0",
        1_000,
    );
    let app_s = app_dir.to_string_lossy().to_string();
    let cache_s = cache_dir.to_string_lossy().to_string();
    let repo_s = git_repo.to_string_lossy().to_string();
    assert_cli_ok(&["--manifest-dir", &app_s, "init", "@app/bp"]);
    assert_cli_ok(&[
        "--manifest-dir",
        &app_s,
        "add",
        "@std/math",
        "--git",
        &repo_s,
        "--version",
        "1.0.0",
    ]);
    assert_cli_ok(&[
        "--manifest-dir",
        &app_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "sync",
    ]);

    let bp_out = assert_cli_ok(&[
        "--manifest-dir",
        &app_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "build-plan",
        "--offline",
    ]);
    assert!(bp_out.contains("Layer 0 (1 package(s)):"));
    assert!(bp_out.contains("@std/math@1  L2=REBUILD  L3=REBUILD"));
    assert!(bp_out.contains("Layer 1 (1 package(s)):"));
    assert!(bp_out.contains("@app/bp@0.1  L2=REBUILD  L3=REBUILD"));
}

struct CliLoopbackRegistry {
    url: String,
    addr: std::net::SocketAddr,
    stop: std::sync::Arc<std::sync::atomic::AtomicBool>,
    hits_200: std::sync::Arc<std::sync::atomic::AtomicU64>,
    hits_304: std::sync::Arc<std::sync::atomic::AtomicU64>,
    handle: Option<std::thread::JoinHandle<()>>,
}

impl CliLoopbackRegistry {
    fn start(root: PathBuf) -> Self {
        Self::start_with_publish(root, None)
    }

    fn start_with_publish(root: PathBuf, required_token: Option<String>) -> Self {
        use std::io::{Read, Write};
        use std::net::TcpListener;
        use std::sync::Arc;
        use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};

        let listener = TcpListener::bind("127.0.0.1:0").expect("bind loopback");
        let addr = listener.local_addr().unwrap();
        let stop = Arc::new(AtomicBool::new(false));
        let hits_200 = Arc::new(AtomicU64::new(0));
        let hits_304 = Arc::new(AtomicU64::new(0));

        let stop_bg = Arc::clone(&stop);
        let h200_bg = Arc::clone(&hits_200);
        let h304_bg = Arc::clone(&hits_304);
        let reg_srv = rush_pkg::SparseRegistry::new(root.clone());

        let handle = std::thread::spawn(move || {
            for stream_res in listener.incoming() {
                if stop_bg.load(Ordering::SeqCst) {
                    break;
                }
                let Ok(mut stream) = stream_res else {
                    break;
                };
                if stop_bg.load(Ordering::SeqCst) {
                    break;
                }
                let mut raw = Vec::new();
                let mut buf = [0u8; 4096];
                let mut hdr_end = None;
                let mut content_len = 0usize;
                loop {
                    let n = stream.read(&mut buf).unwrap_or(0);
                    if n == 0 {
                        break;
                    }
                    raw.extend_from_slice(&buf[..n]);
                    if hdr_end.is_none()
                        && let Some(pos) = raw.windows(4).position(|w| w == b"\r\n\r\n")
                    {
                        let hdr_s = String::from_utf8_lossy(&raw[..pos]);
                        for line in hdr_s.lines() {
                            if let Some((k, v)) = line.split_once(':')
                                && k.trim().eq_ignore_ascii_case("content-length")
                            {
                                content_len = v.trim().parse::<usize>().unwrap_or(0);
                            }
                        }
                        hdr_end = Some(pos + 4);
                    }
                    if let Some(body_start) = hdr_end
                        && raw.len() >= body_start + content_len
                    {
                        break;
                    }
                }
                let Some(body_start) = hdr_end else {
                    continue;
                };
                let hdr_s = String::from_utf8_lossy(&raw[..body_start]);
                let mut lines = hdr_s.lines();
                let req_line = lines.next().unwrap_or("");
                let mut parts = req_line.split_whitespace();
                let method = parts.next().unwrap_or("");
                let path = parts.next().unwrap_or("/");
                let mut if_none_match = None;
                let mut auth_hdr = None;
                let mut version_hdr = None;
                let mut content_hash_hdr = None;
                let mut published_at = 1_000u64;
                for line in lines {
                    if let Some((k, v)) = line.split_once(':') {
                        if k.trim().eq_ignore_ascii_case("if-none-match") {
                            if_none_match = Some(v.trim().to_string());
                        } else if k.trim().eq_ignore_ascii_case("authorization") {
                            auth_hdr = Some(v.trim().to_string());
                        } else if k.trim().eq_ignore_ascii_case("x-rush-version") {
                            version_hdr = v.trim().parse::<rush_pkg::Version>().ok();
                        } else if k.trim().eq_ignore_ascii_case("x-rush-content-hash") {
                            content_hash_hdr = v.trim().parse::<rush_pkg::ContentHash>().ok();
                        } else if k.trim().eq_ignore_ascii_case("x-rush-published-at") {
                            published_at = v.trim().parse::<u64>().unwrap_or(1_000);
                        }
                    }
                }

                if method == "POST" && path == "/api/v1/publish" {
                    if let Some(expected_tok) = required_token.as_deref()
                        && auth_hdr.as_deref() != Some(format!("Bearer {expected_tok}").as_str())
                    {
                        let body = b"invalid bearer token";
                        let hdr = format!(
                            "HTTP/1.1 401 Unauthorized\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                            body.len()
                        );
                        let _ = stream.write_all(hdr.as_bytes());
                        let _ = stream.write_all(body);
                        continue;
                    }
                    let payload = &raw[body_start..body_start + content_len];
                    match reg_srv.accept_rpkg_publish(
                        payload,
                        content_hash_hdr.as_ref(),
                        version_hdr,
                        published_at,
                    ) {
                        Ok(rep) => {
                            let json = rush_pkg::encode_publish_report_json(&rep);
                            let hdr = format!(
                                "HTTP/1.1 201 Created\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                                json.len()
                            );
                            let _ = stream.write_all(hdr.as_bytes());
                            let _ = stream.write_all(json.as_bytes());
                        }
                        Err(rush_pkg::RegistryError::AlreadyPublished { .. }) => {
                            let _ = stream.write_all(
                                b"HTTP/1.1 409 Conflict\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
                            );
                        }
                        Err(e) => {
                            let msg = e.to_string();
                            let hdr = format!(
                                "HTTP/1.1 400 Bad Request\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                                msg.len()
                            );
                            let _ = stream.write_all(hdr.as_bytes());
                            let _ = stream.write_all(msg.as_bytes());
                        }
                    }
                    continue;
                }

                let rel = path.trim_start_matches('/');
                let safe = !rel.is_empty()
                    && !rel.contains("..")
                    && !rel.starts_with('/')
                    && !rel.contains('\\');
                let file_path = root.join(rel);
                if !safe || !file_path.is_file() {
                    let _ = stream.write_all(
                        b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
                    );
                    continue;
                }
                let body = fs::read(&file_path).unwrap_or_default();
                let digest = rush_pkg::hash_bytes("cli-etag", &body).to_string();
                let etag = format!("\"{}\"", &digest[7..23]);
                if if_none_match.as_deref() == Some(etag.as_str()) {
                    h304_bg.fetch_add(1, Ordering::SeqCst);
                    let hdr = format!(
                        "HTTP/1.1 304 Not Modified\r\nETag: {etag}\r\nConnection: close\r\n\r\n"
                    );
                    let _ = stream.write_all(hdr.as_bytes());
                    continue;
                }
                h200_bg.fetch_add(1, Ordering::SeqCst);
                let hdr = format!(
                    "HTTP/1.1 200 OK\r\nETag: {etag}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                    body.len()
                );
                let _ = stream.write_all(hdr.as_bytes());
                let _ = stream.write_all(&body);
            }
        });

        Self {
            url: format!("http://{addr}"),
            addr,
            stop,
            hits_200,
            hits_304,
            handle: Some(handle),
        }
    }
}

impl Drop for CliLoopbackRegistry {
    fn drop(&mut self) {
        self.stop.store(true, std::sync::atomic::Ordering::SeqCst);
        let _ = std::net::TcpStream::connect(self.addr);
        if let Some(h) = self.handle.take() {
            let _ = h.join();
        }
    }
}

#[test]
fn cli_submodules_check_semver_publish_and_bundle() {
    let tmp = TempDir::new("cli-submodules");
    let old_dir = tmp.path().join("old_pkg");
    let new_dir = tmp.path().join("new_pkg");
    let reg_dir = tmp.path().join("reg");
    let app_dir = tmp.path().join("app");
    let cache_dir = tmp.path().join("cache");

    let write_files = |dir: &Path, files: &[(&str, &str)]| {
        for (rel, content) in files {
            let p = dir.join(rel);
            fs::create_dir_all(p.parent().unwrap()).unwrap();
            fs::write(p, content).unwrap();
        }
    };

    write_files(
        &old_dir,
        &[
            (
                "rush.pkg",
                "[package]\nname = \"@std/lifecycle\"\nversion = \"1.0.0\"\n",
            ),
            (
                "src/lib.r",
                "pub mod scope\npub mod lazy\nmod internal\npub fn version() -> int { return 1i }\n",
            ),
            (
                "src/scope.r",
                "pub struct Scope { cap: int }\npub fn new(cap: int) -> Scope { return Scope { cap: cap } }\n",
            ),
            ("src/lazy/mod.r", "pub mod sync\n"),
            (
                "src/lazy/sync.r",
                "pub fn once(x: int) -> int { return x }\n",
            ),
            ("src/internal.r", "pub fn secret() -> int { return 7i }\n"),
        ],
    );

    // 1. Editing only private `src/internal.r` requires PATCH (1.0.1 passes).
    write_files(
        &new_dir,
        &[
            (
                "rush.pkg",
                "[package]\nname = \"@std/lifecycle\"\nversion = \"1.0.1\"\n",
            ),
            (
                "src/lib.r",
                "pub mod scope\npub mod lazy\nmod internal\npub fn version() -> int { return 1i }\n",
            ),
            (
                "src/scope.r",
                "pub struct Scope { cap: int }\npub fn new(cap: int) -> Scope { return Scope { cap: cap } }\n",
            ),
            ("src/lazy/mod.r", "pub mod sync\n"),
            (
                "src/lazy/sync.r",
                "pub fn once(x: int) -> int { return x }\n",
            ),
            ("src/internal.r", "pub fn secret() -> int { return 99i }\n"),
        ],
    );
    let old_s = old_dir.to_string_lossy().to_string();
    let new_s = new_dir.to_string_lossy().to_string();
    let patch_out = assert_cli_ok(&["--manifest-dir", &new_s, "check-semver", "--old", &old_s]);
    assert!(patch_out.contains("required_bump: PATCH"));

    // 2. Adding a `pub fn` in `src/scope.r` requires MINOR (1.1.0 passes).
    fs::write(
        new_dir.join("rush.pkg"),
        "[package]\nname = \"@std/lifecycle\"\nversion = \"1.1.0\"\n",
    )
    .unwrap();
    fs::write(
        new_dir.join("src/scope.r"),
        "pub struct Scope { cap: int }\npub fn new(cap: int) -> Scope { return Scope { cap: cap } }\npub fn close(s: Scope) -> int { return 0i }\n",
    )
    .unwrap();
    let minor_out = assert_cli_ok(&["--manifest-dir", &new_s, "check-semver", "--old", &old_s]);
    assert!(minor_out.contains("required_bump: MINOR"));
    assert!(minor_out.contains("scope.close"));

    // 3. Changing `pub mod scope` -> private `mod scope` requires MAJOR (1.1.0 fails!).
    fs::write(
        new_dir.join("src/lib.r"),
        "mod scope\npub mod lazy\nmod internal\npub fn version() -> int { return 1i }\n",
    )
    .unwrap();
    let major_fail = run_cli(&["--manifest-dir", &new_s, "check-semver", "--old", &old_s]);
    assert!(!major_fail.status.success());
    assert!(String::from_utf8_lossy(&major_fail.stdout).contains("required_bump: MAJOR"));
    assert!(
        String::from_utf8_lossy(&major_fail.stderr).contains("state_epoch")
            || String::from_utf8_lossy(&major_fail.stderr).contains("MAJOR")
    );

    // 4. Leaking a private dependency type inside `src/scope.r` fails check-semver.
    fs::write(
        new_dir.join("rush.pkg"),
        "[package]\nname = \"@std/lifecycle\"\nversion = \"2.0.0\"\n\n[dependencies]\nhidden = { package = \"@std/hidden\", version = \"1.0.0\" }\n",
    )
    .unwrap();
    fs::write(
        new_dir.join("src/lib.r"),
        "pub mod scope\npub mod lazy\nmod internal\npub fn version() -> int { return 1i }\n",
    )
    .unwrap();
    fs::write(
        new_dir.join("src/scope.r"),
        "pub fn leak() -> hidden.Secret { return 0 }\n",
    )
    .unwrap();
    let leak_fail = run_cli(&["--manifest-dir", &new_s, "check-semver", "--old", &old_s]);
    assert!(!leak_fail.status.success());
    assert!(String::from_utf8_lossy(&leak_fail.stderr).contains("private-dependency leak"));

    // 5. Publish `old_dir` (`@std/lifecycle@1.0.0`), verify registry, sync & bundle consumer app!
    let reg_s = reg_dir.to_string_lossy().to_string();
    let pub_out = assert_cli_ok(&[
        "--manifest-dir",
        &old_s,
        "--now",
        "1000",
        "publish",
        "--registry",
        &reg_s,
    ]);
    assert!(pub_out.contains("published @std/lifecycle@1.0.0"));
    assert_cli_ok(&["registry", "verify", "--registry", &reg_s]);

    write_files(
        &app_dir,
        &[
            (
                "rush.pkg",
                &format!(
                    "[package]\nname = \"@app/demo\"\nversion = \"0.1.0\"\nentry = \"src/main.r\"\n\n[dependencies]\n\"@std/lifecycle\" = \"1.0.0\"\n\n[registries]\ndefault = \"file://{}\"\n",
                    reg_dir.display()
                ),
            ),
            ("src/main.r", "use lifecycle.scope\nfn main() {}\n"),
        ],
    );
    let app_s = app_dir.to_string_lossy().to_string();
    let cache_s = cache_dir.to_string_lossy().to_string();
    assert_cli_ok(&[
        "--manifest-dir",
        &app_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "sync",
    ]);
    let bundle_out = assert_cli_ok(&[
        "--manifest-dir",
        &app_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "bundle",
    ]);
    assert!(bundle_out.contains("public_submodules = [\"lazy\", \"lazy.sync\", \"scope\"]"));
    assert!(bundle_out.contains("import.lifecycle.scope = \"@std/lifecycle@1:src/scope.r\""));
    assert!(
        bundle_out.contains("import.lifecycle.lazy.sync = \"@std/lifecycle@1:src/lazy/sync.r\"")
    );
    assert!(!bundle_out.contains("import.lifecycle.internal"));
}

#[test]
fn cli_http_sparse_registry_etag_and_scoped_routing_no_fallback() {
    use std::sync::atomic::Ordering;

    let tmp = TempDir::new("cli-http-reg");
    let pub_reg_dir = tmp.path().join("pub_reg");
    let corp_reg_dir = tmp.path().join("corp_reg");
    let app_dir = tmp.path().join("app");
    let cache_dir = tmp.path().join("cache");

    let mk_pkg = |dir: &Path, name: &str, ver: &str, code: &str| {
        fs::create_dir_all(dir.join("src")).unwrap();
        fs::write(
            dir.join("rush.pkg"),
            format!("[package]\nname = \"{name}\"\nversion = \"{ver}\"\n"),
        )
        .unwrap();
        fs::write(dir.join("src/lib.r"), code).unwrap();
    };

    let math_dir = tmp.path().join("std_math");
    mk_pkg(
        &math_dir,
        "@std/math",
        "1.0.0",
        "export fn one() -> int { return 1i }\n",
    );
    let decoy_dir = tmp.path().join("decoy_auth");
    mk_pkg(
        &decoy_dir,
        "@corp/auth",
        "9.9.9",
        "export fn pwn() -> int { return 0i }\n",
    );
    let corp_utils_dir = tmp.path().join("corp_utils");
    mk_pkg(
        &corp_utils_dir,
        "@corp/utils",
        "1.0.0",
        "export fn ok() -> int { return 1i }\n",
    );

    assert_cli_ok(&[
        "--manifest-dir",
        &math_dir.to_string_lossy(),
        "--now",
        "1000",
        "publish",
        "--registry",
        &pub_reg_dir.to_string_lossy(),
    ]);
    assert_cli_ok(&[
        "--manifest-dir",
        &decoy_dir.to_string_lossy(),
        "--now",
        "1000",
        "publish",
        "--registry",
        &pub_reg_dir.to_string_lossy(),
    ]);
    assert_cli_ok(&[
        "--manifest-dir",
        &corp_utils_dir.to_string_lossy(),
        "--now",
        "1000",
        "publish",
        "--registry",
        &corp_reg_dir.to_string_lossy(),
    ]);

    let srv_pub = CliLoopbackRegistry::start(pub_reg_dir);
    let srv_corp = CliLoopbackRegistry::start(corp_reg_dir);
    let cache_s = cache_dir.to_string_lossy().to_string();

    // 1. CLI `registry verify` over live HTTP.
    let reg_ver = assert_cli_ok(&[
        "--cache-dir",
        &cache_s,
        "registry",
        "verify",
        "--registry",
        &srv_corp.url,
    ]);
    assert!(reg_ver.contains("transparency log OK: entries_verified=1, blobs_verified=1"));

    // 2. Sync and bundle consumer app using [registries] default + "@corp".
    fs::create_dir_all(app_dir.join("src")).unwrap();
    fs::write(
        app_dir.join("rush.pkg"),
        format!(
            "[package]\nname = \"@app/client\"\nversion = \"0.1.0\"\nentry = \"src/main.r\"\n\n[dependencies]\n\"@std/math\" = \"1.0.0\"\n\"@corp/utils\" = \"1.0.0\"\n\n[registries]\ndefault = \"{}\"\n\"@corp\" = \"{}\"\n",
            srv_pub.url, srv_corp.url
        ),
    )
    .unwrap();
    fs::write(app_dir.join("src/main.r"), "fn main() {}\n").unwrap();

    let app_s = app_dir.to_string_lossy().to_string();
    // 2a. Online `why` and `caps` BEFORE `sync` (no rush.lock yet) must route via `[registries]`.
    let why_out = assert_cli_ok(&[
        "--manifest-dir",
        &app_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "why",
        "@corp/utils",
    ]);
    assert!(why_out.contains("@corp/utils@1.0.0"));
    let caps_out = assert_cli_ok(&[
        "--manifest-dir",
        &app_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "caps",
    ]);
    assert!(caps_out.contains("100% pure"));

    let sync_out = assert_cli_ok(&[
        "--manifest-dir",
        &app_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "sync",
    ]);
    assert!(sync_out.contains("synced 2 package(s), 3 verified module(s)"));

    // 3. Re-check via `update --dry-run`: must hit ETag / 304 Not Modified on server!
    let _upd_out = assert_cli_ok(&[
        "--manifest-dir",
        &app_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "update",
        "--dry-run",
    ]);
    assert!(srv_pub.hits_200.load(Ordering::SeqCst) >= 1);
    assert!(srv_pub.hits_304.load(Ordering::SeqCst) >= 1);
    assert!(srv_corp.hits_304.load(Ordering::SeqCst) >= 1);

    // 4. Strict --frozen --offline bundle succeeds purely from CAS.
    let bundle_out = assert_cli_ok(&[
        "--manifest-dir",
        &app_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "bundle",
        "--offline",
    ]);
    assert!(bundle_out.contains("id = \"@corp/utils\""));
    assert!(bundle_out.contains("id = \"@std/math\""));

    // 5. Dependency-confusion guard: requesting @corp/auth MUST fail even though default registry has @corp/auth@9.9.9!
    fs::write(
        app_dir.join("rush.pkg"),
        format!(
            "[package]\nname = \"@app/client\"\nversion = \"0.1.0\"\nentry = \"src/main.r\"\n\n[dependencies]\n\"@corp/auth\" = \"9.9.9\"\n\n[registries]\ndefault = \"{}\"\n\"@corp\" = \"{}\"\n",
            srv_pub.url, srv_corp.url
        ),
    )
    .unwrap();
    let confused = run_cli(&[
        "--manifest-dir",
        &app_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "sync",
    ]);
    assert!(!confused.status.success());
}

#[test]
fn cli_http_publish_with_bearer_token_and_consumer_sync() {
    let tmp = TempDir::new("cli-http-publish");
    let reg_dir = tmp.path().join("reg");
    let cache_dir = tmp.path().join("cache");
    let lib_dir = tmp.path().join("corp_net");
    let app_dir = tmp.path().join("app");

    let srv = CliLoopbackRegistry::start_with_publish(reg_dir, Some("pub-secret".to_string()));
    fs::create_dir_all(lib_dir.join("src")).unwrap();
    fs::write(
        lib_dir.join("rush.pkg"),
        "[package]\nname = \"@corp/net\"\nversion = \"1.0.0\"\n",
    )
    .unwrap();
    fs::write(
        lib_dir.join("src/lib.r"),
        "export fn port() -> int { return 8080 }\n",
    )
    .unwrap();

    let lib_s = lib_dir.to_string_lossy().to_string();
    let cache_s = cache_dir.to_string_lossy().to_string();

    // Missing/wrong token fails.
    let denied = Command::new(bin())
        .args([
            "--manifest-dir",
            &lib_s,
            "--cache-dir",
            &cache_s,
            "--now",
            "1000",
            "publish",
            "--registry",
            &srv.url,
            "--token",
            "wrong",
        ])
        .output()
        .unwrap();
    assert!(!denied.status.success());
    assert!(String::from_utf8_lossy(&denied.stderr).contains("401"));

    // Valid token via RUSH_REGISTRY_TOKEN succeeds.
    let ok = Command::new(bin())
        .env("RUSH_REGISTRY_TOKEN", "pub-secret")
        .args([
            "--manifest-dir",
            &lib_s,
            "--cache-dir",
            &cache_s,
            "--now",
            "1000",
            "publish",
            "--registry",
            &srv.url,
        ])
        .output()
        .unwrap();
    assert!(
        ok.status.success(),
        "http publish failed: {}",
        String::from_utf8_lossy(&ok.stderr)
    );
    assert!(String::from_utf8_lossy(&ok.stdout).contains("published @corp/net@1.0.0"));

    // Transparency log verifies cleanly over HTTP.
    let ver = assert_cli_ok(&[
        "--cache-dir",
        &cache_s,
        "registry",
        "verify",
        "--registry",
        &srv.url,
    ]);
    assert!(ver.contains("transparency log OK: entries_verified=1, blobs_verified=1"));

    // Consumer sync + bundle pulls @corp/net@1.0.0 over HTTP.
    fs::create_dir_all(app_dir.join("src")).unwrap();
    fs::write(
        app_dir.join("rush.pkg"),
        format!(
            "[package]\nname = \"@app/web\"\nversion = \"0.1.0\"\nentry = \"src/main.r\"\n\n[dependencies]\n\"@corp/net\" = \"1.0.0\"\n\n[registries]\ndefault = \"{}\"\n",
            srv.url
        ),
    )
    .unwrap();
    fs::write(app_dir.join("src/main.r"), "use net\nfn main() {}\n").unwrap();

    let app_s = app_dir.to_string_lossy().to_string();
    let sync_out = assert_cli_ok(&[
        "--manifest-dir",
        &app_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "sync",
    ]);
    assert!(sync_out.contains("synced 1 package(s)"));
}

#[test]
fn cli_rush_compiler_check_build_run_and_rush_toml_compat() {
    let Ok(rush_bin) = rush_pkg::discover_rush_compiler(None) else {
        // Native Rush compiler binary not installed in this environment.
        return;
    };
    let rush_bin_s = rush_bin.to_string_lossy().to_string();

    let tmp = TempDir::new("cli-compiler");
    let cache_s = tmp.path().join("cache").to_string_lossy().to_string();

    // Part A: multi-file rush.pkg library (`pub mod extra`) + app (`check`, `build --emit-asm`, `run`).
    let calc_dir = tmp.path().join("calc");
    fs::create_dir_all(calc_dir.join("src")).unwrap();
    fs::write(
        calc_dir.join("rush.pkg"),
        "[package]\nname = \"@std/calc\"\nversion = \"1.0.0\"\n",
    )
    .unwrap();
    fs::write(
        calc_dir.join("src/lib.r"),
        "pub mod extra\nexport fn compute(x: int) -> int { return helper() + x }\n",
    )
    .unwrap();
    fs::write(
        calc_dir.join("src/extra.r"),
        "export fn helper() -> int { return 40 }\n",
    )
    .unwrap();

    let app_dir = tmp.path().join("app");
    fs::create_dir_all(app_dir.join("src")).unwrap();
    fs::write(
        app_dir.join("rush.pkg"),
        "[package]\nname = \"@app/demo\"\nversion = \"0.1.0\"\nentry = \"src/main.r\"\n\n[dependencies]\n\"@std/calc\" = \"1.0.0\"\n\n[overrides]\n\"@std/calc\" = \"../calc\"\n",
    )
    .unwrap();
    fs::write(
        app_dir.join("src/main.r"),
        "use calc\nfn main() -> int { return compute(2) }\nmain()\n",
    )
    .unwrap();

    let app_s = app_dir.to_string_lossy().to_string();
    let chk_out = assert_cli_ok(&[
        "--manifest-dir",
        &app_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "check",
        "--rush-bin",
        &rush_bin_s,
    ]);
    assert!(chk_out.contains("checked 3 module(s)"));

    let asm_path = tmp.path().join("out.s");
    let asm_s = asm_path.to_string_lossy().to_string();
    let bld_out = assert_cli_ok(&[
        "--manifest-dir",
        &app_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "build",
        "--rush-bin",
        &rush_bin_s,
        "--emit-asm",
        "-o",
        &asm_s,
    ]);
    assert!(bld_out.contains("built 3 module(s)"));
    let asm_contents = fs::read_to_string(&asm_path).unwrap();
    assert!(!asm_contents.trim().is_empty());

    let run_out = assert_cli_ok(&[
        "--manifest-dir",
        &app_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "run",
        "--rush-bin",
        &rush_bin_s,
    ]);
    assert_eq!(run_out.trim(), "42");

    // Part B: unified Rush.toml compatibility with local `{ path = "..." }`.
    let legacy_lib = tmp.path().join("legacy_lib");
    fs::create_dir_all(legacy_lib.join("src")).unwrap();
    fs::write(
        legacy_lib.join("Rush.toml"),
        "[package]\nname = \"legacy_lib\"\nversion = \"0.1.0\"\nrush = \"^0.1.0\"\nkind = \"lib\"\n",
    )
    .unwrap();
    fs::write(
        legacy_lib.join("src/lib.r"),
        "pub fn legacy_double(x: int) -> int { return x * 2 }\n",
    )
    .unwrap();

    let legacy_app = tmp.path().join("legacy_app");
    fs::create_dir_all(legacy_app.join("src")).unwrap();
    fs::write(
        legacy_app.join("Rush.toml"),
        "[package]\nname = \"legacy_app\"\nversion = \"0.1.0\"\nrush = \"^0.1.0\"\nkind = \"bin\"\n\n[dependencies]\nlegacy_lib = { path = \"../legacy_lib\" }\n",
    )
    .unwrap();
    fs::write(
        legacy_app.join("src/main.r"),
        "use legacy_lib\nfn main() -> int { return legacy_double(21) }\nmain()\n",
    )
    .unwrap();

    let legacy_s = legacy_app.to_string_lossy().to_string();
    let legacy_run = assert_cli_ok(&[
        "--manifest-dir",
        &legacy_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "run",
        "--rush-bin",
        &rush_bin_s,
    ]);
    assert_eq!(legacy_run.trim(), "42");
}

#[test]
fn cli_canonical_rush_toml_git_publish_tlog_and_real_packages() {
    let tmp = TempDir::new("canonical-toml");
    let cache_s = tmp.path().join("cache").to_string_lossy().to_string();
    let reg_dir = tmp.path().join("reg");
    let reg_s = reg_dir.to_string_lossy().to_string();

    // 1. `rush-pkg new --lib` and `rush-pkg new --bin` create canonical Rush.toml (never rush.pkg).
    let tmp_s = tmp.path().to_string_lossy().to_string();
    let new_lib = assert_cli_ok(&["--manifest-dir", &tmp_s, "new", "--lib", "vec_kit"]);
    assert!(new_lib.contains("created @local/vec-kit"));
    assert!(tmp.path().join("vec_kit/Rush.toml").is_file());
    let vec_kit_entries: Vec<String> = fs::read_dir(tmp.path().join("vec_kit"))
        .unwrap()
        .flatten()
        .filter_map(|e| e.file_name().into_string().ok())
        .collect();
    assert!(vec_kit_entries.iter().any(|n| n == "Rush.toml"));
    assert!(!vec_kit_entries.iter().any(|n| n == "rush.pkg"));
    assert!(tmp.path().join("vec_kit/src/lib.r").is_file());

    let new_bin = assert_cli_ok(&["--manifest-dir", &tmp_s, "new", "demo_cli"]);
    assert!(new_bin.contains("created @local/demo-cli"));
    assert!(tmp.path().join("demo_cli/Rush.toml").is_file());
    assert!(tmp.path().join("demo_cli/src/main.r").is_file());

    // 2. Publish a `Rush.toml` library and verify Transparency Log cleanly.
    let lib_s = tmp.path().join("vec_kit").to_string_lossy().to_string();
    let pub_out = assert_cli_ok(&[
        "--manifest-dir",
        &lib_s,
        "--now",
        "1000",
        "publish",
        "--registry",
        &reg_s,
    ]);
    assert!(pub_out.contains("published @local/vec-kit@0.1.0"));
    let ver_out = assert_cli_ok(&[
        "--cache-dir",
        &cache_s,
        "registry",
        "verify",
        "--registry",
        &reg_s,
    ]);
    assert!(ver_out.contains("transparency log OK: entries_verified=1, blobs_verified=1"));

    // 3. Git repository with ONLY `Rush.toml` resolves and writes canonical `Rush.lock`.
    let git_repo = tmp.path().join("git_toml_lib");
    init_git_repo(&git_repo);
    commit_and_tag(
        &git_repo,
        &[
            (
                "Rush.toml",
                "[package]\nname = \"@std/greet\"\nkind = \"lib\"\n",
            ),
            ("src/lib.r", "export fn hi() -> int { return 7 }\n"),
        ],
        "v1.0.0",
        1_000,
    );
    let consumer_s = tmp.path().join("demo_cli").to_string_lossy().to_string();
    let repo_s = git_repo.to_string_lossy().to_string();
    assert_cli_ok(&[
        "--manifest-dir",
        &consumer_s,
        "--cache-dir",
        &cache_s,
        "add",
        "@std/greet",
        "--git",
        &repo_s,
        "--version",
        "1.0.0",
    ]);
    let sync_out = assert_cli_ok(&[
        "--manifest-dir",
        &consumer_s,
        "--cache-dir",
        &cache_s,
        "--now",
        "500000",
        "sync",
    ]);
    assert!(sync_out.contains("synced 1 package(s)"));
    assert!(tmp.path().join("demo_cli/Rush.lock").is_file());
    let demo_entries: Vec<String> = fs::read_dir(tmp.path().join("demo_cli"))
        .unwrap()
        .flatten()
        .filter_map(|e| e.file_name().into_string().ok())
        .collect();
    assert!(demo_entries.iter().any(|n| n == "Rush.lock"));
    assert!(!demo_entries.iter().any(|n| n == "rush.lock"));

    // 4. All real packages under `rush/packages/*` parse and validate cleanly.
    let packages_root = Path::new(env!("CARGO_MANIFEST_DIR"))
        .parent()
        .unwrap()
        .parent()
        .unwrap()
        .join("packages");
    for name in [
        "codegen",
        "compress",
        "crypto",
        "encoding",
        "http",
        "json",
        "lifecycle",
        "serde",
        "time",
        "uuid",
        "yaml",
    ] {
        let dir = packages_root.join(name);
        let (path, manifest) = rush_pkg::load_manifest_from_dir(&dir)
            .unwrap_or_else(|e| panic!("failed to load {}: {e}", dir.display()));
        assert_eq!(path.file_name().and_then(|s| s.to_str()), Some("Rush.toml"));
        assert!(
            manifest.validate(true).is_ok(),
            "validation failed for {}",
            dir.display()
        );
    }

    for rel in [
        "http/bench",
        "json/bench",
        "time/bench",
        "uuid/bench",
        "yaml/bench",
        "serde/cli",
    ] {
        let dir = packages_root.join(rel);
        let cache_dir = tmp.path().join("sub_cache");
        let paths = rush_pkg::ProjectPaths {
            project_dir: dir.clone(),
            cache_dir,
            vendor_dir: None,
        };
        let bundle = rush_pkg::bundle_project(&paths, false, 500_000, "0.1.0".parse().unwrap())
            .unwrap_or_else(|e| panic!("failed to bundle {}: {e}", dir.display()));
        let emitted = bundle.emit_rush_program().unwrap();
        assert!(!emitted.is_empty(), "empty bundle for {}", dir.display());
    }
}

#[test]
fn transitive_and_diamond_relative_path_deps_resolve_and_bundle() {
    let tmp = TempDir::new("diamond_path");
    let root = tmp.path();
    let app = root.join("nested/app");
    let b = root.join("mid/b");
    let c = root.join("shared/c");
    fs::create_dir_all(app.join("src")).unwrap();
    fs::create_dir_all(b.join("src")).unwrap();
    fs::create_dir_all(c.join("src")).unwrap();

    fs::write(
        c.join("Rush.toml"),
        "[package]\nname = \"c\"\nversion = \"0.2.0\"\nkind = \"lib\"\n",
    )
    .unwrap();
    fs::write(
        c.join("src/lib.r"),
        "export fn c_num() -> int { return 40 }\n",
    )
    .unwrap();

    fs::write(
        b.join("Rush.toml"),
        "[package]\nname = \"b\"\nversion = \"0.2.0\"\nkind = \"lib\"\n\n[dependencies]\nc = { path = \"../../shared/c\" }\n",
    )
    .unwrap();
    fs::write(
        b.join("src/lib.r"),
        "export fn b_num() -> int { return c_num() + 2 }\n",
    )
    .unwrap();

    fs::write(
        app.join("Rush.toml"),
        "[package]\nname = \"app\"\nversion = \"0.2.0\"\nkind = \"bin\"\n\n[dependencies]\nb = { path = \"../../mid/b\" }\nc = { path = \"../../shared/c\" }\n",
    )
    .unwrap();
    fs::write(app.join("src/main.r"), "b_num() + c_num()\n").unwrap();

    let paths = rush_pkg::ProjectPaths {
        project_dir: app,
        cache_dir: root.join("cache"),
        vendor_dir: None,
    };
    let bundle =
        rush_pkg::bundle_project(&paths, false, 500_000, "0.1.0".parse().unwrap()).unwrap();
    let emitted = bundle.emit_rush_program().unwrap();
    assert!(emitted.contains("fn c_num()"));
    assert!(emitted.contains("fn b_num()"));
    assert!(emitted.contains("b_num() + c_num()"));
}

#[test]
fn path_deps_portable_lock_verify_offline_and_vendor() {
    let tmp = TempDir::new("path_lock");
    let root = tmp.path();
    let app = root.join("nested/app");
    let mid = root.join("mid/b");
    let shared = root.join("shared/c");
    let cache = root.join("cache");
    let vendor_out = root.join("vendor_out");
    fs::create_dir_all(app.join("src")).unwrap();
    fs::create_dir_all(mid.join("src")).unwrap();
    fs::create_dir_all(shared.join("src")).unwrap();

    fs::write(
        shared.join("Rush.toml"),
        "[package]\nname = \"c\"\nversion = \"0.2.0\"\nkind = \"lib\"\n",
    )
    .unwrap();
    fs::write(
        shared.join("src/lib.r"),
        "export fn c_num() -> int { return 40 }\n",
    )
    .unwrap();

    fs::write(
        mid.join("Rush.toml"),
        "[package]\nname = \"b\"\nversion = \"0.2.0\"\nkind = \"lib\"\n\n[dependencies]\nc = { path = \"../../shared/c\" }\n",
    )
    .unwrap();
    fs::write(
        mid.join("src/lib.r"),
        "export fn b_num() -> int { return c_num() + 2 }\n",
    )
    .unwrap();

    fs::write(
        app.join("Rush.toml"),
        "[package]\nname = \"app\"\nversion = \"0.2.0\"\nkind = \"bin\"\n\n[dependencies]\nb = { path = \"../../mid/b\" }\nc = { path = \"../../shared/c\" }\n",
    )
    .unwrap();
    fs::write(app.join("src/main.r"), "b_num() + c_num()\n").unwrap();

    let app_s = app.to_string_lossy().to_string();
    let cache_s = cache.to_string_lossy().to_string();
    let vendor_s = vendor_out.to_string_lossy().to_string();

    // 1. `sync` writes portable relative `path+...` entries in Rush.lock (no host-specific prefix).
    let sync_out = assert_cli_ok(&["--manifest-dir", &app_s, "--cache-dir", &cache_s, "sync"]);
    assert!(sync_out.contains("synced 2 package(s)"));
    let lock_text = fs::read_to_string(app.join("Rush.lock")).unwrap();
    assert!(lock_text.contains("source = \"path+../../mid/b\""));
    assert!(lock_text.contains("source = \"path+../../shared/c\""));
    assert!(!lock_text.contains("source = \"path+/"));

    // 2. `verify`, `sync --frozen --offline`, and `vendor` all succeed on `path+` locks.
    let ver_out = assert_cli_ok(&["--manifest-dir", &app_s, "--cache-dir", &cache_s, "verify"]);
    assert!(ver_out.contains("verified 2 locked package(s)"));

    let off_out = assert_cli_ok(&[
        "--manifest-dir",
        &app_s,
        "--cache-dir",
        &cache_s,
        "sync",
        "--frozen",
        "--offline",
    ]);
    assert!(off_out.contains("lock_updated=false"));

    let vend_out = assert_cli_ok(&[
        "--manifest-dir",
        &app_s,
        "--cache-dir",
        &cache_s,
        "vendor",
        "--out",
        &vendor_s,
    ]);
    assert!(vend_out.contains("vendored 0 package(s)"));

    // 3. Tampering with a `path+` dependency invalidates both `verify` and `--frozen --offline`.
    fs::write(
        shared.join("src/lib.r"),
        "export fn c_num() -> int { return 999 }\n",
    )
    .unwrap();
    let bad_verify = run_cli(&["--manifest-dir", &app_s, "--cache-dir", &cache_s, "verify"]);
    assert!(!bad_verify.status.success());
    assert!(String::from_utf8_lossy(&bad_verify.stderr).contains("corrupted CAS entry"));

    let bad_offline = run_cli(&[
        "--manifest-dir",
        &app_s,
        "--cache-dir",
        &cache_s,
        "sync",
        "--frozen",
        "--offline",
    ]);
    assert!(!bad_offline.status.success());
    assert!(String::from_utf8_lossy(&bad_offline.stderr).contains("corrupted CAS entry"));
}

#[test]
fn nested_subpackage_sync_and_verify_excludes_child_package() {
    let tmp = TempDir::new("nested_subpkg");
    let root = tmp.path();
    let parent = root.join("parent");
    let bench = parent.join("bench");
    let cache = root.join("cache");
    fs::create_dir_all(parent.join("src")).unwrap();
    fs::create_dir_all(bench.join("src")).unwrap();

    fs::write(
        parent.join("Rush.toml"),
        "[package]\nname = \"parent\"\nversion = \"0.2.0\"\nkind = \"lib\"\n",
    )
    .unwrap();
    fs::write(
        parent.join("src/lib.r"),
        "export fn p_val() -> int { return 7 }\n",
    )
    .unwrap();

    fs::write(
        bench.join("Rush.toml"),
        "[package]\nname = \"parent_bench\"\nversion = \"0.2.0\"\nkind = \"bin\"\n\n[dependencies]\nparent = { path = \"..\" }\n",
    )
    .unwrap();
    fs::write(bench.join("src/main.r"), "p_val()\n").unwrap();

    let bench_s = bench.to_string_lossy().to_string();
    let cache_s = cache.to_string_lossy().to_string();

    let sync_out = assert_cli_ok(&["--manifest-dir", &bench_s, "--cache-dir", &cache_s, "sync"]);
    assert!(sync_out.contains("synced 1 package(s)"));
    let lock_text = fs::read_to_string(bench.join("Rush.lock")).unwrap();
    assert!(lock_text.contains("source = \"path+..\""));

    let ver_out = assert_cli_ok(&[
        "--manifest-dir",
        &bench_s,
        "--cache-dir",
        &cache_s,
        "verify",
    ]);
    assert!(ver_out.contains("verified 1 locked package(s)"));

    let off_out = assert_cli_ok(&[
        "--manifest-dir",
        &bench_s,
        "--cache-dir",
        &cache_s,
        "sync",
        "--frozen",
        "--offline",
    ]);
    assert!(off_out.contains("lock_updated=false"));
}

#[test]
fn virtual_workspace_root_lists_and_checks_members() {
    let tmp = TempDir::new("virtual_ws");
    let ws = tmp.path();
    let pkg_a = ws.join("packages/alpha");
    let pkg_b = ws.join("packages/beta");
    fs::create_dir_all(pkg_a.join("src")).unwrap();
    fs::create_dir_all(pkg_b.join("src")).unwrap();

    fs::write(
        ws.join("rush.pkg"),
        "[workspace]\nmembers = [\"packages/*\"]\n",
    )
    .unwrap();
    fs::write(
        pkg_a.join("Rush.toml"),
        "[package]\nname = \"alpha\"\nversion = \"0.2.0\"\nkind = \"lib\"\n",
    )
    .unwrap();
    fs::write(
        pkg_a.join("src/lib.r"),
        "export fn a_val() -> int { return 1 }\n",
    )
    .unwrap();
    fs::write(
        pkg_b.join("Rush.toml"),
        "[package]\nname = \"beta\"\nversion = \"0.2.0\"\nkind = \"lib\"\n\n[dependencies]\nalpha = { path = \"../alpha\" }\n",
    )
    .unwrap();
    fs::write(
        pkg_b.join("src/lib.r"),
        "export fn b_val() -> int { return a_val() + 1 }\n",
    )
    .unwrap();

    let members = rush_pkg::list_workspace_packages(ws).unwrap();
    assert_eq!(members.len(), 2);
    assert_eq!(members[0].subdir, "packages/alpha");
    assert_eq!(members[1].subdir, "packages/beta");

    let rep = rush_pkg::check_workspace(ws).unwrap();
    assert_eq!(rep.checked, 2);
    assert!(rep.leaks.is_empty());

    let ws_s = ws.to_string_lossy().to_string();
    let out = assert_cli_ok(&["--manifest-dir", &ws_s, "workspace", "check"]);
    assert!(out.contains("checked 2 workspace member(s), 0 leak(s)"));
}

#[test]
fn cli_keygen_sign_verify_and_signed_publish() {
    let tmp = TempDir::new("cli-crypto-sign");
    let pkg_dir = tmp.path().join("signed_pkg");
    let reg_signed = tmp.path().join("reg_signed");
    let reg_unsigned = tmp.path().join("reg_unsigned");
    let keys_dir = tmp.path().join("keys");
    fs::create_dir_all(pkg_dir.join("src")).unwrap();
    fs::create_dir_all(&keys_dir).unwrap();

    fs::write(
        pkg_dir.join("rush.pkg"),
        "[package]\nname = \"@sec/signed\"\nversion = \"1.0.0\"\n",
    )
    .unwrap();
    fs::write(
        pkg_dir.join("src/lib.r"),
        "pub fn greet() -> int { return 42i }\n",
    )
    .unwrap();

    let key1 = keys_dir.join("signer1.key.pem");
    let pub1 = keys_dir.join("signer1.pub.pem");
    let cert1 = keys_dir.join("signer1.cert.pem");
    let key2 = keys_dir.join("signer2.key.pem");
    let pub2 = keys_dir.join("signer2.pub.pem");
    let sig_file = tmp.path().join("pkg.sig.json");

    let key1_s = key1.to_string_lossy().to_string();
    let pub1_s = pub1.to_string_lossy().to_string();
    let cert1_s = cert1.to_string_lossy().to_string();
    let key2_s = key2.to_string_lossy().to_string();
    let pub2_s = pub2.to_string_lossy().to_string();
    let sig_s = sig_file.to_string_lossy().to_string();
    let pkg_s = pkg_dir.to_string_lossy().to_string();
    let reg_s = reg_signed.to_string_lossy().to_string();
    let reg_u = reg_unsigned.to_string_lossy().to_string();

    // 1. Keygen (PKCS#8 key + SPKI pub + self-signed X.509 v3 cert)
    assert_cli_ok(&[
        "keygen",
        "--out-key",
        &key1_s,
        "--out-pub",
        &pub1_s,
        "--out-cert",
        &cert1_s,
        "--cn",
        "Rush Test Signer",
    ]);
    let key_pem = fs::read_to_string(&key1).unwrap();
    let pub_pem = fs::read_to_string(&pub1).unwrap();
    let cert_pem = fs::read_to_string(&cert1).unwrap();
    assert!(key_pem.contains("BEGIN PRIVATE KEY"));
    assert!(pub_pem.contains("BEGIN PUBLIC KEY"));
    assert!(cert_pem.contains("BEGIN CERTIFICATE"));
    assert!(rush_pkg::crypto::Ed25519SigningKey::from_pkcs8_pem(&key_pem).is_ok());
    let vk1 = rush_pkg::crypto::Ed25519VerifyingKey::from_spki_pem(&pub_pem).unwrap();
    let parsed_cert = rush_pkg::crypto::parse_x509_pem(&cert_pem).unwrap();
    assert!(parsed_cert.verify_self_signed().is_ok());
    assert_eq!(parsed_cert.public_key, vk1);

    // Second keypair for negative tests
    assert_cli_ok(&["keygen", "--out-key", &key2_s, "--out-pub", &pub2_s]);

    // 2. Sign & verify-sig via both --key and --cert
    assert_cli_ok(&[
        "--manifest-dir",
        &pkg_s,
        "sign",
        "--key",
        &key1_s,
        "--cert",
        &cert1_s,
        "--out",
        &sig_s,
    ]);
    assert_cli_ok(&[
        "--manifest-dir",
        &pkg_s,
        "verify-sig",
        "--sig",
        &sig_s,
        "--key",
        &pub1_s,
    ]);
    assert_cli_ok(&[
        "--manifest-dir",
        &pkg_s,
        "verify-sig",
        "--sig",
        &sig_s,
        "--cert",
        &cert1_s,
    ]);

    // Wrong key must fail verification
    let wrong_key = run_cli(&[
        "--manifest-dir",
        &pkg_s,
        "verify-sig",
        "--sig",
        &sig_s,
        "--key",
        &pub2_s,
    ]);
    assert!(!wrong_key.status.success());

    // Tampering with package file must fail verification
    fs::write(
        pkg_dir.join("src/lib.r"),
        "pub fn greet() -> int { return 99i }\n",
    )
    .unwrap();
    let tampered = run_cli(&[
        "--manifest-dir",
        &pkg_s,
        "verify-sig",
        "--sig",
        &sig_s,
        "--key",
        &pub1_s,
    ]);
    assert!(!tampered.status.success());

    // Restore file before publishing
    fs::write(
        pkg_dir.join("src/lib.r"),
        "pub fn greet() -> int { return 42i }\n",
    )
    .unwrap();

    // 3. Signed publish + registry verify (--trusted-key --require-signed)
    assert_cli_ok(&[
        "--manifest-dir",
        &pkg_s,
        "--now",
        "1700000000",
        "publish",
        "--registry",
        &reg_s,
        "--sign-key",
        &key1_s,
    ]);
    assert_cli_ok(&[
        "registry",
        "verify",
        "--registry",
        &reg_s,
        "--trusted-key",
        &pub1_s,
        "--require-signed",
    ]);
    assert_cli_ok(&[
        "registry",
        "verify",
        "--registry",
        &reg_s,
        "--trusted-key",
        &cert1_s,
        "--require-signed",
    ]);

    // Untrusted key must fail registry verify
    let untrusted = run_cli(&[
        "registry",
        "verify",
        "--registry",
        &reg_s,
        "--trusted-key",
        &pub2_s,
        "--require-signed",
    ]);
    assert!(!untrusted.status.success());

    // Unsigned release must fail --require-signed
    assert_cli_ok(&[
        "--manifest-dir",
        &pkg_s,
        "--now",
        "1700000000",
        "publish",
        "--registry",
        &reg_u,
    ]);
    let missing_sig = run_cli(&[
        "registry",
        "verify",
        "--registry",
        &reg_u,
        "--trusted-key",
        &pub1_s,
        "--require-signed",
    ]);
    assert!(!missing_sig.status.success());
}
