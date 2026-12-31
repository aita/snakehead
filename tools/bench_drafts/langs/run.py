import subprocess, re, sys, os
B = os.path.dirname(os.path.abspath(__file__))
progs = {"aobench": ["256", "2"], "bintrees": ["18"], "nbody": ["5000000"]}
impls = {"C (clang -O2)": "c/{p}", "C++ (clang++ -O2)": "cpp/{p}", "Rust (-C opt-level=3)": "rust/{p}",
         "snakehead --debug=none": "snakehead/out/clang-18-linux-release/{p}.exe", "snakehead (default, debug)": "snakehead/dbg/clang-18-linux-release/{p}.exe"}
def t(cmd):
    r = subprocess.run(cmd, capture_output=True, text=True, cwd=B)
    m = re.search(r"([\d.]+) (s|ms per frame)", r.stderr)
    return float(m.group(1)), r.stdout
ref = {}
for p, args in progs.items():
    row = []
    for name, path in impls.items():
        best, out = min(t([os.path.join(B, path.format(p=p))] + args) for _ in range(5))
        ref.setdefault(p, out)
        row.append((name, best, out == ref[p]))
    print(p, " ".join(args), *[f"{n}={b}{'' if ok else ' (OUTPUT DIFFERS)'}" for n, b, ok in row], sep="\n  ", flush=True)
