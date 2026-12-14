"""Exercise the installed native tool using only temporary projects and Git remotes."""
import hashlib
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
build = Path(sys.argv[1]).resolve()
rush = build / "rush"
compiler = build / "rush-asm"
version = (root / "VERSION").read_text().strip()


def execute(cwd, *args, code=0, env=None):
    proc = subprocess.run(args, cwd=cwd, env=env or environment, capture_output=True,
                          text=True, timeout=35)
    assert proc.returncode == code, (args, proc.returncode, proc.stdout, proc.stderr)
    return proc.stderr if code else proc.stdout.strip()


def run(cwd, *args, **kwargs):
    return execute(cwd, rush, *args, **kwargs)


def git(cwd, *args):
    return execute(cwd, "/usr/bin/git", "-c", "user.name=Rush test",
                   "-c", "user.email=test@localhost", "-c", "commit.gpgsign=false",
                   "-c", "core.hooksPath=/dev/null", *args)


def commit(repo, message):
    git(repo, "add", ".")
    git(repo, "commit", "-q", "-m", message)
    return git(repo, "rev-parse", "HEAD")


def new(name, lib=False):
    args = ["--lib"] if lib else []
    run(tmp, "new", *args, name)
    return tmp / name


def files(project):
    return tuple((project / f).read_bytes() for f in ("Rush.toml", "Rush.lock"))


def app_code(project, code):
    (project / "src/main.r").write_text(code + "\n")


def versions_and_projects():
    assert re.fullmatch(r"\d+\.\d+\.\d+", version)
    assert execute(tmp, compiler, "--version") == run(tmp, "--version") == "rush " + version
    assert run(tmp, "-e", "1+2") == "3"
    assert "Git" in run(tmp, "--help")
    assert "no Rush.toml" in run(tmp, "build", code=1)
    run(tmp, "new", "../bad$name", code=1)
    assert not (tmp.parent / "bad$name").exists()
    hyphenated = new("my-project")
    assert run(hyphenated, "version") == "my_project 0.1.0"
    app = new("application")
    assert "Rush.lock" in run(app, "check", "--locked", code=1)
    assert run(app, "run") == "7"
    assert run(app / "src", "run", "--locked") == "7"
    assert not (app / ".rush/bin/application").is_symlink()
    assert run(app, "test", "--locked").startswith("Tests passed")
    assert run(app, "version") == "application 0.1.0"
    for op, answer in [("patch", "0.1.1"), ("minor", "0.2.0"), ("major", "1.0.0"), ("2.4.5", "2.4.5")]:
        run(app, "version", op)
        assert run(app, "version") == "application " + answer
    prior = files(app)
    for invalid in ("2.4.5", "01.0.0", "1", "0.0.1", "9.0.0-preview", "1000000.1.1"):
        run(app, "version", invalid, code=1)
        assert files(app) == prior
    run(app, "init", code=1)
    run(tmp, "new", "application", code=1)
    assert files(app) == prior
    mf = app / "Rush.toml"
    mf.write_text(mf.read_text().replace("^"+version, "^9.0.0"))
    assert "requires Rush" in run(app, "check", code=1)
    mf.write_bytes(prior[0])
    app_code(app, "io_argc()*10+len(io_arg(0))")
    run(app, "check", code=1)
    assert run(app, "run", "--io", "--", "x y", "--flag") == "23"
    app_code(app, "13")
    run(app, "run", "--status", code=13)
    app_code(app, 'let name="тест"\nmissing_name')
    assert "src/main.r:2:1" in run(app, "check", code=1)
    app_code(app, 'io_close(io_open("side_effect",2))')
    run(app, "check", "--io")
    assert not (app / "side_effect").exists()
    assert files(app) == prior
    (app / "Rush.lock").write_text("bogus")
    assert "invalid Rush.lock" in run(app, "build", code=1)
    assert (app / "Rush.lock").read_text() == "bogus"


def local_dependencies():
    base = new("base_math", lib=True)
    lib = new("double_math", lib=True)
    run(base, "test")
    run(lib, "add", "--path", "../base_math")
    (lib / "src/lib.r").write_text("use base_math\nfn twice() -> int {return 2*base_math_answer()}\n")
    app = new("local_app")
    run(app, "add", "--path", "../double_math")
    app_code(app, "use double_math\ndouble_math.twice()")
    assert run(app, "run", "--locked") == "84"
    assert run(app, "tree").count("->") == 2
    old = files(app)
    (base / "src/lib.r").write_text("fn base_math_answer() -> int {return 9}\n")
    assert "Rush.lock would change" in run(app, "run", "--locked", code=1)
    assert files(app) == old
    assert run(app, "run") == "18"
    assert files(app)[1] != old[1]
    run(lib, "publish", code=1)
    run(base, "add", "--path", "../double_math", code=1)
    assert "double_math" not in (base / "Rush.toml").read_text()
    assert "cannot read manifest" in run(app, "add", "--path", "../missing", code=1)
    (base / "src/lib.r").write_text('fn base_math_answer() -> int {return 9}\nio_open("bad",2)\n')
    assert "only contain" in run(app, "run", "--io", code=1)
    assert not (app / "bad").exists()
    (base / "src/lib.r").write_text("fn twice() {return 3}\n")
    assert "already declared" in run(app, "check", code=1)
    run(app, "remove", "double_math")
    assert "undeclared dependency" in run(app, "check", code=1)
    app_code(app, "2")
    assert run(app, "run", "--locked") == "2"


def registry_versions():
    src = new("shapes", lib=True)
    app = new("registry_app")
    run(src, "publish")
    assert "already exists" in run(src, "publish", code=1)
    run(app, "add", "shapes@^0.1.0")
    app_code(app, "use shapes\nshapes_answer()")
    before = files(app)
    for label, value in [("patch", 7), ("minor", 8)]:
        run(src, "version", label)
        (src / "src/lib.r").write_text(f"fn shapes_answer() -> int {{return {value}}}\n")
        run(src, "publish")
    assert run(app, "run") == "42" and files(app) == before
    run(app, "update")
    assert run(app, "run", "--locked") == "7"
    before = files(app)
    for bad in ("shapes@^0.3.0", "shapes@01.0.0", "missing@1.0.0", "math"):
        run(app, "add", bad, code=1)
        assert files(app) == before
    # The newest middle depends on 0.2.0, but this app requires 0.1.x.
    mid = new("middle", lib=True)
    run(mid, "add", "shapes@~0.1.0")
    run(mid, "publish")
    run(mid, "version", "patch")
    run(mid, "add", "shapes@0.2.0")
    run(mid, "publish")
    run(app, "add", "middle@^0.1.0")
    assert "middle 0.1.0" in run(app, "tree")
    before = files(app)
    assert "requires" in run(app, "add", "middle@0.1.1", code=1)
    assert files(app) == before
    published = home / "registry/shapes/0.1.1"
    (published / "src/lib.r").write_text("fn shapes_answer() -> int {return 999}\n")
    a, b = (hashlib.sha256((published / f).read_bytes()).hexdigest() for f in ("Rush.toml", "src/lib.r"))
    (published / "sha256").write_text(hashlib.sha256((a+b).encode()).hexdigest())
    assert "SHA-256" in run(app, "check", code=1)
    assert files(app) == before


def git_packages():
    repo = tmp / "vector-kit.git"
    repo.mkdir()
    git(repo, "init", "-q", "-b", "release")
    def library(number):
        (repo / "lib.r").write_text(
            "use math\n// value() must stay in this comment\n"
            "struct Point {x:int}\n"
            f"fn point() -> Point {{return Point{{x:{number}}}}}\n"
            "fn value() -> int {return point().x+int(sin(0))}\n")
    library(12)
    release = commit(repo, "release")
    git(repo, "tag", "v0.1.0")
    git(repo, "switch", "-q", "-c", "preview")
    library(14)
    preview = commit(repo, "preview")
    git(repo, "branch", "feature/fast")
    url = "file://" + str(repo.resolve())
    app = new("branches")
    for branch in ("release", "preview"):
        run(app, "add", url, "--branch", branch, "--as", branch)
    app_code(app, 'use preview\nuse release\npreview.value()*100+release.value()')
    before = files(app)
    assert f'commit = "{release}"'.encode() in before[1]
    assert f'commit = "{preview}"'.encode() in before[1]
    assert run(app, "run", "--locked") == "1412"
    library(19)
    next_commit = commit(repo, "move preview")
    assert run(app, "run") == "1412" and files(app) == before
    cold = dict(environment, RUSH_HOME=str(tmp / "cold"))
    assert run(app, "run", "--locked", env=cold) == "1412"
    run(app, "update", "preview")
    assert run(app, "run", "--offline", "--locked") == "1912"
    assert next_commit.encode() in files(app)[1] and release.encode() in files(app)[1]
    before = files(app)
    for flags in [("--branch", "missing"), ("--tag", "v0.1.0", "--branch", "preview"),
                  ("--rev", "HEAD"), ("--subdir", "../"), ("--branch", "-evil"),
                  ("--as", "bad.name")]:
        run(app, "add", url, *flags, code=1)
        assert files(app) == before
    plain = new("plain")
    run(plain, "add", url)
    app_code(plain, "use vector_kit\nvalue()")
    assert run(plain, "run") == "19"
    run(plain, "add", url, "--branch", "feature/fast")
    app_code(plain, "use vector_kit\nvector_kit.value()")
    assert run(plain, "run") == "14"
    run(plain, "add", "--git", repo, "--tag", "v0.1.0")
    assert run(plain, "run") == "12"
    run(plain, "add", "--git", repo, "--rev", next_commit)
    assert run(plain, "run") == "19"
    artifact = Path(run(tmp, "build", "--git", url, "--tag", "v0.1.0"))
    assert artifact.is_file() and "fn value" in artifact.read_text()
    execute(tmp, compiler, "--check", artifact)
    git(repo, "switch", "-q", "-c", "app")
    run(repo, "new", "viewer")
    app_code(repo / "viewer", "use math\nint(length3(vec3(2,3,6)))")
    commit(repo, "application in subdir")
    binary = Path(run(tmp, "build", url, "--branch", "app", "--subdir", "viewer"))
    assert execute(tmp, binary) == "7"
    assert run(tmp, "run", url, "--branch", "app", "--subdir", "viewer", "--offline", "--locked") == "7"
    repo.rename(tmp / "remote-disabled")
    assert run(app, "run", "--offline", "--locked") == "1912"
    assert files(app) == before
    assert "offline" in run(app, "run", "--offline", "--locked", code=1,
                             env=dict(environment, RUSH_HOME=str(tmp / "empty")))


with tempfile.TemporaryDirectory(prefix="rush packages ") as directory:
    tmp = Path(directory).resolve()
    home = tmp / "home"
    environment = {k: v for k, v in os.environ.items() if not k.startswith(("GIT_", "RUSH_"))}
    environment.update(RUSH_HOME=str(home), GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL="/dev/null",
                       GIT_TERMINAL_PROMPT="0", GIT_ALLOW_PROTOCOL="file")
    for test in (versions_and_projects, local_dependencies, registry_versions, git_packages):
        test()
        print("Passed", test.__name__, flush=True)
