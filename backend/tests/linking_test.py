# SPDX-License-Identifier: MIT
"""What the whole-program tests do not see:

- the package imports nothing but itself and the standard library (D2);
- two modules that share a memory, a table and a stack pointer, as a program and a prebuilt
  runtime would (W2);
- the table from offsets of the WebAssembly file to source lines (W3), against node's own trace;
- a function of thousands of blocks, one after another and one inside another;
- a stack that runs out;
- the same bytes for the same input, in a process of its own with other hashes.
"""

from __future__ import annotations

import ast
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

import harness  # which puts the package on the path
from gen import random_module
from harness import HERE, run_node
from snkbe.cgen import write_c
from snkbe.ext import full_table
from snkbe.parser import parse
from snkbe.table import Table
from snkbe.wasm.module import Options, write_wasm

ALLOWED = ["__future__", "collections", "dataclasses", "enum", "math", "snkbe", "typing"]

RUNTIME = """
global $count : i32 = zero
export global $shared : [4 x i32] = { 1, 2, 3, 4 }
export fn $twice(i32 %n) -> i32 {
@entry:
    %old = load i32 $count
    %new = add %old, 1
    store %new, $count
    %r = mul %n, 2
    ret %r
}
export fn $apply(ptr<code> %f, i32 %n) -> i32 {
@entry:
    %cell = slot [4 x i32]
    store %n, %cell
    %r = call_indirect (ptr) -> i32 %f(%cell)
    ret %r
}
export fn $calls() -> i32 {
@entry:
    %n = load i32 $count
    ret %n
}
"""

PROGRAM = """
import fn $twice(i32) -> i32 c
import fn $apply(ptr<code>, i32) -> i32 c
import fn $calls() -> i32 c
import global $shared : [4 x i32]
global $own : i32 = 100
fn $callback(ptr %p) -> i32 {
@entry:
    %v = load i32 %p
    %base = load i32 $own
    %r = add %v, %base
    ret %r
}
export fn $main() -> (i32, i32, i32) {
@entry:
    %a = call $twice(21)
    %b = call $apply($callback, %a)
    %p = addr [4 x i32], $shared[2]
    %c = load i32 %p
    %n = call $calls()
    %d = add %c, %n
    ret %a, %b, %d
}
"""

TRAPS = """
export fn $main(i32 %n) -> i32 {
@entry:
    %a = add %n, 1 !10
    %c = icmp sgt %a, 3 !11
    brif %c, @bad, @good !12
@bad:
    trap !13
@good:
    %b = mul %a, 2 !14
    ret %b !15
}
"""


def check_imports() -> None:
    for path in sorted((HERE.parent / "snkbe").rglob("*.py")):
        if path.name == "__main__.py":  # the tool, not the library
            continue
        for node in ast.walk(ast.parse(path.read_text())):
            names: list[str] = []
            if isinstance(node, ast.Import):
                names = [a.name for a in node.names]
            elif isinstance(node, ast.ImportFrom):
                names = [node.module or "."]
            for name in names:
                if name.split(".")[0] not in ALLOWED:
                    raise SystemExit(f"{path}: imports {name}")


def check_two_modules(table: Table, folder: Path) -> None:
    runtime = write_wasm(parse(RUNTIME, table), table, Options(table_room=8))
    (folder / "rt.wasm").write_bytes(runtime.data)
    options = Options(shared=True, data_at=200_000, table_at=1)
    (folder / "main.wasm").write_bytes(write_wasm(parse(PROGRAM, table), table, options).data)
    run: list[object] = ["main", [], ["i32", "i32", "i32"], []]
    entry: dict[str, object] = {"id": "two", "files": ["rt.wasm", "main.wasm"], "runs": [run]}
    got = run_node(folder, [entry])["two"]
    if got != ["main = 42, 142, 4"]:
        raise SystemExit(f"two modules: {got}")


def check_lines(table: Table, folder: Path) -> None:
    out = write_wasm(parse(TRAPS, table), table)
    path = folder / "trap.wasm"
    path.write_bytes(out.data)
    script = (
        "const m = new WebAssembly.Module(require('fs').readFileSync(process.argv[1]));"
        "try { new WebAssembly.Instance(m).exports.main(5) } catch (e) { console.log(e.stack) }"
    )
    text = subprocess.run(["node", "-e", script, str(path)], capture_output=True, text=True).stdout
    found = re.search(r"wasm-function\[\d+\]:0x([0-9a-f]+)", text)
    assert found is not None, text
    at = int(found.group(1), 16)
    line = [n for offset, n in out.lines if offset <= at][-1]
    if line != 13:
        raise SystemExit(f"the trap at {at:#x} is on line {line}, not 13: {out.lines}")


DEEP = """
export global $data : i32 = 7
export fn $main(i32 %n) -> i32 {
@entry:
    %frame = slot [1000 x i32]
    memset %frame, i8 1, 4000
    %last = icmp eq %n, 0
    brif %last, @out, @again
@again:
    %less = sub %n, 1
    %r = call $main(%less)
    ret %r
@out:
    %v = load i32 $data
    ret %v
}
"""


def check_stack(table: Table, folder: Path) -> None:
    """Calls too deep for the stack trap, and leave the globals as they were."""
    (folder / "deep.wasm").write_bytes(write_wasm(parse(DEEP, table), table).data)
    runs = [["main", ["i32"], ["i32"], [n]] for n in ["10", "1000"]]
    got = run_node(folder, [{"id": "deep", "files": ["deep.wasm"], "runs": runs}])["deep"]
    if got != ["main = 7", "trap memory access out of bounds"]:
        raise SystemExit(f"a stack that runs out: {got}")


def long_function(n: int, nested: bool) -> str:
    """n conditions in a row, or n loops inside each other; it returns n."""
    lines = ["export fn $main(i32 %k) -> i32 {", "@entry:", "    br @a0(0)"]
    for i in range(n):
        following = f"@a{i + 1}" if i + 1 < n else "@out"
        lines += [f"@a{i}(i32 %x{i}):", f"    %y{i} = add %x{i}, 1"]
        if nested:
            lines += [f"    br {following}(%y{i})"]
        else:
            lines += [f"    %c{i} = icmp eq %k, {i}", f"    brif %c{i}, @b{i}, {following}(%y{i})"]
            lines += [f"@b{i}:", f"    br {following}(%y{i})"]
    lines += ["@out(i32 %r):"]
    if nested:
        lines += ["    br @z0"]
        for i in range(n):
            following = f"@z{i + 1}" if i + 1 < n else "@end"
            lines += [f"@z{i}:", f"    brif i8 0, @a{n - 1 - i}(%r), {following}"]
        lines += ["@end:"]
    return "\n".join([*lines, "    ret %r", "}"])


def check_long(table: Table, folder: Path) -> None:
    entries: list[dict[str, object]] = []
    for name, n, nested in [("row", 3000, False), ("nest", 400, True)]:
        data = write_wasm(parse(long_function(n, nested), table), table).data
        (folder / f"{name}.wasm").write_bytes(data)
        entries.append({"id": name, "files": [f"{name}.wasm"], "runs": [["main", ["i32"], ["i32"], ["7"]]]})
    got = run_node(folder, entries)
    if got != {"row": ["main = 3000"], "nest": ["main = 400"]}:
        raise SystemExit(f"long functions: {json.dumps(got)[:300]}")


def digest(table: Table) -> str:
    h = hashlib.sha256()
    for seed in range(20):
        h.update(write_wasm(random_module(seed), table).data)
        h.update(write_c(random_module(seed), table).encode())
    return h.hexdigest()


def check_same_bytes(table: Table) -> None:
    env = dict(os.environ, PYTHONHASHSEED="12345")
    done = subprocess.run([sys.executable, __file__, "--digest"], capture_output=True, text=True, env=env)
    if done.stdout.strip() != digest(table):
        raise SystemExit(f"another process writes other bytes: {done.stdout} {done.stderr}")


def main() -> None:
    table = full_table()
    if sys.argv[1:] == ["--digest"]:
        print(digest(table))
        return
    check_imports()
    with tempfile.TemporaryDirectory() as tmp:
        check_two_modules(table, Path(tmp))
        check_lines(table, Path(tmp))
        check_stack(table, Path(tmp))
        check_long(table, Path(tmp))
    check_same_bytes(table)
    print("imports, two modules, lines, long functions, the stack, same bytes: as they should be")


if __name__ == "__main__":
    main()
