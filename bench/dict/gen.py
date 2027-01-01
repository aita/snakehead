# SPDX-License-Identifier: MIT
# Writes the programs of run.py into the current directory: d_* typed, y_* without hints, a_* with
# every dict an Any, m_* for the memory.
import re
HDR = '''import sys
import time


def shuffled(n: int, seed: int) -> list[int]:
    order = list(range(n))
    x = seed
    for i in range(n - 1, 0, -1):
        x = (x * 1103515245 + 12345) % 2147483648
        j = x % (i + 1)
        order[i], order[j] = order[j], order[i]
    return order


def make(i: int) -> @K@:
    return @MAKE@


def bench(n: int, ops: list[str], target: int) -> None:
    d: dict[@K@, int] = {}
    for i in range(n):
        d[make(i)] = i
    hits: list[@K@] = [make(i) for i in shuffled(n, 1)]
    misses: list[@K@] = [make(i + n) for i in shuffled(n, 2)]
    stream: list[@K@] = [make(i % n) for i in shuffled(n * 4, 3)]
    warm = 0
    for k in hits:
        warm += d[k]
    for k in misses:
        if k in d:
            warm += 1
    for k in stream:
        warm += d[k]
    print("sum", "warm", warm)
    reps = target // n
    if reps < 1:
        reps = 1
    for op in ops:
        r = reps
        if op == "count":
            r = reps // 4
            if r < 1:
                r = 1
        elif op == "insert" or op == "copy" or op == "del":
            if n >= 100000:
                r = 1
        for timed in range(2):
            rr = r
            if timed == 0:
                rr = r // 5
                if rr == 0 and n < 100000:
                    rr = 1
            s = 0
            t0 = time.perf_counter()
'''
# name: body (per rep), items per rep
OPS = {
 "get_hit": ["for k in hits:", "    s += d.get(k, 0)"],
 "get_miss": ["for k in misses:", "    s += d.get(k, 1)"],
 "read": ["for k in hits:", "    s += d[k]"],
 "write": ["for k in hits:", "    d[k] = rep"],
 "in_hit": ["for k in hits:", "    if k in d:", "        s += 1"],
 "in_miss": ["for k in misses:", "    if k not in d:", "        s += 1"],
 "keys": ["for k in d:", "    s += @KLEN@"],
 "values": ["for v in d.values():", "    s += v"],
 "items": ["for k, v in d.items():", "    s += v + @KLEN@"],
 "insert": ["e: dict[@K@, int] = {}", "for k in hits:", "    e[k] = 1", "s += len(e)"],
 "copy": ["e2 = d.copy()", "s += len(e2)"],
 "del": ["e3 = d.copy()", "for k in hits:", "    del e3[k]", "s += len(e3) + 1"],
 "count": ["c: dict[@K@, int] = {}", "for k in stream:", "    c[k] = c.get(k, 0) + 1", "s += len(c)"],
}
def body():
    out = []
    first = True
    for name, lines in OPS.items():
        out.append(f'            {"if" if first else "elif"} op == "{name}":')
        first = False
        out.append('                for rep in range(rr):')
        out += ['                    ' + l for l in lines]
    return "\n".join(out) + "\n"
TAIL = '''            dt = time.perf_counter() - t0
            if timed == 1:
                items = r * n
                if op == "count":
                    items = r * n * 4
                print("res", op, n, dt * 1e9 / items)
                print("sum", op, s)


def main() -> None:
    bench(int(sys.argv[1]), sys.argv[2].split(","), int(sys.argv[3]))


main()
'''
KINDS = {
 "int": ("int", "(i * 2654435761 + 12345) % 1073741824", "(k & 7)"),
 "sstr": ("str", '"k" + str(i)', "len(k)"),
 "lstr": ("str", '"/usr/share/snakehead/bench/dictionary/entries/item-" + str(10000000 + i)', "len(k)"),
 "tup": ("tuple[int, int]", "(i % 1000, i // 1000)", "k[0]"),
}
for name, (k, mk, klen) in KINDS.items():
    src = (HDR + body() + TAIL).replace("@MAKE@", mk).replace("@KLEN@", klen).replace("@K@", k)
    open(f"d_{name}.py", "w").write(src)
    dyn = src.replace(f"dict[{k}, int] = ", "= ").replace(f"list[{k}] = ", "= ")
    dyn = dyn.replace("d = = ", "d = ")
    dyn = re.sub(r"(\w+): = ", r"\1 = ", dyn)
    dyn = re.sub(r": (int|list\[str\]|list\[int\]|tuple\[int, int\]|str)(?=[,)])", "", dyn)
    dyn = re.sub(r" -> (None|list\[int\]|int|str|tuple\[int, int\]):", ":", dyn)
    open(f"y_{name}.py", "w").write("# snakehead: mode=python\n" + dyn)

# a_*: every dict and key list goes through hide(), so that no type of them is found
HIDE = "def hide(x: Any) -> Any:\n    box: list[Any] = [x, 0.5]\n    return box[len(sys.argv) - len(sys.argv)]\n\n\n"
for name, (k, mk, klen) in KINDS.items():
    src = open(f"d_{name}.py").read()
    src = src.replace("import time\n", "import time\nfrom typing import Any\n")
    src = src.replace("def shuffled", HIDE + "def shuffled")
    src = re.sub(r"(\n +)(d|hits|misses|stream|e|c): (?:dict|list)\[[^=]*\] = (.*)", r"\1\2: Any = hide(\3)", src)
    open(f"a_{name}.py", "w").write("# snakehead: mode=python\n" + src)

# m_*: the dicts alone, for the memory
for name, (k, mk, _) in KINDS.items():
    open(f"m_{name}.py","w").write(f'''import sys


def run(n: int, m: int, build: int) -> None:
    keys: list[{k}] = []
    for i in range(n):
        keys.append({mk})
    ds: list[dict[{k}, int]] = []
    if build == 1:
        for j in range(m):
            d: dict[{k}, int] = {{}}
            for x in keys:
                d[x] = 1
            ds.append(d)
    print(len(keys), len(ds))


run(int(sys.argv[1]), int(sys.argv[2]), int(sys.argv[3]))
''')
