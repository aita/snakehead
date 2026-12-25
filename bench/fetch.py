# SPDX-License-Identifier: MIT
"""What bench/awfy and bench/duum share: files from the network, kept outside the repository and
checked by their hashes; the engines; the machine.

The directory of those files is SNAKEHEAD_BENCH_CACHE, or snakehead-bench in the user's cache directory.
"""
from __future__ import annotations

import hashlib
import os
import platform
import shutil
import subprocess
import sys
import urllib.request
from pathlib import Path


def cache_dir() -> Path:
    if "SNAKEHEAD_BENCH_CACHE" in os.environ:
        return Path(os.environ["SNAKEHEAD_BENCH_CACHE"])
    base = os.environ.get("LOCALAPPDATA") if os.name == "nt" else os.environ.get("XDG_CACHE_HOME")
    return Path(base or Path.home() / ".cache") / "snakehead-bench"


def _git(where: Path, *args: str) -> str:
    r = subprocess.run(["git", "-c", "core.autocrlf=false", *args], cwd=where, capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit(f"git {' '.join(args)} failed in {where}:\n{r.stderr}")
    return r.stdout


def checkout(url: str, commit: str) -> Path:
    """The files of a git repository at a commit (its full hash, which git checks them against)."""
    where = cache_dir() / f"{url.rstrip('/').rsplit('/', 1)[-1]}-{commit[:12]}"
    if not (where / ".git").exists():
        print(f"fetching {url} at {commit[:12]} into {where}", file=sys.stderr)
        part = where.with_name(where.name + ".part")
        shutil.rmtree(part, ignore_errors=True)
        part.mkdir(parents=True)
        _git(part, "init", "-q")
        _git(part, "fetch", "-q", "--depth", "1", url, commit)
        _git(part, "checkout", "-q", "--detach", commit)
        part.rename(where)
    if _git(where, "rev-parse", "HEAD").strip() != commit or _git(where, "status", "--porcelain"):
        sys.exit(f"{where} is not {url} at {commit}, unchanged: delete it and run this again")
    return where


def download(url: str, sha256: str) -> Path:
    """A file, by the SHA-256 of its bytes."""
    where = cache_dir() / url.rsplit("/", 1)[-1]
    if not where.exists():
        print(f"fetching {url} into {where}", file=sys.stderr)
        where.parent.mkdir(parents=True, exist_ok=True)
        part = where.with_name(where.name + ".part")
        with urllib.request.urlopen(url) as reply, part.open("wb") as out:
            shutil.copyfileobj(reply, out)
        part.replace(where)
    found = hashlib.sha256(where.read_bytes()).hexdigest()
    if found != sha256:
        sys.exit(f"{where}: its SHA-256 is {found}, not {sha256}: delete it and run this again")
    return where


def pypy() -> str | None:
    """PyPy for Python 3: PYPY, or the first on PATH."""
    return os.environ.get("PYPY") or shutil.which("pypy3") or shutil.which("pypy3.11") or shutil.which("pypy")


def snakehead(tree: Path) -> list[str]:
    """The command that builds a program with a checkout's compiler and runtime, in the release profile.

    Both are named: the compiler alone would take the runtime of the current directory's checkout."""
    r = subprocess.run(["dune", "build", "./compiler/ocaml/src/cli/main.exe"], cwd=tree, capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit(f"dune build failed in {tree}:\n{r.stderr}")
    exe = tree.resolve() / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"
    return [str(exe), "build", "--runtime", str(tree.resolve() / "runtime"), "--cc", "clang", "--release", "--no-debug"]


def version(tree: Path) -> str:
    """A checkout's commit."""
    changed = _git(tree, "status", "--porcelain", "--untracked-files=no")
    return _git(tree, "rev-parse", "--short=9", "HEAD").strip() + (" with changes" if changed else "")


def machine() -> str:
    cpu = platform.processor() or platform.machine()
    info = Path("/proc/cpuinfo")
    if info.exists():
        cpu = next((x.split(":", 1)[1].strip() for x in info.read_text().splitlines() if x.startswith("model name")), cpu)
    return f"{platform.system()}, {cpu}, {os.cpu_count()} CPUs"
