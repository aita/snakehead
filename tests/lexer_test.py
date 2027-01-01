# SPDX-License-Identifier: MIT
"""The port of the lexer to Snakehead (compiler/python/syntax/lexer.py) against the OCaml one
(compiler/ocaml/src/syntax/lexer.ml): the tokens of a program with their places and values, the comments, and an
error's place and text must be the same (compiler/ocaml/tests/tokens/tokens.ml and compiler/python/print_tokens.py print
them). The programs:

- every .py file of the repository, and CASES below;
- with --stdlib, those of the Python that runs this, its tests included;
- damaged ones: for --damaged N (default 2000; seeded, so that each run has the same), a program with a few of
  its characters removed, doubled, or replaced by ones that mean something to the lexer.

    python tests/lexer_test.py                # the port under CPython
    python tests/lexer_test.py --compiled     # and compiled by Snakehead (the release profile)
    python tests/lexer_test.py --stdlib --damaged 20000
"""
from __future__ import annotations

import argparse
import os
import random
import subprocess
import sys
import sysconfig
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

# What few programs have
CASES = [
    b"", b"\n", b"x", b"\xef\xbb\xbfx = 1\n", b"x\r\ny\rz\n", b"  x\n", b"if x:\n\ty\n        z\n", b"if x:\n        y\n\tz\n",
    b"if x:\n  y\n z\n", b"if x:\n    y\n\x0c    z\n", b"if x:\n  \\\n    y\n  z\n", b"\\\n  x\n", b"x = \\\n", b"x \\ y\n", b"(\n#c\n  a,\n\n b)\nc\n",
    b"0x_ff 0X1F 0o17 0b101 0b2 \n", b"0o18", b"0b12", b"0x", b"0b", b"1__0", b"1_", b"0x1_", b"00 0_0 007", b"1e5 1E-5 1e+ 1.e3 .5e2 1.5j 3J 1_0.0_1", b"1if x", b"0x1for",
    b"1.0abc", b"0x" + b"f" * 200, b"9" * 300, b"1e400 1e-400 0.1 123456789.123456789", b"1..real", b"x...y", b"$", b"?", b"!", b"`", b"\x01", b"\x7f", b"a\0b", b"\n\xff\n",
    b"'\xe3\x81\x82' # \xe3\x81\x82\n\xe3\x81\x82 = 1\n", b"'\\q'", b"'\\\xe3\x81\x82'", b"f'\\\xe3\x81\x82{x}'", b"b'\\\xc3\xa9'", b"'\\400' '\\377' '\\0' '\\12a'", b"'\\x4' ", b"'\\x41\\u3042\\U0001F600'", b"'\\ud800'",
    b"'\\U00110000'", b"'\\UFFFFFFFF'", b"'\\N{DASH}'", b"b'\\u1234\\N'", b"b'\xe3'", b"b'\xc3\xa9'", b"rb'\\\xc3\xa9'", b"b'\\xff\\377'", b"r'\\' ' x'", b"r'\\\n'", b"'a\\\nb'",
    b"'''a\r\nb\\\r\nc'''", b"'abc", b"'''abc", b"'a\nb'", b"u'a' U'a' R'\\d' Br'x' bR'x' t'x' tr'x'", b"x if'a'else 1", b"ab'c'", b"in'c'",
    b"f'' f'{x}' f'{{}}' f'a{x!r}b{y:>{w}}c'", b"f'{x=}' f'{x = }' f'{x=!s}' f'{x=:5}' f'{x==y}' f'{x!=y}' f'{x<=y}'", b"f'{'a'}' f'{f'{1}'}' f\"{d['k']}\" f'{rf\"\\{x}\"}'",
    b"rf'\\{x}\\d' fr'{x}\\'", b"f'}'", b"f'{'", b"f'{x'", b"f'{x!z}'", b"f'{x:{y}'", b"f'{x:a'", b"f'{x#}'", b"f'''{\nx\n}''' y", b"f'{\nx}'", b"f'{(lambda x: 1)}' f'{x[1:2]}' f'{ {1: 2}[1] }'",
    b"f'{}'", b"f'{x!r:^{w}.{p}}'", b"f'\\N{DASH}'", b"f'{x:%H:%M}' f'{x:{{}}}'", b"f'{a)}'", b"f'{1x}'", b"f'{$}'", b"f'{\xe3\x81\x82}'", b"f'\\\n{x}'\ny",
    b"match x:\n    case 1:\n        pass\n", b"match = 1\nmatch: int\nmatch.x = lambda: 0\nmatch[0]: int = 1\nmatch(x)\ncase = 2\n", b"match (x):\n  case [a, *b] if a: pass\n  case {'k': v}: pass\n", b"match -x:\n  pass\n",
    b"type A = int\ntype B[T] = x\ntype = 1\ntype (a)\nx; type C = a\ntype a, b = 1\ntype match = 1\n", b"type A", b"type", b"x; match y:\n", b"case x: y\n", b"match", b"match x", b"match x, y:\n  case _: pass\n",
    b"x  # type: ignore\n", b"x  # type: int\n", b"x  # a # type: int\n", b"x  # a type: int\n", b"x  #type:ignore[x]\n", b"# type :x\n",
    b"# -*- coding: latin-1 -*-\n", b"\n# coding=ascii\n", b"\n\n# coding: x\n", b"# coding: utf-8\n", b"x = 1 # coding: ascii\n", b"  # CODING: UTF8\n", b"#",
    b"a**=b//=c>>=d<<=e+=f-=g*=h/=i%=j&=k|=l^=m@=n", b"a->b:=c**d//e>>f<<g<=h>=i==j!=k~l@m", b"a<>b", b"a!b", b")]}", b"([)]\nx\n", b"x\n)\n  y\n",
]

DAMAGE = [b"'", b'"', b"'''", b'"""', b"\\", b"{", b"}", b"(", b")", b"[", b"\n", b"\r", b"\t", b" ", b"  ", b"f'", b"rf\"", b"b'", b"#", b"!", b":", b"=", b"0", b"_", b"e", b"j", b"x",
          b"\\x", b"\\7", b"$", b"\0", b"\x0c", b"\xc3", b"\xe3\x81\x82", b"match ", b"case ", b"# type: ", b".", b"0x", b"1_"]


def damaged(n: int, programs: list[bytes]) -> list[bytes]:
    rng = random.Random(20261224)
    small = [p for p in programs if 0 < len(p) < 20_000]
    out = []
    for _ in range(n):
        src = rng.choice(small)
        if len(src) > 2000:  # a part of it: an error stops the lexer
            at = rng.randrange(len(src) - 1000)
            src = src[src.rfind(b"\n", 0, at) + 1:at + 1000]
        for _ in range(rng.choice((1, 1, 2, 4))):
            at = rng.randrange(len(src) + 1)
            match rng.randrange(4):
                case 0:
                    src = src[:at] + src[at + rng.choice((1, 1, 3)):]
                case 1:
                    src = src[:at] + src[at:at + 1] * 2 + src[at + 1:]
                case 2:
                    src = src[:at] + rng.choice(DAMAGE) + src[at + 1:]
                case _:
                    src = src[:at] + rng.choice(DAMAGE) + src[at:]
        out.append(src)
    return out


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    build = ROOT / "_build" / "default" / "compiler" / "ocaml"
    ap.add_argument("--snakehead", type=Path, default=build / "src" / "cli" / "main.exe")
    ap.add_argument("--tokens", type=Path, default=build / "tests" / "tokens" / "tokens.exe")
    ap.add_argument("--compiled", action="store_true", help="the port compiled by Snakehead as well")
    ap.add_argument("--stdlib", action="store_true", help="the files of this Python's library too")
    ap.add_argument("--damaged", type=int, default=2000, metavar="N", help="how many damaged programs")
    args = ap.parse_args()
    env = {**os.environ, "PYTHONPATH": str(ROOT / "cpython-compat")}
    port = str(ROOT / "compiler" / "python" / "print_tokens.py")
    ports = {"cpython": [sys.executable, port]}
    if args.compiled:
        r = subprocess.run([str(args.snakehead), "build", "--release", '--config=lints.cpython-may-diff="off"', "--build-dir", str(ROOT / "build" / "compiler" / "python"), port],
                           capture_output=True, text=True, cwd=ROOT)
        if r.returncode != 0:
            print(f"FAIL snakehead build: {r.stdout}{r.stderr}")
            return 1
        ports["compiled"] = [str(ROOT / r.stdout.splitlines()[-1])]

    listed = subprocess.run(["git", "ls-files", "-z", "*.py"], cwd=ROOT, capture_output=True, text=True, check=True).stdout.split("\0")
    paths = [ROOT / p for p in listed if p and (ROOT / p).is_file()]
    if args.stdlib:
        paths += sorted(p for p in Path(sysconfig.get_path("stdlib")).rglob("*.py") if "site-packages" not in p.parts)
    sources = [(str(p), p.read_bytes()) for p in paths]
    sources += [(f"case {src!r}", src) for src in CASES]
    sources += [(f"damaged {i}", src) for i, src in enumerate(damaged(args.damaged, [s for _, s in sources[:len(listed) - 1]]))]

    ok = True
    with tempfile.TemporaryDirectory() as tmp:
        out = Path(tmp)
        for i, (_, src) in enumerate(sources):
            (out / f"{i}.py").write_bytes(src)
            (out / f"{i}.text").write_text(src.decode("latin-1"), encoding="utf-8", newline="")
        jobs = max(1, os.cpu_count() or 1)

        def run(cmd: list[str], suffix: str, what: str, job: int) -> tuple[int, str]:
            """Every `jobs`-th program."""
            here = out / f"{what}.{job}.list"
            here.write_text("".join(f"{out / f'{i}.{suffix}'} {out / f'{i}.{what}'}\n" for i in range(job, len(sources), jobs)), encoding="utf-8")
            r = subprocess.run([*cmd, str(here)], capture_output=True, text=True, env=env)
            return (r.returncode, r.stdout + r.stderr[-3000:])

        for what, cmd, suffix in [("ocaml", [str(args.tokens)], "py"), *((k, v, "text") for k, v in ports.items())]:
            with ThreadPoolExecutor(jobs) as pool:
                ends = list(pool.map(lambda job: run(cmd, suffix, what, job), range(jobs)))
            if any(code for code, _ in ends):
                ok = False
                print(f"FAIL {what}: " + "".join(text for code, text in ends if code))
            seconds = sum(float(text.split()[-2]) for code, text in ends if not code)
            print(f"{what}: {seconds:.2f} s of the lexer")
            if what == "ocaml":
                continue
            tokens = errors = differ = 0
            for i, (name, _) in enumerate(sources):
                want, got = (out / f"{i}.{x}" for x in ("ocaml", what))
                a = want.read_bytes() if want.exists() else b""
                b = got.read_bytes() if got.exists() else b"(nothing)"
                if a == b:
                    errors += a.startswith(b"error ")
                    tokens += a.count(b"\n")
                    continue
                differ += 1
                if differ <= 20:
                    la, lb = a.split(b"\n"), b.split(b"\n")
                    k = next((i for i, (x, y) in enumerate(zip(la, lb)) if x != y), min(len(la), len(lb)))
                    print(f"FAIL {what}, {name}:\n  want {b' '.join(la[k:k + 1])!r}\n  got  {b' '.join(lb[k:k + 1])!r}")
            ok &= differ == 0
            print(f"{what}: {len(sources) - differ} of {len(sources)} programs the same ({tokens} lines, {errors} errors), {differ} differ")
    print("lexer: the same tokens" if ok else "lexer: FAILED")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
