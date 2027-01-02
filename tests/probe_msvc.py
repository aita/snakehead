# SPDX-License-Identifier: MIT
"""Not to be merged: the signs of zeros in MSVC's optimised code."""
import os
import subprocess
import tempfile
from pathlib import Path

EXPRESSIONS = ["x > 0.0 ? x : 0.0 - x", "x >= 0.0 ? x : 0.0 - x", "x < 0.0 ? 0.0 - x : x", "x <= 0.0 ? 0.0 - x : x", "x > 0 ? x : 0 - x", "0.0 < x ? x : 0.0 - x", "x > 0.0 ? x : 0.0 + -x", "x > 0.0 ? x : -x + 0.0",
               "x < 0.0 ? -x : x + 0.0", "x > 0.0 ? x : -x", "x < 0.0 ? x : 0.0 - x", "x > 0.0 ? 0.0 - x : x", "x > 0.0 ? x : sub(0.0, x)", "x > 0.0 ? x : y - x", "iff(x)", "x > 0.0 ? x : 0.0 - x * 1.0", "x > 1.0 ? x : 0.0 - x"]
SOURCE = "#include <cstdio>\n#include <cmath>\n#include <bit>\nextern const volatile double zero_v; const volatile double zero_v = 0.0; static double zero_now() { return zero_v; }\nstatic __forceinline double sub(double a, double b) { return a - b; }\nstatic __forceinline double iff(double x) { if (x > 0.0) return x; return 0.0 - x; }\n"
for i, e in enumerate(EXPRESSIONS):
    SOURCE += f"static __forceinline double i{i}(double x, double y) {{ (void)y; return {e}; }}\n__declspec(noinline) double n{i}(double x, double y) {{ (void)y; return {e}; }}\n"
SOURCE += "volatile double in[] = {0.0, -0.0, 1.0};\nstatic const char* s(double v) { return std::signbit(v) ? (v == 0 ? \"-0\" : \"-\") : (v == 0 ? \"+0\" : \"+\"); }\nint main() {\n"
for i, e in enumerate(EXPRESSIONS):
    SOURCE += f'  std::printf("%-26s called", "{e}"); for (int a = 0; a < 3; ++a) for (int b = 0; b < 2; ++b) std::printf(" %s", s(n{i}(in[a], in[b])));\n'
    SOURCE += f'  std::printf(" | inlined"); for (int a = 0; a < 3; ++a) for (int b = 0; b < 2; ++b) std::printf(" %s", s(i{i}(in[a], in[b])));\n'
    SOURCE += f'  std::printf(" | constant %s %s %s %s\\n", s(i{i}(0.0, 0.0)), s(i{i}(0.0, -0.0)), s(i{i}(-0.0, 0.0)), s(i{i}(-0.0, -0.0)));\n'
SOURCE += '  { const double k = -0.0; double v = -0.0; double w = 0.0 * -1.0; std::printf("forms: const %s, variable %s, product %s, bits %s\\n", s(i0(k, 0)), s(i0(v, 0)), s(i0(w, 0)), s(i0(std::bit_cast<double>(0x8000000000000000ull), 0))); }\n'
SOURCE += "}\n"
vs = subprocess.run([r"C:\Program Files (x86)\Microsoft Visual Studio\Installer\vswhere.exe", "-latest", "-products", "*", "-property", "installationPath"], capture_output=True, text=True).stdout.strip()
with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as tmp:
    (Path(tmp) / "p.cpp").write_text(SOURCE)
    want = None
    for flags in ("/Od /fp:precise", "/O2 /fp:precise", "/O2 /fp:strict"):
        (Path(tmp) / "b.bat").write_text(f'@call "{vs}\\VC\\Auxiliary\\Build\\vcvars64.bat" >nul\n@cl /nologo /std:c++20 {flags} p.cpp /Fe:p.exe >out.txt 2>&1\n@if errorlevel 1 type out.txt\n@p.exe\n@if not "%1"=="" cl\n')
        r = subprocess.run(["cmd", "/c", "b.bat", *(["v"] if want is None else [])], cwd=tmp, capture_output=True, text=True)
        out = r.stdout.splitlines()
        if want is None:
            want = out
            print(r.stderr.splitlines()[:1])
        print(f"== {flags}: {len(out)} lines", flush=True)
        for a, b in zip(out, want):
            if a != b or want is out:
                print(("  " if want is out else "  here ") + a + ("" if want is out else "\n  want " + b), flush=True)
