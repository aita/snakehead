# SPDX-License-Identifier: MIT
"""Not to be merged: what MSVC makes of -0.0 when it works it out while compiling, and of an abs() written by hand."""
import subprocess
import tempfile
from pathlib import Path

E = ["x > 0.0", "x < 0.0", "0.0 > x", "0.0 < x", "x >= 0.0", "x <= 0.0", "x == 0.0", "x != 0.0", "x > y", "x < y", "x > 0", "-x > 0.0", "-x < 0.0", "std::signbit(x)", "x * 2.0 > 0.0", "x + 0.0 > 0.0", "std::fabs(x) > 0.0", "1.0 / x < 0.0", "x > -1.0",
     "x < 1.0", "std::signbit(x > 0.0 ? x : -x)", "std::signbit(x < 0.0 ? -x : x)", "std::signbit(x >= 0.0 ? x : -x)", "std::signbit(x <= 0.0 ? -x : x)", "std::signbit(iff(x))", "std::signbit(x > 0.0 ? x : bits(x))", "std::signbit(x > 0.0 ? x : NZ - x)", "std::signbit(x > 0.0 ? x : x * -1.0)",
     "std::signbit(x > 0.0 ? x : -1.0 * x)", "std::signbit(x > y ? x : y)", "std::signbit(x < y ? x : y)", "std::signbit(x > 0.0 ? -x : x)"]
ARGS = {"literal": "-0.0", "constexpr literal": "LIT", "constexpr bits": "NZ", "const bits": "nz2", "negated 0.0": "neg(0.0)", "product": "0.0 * -1.0", "copysign": "std::copysign(0.0, -1.0)", "static_cast": "static_cast<double>(-0.0f)", "0.0 itself": "0.0"}
S = "#include <bit>\n#include <cmath>\n#include <cstdio>\ninline constexpr double NZ = std::bit_cast<double>(0x8000000000000000ull);\ninline constexpr double LIT = -0.0;\nstatic const double nz2 = std::bit_cast<double>(0x8000000000000000ull);\n"
S += "static __forceinline double neg(double x) { return -x; }\nstatic __forceinline double iff(double x) { if (x > 0.0) return x; return -x; }\nstatic __forceinline double bits(double x) { return std::bit_cast<double>(std::bit_cast<unsigned long long>(x) ^ 0x8000000000000000ull); }\n"
for i, e in enumerate(E):
    S += f"static __forceinline bool i{i}(double x, double y) {{ (void)y; return {e}; }}\n__declspec(noinline) bool n{i}(double x, double y) {{ (void)y; return {e}; }}\n"
S += "volatile double in[] = {0.0, -0.0, 1.0, -1.0};\nint main() {\n"
for i, e in enumerate(E):
    S += f'  std::printf("%-44s run", "{e}"); for (int a = 0; a < 4; ++a) std::printf(" %d%d", n{i}(in[a], in[0]), i{i}(in[a], in[1]));\n'
    for name, a in ARGS.items():
        S += f'  std::printf(" | {name} %d%d", i{i}({a}, 0.0), i{i}({a}, 1.0));\n'
    S += '  std::printf("\\n");\n'
S += "}\n"
if __name__ == "__main__":
    vs = subprocess.run([r"C:\Program Files (x86)\Microsoft Visual Studio\Installer\vswhere.exe", "-latest", "-products", "*", "-property", "installationPath"], capture_output=True, text=True).stdout.strip()
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as tmp:
        (Path(tmp) / "p.cpp").write_text(S)
        want: list[str] = []
        for flags in ("/Od /fp:precise", "/O2 /fp:precise", "/O2 /GL /fp:precise", "/O2 /fp:strict"):
            (Path(tmp) / "b.bat").write_text(f'@call "{vs}\\VC\\Auxiliary\\Build\\vcvars64.bat" >nul\n@cl /nologo /std:c++20 {flags} p.cpp /Fe:p.exe >out.txt 2>&1\n@if errorlevel 1 type out.txt\n@p.exe\n')
            out = subprocess.run(["cmd", "/c", "b.bat"], cwd=tmp, capture_output=True, text=True).stdout.splitlines()
            want = want or out
            print(f"== {flags}: {len(out)} lines", flush=True)
            for a, b in zip(out, want):
                if want is out:
                    continue
                for p, q in zip(a.split(" | "), b.split(" | ")):
                    if p != q:
                        print(f"  {b.split('  ')[0]}: here {p[-40:]}, want {q[-40:]}", flush=True)
        print("\n".join(want))
