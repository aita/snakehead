# SPDX-License-Identifier: MIT
"""Mutation test of the parser's verdicts (specification 7.1): what CPython rejects, Snakehead rejects.

    python tests/parser/reject_test.py [--snakehead PATH] [--count N] [--seed S] [FILE_OR_DIR ...]

Valid programs (default: tests/corpus/*.py, tests/parser/cases/*.py and tests/cases/*.py) are
mutated a token or a line at a time: a token deleted, duplicated, swapped with the next one or
replaced by another, a line deleted, duplicated, indented or dedented. Each mutant goes to
CPython's `ast.parse` and to `snakehead parse --dump`:

- CPython rejects it and Snakehead accepts it: a failure (the parser accepts what is not Python);
- both accept it: the trees must be equal, as in diff_test.py;
- CPython accepts it and Snakehead rejects it: counted, not a failure (syntax outside the subset
  is rejected by the parser);
- both reject it: agreement.

The mutants are a function of the seed and the files, so a run can be repeated. Errors CPython
only reports when compiling (`return` at module level, `nonlocal` without a binding) are not the
parser's: `snakehead check` reports them, and this test does not look at them.
"""
from __future__ import annotations

import argparse
import difflib
import io
import random
import subprocess
import sys
import tempfile
import tokenize
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
sys.path.insert(0, str(HERE))

import ast_dump  # noqa: E402
from diff_test import default_snakehead, first_difference  # noqa: E402

# tokens a replacement or an insertion picks from
POOL = [
    "(", ")", "[", "]", "{", "}", ":", ",", ";", ".", "...", "=", "==", ":=", "->", "+", "-", "*", "**",
    "/", "//", "%", "@", "|", "&", "^", "~", "<", ">", "<=", "!=", "+=", "\\",
    "if", "else", "elif", "for", "while", "in", "not", "is", "and", "or", "lambda", "def", "class",
    "return", "yield", "await", "async", "with", "as", "try", "except", "finally", "raise", "pass",
    "break", "continue", "global", "nonlocal", "del", "import", "from", "match", "case", "type",
    "None", "True", "x", "0", "1.5", "'s'", "f'{x}'", "b'b'",
]
# found by earlier runs: CPython's parser rejects each of these, and so must Snakehead's
KNOWN_INVALID = [
    "d / ['z'] = 9\n", "12 = 2\n", "b'b' = 1\n", "+x = 1\n", "a == [0] = 1\n", "f() = 1\n",
    "x if y else z = 1\n", "(a, f()) = 1, 2\n", "[*a, 1] = b\n", "10.0 %= 3.0\n", "(a, b) += 1\n",
    "b'b': int = 1\n", "...: int = 1\n", "*v: int = 1\n", "a <= list[int] = 1\n", "m, : str = 1\n",
    "[a]: int\n", "del f()\n", "del *a\n", "del (a, *b)\n", "for ~s in x: pass\n",
    "with c as f(): pass\n", "[x for 1 in y]\n", "print((*a))\n", "print(( * 7) % 2)\n",
    "x = 01\n", "x = 007\n", "x = 0_1\n", "f(a=1, b)\n", "f(**k, a)\n", "f(**k, *a)\n",
    "from m import a, b,\n", "def f(*): pass\n", "def f(a, *): pass\n", "lambda *: 0\n",
    "def f(**k, *a): pass\n", "def f(a, **k, /): pass\n", "lambda **k, *a: 0\n",
    "x = 0b12\n", "x = 0o9\n", "x = 1__0\n", "x = 1_\n", "x = 0x__1\n", "x = 1._5\n", "x = 1_.5\n", "x = 1e5_\n", "x = 1e_5\n",
    "x = b'\u00e9'\n", "x = rb'\\\u00e9'\n", "x = '\\UFFFFFFFF'\n", "x = '\\U00110000'\n", "x = 'a\0b'\n",
    "if x:\n        a\n\tb\n", "if x:\n\tif y:\n        a\n",
    "f'{x:'>10}'\n", "f'{x:'\n",
]
SKIP = {tokenize.ENCODING, tokenize.ENDMARKER, tokenize.NEWLINE, tokenize.NL, tokenize.INDENT,
        tokenize.DEDENT, tokenize.COMMENT}


def default_files() -> list[Path]:
    return (sorted((ROOT / "tests" / "corpus").glob("*.py")) + sorted((HERE / "cases").glob("*.py"))
            + sorted((ROOT / "tests" / "cases").glob("*.py")))


def files(args: list[str]) -> list[Path]:
    if not args:
        return default_files()
    out: list[Path] = []
    for a in args:
        p = Path(a)
        out += sorted(p.rglob("*.py")) if p.is_dir() else [p]
    return out


def tokens(source: str) -> list[tuple[int, int]]:
    """The character spans of the source's tokens (no layout tokens, no comments)."""
    starts = [0]
    for line in source.splitlines(keepends=True):
        starts.append(starts[-1] + len(line))
    out = []
    for t in tokenize.generate_tokens(io.StringIO(source).readline):
        if t.type in SKIP or t.start == t.end:
            continue
        a = starts[t.start[0] - 1] + t.start[1]
        b = starts[t.end[0] - 1] + t.end[1]
        out.append((a, b))
    return out


def mutate(source: str, rng: random.Random) -> str | None:
    kind = rng.randrange(9)
    if kind >= 5:  # a line
        lines = source.splitlines(keepends=True)
        if not lines:
            return None
        i = rng.randrange(len(lines))
        if kind == 5:
            del lines[i]
        elif kind == 6:
            lines.insert(i, lines[i])
        elif kind == 7:
            lines[i] = "    " + lines[i]
        else:
            stripped = lines[i].lstrip(" ")
            if stripped == lines[i]:
                return None
            lines[i] = lines[i][min(4, len(lines[i]) - len(stripped)):]
        return "".join(lines)
    try:
        spans = tokens(source)
    except (tokenize.TokenError, SyntaxError, IndentationError):
        return None
    if not spans:
        return None
    k = rng.randrange(len(spans))
    a, b = spans[k]
    if kind == 0:   # delete
        return source[:a] + source[b:]
    if kind == 1:   # duplicate
        return source[:b] + " " + source[a:b] + source[b:]
    if kind == 2:   # replace
        return source[:a] + rng.choice(POOL) + source[b:]
    if kind == 3:   # insert before
        return source[:a] + rng.choice(POOL) + " " + source[a:]
    if k + 1 >= len(spans):  # swap with the next token
        return None
    c, d = spans[k + 1]
    return source[:a] + source[c:d] + source[b:c] + source[a:b] + source[d:]


def changed(old: str, new: str) -> str:
    """The lines of NEW that differ from OLD, with their line numbers."""
    out = []
    for tag, _, _, j1, j2 in difflib.SequenceMatcher(None, old.splitlines(), new.splitlines()).get_opcodes():
        if tag != "equal":
            out += [f"  {k + 1}: {line}" for k, line in enumerate(new.splitlines()[j1:j2], j1)]
    return "\n".join(out) or "  (a line deleted)"


def cpython(source: str) -> str | None:
    """CPython's dump of the source, or None when CPython's parser rejects it."""
    try:
        return ast_dump.node(ast_dump.ast.parse(source))
    except (SyntaxError, ValueError, RecursionError, MemoryError):
        return None


def refused_later(source: str, snakehead: Path, path: Path) -> bool:
    """Whether CPython's parser refuses the source (at PATH) for a name in a `from __future__ import`, which is no matter of
    the grammar, and Snakehead does too, with the same words, where it checks the module and not where it parses it."""
    try:
        ast_dump.ast.parse(source)
    except SyntaxError as e:
        if not str(e.msg).startswith("future feature "):
            return False
        r = subprocess.run([str(snakehead), "check", str(path)], capture_output=True, text=True, encoding="utf-8")
        return r.returncode != 0 and str(e.msg) in r.stdout + r.stderr
    except (ValueError, RecursionError, MemoryError):
        pass
    return False


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=default_snakehead())
    ap.add_argument("--count", type=int, default=1500, help="mutants to try (default 1500)")
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("paths", nargs="*")
    args = ap.parse_args()
    rng = random.Random(args.seed)
    sources = []
    for f in files(args.paths):
        try:
            text = f.read_text(encoding="utf-8")
        except (UnicodeDecodeError, OSError):
            continue
        if cpython(text) is not None:
            sources.append((f, text))
    if not sources:
        print("no valid input files")
        return 1
    failures: list[str] = []
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "known.py"
        for src in KNOWN_INVALID:
            if cpython(src) is not None:
                failures.append(f"a known invalid case CPython accepts: {src!r}")
                continue
            path.write_bytes(src.encode("utf-8"))
            if subprocess.run([str(args.snakehead), "parse", "--dump", str(path)], capture_output=True).returncode == 0:
                failures.append(f"accepted a known invalid case: {src!r}")
    seen: set[str] = set()
    counts = {"agree-reject": 0, "agree-accept": 0, "subset-reject": 0, "accepted-invalid": 0, "different": 0}
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "mutant.py"
        tries = 0
        while len(seen) < args.count and tries < args.count * 20:
            tries += 1
            f, text = rng.choice(sources)
            m = mutate(text, rng)
            if m is None or m == text or m in seen:
                continue
            seen.add(m)
            path.write_bytes(m.encode("utf-8"))
            want = cpython(m)
            r = subprocess.run([str(args.snakehead), "parse", "--dump", str(path)], capture_output=True)
            accepted = r.returncode == 0
            if want is None and (not accepted or refused_later(m, args.snakehead, path)):
                counts["agree-reject"] += 1
            elif want is None:
                counts["accepted-invalid"] += 1
                failures.append(f"accepted what CPython rejects (a mutant of {f}):\n{changed(text, m)}")
            elif not accepted:
                counts["subset-reject"] += 1
            else:
                got = r.stdout.decode("ascii", errors="replace").strip()
                if got == want:
                    counts["agree-accept"] += 1
                else:
                    counts["different"] += 1
                    failures.append(f"trees differ (a mutant of {f}):\n{changed(text, m)}\n{first_difference(got, want)}")
    for msg in failures:
        print(f"FAIL {msg}\n")
    print(f"{len(KNOWN_INVALID)} known invalid cases; {len(seen)} mutants of {len(sources)} files (seed {args.seed}): "
          f"{counts['agree-reject']} rejected by both, {counts['agree-accept']} accepted by both with equal trees, "
          f"{counts['subset-reject']} rejected only by Snakehead (outside the subset), "
          f"{counts['accepted-invalid']} accepted only by Snakehead, {counts['different']} with different trees")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
