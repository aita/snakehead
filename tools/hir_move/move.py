# SPDX-License-Identifier: MIT
"""The checker of bodies on H1 (compiler/ocaml/src/h1), made from the one that reads the syntax tree.

    python tools/hir_move/move.py [REV]      # writes the files from REV's (default: the commit in BASE), and REV into BASE
    python tools/hir_move/move.py --check    # says whether the files are what BASE and the edits give

direct() is what a script can do; edits/FILE.txt has the rest, each with how often its old text is there. An edit that no longer fits is an error."""
import re
import subprocess
import sys
from functools import cache
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
SRC = "compiler/ocaml/src/"
BASE = HERE / "BASE"


def closing(s: str, i: int) -> int:
    """Where the bracket that opens at i closes (past it)."""
    depth, j = 0, i
    while j < len(s):
        c = s[j]
        if c == '"':
            j = re.compile(r'"(?:[^"\\]|\\.)*"', re.S).match(s, j).end()
            continue
        depth += (c in "([{") - (c in ")]}")
        j += 1
        if depth == 0:
            return j
    raise ValueError(s[i:i + 80])


def parts(s: str) -> list[str]:
    """What is between the top commas."""
    out, start, i = [], 0, 0
    while i < len(s):
        if s[i] in "([{":
            i = closing(s, i)
        elif s[i] == '"':
            i = re.compile(r'"(?:[^"\\]|\\.)*"', re.S).match(s, i).end()
        else:
            if s[i] == ",":
                out.append(s[start:i].strip())
                start = i + 1
            i += 1
    return out + [s[start:].strip()]


KINDS = {"ListComp": "List", "SetComp": "Set", "DictComp": "Dict", "GeneratorExp": "Gen"}
ATOM = re.compile(r'"(?:[^"\\]|\\.)*"|[\w.\']+')
MAKES = re.compile(r"(?:\b(?:mk|at|a|e|expr)|\bwith desc =) \(?$")


def direct(s: str) -> str:
    # comprehensions: any of some kinds, then one
    def kinds(m: re.Match[str]) -> str:
        ks = re.findall(r"ListComp|SetComp|DictComp|GeneratorExp", m.group(0))
        return "A.Comp _" if len(ks) == 4 else "A.Comp ((%s), _, _)" % " | ".join("`" + KINDS[k] for k in ks)
    comp = r"A\.(?:ListComp|SetComp|DictComp|GeneratorExp) _"
    s = re.sub(rf"\b{comp}(?: \| {comp})+", kinds, s)
    s = re.sub(rf"\b{comp}", lambda m: f"A.Comp (`{KINDS[m.group(0)[2:-2]]}, _, _)", s)
    i = 0
    while m := re.compile(r"\bA\.(ListComp|SetComp|DictComp|GeneratorExp) \(").search(s, i):
        j = closing(s, m.end() - 1)
        *elts, gens = parts(s[m.end():j - 1])
        s = s[:m.start()] + f"A.Comp (`{KINDS[m.group(1)]}, {'_' if elts == ['_'] else '[ ' + '; '.join(elts) + ' ]'}, {gens})" + s[j:]
        i = m.start() + 8
    s = re.sub(rf"\b(?!A\.)(\w+)\.(?:A\.)?desc = A\.Name ({ATOM.pattern})", r"A.is_name \2 \1", s)
    # a name: a pattern takes any scope, a name that is made has none
    i = 0
    while m := re.compile(r"\bA\.Name ").search(s, i):
        i = k = m.end()
        if s[k] == "_":
            continue
        j = closing(s, k) if s[k] == "(" else ATOM.match(s, k).end()
        what, scope = s[k + 1:j - 1] if s[k] == "(" and not re.search(r"\|| as |\bif\b|\bmatch\b", s[k:j]) else s[k:j], "Made" if MAKES.search(s[max(0, m.start() - 20):m.start()]) else "_"
        s = s[:k] + f"({what}, {'A.Made' if scope == 'Made' else '_'})" + s[j:]
    return s


# What asks a function's record, which holds the syntax tree, for its body: the callee takes H1 but for these
NOT_H1 = re.compile(r"(?:Dynamic\.assigned_fields ~surely:true|Stdmods\.\w+|init_shape c) $")


def bodies(s: str) -> str:
    """A body in a function's record, in H1; the questions that have a twin there."""
    s = re.sub(r"\bSyntax\.Ast_walk\.(%s)\b" % "|".join(SYNTAX["walk"]), r"W.\1", s)
    s = re.sub(r"\b(\w+)\.(mast|fast)\.body\b", lambda m: m.group(0) if NOT_H1.search(s[max(0, m.start() - 60):m.start()]) else f"(body_of {m.group(1)}.{m.group(2)})", s)
    return re.sub(r"\b(?:Syntax\.)?(?:%s)\b" % "|".join(rf"{Path(f).stem.capitalize()}\.{n}" for f, n in TWINS), lambda m: "W." + m.group(0).split(".")[-1], s)


def functions(s: str) -> dict[str, tuple[int, int]]:
    """The definitions at the left margin, by name: from where to where."""
    starts = [(m.start(), m.group(1)) for m in re.finditer(r"^(?:let rec|let|and|module|type|open|exception|\(\*)(?: ([a-z_][\w']*))?", s, re.M)]
    ends = [p for p, _ in starts[1:]] + [len(s)]
    out: dict[str, tuple[int, int]] = {}
    for (p, n), e in zip(starts, ends):
        if n and n not in out and not s.startswith("(*", p):
            out[n] = (p, e)
    return out


def on_syntax(s: str, names: list[str]) -> str:
    """These functions keep the syntax tree, which is S there, as its walk is SW."""
    at = functions(s)
    for n in names:
        if n not in at:
            raise SystemExit(f"move.py: no function {n}")
    for p, e in sorted((at[n] for n in names), reverse=True):
        s = s[:p] + re.sub(r"\b(?:W|Syntax\.Ast_walk)\.(?=[a-z])", "SW.", re.sub(r"\bA\.(?=\w)", "S.", s[p:e])) + s[e:]
    return s


def edits(path: Path) -> list[tuple[str, str, int]]:
    """`@@ N` (how often; none: once), the old text, `==`, the new text; Lines are whole."""
    out: list[tuple[str, str, int]] = []
    if path.exists():
        for m in re.finditer(r"^@@ ?(\d*)[^\n]*\n(.*?)^==\n(.*?)(?=^@@)", path.read_text() + "\n@@\n", re.S | re.M):
            out.append((m.group(2)[:-1], re.sub(r"\n+$", "", m.group(3)), int(m.group(1) or 1)))
    return out


def edited(name: str, s: str) -> str:
    bad = 0
    for old, new, n in edits(HERE / "edits" / f"{name}.txt"):
        if s.count(old) != n:
            bad += 1
            print(f"{name}: an edit's old text is there {s.count(old)} times, not {n}:\n{old}\n", file=sys.stderr)
        s = s.replace(old, new)
    if bad:
        raise SystemExit(f"move.py: {bad} edits of {name} no longer fit")
    return s


# The functions that read a module's own tree (or the hints in one), which is the syntax tree
SYNTAX: dict[str, list[str]] = {name: (HERE / "edits" / f"{name}.syntax").read_text().split() if (HERE / "edits" / f"{name}.syntax").exists() else []
                                for name in ("check", "narrow", "cdata_check", "walk")}
# ... and the walks of other files that go with H1's walk
TWINS = [("semantic/dunders.ml", n) for n in ("is_path", "assigns_name", "is_constant", "may_iterate")] + [("semantic/typed_loops.ml", "choice"), ("syntax/ctxmgr.ml", "map_expr"), ("syntax/ctxmgr.ml", "map_args")]
MOVED = ("check", "narrow", "array_check", "bytes_check", "cdata_check", "context", "crossing")


@cache
def show(rev: str, path: str) -> str:
    return subprocess.run(["git", "show", f"{rev}:{SRC}{path}"], capture_output=True, text=True, check=True, cwd=ROOT).stdout


HEADER = "module A = H1.Tree\nmodule W = H1.Walk\nmodule S = Syntax.Ast\nmodule SW = Syntax.Ast_walk\nmodule Lower = H1.Lower\n"


def moved(rev: str) -> dict[str, str]:
    out: dict[str, str] = {}
    for name in MOVED:
        s = show(rev, f"semantic/{name}.ml")
        if name not in ("context", "crossing"):
            s = bodies(direct(on_syntax(s, SYNTAX.get(name, []))))
            s, n = re.subn(r"^module A = Syntax\.Ast\n(?:module W = Syntax\.Ast_walk\n)?", "", s, count=1, flags=re.M)
            assert n == 1, name
            # (after the modules that it opens, which have an A of their own)
            last = [m.end() for m in re.finditer(r"^open \w+\n", s, re.M)][-1]
            s = s[:last] + HEADER + s[last:]
        out[f"semantic/{name}.ml"] = edited(name, s)
    # the walk of H1: the functions of the syntax tree's walk that the checker uses, over H1; the rest is the syntax tree's
    walk = []
    for f, n in [("syntax/ast_walk.ml", n) for n in SYNTAX["walk"]] + TWINS:
        s = show(rev, f)
        p, e = functions(s)[n]
        before = re.search(r"(?:^\(\*(?:(?!\*\)).)*\*\)\n)\Z", s[:p], re.S | re.M)   # its comment
        walk.append((s[before.start():p] if before else "") + s[p:e].rstrip() + "\n")
    text = edited("walk", direct("\n".join(walk)))
    out["h1/walk.ml"] = ("(* SPDX-License-Identifier: MIT *)\n(* Syntax.Ast_walk's questions, asked of H1. Those not here are of the syntax tree, or of no tree.\n"
                         "   (Written by tools/hir_move/move.py from ast_walk.ml: change it there.) *)\n\nmodule SW = Syntax.Ast_walk\nmodule S = Syntax.Ast\ninclude Syntax.Ast_walk\nmodule A = Tree\nmodule Diag = Syntax.Diag\n\n" + text)
    return out


def main() -> int:
    args = sys.argv[1:]
    check = "--check" in args
    revs = [a for a in args if a != "--check"]
    rev = subprocess.run(["git", "rev-parse", revs[0] if revs else BASE.read_text().strip()], capture_output=True, text=True, check=True, cwd=ROOT).stdout.strip()
    differ = 0
    for path, text in moved(rev).items():
        p = ROOT / SRC / path
        if check:
            if p.read_text() != text:
                differ += 1
                print(f"{path} is not what move.py writes")
        elif not p.exists() or p.read_text() != text:
            p.write_text(text)
    if not check:
        BASE.write_text(rev + "\n")
    return 1 if differ else 0


if __name__ == "__main__":
    sys.exit(main())
