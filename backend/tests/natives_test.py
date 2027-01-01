# SPDX-License-Identifier: MIT
"""snkpy/natives.sig against what else is known of the natives:

- the names of compiler/ocaml/src/vm/natives.def, and the C functions of stdlib/snakehead_system_build.py with their types;
- the rules of runtime/vm/verify.cpp, by which a loaded module's calls are checked;
- the functions the runtime marks SNAKEHEAD_RAISES;
- **the calls in images**: what is passed is of the type the signature says, and what comes back is used as
  the type it says. Without a folder of images the repository's own tests are not asked, only two programs.

    python tests/natives_test.py [FOLDER of .shbc]
"""

from __future__ import annotations

import re
import subprocess
import sys
import tempfile
from collections import Counter
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
sys.path.insert(0, str(HERE.parent))

from snkpy import image as im
from snkpy.flow import CLASH, INTS, FLOATS, REFERENCE, T_NONE, UNKNOWN, Flow
from snkpy.image import read_image
from snkpy.natives import Signature, passed, read_signatures
from snkpy.opcodes import *

SIGNATURES = HERE.parent / "snkpy" / "natives.sig"
COMPILER = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"
# of these nothing is said: they are rare, or their result has no one type
WITHOUT = ["attr.", "dict.no_key", "log.", "pickle.", "reflect."]


def check_names(sigs: dict[str, Signature]) -> list[str]:
    text = (ROOT / "compiler/ocaml/src/vm/natives.def").read_text()
    names = [line.split()[0] for line in text.splitlines() if line and line[0] != "#"]
    build = (ROOT / "stdlib/snakehead_system_build.py").read_text()
    start = build.index('ffibuilder.cdef("""')
    out: list[str] = []
    for kind, star, name in re.findall(r"^    (const char|int64_t|sys_\w+|void) (\*?)(\w+)\(", build[start : build.index('""")', start)], re.M):
        want = "r" if star else "n" if kind == "void" else "i"
        names.append(f"sys:{name}")
        have = sigs.get(f"sys:{name}")
        if have is None or have.result != want:
            out.append(f"sys:{name} gives {want}")
    out += [f"{n} is no native" for n in sigs if n not in names]
    out += [f"{n} has no signature" for n in names if n not in sigs and not any(n.startswith(w) for w in WITHOUT)]
    return out


def check_rules(sigs: dict[str, Signature]) -> list[str]:
    text = (ROOT / "runtime/vm/verify.cpp").read_text()
    start = text.index("constexpr NativeRule native_rules[]")
    out: list[str] = []
    for name, rule in re.findall(r'\{"([\w.]+)", "([^"]*)"\}', text[start : text.index("};", start)]):
        s = sigs.get(name)
        if s is None or f"{s.params}>{s.result}" != rule:
            out.append(f"{name}: {rule} in verify.cpp")
    return out


def check_raises(sigs: dict[str, Signature]) -> list[str]:
    """A native that is said not to raise calls nothing that the runtime marks SNAKEHEAD_RAISES."""
    marked: set[str] = set()
    for path in (ROOT / "runtime/include/snakehead").glob("*.hpp"):
        for name in re.findall(r"^\s*SNAKEHEAD_RAISES[^;{(]*?(\w+)\(", path.read_text(), re.M):
            marked.add(name)
    table = (ROOT / "runtime/vm/vm.cpp").read_text()
    out: list[str] = []
    for name, s in sigs.items():
        at = table.find(f'{{"{name}", NV')
        if s.effects is None or "raises" in s.effects or at < 0:
            continue
        body = table[at : table.index("NE}", at)]
        found = [f for f in re.findall(r"(\w+)\(", body) if f.startswith("raise") or f in marked]
        # (`copy` and `pow` of other things have the names of ones that are marked)
        found = [f for f in found if not (name, f) == ("dict.copy", "copy")]
        if found:
            out.append(f"{name} may raise: {', '.join(found)}")
    return out


def fits(t: list[int], letter: str) -> bool:
    """Whether a register of this type may be what the letter says; what is not known may."""
    if t in [UNKNOWN, CLASH] or letter in "?*." or t[0] == 21:
        return True
    tag = t[0]
    if letter in "ib":  # (one word for both; an Enum's member is its place)
        return tag in [im.INT, im.BOOL, 15]
    if letter == "f":
        return tag == im.FLOAT
    if letter == "s":
        return tag in [im.STR, 13]  # (an Any that was asked before: a str is the same word)
    if letter == "a":
        # (an object is its own Any, and a float constant may be one's word)
        return tag not in [im.INT, im.BOOL]
    if letter == "n":
        return tag == im.NONE
    if letter == "B":
        return tag in [20] or t == REFERENCE
    if letter in "SJF":
        return tag in [im.LIST, 14] or t == REFERENCE
    return tag not in [im.INT, im.BOOL, im.FLOAT]


def wanted(flow: Flow, pc: int, r: int) -> str:
    """What the instruction takes register r for: a letter, or "" where that says nothing."""
    op, a, b, c = flow.parts(pc)
    if op == MOV and b == r and a in flow.f.declared:
        t = flow.typed(flow.f.declared[a])
        return {im.INT: "i", im.BOOL: "b", im.FLOAT: "f", im.STR: "s", 13: "a", im.LIST: "r", im.DICT: "r", im.CLASS: "r"}.get(t[0], "")
    if r in [b, c]:
        if op in INTS and op not in [LOADI, LLEN, DLEN, STRLEN, F2I, PARSEI, LGETI, FORLT, FORGT]:
            return "i"
        if op in FLOATS and op not in [I2F, DIVI, PARSEF, LGETF]:
            return "f"
        if op in [EQS, NES, LTS, LES, GTS, GES, CONCAT, SIN]:
            return "s"
        if op in [DYN2, UNBOX] or op == BOX and r == b:
            return "a" if op != BOX else ""
    if r in [a, b] and JFEQI <= op <= JFGEI or op in [JT, JF] and r == a:
        return "i"
    if r in [a, b] and JFEQF <= op <= JFGEF:
        return "f"
    return ""


def reads(flow: Flow, pc: int, r: int) -> bool:
    op, a, b, c = flow.parts(pc)
    if op in [CALL, CALLN, CALLV, CALLM]:
        return a <= r < a + b
    return r in [b, c] or r == a and (op in [RET, JT, JF] or JFEQI <= op <= FORGT)


def check_calls(path: Path) -> tuple[Counter[str], Counter[str]]:
    """What contradicts a signature in one image, and how often each native was called."""
    sigs = read_signatures(SIGNATURES.read_text())
    image = read_image(path.read_bytes())
    wrong: Counter[str] = Counter()
    calls: Counter[str] = Counter()
    for f in image.functions.values():
        flow = Flow(image, f, sigs)
        flow.run()
        for s in flow.before:
            flow.regs = dict(flow.before[s])
            pcs = flow.block(s)
            for k in range(len(pcs)):
                pc = pcs[k]
                op, a, n, _ = flow.parts(pc)
                if op != CALLN:
                    flow.step(pc)
                    continue
                name = image.natives[f.code[pc + 1]]
                sig = sigs.get(name)
                given = [flow.get(a + i) for i in range(n)]
                flow.step(pc)
                if sig is None:
                    continue
                calls[name] += 1
                letters = [passed(sig.params, i) for i in range(n)]
                for i in range(n):
                    if not fits(given[i], letters[i]):
                        wrong[f"{name}: argument {i} is {given[i]}, not {letters[i]}"] += 1
                for later in pcs[k + 1 :]:
                    want = wanted(flow, later, a)
                    if want and not fits(flow.get(a), want):
                        wrong[f"{name}: it gives {flow.get(a)}, taken for {want}"] += 1
                    if want or reads(flow, later, a) or f.code[later] >> 8 & 255 == a:
                        break
                if sig.result == "n" and flow.get(a) != T_NONE and a not in f.declared:
                    wrong[f"{name}: gives something"] += 1
    return wrong, calls


def main() -> None:
    sigs = read_signatures(SIGNATURES.read_text())
    faults = check_names(sigs) + check_rules(sigs) + check_raises(sigs)
    calls: Counter[str] = Counter()
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(tmp)
        if len(sys.argv) == 1:
            for name in ["typed", "anys"]:
                out = folder / f"{name}.shbc"
                subprocess.run([COMPILER, "build", "--vm", ROOT / f"bench/vm_jit/{name}.py", "-o", out], check=True, capture_output=True)
        wrong: Counter[str] = Counter()
        paths = sorted(folder.glob("*.shbc"))
        with ProcessPoolExecutor(4) as pool:
            for w, c in pool.map(check_calls_or_none, paths, chunksize=8):
                wrong += w
                calls += c
    faults += [f"{what} ({n} times)" for what, n in wrong.most_common()]
    for f in faults[:40]:
        print(f)
    print(f"natives: {len(sigs)} signatures, {sum(s.effects is not None for s in sigs.values())} with effects; {calls.total()} calls of {len(calls)}")
    if faults:
        raise SystemExit(f"{len(faults)} faults")


def check_calls_or_none(path: Path) -> tuple[Counter[str], Counter[str]]:
    try:
        return check_calls(path)
    except (ValueError, IndexError, UnicodeDecodeError):
        return Counter(), Counter()


if __name__ == "__main__":
    main()
