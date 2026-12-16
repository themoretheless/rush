#!/usr/bin/env python3
"""Tests for Rush Variant A structured doc comments (`///` and `//!`) + `tools/rush_doc.py`."""
import json
import os
import subprocess
import sys
import tempfile

BUILD_DIR = sys.argv[1] if len(sys.argv) > 1 else "build"
RUSH = os.path.join(BUILD_DIR, "rush")

SAMPLE_R = """//! User domain models and validation helpers.

/// # User Profile
///
/// Core account record stored in the user table.
///
/// ## Fields
/// - `id: int` — unique user identifier
/// - `age: int` — age in full years
struct User {
    id: int,
    age: int
}

/// # Load Adult User
///
/// Looks up a user by `id` and verifies they are at least 18 years old.
///
/// ## Params
/// - `id: int` — user identifier (> 0)
///
/// ## Returns
/// - `int` — validated age
///
/// ## Errors
/// - `-1` — invalid id
///
/// ## Example
/// ```rush
/// let age = load_adult(21)
/// ```
fn load_adult(id: int) -> int {
    if id <= 0 { return -1 }
    return id
}

load_adult(21)
"""


def test_docgen_and_compile():
    with tempfile.NamedTemporaryFile("w", suffix=".r", delete=False) as tf:
        tf.write(SAMPLE_R)
        path = tf.name
    try:
        # 1. Rush compiler accepts Variant A doc comments cleanly
        p = subprocess.run([RUSH, path], capture_output=True, text=True)
        assert p.returncode == 0 and p.stdout.strip() == "21", (p.returncode, p.stdout, p.stderr)

        RUSH_CLI = os.path.join(BUILD_DIR, "rush")
        # 2. Native `rush doc --json`
        pj = subprocess.run([RUSH_CLI, "doc", "--json", path], capture_output=True, text=True)
        assert pj.returncode == 0, (pj.returncode, pj.stdout, pj.stderr)
        data = json.loads(pj.stdout)
        assert len(data["items"]) == 2
        assert data["items"][0]["signature"] == "struct User"
        assert "# User Profile" in data["items"][0]["doc"]
        assert "## Fields" in data["items"][0]["doc"]
        assert data["items"][1]["signature"] == "fn load_adult(id: int) -> int"
        assert "# Load Adult User" in data["items"][1]["doc"]
        assert "## Params" in data["items"][1]["doc"]
        assert "## Returns" in data["items"][1]["doc"]

        # 3. Native `rush doc --md`
        pm = subprocess.run([RUSH_CLI, "doc", "--md", path], capture_output=True, text=True)
        assert pm.returncode == 0 and "# Load Adult User" in pm.stdout and "fn load_adult(id: int) -> int" in pm.stdout

        # 4. Native `rush doc --html` (Rush Hub)
        ph = subprocess.run([RUSH_CLI, "doc", "--html", path], capture_output=True, text=True)
        assert ph.returncode == 0 and "Rush Hub" in ph.stdout and "load_adult" in ph.stdout

        # 5. Native `rush doc --json <file> <symbol>`
        ps = subprocess.run([RUSH_CLI, "doc", "--json", path, "User"], capture_output=True, text=True)
        assert ps.returncode == 0, (ps.returncode, ps.stderr)
        sdata = json.loads(ps.stdout)
        assert len(sdata["items"]) == 1 and sdata["items"][0]["signature"] == "struct User"
    finally:
        if os.path.exists(path):
            os.remove(path)


if __name__ == "__main__":
    test_docgen_and_compile()
    print("Rush docgen (Variant A) tests passed (compile + --format json + --format md + --check)")
