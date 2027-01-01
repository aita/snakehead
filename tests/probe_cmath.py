# SPDX-License-Identifier: MIT
"""Not to be merged: every value of tests/cases/std_cmath.py that differs from CPython's on this machine."""
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
EXE = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"
text = (ROOT / "tests" / "cases" / "std_cmath.py").read_text().replace("except (ValueError, OverflowError) as e", "except (ValueError, OverflowError, ZeroDivisionError) as e")
assert "ZeroDivisionError" in text
with tempfile.TemporaryDirectory() as tmp:
    (Path(tmp) / "cm.py").write_text(text)
    theirs = subprocess.run([sys.executable, "cm.py"], cwd=tmp, capture_output=True, text=True)
    ours = subprocess.run([str(EXE), "run", "--native", "cm.py"], cwd=tmp, capture_output=True, text=True)
    on_vm = subprocess.run([str(EXE), "run", "cm.py"], cwd=tmp, capture_output=True, text=True)
print(sys.version, theirs.returncode, ours.returncode, on_vm.returncode, theirs.stderr[-500:], ours.stderr[-500:], on_vm.stderr[-500:])
for name, out in (("native", ours.stdout), ("vm", on_vm.stdout)):
    a, b = out.split("\n"), theirs.stdout.split("\n")
    print("==", name, len(a), len(b))
    for i, (x, y) in enumerate(zip(a, b), 1):
        if x != y:
            p, q = x.split("; "), y.split("; ")
            print(i, x.split()[0], len(p), len(q), [(j, u, v) for j, (u, v) in enumerate(zip(p, q)) if u != v])
