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


# The ways of running a program with Snakehead, and the options of each
WAYS = {
    "Snakehead": [], "typed": [], "before": [],
    "no-bigint": ['--config=build.int="native"'],
    "VM with JIT": ["--vm"], "VM": ["--vm"],
}
# ... and what a checkout from before 0.5's command line called them
BEFORE = {"--int=native": "--no-bigint", "--vm": "--kind=bytecode", "--build-dir": "-o"}
# ... and one from before the settings went to the project file
OPTIONS = {'--config=build.int="native"': "--int=native"}


class Snakehead:
    """A checkout's compiler and runtime, and how it runs a program in one of WAYS.

    Both are named: the compiler alone would take the runtime of the current directory's checkout."""

    def __init__(self, tree: Path, way: str, native: tuple[str, ...] = ()) -> None:
        self.tree = tree.resolve()
        self.way = way
        self.exe = self.tree / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"
        self._made(["dune", "build", "./compiler/ocaml/src/cli/main.exe"])
        self.vm = ""
        if way.startswith("VM"):
            libraries = [x for name in native for x in ("--native", name)]
            self.vm = self._made([sys.executable, str(self.tree / "runtime" / "vm" / "build.py"), *libraries]).splitlines()[-1]

    def _made(self, cmd: list[str]) -> str:
        r = subprocess.run(cmd, cwd=self.tree, capture_output=True, text=True)
        if r.returncode != 0:
            sys.exit(f"{' '.join(cmd)} failed in {self.tree}:\n{r.stderr}")
        return r.stdout

    def build(self, source: Path, out: Path, *options: str) -> list[str]:
        """The command that builds a program, in the release profile."""
        words = [str(self.exe), "build", str(source), *options, *WAYS[self.way], "-X", f"runtime={self.tree / 'runtime'}",
                 *([] if self.vm else ["--cc", "clang", "--release", '--config=profile.release.debug="none"']), "--build-dir", str(out)]
        return self.spelled(words)

    def spelled(self, words: list[str]) -> list[str]:
        """The command line as this checkout's compiler has it."""
        source = self.tree / "compiler" / "ocaml" / "src"
        if "as_config" in (source / "syntax" / "options.ml").read_text(encoding="utf-8"):
            return words
        # (--debug=none was --no-debug first)
        none = "--no-debug" if '"no-debug"' in (source / "syntax" / "options.ml").read_text(encoding="utf-8") or not (source / "cli" / "commands.ml").exists() else "--debug=none"
        old: list[str] = []
        for w in words:
            if w.startswith("runtime=") and old[-1:] == ["-X"]:
                old[-1:] = ["--runtime", w.removeprefix("runtime=")]
            else:
                old.append(none if "debug=" in w else OPTIONS.get(w, w))
        return old if (source / "cli" / "commands.ml").exists() else [BEFORE.get(w, w) for w in old]

    def command(self, source: Path, out: Path) -> list[str]:
        """The command that runs what build made."""
        if self.vm:
            return [self.vm, str(out / "bytecode" / f"{source.stem}.shbc")]
        return [str(next(out.glob(f"*-release/{source.stem}.exe")))]


def environment(engine: str) -> dict[str, str]:
    """The environment an engine runs in."""
    return {**os.environ, "SNAKEHEAD_VM_JIT": "off"} if engine == "VM" else dict(os.environ)


def peak_memory(command: list[str], engine: str) -> float | None:
    """The most memory a run of a command holds, in MB, as GNU time counts it; None without GNU time."""
    if not Path("/usr/bin/time").exists():
        return None
    r = subprocess.run(["/usr/bin/time", "-f", "%M", *command], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True, env=environment(engine))
    return int(r.stderr.split()[-1]) / 1000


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
