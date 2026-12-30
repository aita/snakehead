# SPDX-License-Identifier: MIT
"""The typing conformance suite, through `snakehead check`.

    python tests/typing_suite.py [-j N] [--only NAME[,NAME]] [--shard K/N] [--update]
                                 [--json FILE] [--markdown]
                                 [--skip-unfetched]      (a failed fetch passes, and says so)
    python tests/typing_suite.py --show NAME     (what each line of one file gives, and why)

The files are conformance/tests of github.com/python/typing at the commit COMMIT names, fetched once
into build/typing_suite/ (they are never committed). A comment in them says where a type checker must
report (conformance/README.md): `# E` a line that must be an error, `# E?` one that may be, `# E[tag]`
lines of which exactly one is (`tag+`: one or more; `tag!`: any, but not all).

The checker stops at its first error, which would hide what the rest of a file does: the tool notes
the reason, puts `pass` in place of the statement the error is in (the other lines keep their
numbers) and checks again, until the file is accepted. So a line that must be an error is

  caught       reported as a type error
  unsupported  refused for a thing Snakehead does not have
  unchecked    inside a statement that was taken out for another reason, or using what one defined
  missed       accepted

and any other line that is refused is a `false` error (the program is valid) or `unsupported`.
`from typing_extensions` is read as `from typing`, and noted: Snakehead has no typing_extensions.

tests/typing_suite.status holds what each of those lines gives (tests/ratchet.py): `same` is caught,
`rejected` is unsupported or unchecked (and a valid line refused as unsupported is `part`), `differs`
is missed, or a valid line refused as a type error. docs/typing-conformance.md has the table.
"""
from __future__ import annotations

import argparse
import ast
import json
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import ratchet
import shard
from oracle import require_oracle

ROOT = Path(__file__).resolve().parent.parent
REPO = "https://github.com/python/typing"
COMMIT = "8e4590e7487134ef2bc017906eb4afee26ae3602"
WORK = ROOT / "build" / "typing_suite"
STATUS = ROOT / "tests" / "typing_suite.status"
SNAKEHEAD = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"
MAX_DROPS = 400

# A refusal whose message matches is of a thing Snakehead does not have; any other is a type error.
UNSUPPORTED = re.compile("|".join([
    r"not supported", r"unsupported", r"is supported (only|as|alone)", r"only .* (is|are) supported",
    r"supported as the type of", r"outside the subset", r"no module \w+ beside", r"no host API stub",
    r"would run at import time", r"has no value: give it one", r"`# type: ignore`",
    r"name it in a statement of its own", r"does not support",
    # (refusals that say a form is missing without the words above)
    r"write Callable\[\[A, B\], R\]", r"write Coroutine\[None, None, T\]", r"a method's first parameter must be self",
    r"a class decorator must give back", r"unknown (type|base class|name) '?(type|complex|str|object|bytes|Any)\b",
    r"is a bound, not a type of its own", r"appears in no parameter type", r"type parameters of its own and names",
    r"the overloads of \w+ need an implementation", r"a Protocol's (method|attribute) ", r"is a typing name",
    r"can only be used in annotations", r"member's value must be", r"default must be a constant",
    r"can only be called here", r"key must be a str literal", r"keys are written as str literals",
    r"isinstance\(\) of an Any takes", r"is read as a value: write",
]))


# ---------------------------------------------------------------- the files

def fetch() -> Path:
    """conformance/tests of the pinned commit."""
    repo = WORK / COMMIT[:12]
    tests = repo / "conformance" / "tests"
    if not (repo / "done").exists():
        repo.mkdir(parents=True, exist_ok=True)

        def git(*args: str) -> None:
            subprocess.run(["git", "-C", str(repo), *args], check=True)
        git("init", "-q")
        git("fetch", "-q", "--depth", "1", REPO, COMMIT)
        git("checkout", "-q", "FETCH_HEAD")
        (repo / "done").write_text("")
    return tests


class Expected:
    """Where a file's comments say a checker reports."""

    def __init__(self, text: str) -> None:
        self.must: set[int] = set()
        self.may: set[int] = set()
        self.groups: dict[str, tuple[str, list[int]]] = {}  # tag -> ("", "+" or "!", its lines)
        for i, line in enumerate(text.split("\n"), 1):
            if not line.split("#")[0].strip():
                continue  # (a test commented out)
            for m in re.finditer(r"# E\??(?=:|$| )", line):
                (self.must if m[0] == "# E" else self.may).add(i)
            for m in re.finditer(r"# E\[([^\]]+)\]", line):
                kind = m[1][-1] if m[1][-1] in "+!" else ""
                self.groups.setdefault(m[1].rstrip("+!"), (kind, []))[1].append(i)

    def allowed(self) -> set[int]:
        return self.must | self.may | {x for _, xs in self.groups.values() for x in xs}


# ---------------------------------------------------------------- taking a statement out

def start_of(s: ast.stmt) -> int:
    return min([s.lineno, *(d.lineno for d in getattr(s, "decorator_list", []))])


def statement_at(tree: ast.Module, line: int, col: int = 1 << 30) -> ast.stmt | None:
    """The innermost statement that [line] is in, of those that have begun at column [col] there."""
    best: ast.stmt | None = None
    for n in ast.walk(tree):
        if isinstance(n, ast.stmt) and start_of(n) <= line <= (n.end_lineno or n.lineno) \
                and not (start_of(n) == line and n.col_offset > col):
            if best is None or (start_of(n), -(n.end_lineno or 0)) >= (start_of(best), -(best.end_lineno or 0)):
                best = n
    return best


def blank(lines: list[str], s: ast.stmt) -> list[str] | None:
    """[lines] with `pass` where [s] was, or None where that is no program."""
    a, b = start_of(s) - 1, (s.end_lineno or s.lineno)
    first = lines[a]
    indent = first[:len(first) - len(first.lstrip())]
    word = "else: pass" if first.lstrip().startswith("elif") else "pass"
    head = first[:s.col_offset] if first[:s.col_offset].strip() and a == s.lineno - 1 else indent
    tail = lines[b - 1].encode()[s.end_col_offset:].decode() if (s.end_col_offset or 0) else ""
    if tail.lstrip().startswith("#"):
        tail = ""
    out = lines[:a] + [head + word + tail] + [""] * (b - a - 1) + lines[b:]
    try:
        ast.parse("\n".join(out))
    except SyntaxError:
        return None
    return out


def bound_by(s: ast.stmt) -> set[str]:
    """The names that [s] declares: without it, what uses them says something else."""
    out: set[str] = set()
    for n in ast.walk(s):
        if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)):
            out.add(n.name)
        elif isinstance(n, ast.alias):
            out.add((n.asname or n.name).split(".")[0])
        elif isinstance(n, ast.AnnAssign) and isinstance(n.target, ast.Name):
            out.add(n.target.id)
        elif isinstance(n, ast.Assign):
            out |= {t.id for t in n.targets if isinstance(t, ast.Name)}
        elif isinstance(n, ast.TypeAlias) and isinstance(n.name, ast.Name):
            out.add(n.name.id)
    return out


def used_by(s: ast.stmt) -> set[str]:
    """The names and attributes [s] reads, those of its annotations included (for a compound
    statement, of its header alone)."""
    parts: list[ast.AST] = [s]
    if isinstance(s, (ast.FunctionDef, ast.AsyncFunctionDef)):
        parts = [s.args, *s.decorator_list, *([s.returns] if s.returns else [])]
    elif isinstance(s, ast.ClassDef):
        parts = [*s.bases, *s.decorator_list, *(k.value for k in s.keywords)]
    elif isinstance(s, (ast.If, ast.While)):
        parts = [s.test]
    out: set[str] = set()
    for p in parts:
        for n in ast.walk(p):
            if isinstance(n, ast.Name):
                out.add(n.id)
            elif isinstance(n, ast.Attribute):
                out.add("." + n.attr)
            elif isinstance(n, ast.Constant) and isinstance(n.value, str) and n.value.isidentifier():
                out.add(n.value)
    return out


def spread(tree: ast.Module, gone: set[str]) -> set[str]:
    """[gone] and the names declared by statements that use one of them (an alias of an alias)."""
    out = set(gone)
    while True:
        more = {n for s in ast.walk(tree) if isinstance(s, (ast.Assign, ast.AnnAssign, ast.TypeAlias, ast.FunctionDef,
                                                            ast.ClassDef))
                and used_by(s) & out for n in ([s.name] if isinstance(s, (ast.FunctionDef, ast.ClassDef))
                                               else bound_by(s))} - out
        if not more:
            return out
        out |= more


def without_import(lines: list[str], s: ast.ImportFrom, message: str) -> list[str] | None:
    """[lines] with the one name [message] refuses taken out of the import [s]."""
    named = [a for a in s.names if re.search(rf"(import|typing\.|abc\.) ?{re.escape(a.name)}\b", message)]
    if len(named) != 1 or len(s.names) == 1:
        return None
    rest = ", ".join(a.name + (f" as {a.asname}" if a.asname else "") for a in s.names if a is not named[0])
    a, b = s.lineno - 1, (s.end_lineno or s.lineno)
    indent = lines[a][:len(lines[a]) - len(lines[a].lstrip())]
    return lines[:a] + [f"{indent}from {s.module} import {rest}"] + [""] * (b - a - 1) + lines[b:]


# ---------------------------------------------------------------- one file

def check(source: Path) -> tuple[int, str]:
    """The exit status of `snakehead check` and its first error."""
    r = subprocess.run([str(SNAKEHEAD), "check", source.name], cwd=source.parent, capture_output=True,
                       text=True, timeout=60)
    errors = [x for x in r.stderr.splitlines() + r.stdout.splitlines() if ": error: " in x]
    return r.returncode, errors[0] if errors else r.stderr.strip()[-300:]


def locate(source: Path, lines: list[str], error: str) -> int:
    """The line of an error that names none (WHERE is 1:1): a statement without which it is gone."""
    body: list[ast.stmt] = ast.parse("\n".join(lines)).body
    found = 0
    while body:
        for s in body:
            out = None if isinstance(s, (ast.Pass, ast.Import, ast.ImportFrom)) else blank(lines, s)
            if out is None:
                continue
            source.write_text("\n".join(out), encoding="utf-8")
            status, other = check(source)
            if status == 0 or other != error:
                found, body = s.lineno, s.body if isinstance(s, ast.ClassDef) else []
                break
        else:
            break
    return found


def run_file(path: Path) -> dict[str, object]:
    """What Snakehead says of each line of one file."""
    text = path.read_text(encoding="utf-8")
    expected = Expected(text)
    work = WORK / "work" / path.stem
    work.mkdir(parents=True, exist_ok=True)
    for other in path.parent.iterdir():
        if other.name.startswith("_"):
            (work / other.name).write_bytes(other.read_bytes())
    source = work / path.name
    lines = text.split("\n")
    notes: dict[int, str] = {}  # line -> why it was refused
    for i, line in enumerate(lines):
        if re.match(r"\s*(from|import) typing_extensions\b", line):
            notes[i + 1] = "typing_extensions is not supported"
            lines[i] = line.replace("typing_extensions", "typing")
    refused = dict(notes)
    dropped: set[int] = set()  # lines of statements taken out
    gone: set[str] = set()  # the names they declared
    stopped = ""
    original = ast.parse(text)
    for _ in range(MAX_DROPS):
        source.write_text("\n".join(lines), encoding="utf-8")
        status, error = check(source)
        if status == 0:
            break
        m = re.match(r"(?:.*/)?([\w.]+):(\d+):(\d+): error: (.*)", error)
        helper = work / m[1] if m and m[1] != path.name else None
        if m and helper is not None and helper.name.startswith("_") and helper.is_file():
            # (an error of a module the file imports: the statement is taken out of that module)
            there = helper.read_text(encoding="utf-8").split("\n")
            its = statement_at(ast.parse("\n".join(there)), int(m[2]), int(m[3]) - 1)
            less = None if its is None or isinstance(its, ast.Pass) else blank(there, its)
            if less is not None:
                notes[0] = f"in {m[1]}: {m[4]}"
                helper.write_text("\n".join(less), encoding="utf-8")
                continue
        if not m or helper is not None:
            stopped = error
            break
        at, col, why = int(m[2]), int(m[3]) - 1, m[4]
        if "`# type: ignore`" in why and "# type:" in lines[at - 1]:
            refused.setdefault(at, why)
            lines[at - 1] = lines[at - 1][:lines[at - 1].index("# type:")]
            continue
        if error.startswith(f"{path.name}:1:1:"):
            at, col = locate(source, lines, error) or at, 1 << 30
        tree = ast.parse("\n".join(lines))
        s = statement_at(tree, at, col)
        if s is None or isinstance(s, ast.Pass):
            stopped = error
            break
        if isinstance(s, ast.ImportFrom) and "as" in why and all(a.asname for a in s.names):
            gone |= {a.asname for a in s.names if a.asname}
        if isinstance(s, ast.ImportFrom):
            fewer = without_import(lines, s, why)
            if fewer is not None:
                refused.setdefault(at, why)
                gone |= {a.name for a in s.names if re.search(rf"\b{re.escape(a.name)}\b", why)}
                lines = fewer
                continue
        # an error that only says a statement taken out before is missing
        gone = spread(original, gone)
        named = re.search(r"unknown (?:type|name|base class) (\w+)", why)
        cascade = bool((used_by(s) | ({named[1]} if named else set())) & gone) and not UNSUPPORTED.search(why) and bool(
            re.search(r"unknown|has no |not defined|no attribute|used before|is not a ", why))
        out = blank(lines, s)
        while out is None:
            outer = statement_at(tree, start_of(s) - 1)
            if outer is None or outer is s:
                break
            s, out = outer, blank(lines, outer)
        if out is None:
            stopped = error
            break
        if not cascade:
            refused.setdefault(at, why)
        dropped |= set(range(start_of(s), (s.end_lineno or s.lineno) + 1))
        gone |= bound_by(s)
        lines = out
    else:
        stopped = f"more than {MAX_DROPS} statements refused"
    gone = spread(original, gone)

    # classes that lost a statement: what uses them is no longer what the file says
    cut = {n.name for n in ast.walk(original) if isinstance(n, ast.ClassDef)
           and dropped & set(range(n.lineno, (n.end_lineno or n.lineno) + 1))}
    cut |= spread(original, gone | cut)

    def state(line: int) -> str:
        why = refused.get(line)
        if why is not None:
            return "unsupported" if UNSUPPORTED.search(why) else "caught"
        s = statement_at(original, line)
        inside: set[str] = set()  # the classes around the line, and what the functions around it take
        for n in ast.walk(original):
            if isinstance(n, (ast.ClassDef, ast.FunctionDef, ast.AsyncFunctionDef)) \
                    and n.lineno <= line <= (n.end_lineno or n.lineno):
                inside |= {n.name} if isinstance(n, ast.ClassDef) else used_by(n)
        if stopped or line in dropped or (s is not None and (used_by(s) | inside) & (gone | cut)):
            return "unchecked"
        return "missed"

    marked: dict[str, str] = {f"E{n:04}": state(n) for n in sorted(expected.must)}
    for tag, (kind, at_lines) in sorted(expected.groups.items()):
        states = [state(n) for n in at_lines]
        hit = states.count("caught")
        if (hit == 1 and kind == "") or (hit >= 1 and kind == "+") or (hit < len(at_lines) and kind == "!"):
            got = "caught"
        elif hit > 1:
            got = "too many"
        else:
            got = next((x for x in ("unsupported", "unchecked") if x in states), "missed")
        marked[f"G{at_lines[0]:04}[{tag}]"] = got
    valid = {f"L{n:04}": ("unsupported" if UNSUPPORTED.search(why) else "false")
             for n, why in sorted(refused.items()) if n not in expected.allowed()}
    return {"file": path.stem, "marked": marked, "valid": valid, "stopped": stopped,
            "why": {str(n): w for n, w in sorted(refused.items())}}


# ---------------------------------------------------------------- the whole suite

STATUS_OF = {"caught": "same", "unsupported": "rejected", "unchecked": "rejected", "missed": "differs",
             "too many": "differs"}


def statuses(results: list[dict[str, object]]) -> dict[ratchet.Key, str | None]:
    out: dict[ratchet.Key, str | None] = {}
    for r in results:
        name = str(r["file"])
        marked, valid = r["marked"], r["valid"]
        assert isinstance(marked, dict) and isinstance(valid, dict)
        for key, got in marked.items():
            out[name, key] = STATUS_OF[got]
        for key, got in valid.items():
            out[name, key] = "part" if got == "unsupported" else "differs"
    return out


def counts(r: dict[str, object]) -> dict[str, int]:
    marked, valid = r["marked"], r["valid"]
    assert isinstance(marked, dict) and isinstance(valid, dict)
    c = {k: list(marked.values()).count(k) for k in ("caught", "missed", "unsupported", "unchecked", "too many")}
    c["missed"] += c.pop("too many")
    c["marked"] = len(marked)
    c["false"] = list(valid.values()).count("false")
    c["valid unsupported"] = list(valid.values()).count("unsupported")
    return c


COLUMNS = ["marked", "caught", "missed", "unsupported", "unchecked", "false", "valid unsupported"]


def markdown(results: list[dict[str, object]]) -> str:
    head = ["file", "marked", "caught", "accepted", "not supported", "not reached",
            "valid lines: type error", "valid lines: not supported"]
    out = ["| " + " | ".join(head) + " |", "|---|" + "--:|" * len(COLUMNS)]
    total = dict.fromkeys(COLUMNS, 0)
    for r in results:
        c = counts(r)
        for k in COLUMNS:
            total[k] += c[k]
        out.append(f"| {r['file']} | " + " | ".join(str(c[k]) for k in COLUMNS) + " |")
    out.append(f"| **total** ({len(results)} files) | " + " | ".join(str(total[k]) for k in COLUMNS) + " |")
    return "\n".join(out)


HEADER = f"""The typing conformance suite ({REPO}, {COMMIT}) through snakehead check.
Written by python tests/typing_suite.py --update; a name is E<line>, G<line>[tag] or, for a valid
line that is refused, L<line>."""


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("-j", type=int, default=4)
    ap.add_argument("--only", default="")
    ap.add_argument("--update", action="store_true")
    ap.add_argument("--json", type=Path)
    ap.add_argument("--markdown", action="store_true")
    ap.add_argument("--show")
    ap.add_argument("--skip-unfetched", action="store_true")
    shard.add_option(ap)
    args = ap.parse_args()
    require_oracle("tests/typing_suite.py")
    try:
        tests = fetch()
    except subprocess.CalledProcessError as e:
        if not args.skip_unfetched:
            raise
        print(f"tests/typing_suite.py: SKIPPED, the fetch failed: {e}", file=sys.stderr)
        return 0
    files = sorted(p for p in tests.glob("*.py") if not p.name.startswith("_"))
    if args.show:
        r = run_file(tests / f"{args.show}.py")
        print(json.dumps(r, indent=1))
        return 0
    only = [x for x in args.only.split(",") if x]
    if only:
        files = [p for p in files if p.stem in only]
    files = args.shard.of(files)
    with ThreadPoolExecutor(args.j) as ex:
        results = list(ex.map(run_file, files))
    if args.json:
        args.json.write_text(json.dumps(results, indent=1), encoding="utf-8")
    if args.markdown:
        print(markdown(results))
    total = {k: sum(counts(r)[k] for r in results) for k in COLUMNS}
    print(f"{len(results)} files: " + ", ".join(f"{k} {v}" for k, v in total.items()), file=sys.stderr)
    for r in results:
        if r["stopped"]:
            print(f"{r['file']}: stopped: {r['stopped']}", file=sys.stderr)
    complete = not only and args.shard.n == 1
    faults = ratchet.check(STATUS, HEADER, statuses(results), complete, args.update)
    return 1 if faults else 0


if __name__ == "__main__":
    sys.exit(main())
